// Stremio addon protocol beyond subtitles: `stream` (sources for a title)
// now, `catalog` and `meta` for Explorar. Everything Stremio-specific that is
// not subtitles lives in lib/stremio/, behind AddonManager.stremioEnabled, so
// it can be switched off (Ajustes → Addons) or removed in one place.
//
// Only sources with a direct HTTP(S) link are accepted. Torrent sources
// (infoHash, what torrent addons return without a debrid service) are always
// dropped: TripleTV has no torrent engine and never shares from your address.
// A torrent addon therefore only gives sources when it is configured with
// Real-Debrid or a similar service, which turns torrents into HTTPS links.

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as h;

import '../addons/addon.dart';
import '../addons/addon_manager.dart';
import '../addons/remote/stremio_addon.dart';
import '../core/json_utils.dart';

/// Types and id prefixes an addon declares for one resource.
class StremioResource {
  final List<String> types;
  final List<String>? idPrefixes;
  const StremioResource(this.types, this.idPrefixes);

  bool accepts(String type, String id) =>
      (types.isEmpty || types.contains(type)) &&
      (idPrefixes == null || idPrefixes!.isEmpty || idPrefixes!.any(id.startsWith));
}

/// [name] in the manifest's `resources` (a string or {name, types, idPrefixes}).
StremioResource? resourceOf(Map<String, dynamic> manifest, String name) {
  List<String>? strings(dynamic v) => v == null ? null : asList(v).map((e) => e.toString()).toList();
  final types = strings(manifest['types']) ?? const [];
  final prefixes = strings(manifest['idPrefixes']);
  for (final r in asList(manifest['resources'])) {
    if (r == name) return StremioResource(types, prefixes);
    final m = asMap(r);
    if (m['name'] == name) return StremioResource(strings(m['types']) ?? types, strings(m['idPrefixes']) ?? prefixes);
  }
  return null;
}

extension StremioAddonUrls on StremioAddon {
  String get baseUrl =>
      manifestUrl.substring(0, manifestUrl.length - 'manifest.json'.length).replaceFirst(RegExp(r'/$'), '');
}

/// One playable source.
class StreamSource {
  final String addonName;

  /// First line of the addon's label ("Torrentio 4k RD+") and its details
  /// (release name, size, seeds…).
  final String name;
  final String details;
  final String url;
  final Map<String, String> headers;

  /// 2160, 1080, 720, 480 or 0 when unknown.
  final int quality;
  final int? sizeBytes;
  final String? fileName;

  /// Already on the debrid service ("[RD+]"): plays at once. Without it the
  /// service downloads it first (Torrentio meanwhile serves a placeholder).
  final bool cached;

  /// Dolby Vision without an HDR fallback: wrong colours on many players.
  final bool dolbyVisionOnly;

  const StreamSource({
    required this.addonName,
    required this.name,
    required this.details,
    required this.url,
    this.headers = const {},
    this.quality = 0,
    this.sizeBytes,
    this.fileName,
    this.cached = false,
    this.dolbyVisionOnly = false,
  });

  String get qualityLabel => switch (quality) {
    >= 2160 => '4K',
    >= 1080 => '1080p',
    >= 720 => '720p',
    > 0 => '${quality}p',
    _ => '',
  };

  String? get sizeLabel {
    final b = sizeBytes;
    if (b == null || b <= 0) return null;
    return b >= 1 << 30 ? '${(b / (1 << 30)).toStringAsFixed(1)} GB' : '${(b / (1 << 20)).round()} MB';
  }
}

int _quality(String text) {
  final t = text.toLowerCase();
  if (RegExp(r'2160p|\b4k\b|\buhd\b').hasMatch(t)) return 2160;
  if (t.contains('1080p') || RegExp(r'\bfhd\b').hasMatch(t)) return 1080;
  if (t.contains('720p')) return 720;
  if (t.contains('480p')) return 480;
  return 0;
}

int? _size(String text) {
  final m = RegExp(r'(\d+(?:[.,]\d+)?)\s*(GB|MB)', caseSensitive: false).firstMatch(text);
  if (m == null) return null;
  final v = double.tryParse(m.group(1)!.replaceAll(',', '.'));
  if (v == null) return null;
  return (v * (m.group(2)!.toUpperCase() == 'GB' ? (1 << 30) : (1 << 20))).round();
}

/// The direct-link sources in a `stream` response; torrents and external
/// pages are dropped.
List<StreamSource> parseStreams(String addonName, Map<String, dynamic> body) {
  final out = <StreamSource>[];
  for (final s in asList(body['streams'])) {
    final m = asMap(s);
    final url = asStr(m['url']);
    if (url == null || !RegExp(r'^https?://', caseSensitive: false).hasMatch(url)) continue;
    final hints = asMap(m['behaviorHints']);
    final headers = <String, String>{
      for (final e in asMap(asMap(hints['proxyHeaders'])['request']).entries) e.key: '${e.value}',
    };
    final name = (asStr(m['name']) ?? addonName).replaceAll('\n', ' ').trim();
    final details = (asStr(m['title']) ?? asStr(m['description']) ?? '').trim();
    final all = '$name $details';
    out.add(
      StreamSource(
        addonName: addonName,
        name: name,
        details: details,
        url: url,
        headers: headers,
        quality: _quality(all),
        sizeBytes: asInt(hints['videoSize']) ?? _size(details),
        fileName: asStr(hints['filename']),
        cached: RegExp(r'\[(RD|AD|PM|TB|DL|OC|ED|PP)\+\]').hasMatch(name),
        dolbyVisionOnly:
            RegExp(r'\bDV\b|dolby ?vision', caseSensitive: false).hasMatch(all) &&
            !RegExp(r'\bHDR', caseSensitive: false).hasMatch(all),
      ),
    );
  }
  return out;
}

/// Stremio's id for a movie (`tt123`) or an episode (`tt123:2:5`).
({String type, String id})? stremioIdFor(ContentInfo c, String imdb) => switch (c.kind) {
  ContentKind.movie => (type: 'movie', id: imdb),
  ContentKind.episode => (type: 'series', id: '$imdb:${c.season ?? 1}:${c.episode ?? 1}'),
  ContentKind.live => null,
};

/// Cinemeta, Stremio's public catalogue of IMDb titles.
const cinemetaBase = 'https://v3-cinemeta.strem.io';

Future<Map<String, dynamic>> getStremioJson(h.Client client, String url, String userAgent) async {
  final res = await client.get(Uri.parse(url), headers: {'User-Agent': userAgent}).timeout(const Duration(seconds: 20));
  if (res.statusCode != 200) throw AddonException('error ${res.statusCode}');
  return asMap(jsonDecode(utf8.decode(res.bodyBytes)));
}

/// Result of asking every stream addon.
class SourcesResult {
  final List<StreamSource> sources;
  final Map<String, String> errors; // addon name → problem
  final int asked;
  final String? missing; // why nothing could be asked (no IMDb id…)

  /// Stremio type and IMDb id asked for ('movie', 'tt123').
  final String? type;
  final String? imdb;
  const SourcesResult(this.sources, this.errors, this.asked, {this.missing, this.type, this.imdb});
}

extension StremioSources on AddonManager {
  /// Installed, active addons that give sources.
  List<StremioAddon> get streamAddons => !stremioEnabled
      ? const []
      : addons
            .where(isActive)
            .whereType<StremioAddon>()
            .where((a) => resourceOf(a.manifest, 'stream') != null)
            .toList();

  bool get hasStreamAddons => streamAddons.isNotEmpty;

  /// The IMDb id the addons need: from the panel, from TMDB, or by title.
  Future<String?> imdbFor(ContentInfo c) async {
    if (c.imdbId != null) return c.imdbId;
    final series = c.kind == ContentKind.episode;
    if (c.tmdbId != null) {
      final id = await resolveImdb(c.tmdbId!, series: series);
      if (id != null) return id;
    }
    if (c.title.isEmpty) return null;
    final d = await details(series: series, title: c.title, year: c.year);
    if (d?.imdbId != null) return d!.imdbId;
    for (final p in addons.where(isActive).whereType<RatingProvider>()) {
      try {
        final r = await p.rating(RatingRequest(series: series, title: c.title, year: c.year));
        if (r?.imdbId != null) return r!.imdbId;
      } catch (_) {}
    }
    return cinemetaImdb(c.title, c.year, series: series);
  }

  /// Without TMDB or OMDb keys: Cinemeta's public search (no key). Only an
  /// exact title in the right year counts (or the only exact title when the
  /// year is unknown), so a different film is never picked.
  Future<String?> cinemetaImdb(String title, int? year, {required bool series}) async {
    String norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ').trim();
    try {
      final body = await getStremioJson(
        http,
        '$cinemetaBase/catalog/${series ? 'series' : 'movie'}/top/search=${Uri.encodeComponent(title)}.json',
        userAgent,
      );
      final exact = [
        for (final m in asList(body['metas']).map(asMap))
          if (norm(asStr(m['name']) ?? '') == norm(title) && (asStr(m['id']) ?? '').startsWith('tt')) m,
      ];
      int? yearOf(Map<String, dynamic> m) =>
          int.tryParse(RegExp(r'\d{4}').firstMatch('${m['releaseInfo'] ?? m['year'] ?? ''}')?.group(0) ?? '');
      final hit = year != null
          ? exact.where((m) => yearOf(m) == year).firstOrNull
          : (exact.length == 1 ? exact.single : null);
      return hit == null ? null : asStr(hit['id']);
    } catch (_) {
      return null;
    }
  }

  /// Every stream addon at once; best quality first, then the biggest file.
  Future<SourcesResult> findSources(ContentInfo c) async {
    final list = streamAddons;
    if (list.isEmpty) return const SourcesResult([], {}, 0);
    final imdb = await imdbFor(c);
    if (imdb == null) {
      return const SourcesResult(
        [],
        {},
        0,
        missing: 'No se sabe qué título es en IMDb: configura TMDB u OMDb en Ajustes → Addons',
      );
    }
    final sid = stremioIdFor(c, imdb);
    if (sid == null) return const SourcesResult([], {}, 0);
    final sources = <StreamSource>[];
    final errors = <String, String>{};
    var asked = 0;
    await Future.wait([
      for (final a in list)
        if (resourceOf(a.manifest, 'stream')!.accepts(sid.type, sid.id))
          () async {
            asked++;
            try {
              final body = await getStremioJson(
                http,
                '${a.baseUrl}/stream/${sid.type}/${Uri.encodeComponent(sid.id)}.json',
                userAgent,
              );
              sources.addAll(parseStreams(a.name, body));
            } on TimeoutException {
              errors[a.name] = 'no responde';
            } catch (e) {
              errors[a.name] = '$e';
            }
          }(),
    ]);
    // Instant (cached) first; then quality, Dolby-Vision-only after its
    // HDR/SDR equals; then the biggest file.
    int rank(StreamSource s) => (s.cached ? 0 : 1);
    sources.sort((a, b) {
      final c = rank(a).compareTo(rank(b));
      if (c != 0) return c;
      final q = b.quality.compareTo(a.quality);
      if (q != 0) return q;
      final dv = (a.dolbyVisionOnly ? 1 : 0).compareTo(b.dolbyVisionOnly ? 1 : 0);
      return dv != 0 ? dv : (b.sizeBytes ?? 0).compareTo(a.sizeBytes ?? 0);
    });
    return SourcesResult(sources, errors, asked, type: sid.type, imdb: imdb);
  }
}
