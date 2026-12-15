import 'dart:isolate';

import 'package:flutter/foundation.dart' hide Category;

import '../core/text_norm.dart';
import '../core/title_utils.dart';
import '../xtream/models.dart';
import 'app_state.dart';
import 'content_filter.dart';

/// One catalogue (all channels, all movies or all series) ready to search:
/// names normalised once, plus lookups by TMDB id and by title.
class IndexedCatalog<T> {
  final List<T> items;
  final List<String> _names; // normalised full names, for substring search
  final Map<String, List<int>> _byTitle; // titleKey(clean title) -> indices
  final Map<String, int> _byTmdb;
  final List<int?> _years;

  IndexedCatalog._(this.items, this._names, this._byTitle, this._byTmdb, this._years);

  int get length => items.length;

  /// Items whose name contains [query] (already any case/accents).
  List<T> search(String query, {int limit = 120}) {
    final q = normalizeText(query.trim());
    if (q.isEmpty) return const [];
    final out = <T>[];
    for (var i = 0; i < _names.length && out.length < limit; i++) {
      if (_names[i].contains(q)) out.add(items[i]);
    }
    return out;
  }

  /// Every entry of the same work (the panel's copies in other categories:
  /// 4K, another language…): same clean title, year within one.
  List<T> copies(String title, int? year) => [
    for (final i in _byTitle[titleKey(title)] ?? const <int>[])
      if (year == null || _years[i] == null || (_years[i]! - year).abs() <= 1) items[i],
  ];

  /// The catalogue entry for a work found elsewhere (TMDB...): by TMDB id when
  /// the panel has it, otherwise by title (any of [titles]) and year (±1).
  T? match({String? tmdbId, required Iterable<String> titles, int? year}) {
    if (tmdbId != null) {
      final i = _byTmdb[tmdbId];
      if (i != null) return items[i];
    }
    for (final t in titles) {
      final hits = _byTitle[titleKey(t)];
      if (hits == null) continue;
      for (final i in hits) {
        final y = _years[i];
        if (year == null || y == null || (y - year).abs() <= 1) return items[i];
      }
    }
    return null;
  }
}

/// Builds the indexes lazily and drops them when the list, the filters or the
/// cached catalogue change.
class CatalogIndex extends ChangeNotifier {
  final AppState app;
  final ContentFilter filter;

  CatalogIndex(this.app, this.filter) {
    app.addListener(_check);
    filter.addListener(_check);
  }

  String? _key;
  Future<IndexedCatalog<LiveChannel>>? _live;
  Future<IndexedCatalog<VodItem>>? _movies;
  Future<IndexedCatalog<SeriesItem>>? _series;

  void _check() {
    final k = '${app.active?.id}|${filter.version}|${identityHashCode(app.client)}';
    if (k != _key) {
      _key = k;
      invalidate();
    }
  }

  void invalidate() {
    _live = _movies = _series = null;
    notifyListeners();
  }

  /// Starts building everything in the background (e.g. when search opens).
  void warm() {
    live().ignore();
    movies().ignore();
    series().ignore();
  }

  Future<IndexedCatalog<LiveChannel>> live() => _live ??= _guard(() async {
    final all = await filter.itemsAsync(
      CatalogKind.live,
      await app.client!.liveChannels(null),
      (c) => c.name,
      (c) => c.categoryId,
    );
    return buildIndex(all, (c) => c.name, (_) => null, (_) => null);
  }, () => _live = null);

  Future<IndexedCatalog<VodItem>> movies() => _movies ??= _guard(() async {
    final all = await filter.itemsAsync(
      CatalogKind.movies,
      await app.client!.vodItems(null),
      (m) => m.name,
      (m) => m.categoryId,
    );
    return buildIndex(all, (m) => m.name, (m) => m.tmdbId, (m) => m.year);
  }, () => _movies = null);

  Future<IndexedCatalog<SeriesItem>> series() => _series ??= _guard(() async {
    final all = await filter.itemsAsync(
      CatalogKind.series,
      await app.client!.seriesItems(null),
      (s) => s.name,
      (s) => s.categoryId,
    );
    return buildIndex(all, (s) => s.name, (s) => s.tmdbId, (s) => s.year);
  }, () => _series = null);

  /// A failed build is not cached, so the next call retries.
  Future<X> _guard<X>(Future<X> Function() run, void Function() reset) async {
    try {
      return await run();
    } catch (_) {
      reset();
      rethrow;
    }
  }

  static Future<IndexedCatalog<T>> buildIndex<T>(
    List<T> items,
    String Function(T) name,
    String? Function(T) tmdb,
    int? Function(T) year,
  ) async {
    final names = [for (final i in items) name(i)];
    final p = names.length < 2000 ? _prepare(names) : await Isolate.run(() => _prepare(names));
    final byTitle = <String, List<int>>{};
    final byTmdb = <String, int>{};
    final years = List<int?>.filled(items.length, null);
    for (var i = 0; i < items.length; i++) {
      // Breathe every few thousand: this runs on the UI isolate.
      if (i % 4000 == 3999) await Future<void>.delayed(Duration.zero);
      if (p.keys[i].isNotEmpty) byTitle.putIfAbsent(p.keys[i], () => []).add(i);
      final t = tmdb(items[i]);
      if (t != null) byTmdb.putIfAbsent(t, () => i);
      years[i] = year(items[i]) ?? p.years[i];
    }
    return IndexedCatalog._(items, p.norm, byTitle, byTmdb, years);
  }
}

/// Runs in a background isolate for big catalogues.
({List<String> norm, List<String> keys, List<int?> years}) _prepare(List<String> names) {
  final norm = <String>[];
  final keys = <String>[];
  final years = <int?>[];
  for (final n in names) {
    norm.add(normalizeText(n));
    final c = cleanTitle(n);
    keys.add(titleKey(c.title));
    years.add(c.year);
  }
  return (norm: norm, keys: keys, years: years);
}
