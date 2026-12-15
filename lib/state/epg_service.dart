import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart' hide Category;

import '../xtream/epg.dart';
import 'app_state.dart';

class _Entry {
  final List<EpgProgram> programs;
  final DateTime at;
  final bool full;
  const _Entry(this.programs, this.at, this.full);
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
    }
  }

  bool _fresh(_Entry e, {required bool full}) {
    if (full && !e.full) return false;
    if (DateTime.now().difference(e.at) > (full ? _fullTtl : _shortTtl)) return false;
    // A short list that no longer reaches "now" is stale too.
    return full || e.programs.isEmpty || e.programs.last.end.isAfter(DateTime.now());
  }

  /// What is on now and next (null while loading / unknown). Fetches if needed.
  ({EpgProgram? now, EpgProgram? next})? nowNext(int streamId) {
    final e = _cache[streamId];
    if (e == null || !_fresh(e, full: false)) _enqueue(streamId, full: false);
    if (e == null) return null;
    return pickNowNext(e.programs, DateTime.now());
  }

  /// Programmes overlapping [from]-[to] for the grid guide. Fetches the full listing.
  List<EpgProgram>? range(int streamId, DateTime from, DateTime to) {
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
      // No guide for this channel: remember the empty answer for a while.
      _cache[id] = _Entry(const [], DateTime.now(), full);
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
