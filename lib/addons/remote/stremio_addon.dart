import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/json_utils.dart';
import '../../core/lang.dart';
import '../addon.dart';

/// A remote addon that speaks the Stremio addon protocol: a `manifest.json`
/// plus `GET {base}/subtitles/{type}/{id}[/{extra}].json`. Only the
/// `subtitles` resource is used. Subtitle addons of that ecosystem identify
/// content by IMDb id (`tt123`, `tt123:season:episode`).
class StremioAddon extends Addon implements SubtitleProvider {
  final String manifestUrl;
  final Map<String, dynamic> manifest;

  StremioAddon(this.manifestUrl, this.manifest);

  static String normalizeUrl(String url) {
    var u = url.trim();
    if (u.startsWith('stremio://')) u = 'https://${u.substring('stremio://'.length)}';
    if (!u.startsWith(RegExp('https?://'))) u = 'https://$u';
    if (!u.endsWith('manifest.json')) {
      u = '${u.endsWith('/') ? u : '$u/'}manifest.json';
    }
    return u;
  }

  static Future<Map<String, dynamic>> fetchManifest(http.Client client, String url) async {
    final res = await client.get(Uri.parse(url)).timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) throw AddonException('No se pudo descargar el manifest (${res.statusCode})');
    final m = asMap(jsonDecode(utf8.decode(res.bodyBytes)));
    if (asStr(m['id']) == null || asStr(m['name']) == null) {
      throw AddonException('El manifest no es válido');
    }
    return m;
  }

  String get _base =>
      manifestUrl.substring(0, manifestUrl.length - 'manifest.json'.length).replaceFirst(RegExp(r'/$'), '');

  @override
  String get id => 'remote.${asStr(manifest['id'])}';
  @override
  String get name => asStr(manifest['name']) ?? 'Addon';
  @override
  String get description => asStr(manifest['description']) ?? manifestUrl;
  @override
  String get version => asStr(manifest['version']) ?? '?';
  @override
  bool get builtin => false;

  /// Types and id prefixes declared for the `subtitles` resource.
  ({List<String> types, List<String>? prefixes})? get _subtitlesResource {
    final globalTypes = asList(manifest['types']).map((e) => e.toString()).toList();
    final globalPrefixes = manifest['idPrefixes'] == null
        ? null
        : asList(manifest['idPrefixes']).map((e) => e.toString()).toList();
    for (final r in asList(manifest['resources'])) {
      if (r == 'subtitles') return (types: globalTypes, prefixes: globalPrefixes);
      final m = asMap(r);
      if (m['name'] == 'subtitles') {
        return (
          types: m['types'] == null ? globalTypes : asList(m['types']).map((e) => e.toString()).toList(),
          prefixes: m['idPrefixes'] == null
              ? globalPrefixes
              : asList(m['idPrefixes']).map((e) => e.toString()).toList(),
        );
      }
    }
    return null;
  }

  bool get providesSubtitles => _subtitlesResource != null;

  @override
  bool supports(ContentInfo content) {
    final r = _subtitlesResource;
    if (r == null || content.kind == ContentKind.live) return false;
    final type = content.kind == ContentKind.episode ? 'series' : 'movie';
    if (r.types.isNotEmpty && !r.types.contains(type)) return false;
    return true;
  }

  @override
  Future<List<SubtitleResult>> searchSubtitles(SubtitleQuery query) async {
    final c = query.content;
    final imdb = c.imdbId;
    if (imdb == null) return const []; // needs an IMDb id
    final prefixes = _subtitlesResource?.prefixes;
    if (prefixes != null && prefixes.isNotEmpty && !prefixes.any(imdb.startsWith)) return const [];

    final type = c.kind == ContentKind.episode ? 'series' : 'movie';
    final vid = c.kind == ContentKind.episode ? '$imdb:${c.season ?? 1}:${c.episode ?? 1}' : imdb;
    final extra = <String>[
      if (c.fileHash != null) 'videoHash=${c.fileHash}',
      if (c.fileSize != null) 'videoSize=${c.fileSize}',
      if (c.fileName != null) 'filename=${Uri.encodeComponent(c.fileName!)}',
    ].join('&');
    final path = '/subtitles/$type/${Uri.encodeComponent(vid)}${extra.isEmpty ? '' : '/$extra'}.json';
    final res = await host.http
        .get(Uri.parse('$_base$path'), headers: {'User-Agent': host.userAgent})
        .timeout(const Duration(seconds: 25));
    if (res.statusCode != 200) throw AddonException('$name: error ${res.statusCode}');
    final subs = asList(asMap(jsonDecode(utf8.decode(res.bodyBytes)))['subtitles']);

    final out = <SubtitleResult>[];
    for (final s in subs) {
      final m = asMap(s);
      final url = asStr(m['url']);
      if (url == null) continue;
      final rawLang = asStr(m['lang']) ?? '';
      final lang = findLang(rawLang)?.code1 ?? rawLang;
      if (query.languages.isNotEmpty && !query.languages.any((l) => langMatches(lang, l))) continue;
      out.add(
        SubtitleResult(
          addonId: id,
          addonName: name,
          ref: url,
          language: lang,
          name:
              (asStr(m['title']) ??
                  asStr(m['movieReleaseName']) ??
                  asStr(m['subtitleFileName']) ??
                  '$name ${langName(lang)}') +
              // Spanish from Latin America, told apart from Spain's.
              (const {'spl', 'ea'}.contains(rawLang.toLowerCase()) ? ' (latino)' : ''),
        ),
      );
    }
    return out;
  }

  @override
  Future<SubtitleFile> downloadSubtitle(SubtitleResult result) async {
    final res = await host.http.get(Uri.parse(result.ref), headers: {'User-Agent': host.userAgent});
    if (res.statusCode != 200) throw AddonException('$name: error ${res.statusCode}');
    final last = Uri.parse(result.ref).pathSegments.lastOrNull ?? 'subtitle.srt';
    return SubtitleFile(res.bodyBytes, last);
  }
}
