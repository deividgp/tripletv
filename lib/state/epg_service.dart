import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart' hide Category;

import '../core/text_norm.dart';
import '../xtream/epg.dart';
import '../xtream/models.dart';
import 'app_state.dart';

class _Entry {
  final List<EpgProgram> programs;
  final DateTime at;
  final bool full;

  /// The request failed (network, server): not the same as "no guide".
  final bool failed;
  const _Entry(this.programs, this.at, this.full, {this.failed = false});
}

/// Programme guide of the live channels, fetched on demand (only for the
/// channels on screen), a few requests at a time, and kept in memory.
class EpgService extends ChangeNotifier {
  final AppState app;
  EpgService(this.app) {
    app.addListener(_onApp);
  }

  static const _shortTtl = Duration(minutes: 15);
  static const _fullTtl = Duration(hours: 2);
  static const _parallel = 4;
  static const _retryAfter = Duration(minutes: 2);

  final Map<int, _Entry> _cache = {};
  final Queue<(int, bool)> _queue = Queue();
  final Set<String> _queued = {};
  int _running = 0;
  Object? _client;
  Timer? _notify;

  void _onApp() {
    if (!identical(app.client, _client)) {
      _client = app.client;
      _cache.clear();
      _queue.clear();
      _queued.clear();
      _sources = null;
      _sourcesLoading = null;
    }
  }

  // --- whose guide each channel uses ---------------------------------------

  /// Stream id -> the stream whose guide it shows: itself when the panel gives
  /// it a guide id, a twin with one otherwise ("ES: LA 1 HD" has none, "M+: LA 1"
  /// has it), or null: no guide. Null map while the channel list loads.
  Map<int, int?>? _sources;
  Set<String> _guideCategories = const {};

  /// Whether [loadSources] finished (it can fail: then nothing is filtered).
  bool get sourcesReady => _sources != null;

  /// Categories with at least one channel that has a guide (after [loadSources]).
  Set<String> get guideCategories => _guideCategories;
  Future<void>? _sourcesLoading;

  /// Builds the map once per list (the full channel list is cached by the client).
  Future<void> loadSources() => _sourcesLoading ??= () async {
    final client = app.client;
    if (client == null) return;
    try {
      final all = await client.liveChannels(null);
      if (!identical(client, app.client)) return;
      // ~57,000 channels: off the UI thread.
      final sources = await compute(guideSources, all);
      if (!identical(client, app.client)) return;
      _sources = sources;
      _guideCategories = {
        for (final c in all)
          if (c.categoryId != null && sources[c.id] != null) c.categoryId!,
      };
      notifyListeners();
    } catch (_) {
      _sourcesLoading = null; // try again next time
    }
  }();

  /// Where [streamId] takes its guide from; the channel itself while the map
  /// loads (the old behaviour), null when it has none.
  int? _source(int streamId) {
    final m = _sources;
    if (m == null) {
      loadSources().ignore();
      return streamId;
    }
    return m.containsKey(streamId) ? m[streamId] : streamId;
  }

  /// Whether the channel can have a guide (its own or a twin's). Null while
  /// the channel list loads.
  bool? mayHaveGuide(int streamId) {
    final m = _sources;
    if (m == null) {
      loadSources().ignore();
      return null;
    }
    return !m.containsKey(streamId) || m[streamId] != null;
  }

  /// True once a listing with programmes arrived for the channel, false when
  /// it has none, null while unknown. Starts the fetch.
  bool? hasGuide(int streamId) {
    final src = _source(streamId);
    if (src == null) return false;
    final nn = nowNext(streamId);
    if (nn == null) return null;
    return _cache[src]?.programs.isNotEmpty ?? false;
  }

  bool _fresh(_Entry e, {required bool full}) {
    // A failed request is retried soon: kept as "no guide" for hours, one
    // network hiccup left every channel without guide until a restart.
    if (e.failed) return DateTime.now().difference(e.at) < _retryAfter;
    if (full && !e.full) return false;
    if (DateTime.now().difference(e.at) > (full ? _fullTtl : _shortTtl)) return false;
    // A short list that no longer reaches "now" is stale too.
    return full || e.programs.isEmpty || e.programs.last.end.isAfter(DateTime.now());
  }

  /// What is on now and next (null while loading / unknown). Fetches if needed.
  ({EpgProgram? now, EpgProgram? next})? nowNext(int channelId) {
    final streamId = _source(channelId);
    if (streamId == null) return (now: null, next: null);
    final e = _cache[streamId];
    if (e == null || !_fresh(e, full: false)) _enqueue(streamId, full: false);
    if (e == null) return null;
    return pickNowNext(e.programs, DateTime.now());
  }

  /// Programmes overlapping [from]-[to] for the grid guide. Fetches the full listing.
  List<EpgProgram>? range(int channelId, DateTime from, DateTime to) {
    final streamId = _source(channelId);
    if (streamId == null) return const [];
    final e = _cache[streamId];
    if (e == null || !_fresh(e, full: true)) _enqueue(streamId, full: true);
    if (e == null) return null;
    return e.programs.where((p) => p.end.isAfter(from) && p.start.isBefore(to)).toList();
  }

  /// Fills the cache with a known listing (screenshots, tests).
  @visibleForTesting
  void seed(int streamId, List<EpgProgram> programs) {
    _cache[streamId] = _Entry(programs, DateTime.now(), true);
    notifyListeners();
  }

  bool isLoading(int streamId) => _queued.contains('$streamId|true') || _queued.contains('$streamId|false');

  void _enqueue(int id, {required bool full}) {
    if (app.client == null) return;
    final key = '$id|$full';
    if (!_queued.add(key)) return;
    _queue.add((id, full));
    _pump();
  }

  void _pump() {
    while (_running < _parallel && _queue.isNotEmpty) {
      final (id, full) = _queue.removeFirst();
      _running++;
      _fetch(id, full).whenComplete(() {
        _running--;
        _queued.remove('$id|$full');
        _pump();
      });
    }
  }

  Future<void> _fetch(int id, bool full) async {
    final client = app.client;
    if (client == null) return;
    try {
      final list = full ? await client.fullEpg(id) : await client.shortEpg(id, limit: 6);
      if (!identical(client, app.client)) return;
      _cache[id] = _Entry(list, DateTime.now(), full);
    } catch (_) {
      // Keep what was there (an older listing still says what is on), marked
      // to be asked again in a couple of minutes.
      final old = _cache[id];
      _cache[id] = _Entry(old?.programs ?? const [], DateTime.now(), full, failed: true);
    }
    _notify ??= Timer(const Duration(milliseconds: 300), () {
      _notify = null;
      notifyListeners();
    });
  }

  @override
  void dispose() {
    app.removeListener(_onApp);
    super.dispose();
  }
}

/// What is on at [t] and what follows. Guides often overlap (a sports slot
/// inside the news): the programme that started last is the one on now.
({EpgProgram? now, EpgProgram? next}) pickNowNext(List<EpgProgram> programs, DateTime t) {
  EpgProgram? now;
  for (final p in programs) {
    if (p.isOnAt(t) && (now == null || p.start.isAfter(now.start))) now = p;
  }
  final after = now?.start ?? t;
  EpgProgram? next;
  for (final p in programs) {
    if (p.start.isAfter(after) && !identical(p, now) && (next == null || p.start.isBefore(next.start))) next = p;
  }
  return (now: now, next: next);
}

/// Matching key of a channel name across categories: without the country or
/// provider prefix ("ES:", "M+:", "ES|"), quality tags (HD, ᴴᴰ, RAW, 4K,
/// 60fps…), case and accents. "ES: LA 1 ᴴᴰ" and "M+: LA 1 ᴿᴬᵂ" are both "la 1".
String channelNameKey(String name) {
  var s = name;
  final m = RegExp(r'^\s*[^\s:|]{1,6}\s*[:|]\s*').firstMatch(s);
  if (m != null) s = s.substring(m.end);
  // Superscript and modifier letters (ᴴᴰ, ᴿᴬᵂ, ⁶⁰ᶠᵖˢ…).
  s = s.replaceAll(RegExp(r'[\u02B0-\u02FF\u1D00-\u1DBF\u2070-\u209F\u00B2\u00B3\u00B9]'), ' ');
  s = normalizeText(s).replaceAll(RegExp(r'[^a-z0-9+]+'), ' ');
  s = s.replaceAll(
    RegExp(r'\b(hd|fhd|uhd|sd|4k|8k|raw|hevc|h265|h264|\d{2,3}fps|1080p?|720p?|2160p?|vip|backup|alt|multi|feed)\b'),
    ' ',
  );
  return s.replaceAll(RegExp(r'\s+'), ' ').trim();
}

bool _hasId(LiveChannel c) => c.epgChannelId?.trim().isNotEmpty ?? false;

String _prefix(String name) => RegExp(r'^\s*([^\s:|]{1,6})\s*[:|]').firstMatch(name)?.group(1)?.toUpperCase() ?? '';

/// Country of a guide id: "clantve.es" -> "es" (empty when it has none).
String _guideCountry(LiveChannel c) {
  final id = c.epgChannelId?.trim() ?? '';
  final dot = id.lastIndexOf('.');
  final cc = dot < 0 ? '' : id.substring(dot + 1).toLowerCase();
  return RegExp(r'^[a-z]{2}$').hasMatch(cc) ? cc : '';
}

/// Stream id -> stream whose guide to use (itself, a twin, or null) for every
/// channel of [all]. A twin must be from the same country: same prefix, or a
/// guide id of the country the prefix names ("ES: AMC" takes "AMC.es", never
/// "AMC.us", whose schedule is another). Without a country in the prefix
/// ("M+:", "TV:"), only when every twin is from one same country.
Map<int, int?> guideSources(List<LiveChannel> all) {
  final withGuide = <String, List<LiveChannel>>{};
  for (final c in all) {
    if (!_hasId(c)) continue;
    final k = channelNameKey(c.name);
    if (k.isNotEmpty) (withGuide[k] ??= []).add(c);
  }
  // Countries the guide ids use: a two-letter prefix is a country only if
  // it is one of them ("ES:" yes; "TV:" or "TF:" are package names here).
  final countries = {
    for (final l in withGuide.values)
      for (final t in l) _guideCountry(t),
  }..remove('');
  final out = <int, int?>{};
  for (final c in all) {
    if (_hasId(c)) {
      out[c.id] = c.id;
      continue;
    }
    final twins = withGuide[channelNameKey(c.name)];
    if (twins == null) {
      out[c.id] = null;
      continue;
    }
    final p = _prefix(c.name);
    final samePrefix = twins.where((t) => _prefix(t.name) == p).firstOrNull;
    if (samePrefix != null) {
      out[c.id] = samePrefix.id;
      continue;
    }
    final cc = p == 'GB' ? 'uk' : p.toLowerCase();
    if (countries.contains(cc)) {
      out[c.id] = twins.where((t) => _guideCountry(t) == cc).firstOrNull?.id;
    } else {
      final theirs = twins.map(_guideCountry).toSet();
      out[c.id] = theirs.length == 1 && theirs.first.isNotEmpty ? twins.first.id : null;
    }
  }
  return out;
}
