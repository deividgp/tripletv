import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../core/text_norm.dart';
import '../xtream/models.dart';
import 'app_state.dart';

/// Genres of the list's films and series, in Spanish and one spelling each
/// ("Action & Adventure" -> Acción, Aventura), for the genre highlight and the
/// cards. Series bring them in the list; films only in their details
/// (get_vod_info), read in the background a few at a time and kept on disk
/// per list, so each film is asked once.
class GenreIndex extends ChangeNotifier {
  final AppState app;
  GenreIndex(this.app) {
    app.addListener(_onApp);
    _onApp();
  }

  static const _parallel = 3;

  String? _profile;
  Object? _client;
  final Map<int, List<String>> _movies = {};

  /// Films' running time in minutes (from the same details).
  final Map<int, int> _minutes = {};
  final Queue<VodItem> _queue = Queue();
  final Set<int> _queued = {};
  int _running = 0;
  Timer? _notify, _save;
  bool _loaded = false;

  void _onApp() {
    if (identical(app.client, _client)) return;
    _client = app.client;
    _queue.clear();
    _queued.clear();
    final id = app.active?.id;
    if (id != _profile) {
      _profile = id;
      _movies.clear();
      _minutes.clear();
      _loaded = false;
      _load();
    }
  }

  Future<File?> _file() async {
    final p = _profile;
    if (p == null) return null;
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}${Platform.pathSeparator}genres_$p.json');
  }

  Future<void> _load() async {
    final profile = _profile;
    try {
      final f = await _file();
      if (f != null && await f.exists()) {
        final raw = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        if (profile != _profile) return;
        // {"g": {id: [genres]}, "d": {id: minutes}}; the first files had only the genres.
        final g = raw['g'] is Map ? raw['g'] as Map : raw;
        g.forEach((k, v) {
          final id = int.tryParse('$k');
          if (id != null && v is List) _movies[id] = v.map((e) => '$e').toList();
        });
        if (raw['d'] is Map) {
          (raw['d'] as Map).forEach((k, v) {
            final id = int.tryParse('$k');
            if (id != null && v is num) _minutes[id] = v.toInt();
          });
        }
      }
    } catch (_) {}
    _loaded = true;
    notifyListeners();
    _pump();
  }

  void _scheduleSave() {
    _save?.cancel();
    _save = Timer(const Duration(seconds: 3), () async {
      try {
        final f = await _file();
        if (f == null) return;
        await f.parent.create(recursive: true);
        await f.writeAsString(
          jsonEncode({
            'g': {for (final e in _movies.entries) '${e.key}': e.value},
            'd': {for (final e in _minutes.entries) '${e.key}': e.value},
          }),
        );
      } catch (_) {}
    });
  }

  /// A film's genres: null while unknown (not read yet).
  List<String>? movie(VodItem m) => _movies[m.id];

  /// A film's running time in minutes, when its details were read.
  int? minutes(VodItem m) {
    final v = _minutes[m.id];
    return v == null || v == 0 ? null : v;
  }

  /// Read already (genres and time); files of the first version had no times.
  bool _known(int id) => _movies.containsKey(id) && _minutes.containsKey(id);

  final Map<int, List<String>> _series = {};

  /// A series' genres (from the list itself).
  List<String> series(SeriesItem s) => _series[s.id] ??= parseGenres(s.genre);

  /// Films whose genres are not known yet; the first [limit] are read.
  int pendingOf(Iterable<VodItem> items) => items.where((m) => !_known(m.id)).length;

  /// Reads in the background the genres of [items] not known yet.
  void want(Iterable<VodItem> items, {int limit = 600}) {
    for (final m in items.take(limit)) {
      if (_known(m.id) || !_queued.add(m.id)) continue;
      _queue.add(m);
    }
    _pump();
  }

  int get pending => _queue.length + _running;

  void _pump() {
    if (!_loaded) return;
    while (_running < _parallel && _queue.isNotEmpty) {
      final m = _queue.removeFirst();
      if (_known(m.id)) {
        _queued.remove(m.id);
        continue;
      }
      _running++;
      _fetch(m).whenComplete(() {
        _running--;
        _queued.remove(m.id);
        _pump();
      });
    }
  }

  Future<void> _fetch(VodItem m) async {
    final client = app.client;
    if (client == null) return;
    try {
      final info = await client.vodInfo(m);
      if (!identical(client, app.client)) return;
      _movies[m.id] = parseGenres(info.genre);
      // 0: read, no time given (so it is not asked again).
      _minutes[m.id] = parseRuntime(info.duration) ?? 0;
      _scheduleSave();
    } catch (_) {
      return; // asked again next time the category opens
    }
    _notify ??= Timer(const Duration(milliseconds: 400), () {
      _notify = null;
      notifyListeners();
    });
  }

  @override
  void dispose() {
    app.removeListener(_onApp);
    _notify?.cancel();
    _save?.cancel();
    super.dispose();
  }
}

/// Spanish names for the genres panels write in English or with their own
/// spelling. Keys are normalised (lower case, no accents).
const _canon = {
  'action': 'Acción',
  'accion': 'Acción',
  'adventure': 'Aventura',
  'aventura': 'Aventura',
  'animation': 'Animación',
  'animacion': 'Animación',
  'anime': 'Animación',
  'comedy': 'Comedia',
  'comedia': 'Comedia',
  'crime': 'Crimen',
  'crimen': 'Crimen',
  'documentary': 'Documental',
  'documental': 'Documental',
  'drama': 'Drama',
  'family': 'Familia',
  'familia': 'Familia',
  'kids': 'Infantil',
  'infantil': 'Infantil',
  'fantasy': 'Fantasía',
  'fantasia': 'Fantasía',
  'history': 'Historia',
  'historia': 'Historia',
  'horror': 'Terror',
  'terror': 'Terror',
  'music': 'Música',
  'musica': 'Música',
  'musical': 'Música',
  'mystery': 'Misterio',
  'misterio': 'Misterio',
  'romance': 'Romance',
  'science fiction': 'Ciencia ficción',
  'sci-fi': 'Ciencia ficción',
  'ciencia ficcion': 'Ciencia ficción',
  'thriller': 'Suspense',
  'suspense': 'Suspense',
  'war': 'Bélica',
  'belica': 'Bélica',
  'guerra': 'Bélica',
  'politics': 'Política',
  'western': 'Western',
  'reality': 'Reality',
  'news': 'Noticias',
  'talk': 'Entrevistas',
  'soap': 'Telenovela',
  'telenovela': 'Telenovela',
  'pelicula de tv': 'Película de TV',
  'tv movie': 'Película de TV',
  'sport': 'Deporte',
  'sports': 'Deporte',
  'deporte': 'Deporte',
  'biography': 'Biografía',
  'biografia': 'Biografía',
};

/// "Action & Adventure / Drama" -> [Acción, Aventura, Drama]. Unknown names
/// are kept as written (first letter upper case).
List<String> parseGenres(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const [];
  final out = <String>[];
  for (var part in raw.split(RegExp(r'\s*(?:,|/|&|\||;|\band\b|\by\b)\s*'))) {
    part = part.trim();
    if (part.isEmpty) continue;
    final key = normalizeText(part);
    final name =
        _canon[key] ??
        _canon[key.replaceAll('-', ' ')] ??
        (key == 'sci fi' ? 'Ciencia ficción' : '${part[0].toUpperCase()}${part.substring(1).toLowerCase()}');
    if (!out.contains(name)) out.add(name);
  }
  return out;
}

/// "01:26:00", "86 min" or "5160" (seconds) -> minutes.
int? parseRuntime(String? raw) {
  if (raw == null) return null;
  final t = raw.trim();
  final hms = RegExp(r'^(\d{1,2}):(\d{2})(?::(\d{2}))?$').firstMatch(t);
  if (hms != null) {
    final m = int.parse(hms.group(1)!) * 60 + int.parse(hms.group(2)!);
    return m > 0 ? m : null;
  }
  final n = int.tryParse(RegExp(r'\d+').firstMatch(t)?.group(0) ?? '');
  if (n == null || n <= 0) return null;
  return t.contains('min') || n < 400 ? n : n ~/ 60;
}

/// 86 -> "1 h 26 min", 45 -> "45 min".
String formatRuntime(int minutes) {
  final h = minutes ~/ 60, m = minutes % 60;
  if (h == 0) return '$m min';
  return m == 0 ? '$h h' : '$h h $m min';
}

/// A running time as the list or an addon gives it ("01:26:00", "86 min"),
/// ready to show ("1 h 26 min"); null when missing or zero.
String? runtimeLabel(String? raw) {
  final m = parseRuntime(raw);
  return m == null ? null : formatRuntime(m);
}
