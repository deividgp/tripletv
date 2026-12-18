// Stremio `catalog` and `meta` resources, for the Explorar section.

import '../addons/addon_manager.dart';
import '../addons/remote/stremio_addon.dart';
import '../core/json_utils.dart';
import 'stremio.dart';

class StremioCatalog {
  final StremioAddon addon;
  final String type; // movie | series
  final String id;
  final String name;
  const StremioCatalog(this.addon, this.type, this.id, this.name);

  String get title => '$name · ${type == 'series' ? 'Series' : 'Películas'}';
}

class MetaPreview {
  final String id;
  final String type;
  final String name;
  final String? poster;
  final int? year;
  final double? imdbRating;
  const MetaPreview({
    required this.id,
    required this.type,
    required this.name,
    this.poster,
    this.year,
    this.imdbRating,
  });

  static MetaPreview? fromJson(Map<String, dynamic> m, String fallbackType) {
    final id = asStr(m['id']) ?? asStr(m['imdb_id']);
    final name = asStr(m['name']);
    if (id == null || name == null) return null;
    return MetaPreview(
      id: id,
      type: asStr(m['type']) ?? fallbackType,
      name: name,
      poster: asStr(m['poster']),
      year: int.tryParse(
        RegExp(r'\d{4}').firstMatch(asStr(m['releaseInfo']) ?? asStr(m['year']) ?? '')?.group(0) ?? '',
      ),
      imdbRating: double.tryParse(asStr(m['imdbRating']) ?? ''),
    );
  }
}

class MetaVideo {
  final String id; // tt123:1:2
  final int season;
  final int episode;
  final String title;
  final String? thumbnail;
  final String? overview;
  final DateTime? released;
  const MetaVideo(this.id, this.season, this.episode, this.title, {this.thumbnail, this.overview, this.released});
}

class MetaDetail {
  final MetaPreview preview;
  final String? description;
  final String? background;
  final String? runtime;
  final List<String> genres;
  final List<String> cast;
  final List<MetaVideo> videos;
  const MetaDetail(
    this.preview, {
    this.description,
    this.background,
    this.runtime,
    this.genres = const [],
    this.cast = const [],
    this.videos = const [],
  });

  /// Seasons with episodes, specials (season 0) last.
  List<int> get seasons {
    final s = videos.map((v) => v.season).toSet().toList()..sort();
    if (s.remove(0)) s.add(0);
    return s;
  }
}

List<String> _strings(dynamic v) => asList(v).map((e) => e.toString()).toList();

extension StremioCatalogs on AddonManager {
  /// Catalogs that can be listed as they are (no required search/genre).
  List<StremioCatalog> get stremioCatalogs {
    if (!stremioEnabled) return const [];
    final out = <StremioCatalog>[];
    for (final a in addons.where(isActive).whereType<StremioAddon>()) {
      if (resourceOf(a.manifest, 'catalog') == null) continue;
      for (final c in asList(a.manifest['catalogs'])) {
        final m = asMap(c);
        final type = asStr(m['type']);
        final id = asStr(m['id']);
        if (type == null || id == null || (type != 'movie' && type != 'series')) continue;
        final required = asList(m['extra']).map(asMap).any((e) => e['isRequired'] == true);
        final legacyRequired = _strings(m['extraRequired']).isNotEmpty;
        if (required || legacyRequired) continue;
        out.add(StremioCatalog(a, type, id, asStr(m['name']) ?? id));
      }
    }
    return out;
  }

  Future<List<MetaPreview>> catalogItems(StremioCatalog c) async {
    final body = await getStremioJson(http, '${c.addon.baseUrl}/catalog/${c.type}/${c.id}.json', userAgent);
    return [for (final m in asList(body['metas'])) ?MetaPreview.fromJson(asMap(m), c.type)];
  }

  /// Full details from the first addon with `meta` for this type and id;
  /// for IMDb ids, Cinemeta's public endpoint when no addon has them (the
  /// search finds titles there with only Torrentio installed).
  Future<MetaDetail?> meta(String type, String id) async {
    final urls = [
      for (final a in addons.where(isActive).whereType<StremioAddon>())
        if (resourceOf(a.manifest, 'meta')?.accepts(type, id) ?? false)
          '${a.baseUrl}/meta/$type/${Uri.encodeComponent(id)}.json',
      if (id.startsWith('tt')) '$cinemetaBase/meta/$type/${Uri.encodeComponent(id)}.json',
    ];
    for (final url in urls.toSet()) {
      try {
        final d = _metaDetail(asMap((await getStremioJson(http, url, userAgent))['meta']), type);
        if (d != null) return d;
      } catch (_) {}
    }
    return null;
  }

  /// Films and series whose title matches [query], from Cinemeta's search
  /// (IMDb ids, what the stream addons need). Films first.
  Future<List<MetaPreview>> searchCinemeta(String query) async {
    final q = Uri.encodeComponent(query.trim());
    Future<List<MetaPreview>> one(String type) async {
      final body = await getStremioJson(http, '$cinemetaBase/catalog/$type/top/search=$q.json', userAgent);
      return [for (final m in asList(body['metas'])) ?MetaPreview.fromJson(asMap(m), type)];
    }

    final (movies, series) = await (one('movie'), one('series')).wait;
    return [...movies, ...series];
  }
}

MetaDetail? _metaDetail(Map<String, dynamic> m, String type) {
  final p = MetaPreview.fromJson(m, type);
  if (p == null) return null;
  final videos = <MetaVideo>[
    for (final v in asList(m['videos']).map(asMap))
      if (asStr(v['id']) != null)
        MetaVideo(
          asStr(v['id'])!,
          asInt(v['season']) ?? 1,
          asInt(v['episode']) ?? asInt(v['number']) ?? 1,
          asStr(v['name']) ?? asStr(v['title']) ?? '',
          thumbnail: asStr(v['thumbnail']),
          overview: asStr(v['overview']) ?? asStr(v['description']),
          released: DateTime.tryParse(asStr(v['released']) ?? ''),
        ),
  ]..sort((a, b) => a.season != b.season ? a.season.compareTo(b.season) : a.episode.compareTo(b.episode));
  return MetaDetail(
    p,
    description: asStr(m['description']),
    background: asStr(m['background']),
    runtime: asStr(m['runtime']),
    genres: _strings(m['genres'] ?? m['genre']),
    cast: _strings(m['cast']),
    videos: videos,
  );
}
