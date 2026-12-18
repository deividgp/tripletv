import '../core/json_utils.dart';

class XtreamProfile {
  final String id;
  final String name;
  final String server;
  final String username;
  final String password;

  /// Other addresses of the same account (providers hand out a main URL, an
  /// alternative one and one "for VPN only"); tried when the main one fails.
  final List<String> altServers;

  const XtreamProfile({
    required this.id,
    required this.name,
    required this.server,
    required this.username,
    required this.password,
    this.altServers = const [],
  });

  /// Server base URL without trailing slash, with scheme.
  String get base => normalizeBase(server);

  /// The main address first, then the alternatives, without repeats.
  List<String> get bases => {base, ...altServers.where((s) => s.trim().isNotEmpty).map(normalizeBase)}.toList();

  static String normalizeBase(String server) {
    var s = server.trim();
    if (!s.startsWith(RegExp('https?://', caseSensitive: false))) s = 'http://$s';
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    return s.replaceFirst(RegExp(r'/player_api\.php.*$'), '');
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'server': server,
    'username': username,
    'password': password,
    if (altServers.isNotEmpty) 'altServers': altServers,
  };

  factory XtreamProfile.fromJson(Map<String, dynamic> j) => XtreamProfile(
    id: j['id'] as String,
    name: j['name'] as String,
    server: j['server'] as String,
    username: j['username'] as String,
    password: j['password'] as String,
    altServers: [for (final s in (j['altServers'] as List? ?? const [])) '$s'],
  );
}

class Category {
  final String id;
  final String name;
  const Category(this.id, this.name);

  factory Category.fromJson(Map<String, dynamic> j) =>
      Category(asStr(j['category_id']) ?? '', asStr(j['category_name']) ?? 'Sin nombre');
}

class LiveChannel {
  final int id;
  final String name;
  final int? number;
  final String? logo;
  final String? categoryId;
  final String? epgChannelId;

  const LiveChannel({required this.id, required this.name, this.number, this.logo, this.categoryId, this.epgChannelId});

  Map<String, dynamic> toJson() => {
    'stream_id': id,
    'name': name,
    'num': number,
    'stream_icon': logo,
    'category_id': categoryId,
    'epg_channel_id': epgChannelId,
  };

  factory LiveChannel.fromJson(Map<String, dynamic> j) => LiveChannel(
    id: asInt(j['stream_id']) ?? 0,
    name: asStr(j['name']) ?? '',
    number: asInt(j['num']),
    logo: asStr(j['stream_icon']),
    categoryId: asStr(j['category_id']),
    epgChannelId: asStr(j['epg_channel_id']),
  );
}

class VodItem {
  final int id;
  final String name;
  final String? cover;
  final String? categoryId;
  final String? extension;
  final double? rating;
  final String? tmdbId;

  /// When the provider added it to the list.
  final DateTime? added;

  /// Release year.
  final int? year;

  const VodItem({
    required this.id,
    required this.name,
    this.cover,
    this.categoryId,
    this.extension,
    this.rating,
    this.tmdbId,
    this.added,
    this.year,
  });

  Map<String, dynamic> toJson() => {
    'stream_id': id,
    'name': name,
    'stream_icon': cover,
    'category_id': categoryId,
    'container_extension': extension,
    'rating': rating,
    'tmdb': tmdbId,
    'added': added == null ? null : added!.millisecondsSinceEpoch ~/ 1000,
    'year': year,
  };

  factory VodItem.fromJson(Map<String, dynamic> j) => VodItem(
    id: asInt(j['stream_id']) ?? 0,
    name: asStr(j['name']) ?? '',
    cover: asStr(j['stream_icon']),
    categoryId: asStr(j['category_id']),
    extension: asStr(j['container_extension']),
    rating: asDouble(j['rating']),
    tmdbId: asStr(j['tmdb']) ?? asStr(j['tmdb_id']),
    added: parseTimestamp(j['added']),
    year:
        parseYear(j['year']) ??
        parseYear(j['release_date']) ??
        parseYear(j['releaseDate']) ??
        yearInName(asStr(j['name'])),
  );
}

class VodInfo {
  final int streamId;
  final String name;
  final String? plot;
  final String? cover;
  final String? backdrop;
  final String? genre;
  final String? cast;
  final String? director;
  final String? releaseDate;
  final String? duration;
  final double? rating;
  final String? tmdbId;
  final String? imdbId;
  final String extension;

  const VodInfo({
    required this.streamId,
    required this.name,
    required this.extension,
    this.plot,
    this.cover,
    this.backdrop,
    this.genre,
    this.cast,
    this.director,
    this.releaseDate,
    this.duration,
    this.rating,
    this.tmdbId,
    this.imdbId,
  });

  int? get year => int.tryParse(RegExp(r'(19|20)\d{2}').firstMatch(releaseDate ?? '')?.group(0) ?? '');

  factory VodInfo.fromJson(Map<String, dynamic> j, VodItem fallback) {
    final info = asMap(j['info']);
    final data = asMap(j['movie_data']);
    final backdrops = asList(info['backdrop_path']);
    return VodInfo(
      streamId: asInt(data['stream_id']) ?? fallback.id,
      name: asStr(info['name']) ?? asStr(data['name']) ?? fallback.name,
      extension: asStr(data['container_extension']) ?? fallback.extension ?? 'mp4',
      plot: asStr(info['plot']) ?? asStr(info['description']),
      cover: asStr(info['movie_image']) ?? asStr(info['cover_big']) ?? fallback.cover,
      backdrop: backdrops.isNotEmpty ? asStr(backdrops.first) : null,
      genre: asStr(info['genre']),
      cast: asStr(info['cast']) ?? asStr(info['actors']),
      director: asStr(info['director']),
      releaseDate: asStr(info['releasedate']) ?? asStr(info['release_date']),
      duration: asStr(info['duration']),
      rating: asDouble(info['rating']) ?? fallback.rating,
      tmdbId: asStr(info['tmdb_id']) ?? fallback.tmdbId,
      imdbId: _imdb(info['imdb_id']),
    );
  }
}

String? _imdb(dynamic v) {
  final s = asStr(v);
  if (s == null) return null;
  final m = RegExp(r'(?:tt)?(\d{5,})').firstMatch(s);
  return m == null ? null : 'tt${m.group(1)}';
}

class SeriesItem {
  final int id;
  final String name;
  final String? cover;
  final String? categoryId;
  final String? plot;

  /// As the panel writes it ("Drama / Crimen"); see GenreIndex.
  final String? genre;

  /// A wide image for backgrounds (the panel's first backdrop).
  final String? backdrop;
  final double? rating;
  final String? tmdbId;
  final DateTime? added;
  final int? year;

  const SeriesItem({
    required this.id,
    required this.name,
    this.cover,
    this.categoryId,
    this.plot,
    this.genre,
    this.backdrop,
    this.rating,
    this.tmdbId,
    this.added,
    this.year,
  });

  Map<String, dynamic> toJson() => {
    'series_id': id,
    'name': name,
    'cover': cover,
    'category_id': categoryId,
    'plot': plot,
    'genre': genre,
    'backdrop_path': backdrop == null ? null : [backdrop],
    'rating': rating,
    'tmdb': tmdbId,
    'last_modified': added == null ? null : added!.millisecondsSinceEpoch ~/ 1000,
    'year': year,
  };

  factory SeriesItem.fromJson(Map<String, dynamic> j) => SeriesItem(
    id: asInt(j['series_id']) ?? 0,
    name: asStr(j['name']) ?? '',
    cover: asStr(j['cover']),
    categoryId: asStr(j['category_id']),
    plot: asStr(j['plot']),
    genre: asStr(j['genre']),
    backdrop: _firstImage(j['backdrop_path']),
    rating: asDouble(j['rating']),
    tmdbId: asStr(j['tmdb']) ?? asStr(j['tmdb_id']),
    added: parseTimestamp(j['last_modified']) ?? parseTimestamp(j['added']),
    year:
        parseYear(j['year']) ??
        parseYear(j['releaseDate']) ??
        parseYear(j['release_date']) ??
        yearInName(asStr(j['name'])),
  );
}

class Episode {
  final String id;
  final int season;
  final int number;
  final String title;
  final String extension;
  final String? plot;
  final String? image;
  final String? duration;

  const Episode({
    required this.id,
    required this.season,
    required this.number,
    required this.title,
    required this.extension,
    this.plot,
    this.image,
    this.duration,
  });

  factory Episode.fromJson(Map<String, dynamic> j, int seasonFallback) {
    final info = asMap(j['info']);
    return Episode(
      id: asStr(j['id']) ?? '',
      season: asInt(j['season']) ?? seasonFallback,
      number: asInt(j['episode_num']) ?? 0,
      title: asStr(j['title']) ?? 'Episodio',
      extension: asStr(j['container_extension']) ?? 'mp4',
      plot: asStr(info['plot']),
      image: asStr(info['movie_image']),
      duration: asStr(info['duration']),
    );
  }
}

class SeriesInfo {
  final String name;
  final String? plot;
  final String? cover;
  final String? tmdbId;
  final String? imdbId;
  final int? year;
  final Map<int, List<Episode>> seasons;

  const SeriesInfo({
    required this.name,
    required this.seasons,
    this.plot,
    this.cover,
    this.tmdbId,
    this.imdbId,
    this.year,
  });

  factory SeriesInfo.fromJson(Map<String, dynamic> j, SeriesItem fallback) {
    final info = asMap(j['info']);
    final seasons = <int, List<Episode>>{};
    final eps = j['episodes'];
    if (eps is Map) {
      eps.forEach((k, v) {
        final s = int.tryParse(k.toString()) ?? 0;
        for (final e in asList(v)) {
          final ep = Episode.fromJson(asMap(e), s);
          seasons.putIfAbsent(ep.season, () => []).add(ep);
        }
      });
    } else {
      for (final group in asList(eps)) {
        for (final e in asList(group)) {
          final ep = Episode.fromJson(asMap(e), 1);
          seasons.putIfAbsent(ep.season, () => []).add(ep);
        }
      }
    }
    for (final l in seasons.values) {
      l.sort((a, b) => a.number.compareTo(b.number));
    }
    final release = asStr(info['releaseDate']) ?? asStr(info['release_date']) ?? '';
    return SeriesInfo(
      name: asStr(info['name']) ?? fallback.name,
      plot: asStr(info['plot']) ?? fallback.plot,
      cover: asStr(info['cover']) ?? fallback.cover,
      tmdbId: asStr(info['tmdb']) ?? asStr(info['tmdb_id']) ?? fallback.tmdbId,
      imdbId: _imdb(info['imdb_id']),
      year: int.tryParse(RegExp(r'(19|20)\d{2}').firstMatch(release)?.group(0) ?? ''),
      seasons: Map.fromEntries(seasons.entries.toList()..sort((a, b) => a.key.compareTo(b.key))),
    );
  }
}

DateTime? parseTimestamp(dynamic v) {
  final n = asInt(v);
  if (n == null || n <= 0) return null;
  return DateTime.fromMillisecondsSinceEpoch(n * 1000);
}

int? parseYear(dynamic v) {
  final m = RegExp(r'\b(19\d{2}|20\d{2})\b').firstMatch(asStr(v) ?? '');
  return m == null ? null : int.parse(m.group(1)!);
}

/// "Matrix (1999)" -> 1999. Only bracketed years, to keep "Blade Runner 2049" out.
int? yearInName(String? name) {
  final m = RegExp(r'[\(\[]\s*(19\d{2}|20\d{2})\s*[\)\]]').firstMatch(name ?? '');
  return m == null ? null : int.parse(m.group(1)!);
}

/// The first URL of a `backdrop_path` (a list, or one string).
String? _firstImage(dynamic v) {
  final l = v is List ? v : [v];
  for (final e in l) {
    final u = asStr(e);
    if (u != null && u.startsWith('http')) return u;
  }
  return null;
}
