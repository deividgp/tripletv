import 'package:http/http.dart' as h;

/// What is being played, as addons see it.
enum ContentKind { live, movie, episode }

class ContentInfo {
  final ContentKind kind;

  /// Cleaned title (movie title or series title for episodes).
  final String title;
  final int? year;
  final String? tmdbId;

  /// IMDb id with the `tt` prefix.
  final String? imdbId;
  final int? season;
  final int? episode;
  final String? episodeTitle;

  /// Stream URL and, when known, the file name and size used for hash matching.
  final String streamUrl;
  final String? fileName;
  final int? fileSize;

  /// OpenSubtitles hash of the file (64 KiB head + tail + size), when computed.
  final String? fileHash;

  const ContentInfo({
    required this.kind,
    required this.title,
    required this.streamUrl,
    this.year,
    this.tmdbId,
    this.imdbId,
    this.season,
    this.episode,
    this.episodeTitle,
    this.fileName,
    this.fileSize,
    this.fileHash,
  });

  ContentInfo copyWith({
    String? title,
    int? year,
    String? imdbId,
    String? streamUrl,
    String? fileName,
    int? season,
    int? episode,
    String? fileHash,
    int? fileSize,
  }) => ContentInfo(
    kind: kind,
    title: title ?? this.title,
    streamUrl: streamUrl ?? this.streamUrl,
    year: year ?? this.year,
    tmdbId: tmdbId,
    imdbId: imdbId ?? this.imdbId,
    season: season ?? this.season,
    episode: episode ?? this.episode,
    episodeTitle: episodeTitle,
    fileName: fileName ?? this.fileName,
    fileSize: fileSize ?? this.fileSize,
    fileHash: fileHash ?? this.fileHash,
  );

  Map<String, dynamic> toJson() => {
    'kind': kind.name,
    'title': title,
    'streamUrl': streamUrl,
    'year': year,
    'tmdbId': tmdbId,
    'imdbId': imdbId,
    'season': season,
    'episode': episode,
    'episodeTitle': episodeTitle,
    'fileName': fileName,
  };

  factory ContentInfo.fromJson(Map<String, dynamic> j) => ContentInfo(
    kind: ContentKind.values.byName(j['kind'] as String),
    title: j['title'] as String,
    streamUrl: j['streamUrl'] as String,
    year: j['year'] as int?,
    tmdbId: j['tmdbId'] as String?,
    imdbId: j['imdbId'] as String?,
    season: j['season'] as int?,
    episode: j['episode'] as int?,
    episodeTitle: j['episodeTitle'] as String?,
    fileName: j['fileName'] as String?,
  );

  /// Identifies the movie/series (not the episode) for per-series data.
  String get workKey =>
      tmdbId != null ? 'tmdb:${kind == ContentKind.movie ? 'm' : 's'}:$tmdbId' : '${kind.name}:${title.toLowerCase()}';

  String get label => kind == ContentKind.episode && season != null && episode != null
      ? '$title S${season.toString().padLeft(2, '0')}E${episode.toString().padLeft(2, '0')}'
      : title;
}

class SubtitleQuery {
  final ContentInfo content;

  /// Preferred languages (ISO 639-1), in order.
  final List<String> languages;

  const SubtitleQuery(this.content, this.languages);
}

class SubtitleResult {
  final String addonId;
  final String addonName;

  /// Addon-specific identifier used by [SubtitleProvider.download].
  final String ref;

  /// ISO 639-1 when the addon reports it in a recognisable form.
  final String language;
  final String name;
  final int? downloads;
  final bool hashMatch;
  final bool hearingImpaired;

  const SubtitleResult({
    required this.addonId,
    required this.addonName,
    required this.ref,
    required this.language,
    required this.name,
    this.downloads,
    this.hashMatch = false,
    this.hearingImpaired = false,
  });
}

class SubtitleFile {
  final List<int> bytes;
  final String fileName;
  const SubtitleFile(this.bytes, this.fileName);
}

enum AddonSettingType { text, password, toggle }

class AddonSettingDef {
  final String key;
  final String label;
  final AddonSettingType type;
  final String? help;
  final String defaultValue;

  const AddonSettingDef(this.key, this.label, {this.type = AddonSettingType.text, this.help, this.defaultValue = ''});
}

/// Services the app offers to addons.
abstract interface class AddonHost {
  h.Client get http;
  String get userAgent;
  String? getSetting(String addonId, String key);
  Future<void> setSetting(String addonId, String key, String? value);
}

abstract class Addon {
  String get id;
  String get name;
  String get description;
  String get version;
  bool get builtin;
  List<AddonSettingDef> get settingDefs => const [];

  late AddonHost host;

  String setting(String key) {
    final def = settingDefs.where((d) => d.key == key).firstOrNull;
    return host.getSetting(id, key) ?? def?.defaultValue ?? '';
  }

  /// Called when a setting changes, e.g. to drop a cached login token.
  void onSettingsChanged() {}
}

/// Capability: search and download subtitles.
abstract interface class SubtitleProvider {
  bool supports(ContentInfo content);
  Future<List<SubtitleResult>> searchSubtitles(SubtitleQuery query);
  Future<SubtitleFile> downloadSubtitle(SubtitleResult result);
}

/// Capability: map a TMDB id to an IMDb id (other addons need IMDb ids).
abstract interface class IdResolver {
  Future<String?> imdbFromTmdb(String tmdbId, {required bool series});
}

/// What to rate: a movie or a series, identified as well as the panel allows.
class RatingRequest {
  final bool series;
  final String title;
  final int? year;
  final String? imdbId;
  final String? tmdbId;

  const RatingRequest({required this.series, required this.title, this.year, this.imdbId, this.tmdbId});

  RatingRequest withImdb(String imdb) =>
      RatingRequest(series: series, title: title, year: year, imdbId: imdb, tmdbId: tmdbId);

  /// Cache key: IMDb id when known, otherwise normalised title + year.
  String get key => tmdbId != null
      ? 'tmdb:${series ? 's' : 'm'}:$tmdbId'
      : imdbId != null
      ? 'imdb:$imdbId'
      : '${series ? 's' : 'm'}:${title.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim()}:${year ?? ''}';
}

class Rating {
  /// IMDb rating, 0-10.
  final double imdb;
  final int? votes;
  final String? imdbId;

  /// Other sources, e.g. {'Rotten Tomatoes': 93, 'Metacritic': 73} (as reported).
  final Map<String, double> others;
  const Rating(this.imdb, {this.votes, this.imdbId, this.others = const {}});
}

/// Capability: IMDb ratings for movies and series.
abstract interface class RatingProvider {
  /// Null when the title is not found. Throws [QuotaException] when the
  /// daily limit is reached.
  Future<Rating?> rating(RatingRequest request);
}

/// Extra information about a movie or series (synopsis, cast, trailer...).
class MediaDetails {
  final String? tmdbId;
  final String? imdbId;
  final String? title;
  final String? overview;
  final String? poster;
  final String? backdrop;
  final List<String> genres;
  final List<String> cast;
  final String? director;
  final int? year;
  final int? runtimeMinutes;
  final double? tmdbRating;
  final String? trailerUrl;

  const MediaDetails({
    this.tmdbId,
    this.imdbId,
    this.title,
    this.overview,
    this.poster,
    this.backdrop,
    this.genres = const [],
    this.cast = const [],
    this.director,
    this.year,
    this.runtimeMinutes,
    this.tmdbRating,
    this.trailerUrl,
  });
}

/// Capability: details of a movie or series.
abstract interface class MetadataProvider {
  Future<MediaDetails?> details({
    required bool series,
    required String title,
    int? year,
    String? tmdbId,
    String? imdbId,
  });
}

/// A movie or series found by a [SimilarProvider], to be matched against the
/// user's catalogue.
class SimilarItem {
  final bool series;
  final String? tmdbId;
  final String title;
  final String? originalTitle;
  final int? year;
  final double? popularity;
  const SimilarItem({
    required this.series,
    required this.title,
    this.tmdbId,
    this.originalTitle,
    this.year,
    this.popularity,
  });
}

/// One criterion ("Dirigidas por X", "Con Y") and what it found.
class SimilarGroup {
  final String criterion; // recommended, director, actor, company, style, rating
  final String label;
  final List<SimilarItem> items;
  const SimilarGroup(this.criterion, this.label, this.items);
}

class SimilarQuery {
  final bool series;
  final String title;
  final int? year;
  final String? tmdbId;
  final String? imdbId;
  const SimilarQuery({required this.series, required this.title, this.year, this.tmdbId, this.imdbId});
}

/// Capability: content similar to a movie or series, grouped by criterion.
abstract interface class SimilarProvider {
  Future<List<SimilarGroup>> similar(SimilarQuery query);
}

/// A part of the video that can be skipped.
class SkipSegment {
  final String label; // "Saltar intro", "Saltar créditos"
  final Duration start;
  final Duration end;

  /// Jump to the next item instead of seeking (end credits).
  final bool toNext;
  const SkipSegment(this.label, this.start, this.end, {this.toNext = false});

  bool contains(Duration t) => t >= start && t < end;
}

class Chapter {
  final String title;
  final Duration start;
  final Duration end;
  const Chapter(this.title, this.start, this.end);
}

/// Capability: intro/credits segments for what is being played.
abstract interface class SkipProvider {
  Future<List<SkipSegment>> segments(ContentInfo content, List<Chapter> chapters, Duration duration);

  /// Remembers an intro marked by the user for every episode of the series.
  Future<void> rememberIntro(ContentInfo content, Duration start, Duration end);

  bool get autoSkip;
}

class QuotaException implements Exception {
  final String message;
  QuotaException(this.message);
  @override
  String toString() => message;
}

class AddonException implements Exception {
  final String message;
  AddonException(this.message);
  @override
  String toString() => message;
}
