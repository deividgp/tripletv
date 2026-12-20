import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as h;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/lang.dart';
import 'addon.dart';
import '../core/subtitle_translate.dart';
import 'builtin/deepl_addon.dart';
import 'builtin/mdblist_addon.dart';
import 'builtin/omdb_addon.dart';
import 'builtin/opensubtitles_org_addon.dart';
import 'builtin/similar_addon.dart';
import 'builtin/skip_intro_addon.dart';
import 'builtin/subdl_addon.dart';
import 'builtin/tmdb_addon.dart';
import 'builtin/opensubtitles_addon.dart';
import 'os_hash.dart';
import 'remote/stremio_addon.dart';

class SearchOutcome {
  final List<SubtitleResult> results;

  /// Errors per addon name.
  final Map<String, String> errors;
  const SearchOutcome(this.results, this.errors);
}

class AddonManager extends ChangeNotifier implements AddonHost {
  final SharedPreferences prefs;
  final String Function() _userAgent;
  @override
  final h.Client http = _newClient();

  AddonManager(this.prefs, this._userAgent);

  static h.Client _newClient() => h.Client();

  final List<Addon> _addons = [];
  List<Addon> get addons => List.unmodifiable(_addons);

  /// Keys, logins and addon addresses (a Torrentio link carries the debrid
  /// key): what an error report must blank out.
  Iterable<String> secrets() sync* {
    for (final a in _addons) {
      for (final d in a.settingDefs.where((d) => d.type != AddonSettingType.toggle)) {
        final v = a.setting(d.key);
        // Keys and logins, not plain choices like a language code.
        if (v != d.defaultValue && v.length >= 6) yield v;
      }
      if (a is StremioAddon) {
        final u = Uri.tryParse(a.manifestUrl);
        yield a.manifestUrl;
        if (u != null) yield* u.pathSegments.where((s) => s.length >= 12);
      }
    }
  }

  @override
  String get userAgent => _userAgent();

  // --- settings ---------------------------------------------------------

  @override
  String? getSetting(String addonId, String key) => prefs.getString('addon.$addonId.$key');

  @override
  Future<void> setSetting(String addonId, String key, String? value) async {
    if (value == null) {
      await prefs.remove('addon.$addonId.$key');
    } else {
      await prefs.setString('addon.$addonId.$key', value);
    }
    _addons.where((a) => a.id == addonId).firstOrNull?.onSettingsChanged();
    notifyListeners();
  }

  bool isEnabled(Addon a) => prefs.getBool('addon.${a.id}.enabled') ?? true;

  /// Stremio sources and catalogs (lib/stremio). Off: nothing of it shows and
  /// such addons are not asked; subtitles keep working.
  bool get stremioEnabled => prefs.getBool('stremio.enabled') ?? true;
  Future<void> setStremioEnabled(bool v) async {
    await prefs.setBool('stremio.enabled', v);
    notifyListeners();
  }

  static bool _declares(Map<String, dynamic> m, String resource) =>
      (m['resources'] as List? ?? const []).any((r) => r == resource || (r is Map && r['name'] == resource));

  /// False when the addon needs an API key that has not been entered.
  bool isConfigured(Addon a) => a.settingDefs.every((d) => d.key != 'apiKey' || a.setting('apiKey').trim().isNotEmpty);

  /// Enabled and configured.
  bool isActive(Addon a) => isEnabled(a) && isConfigured(a);

  Future<void> setEnabled(Addon a, bool v) async {
    await prefs.setBool('addon.${a.id}.enabled', v);
    notifyListeners();
  }

  // --- lifecycle ----------------------------------------------------------

  void _register(Addon a) {
    a.host = this;
    _addons.removeWhere((e) => e.id == a.id);
    _addons.add(a);
  }

  Map<String, dynamic> get _remoteStore {
    final raw = prefs.getString('addons.remote');
    return raw == null ? {} : Map<String, dynamic>.from(jsonDecode(raw) as Map);
  }

  Future<void> _saveRemoteStore(Map<String, dynamic> m) => prefs.setString('addons.remote', jsonEncode(m));

  Future<void> load() async {
    _register(OpenSubtitlesAddon());
    _register(OmdbAddon());
    _register(MdbListAddon());
    _register(TmdbAddon());
    _register(SubDlAddon());
    _register(OpenSubtitlesOrgAddon());
    _register(SkipIntroAddon());
    _register(SimilarAddon());
    _register(DeepLAddon());
    // Remote addons start from the cached manifest; refreshed in background.
    final store = _remoteStore;
    for (final e in store.entries) {
      _register(StremioAddon(e.key, Map<String, dynamic>.from(e.value as Map)));
    }
    notifyListeners();
    for (final url in store.keys) {
      StremioAddon.fetchManifest(http, url)
          .then((m) async {
            _register(StremioAddon(url, m));
            final s = _remoteStore..[url] = m;
            await _saveRemoteStore(s);
            notifyListeners();
          })
          .catchError((_) {});
    }
  }

  Future<Addon> installRemote(String rawUrl) async {
    final url = StremioAddon.normalizeUrl(rawUrl);
    final m = await StremioAddon.fetchManifest(http, url);
    final addon = StremioAddon(url, m);
    final usable = addon.providesSubtitles || (stremioEnabled && ['stream', 'catalog'].any((r) => _declares(m, r)));
    if (!usable) {
      throw AddonException(
        stremioEnabled
            ? 'Este addon no ofrece subtítulos, fuentes ni catálogos'
            : 'Este addon no ofrece subtítulos (las fuentes y catálogos Stremio están desactivados)',
      );
    }
    _register(addon);
    await _saveRemoteStore(_remoteStore..[url] = m);
    notifyListeners();
    return addon;
  }

  Future<void> uninstall(Addon a) async {
    if (a is! StremioAddon) return;
    _addons.remove(a);
    await _saveRemoteStore(_remoteStore..remove(a.manifestUrl));
    for (final k in prefs.getKeys().where((k) => k.startsWith('addon.${a.id}.')).toList()) {
      await prefs.remove(k);
    }
    notifyListeners();
  }

  // --- subtitles ----------------------------------------------------------

  Iterable<SubtitleProvider> _providersFor(ContentInfo c) =>
      _addons.where(isActive).whereType<SubtitleProvider>().where((p) => p.supports(c));

  bool hasSubtitleProviders(ContentInfo c) => _providersFor(c).isNotEmpty;

  /// Adds what addons need and the panel may not give: IMDb id (from TMDB)
  /// and the file hash for exact matches.
  Future<ContentInfo> enrich(ContentInfo c) async {
    var out = c;
    if (c.kind == ContentKind.live) return out;
    final series = c.kind == ContentKind.episode;
    if (out.imdbId == null && out.tmdbId != null) {
      final imdb = await resolveImdb(out.tmdbId!, series: series);
      if (imdb != null) out = out.copyWith(imdbId: imdb);
    }
    // No ids from the panel: find the IMDb id by title (TMDB, then OMDb/MDBList).
    if (out.imdbId == null && out.title.isNotEmpty) {
      final d = await details(series: series, title: out.title, year: out.year);
      String? imdb = d?.imdbId;
      if (imdb == null) {
        for (final p in _addons.where(isActive).whereType<RatingProvider>()) {
          try {
            imdb = (await p.rating(RatingRequest(series: series, title: out.title, year: out.year)))?.imdbId;
            if (imdb != null) break;
          } catch (_) {}
        }
      }
      if (imdb != null) out = out.copyWith(imdbId: imdb);
    }
    if (out.fileHash == null) {
      final h = await computeRemoteOsHash(http, c.streamUrl, userAgent);
      if (h != null) out = out.copyWith(fileHash: h.hash, fileSize: h.size);
    }
    return out;
  }

  final Map<String, String?> _imdbCache = {};

  /// TMDB id -> IMDb id through the IdResolver addons (TMDB first, it is exact).
  Future<String?> resolveImdb(String tmdbId, {required bool series}) async {
    final k = '${series ? 's' : 'm'}:$tmdbId';
    if (_imdbCache.containsKey(k)) return _imdbCache[k];
    final resolvers = _addons.where(isActive).whereType<IdResolver>().toList()
      ..sort((a, b) => (a is TmdbAddon ? 0 : 1).compareTo(b is TmdbAddon ? 0 : 1));
    for (final r in resolvers) {
      try {
        final imdb = await r.imdbFromTmdb(tmdbId, series: series);
        if (imdb != null) return _imdbCache[k] = imdb;
      } catch (_) {}
    }
    return _imdbCache[k] = null;
  }

  bool get hasMetadata => _addons.where(isActive).whereType<MetadataProvider>().isNotEmpty;

  Future<MediaDetails?> details({
    required bool series,
    required String title,
    int? year,
    String? tmdbId,
    String? imdbId,
  }) async {
    for (final p in _addons.where(isActive).whereType<MetadataProvider>()) {
      try {
        final d = await p.details(series: series, title: title, year: year, tmdbId: tmdbId, imdbId: imdbId);
        if (d != null) return d;
      } catch (_) {}
    }
    return null;
  }

  SimilarProvider? get similarProvider => _addons.where(isActive).whereType<SimilarProvider>().firstOrNull;

  SkipProvider? get skipProvider => _addons.where(isActive).whereType<SkipProvider>().firstOrNull;

  Future<SearchOutcome> search(SubtitleQuery q) async {
    final results = <SubtitleResult>[];
    final errors = <String, String>{};
    // With a translator, English is asked for too: it is what gets translated
    // when nothing exists in the user's language.
    final translator = _addons.where(isActive).whereType<SubtitleTranslator>().isNotEmpty;
    final asked = translator && !q.languages.any((l) => langMatches('en', l))
        ? SubtitleQuery(q.content, [...q.languages, 'en'])
        : q;
    await Future.wait(
      _providersFor(q.content).map((p) async {
        try {
          results.addAll(await p.searchSubtitles(asked));
        } catch (e) {
          errors[(p as Addon).name] = e.toString();
        }
      }),
    );
    rank(results, q.languages);
    results.insertAll(0, _translations(results, q.languages)); // in your language: first
    return SearchOutcome(results, errors);
  }

  /// Nothing in the first preferred language but a translator is set up: the
  /// best subtitles in English (or the next preferred language) offered
  /// translated. Their ref carries the original result.
  List<SubtitleResult> _translations(List<SubtitleResult> found, List<String> langs) {
    if (langs.isEmpty) return const [];
    final translator = _addons.where(isActive).whereType<SubtitleTranslator>().firstOrNull;
    if (translator == null) return const [];
    final target = langs.first;
    if (found.any((r) => langMatches(r.language, target))) return const [];
    final sources = [...langs.skip(1), 'en'];
    for (final src in sources) {
      final picks = found.where((r) => langMatches(r.language, src)).take(3).toList();
      if (picks.isEmpty) continue;
      final t = translator as Addon;
      return [
        for (final r in picks)
          SubtitleResult(
            addonId: t.id,
            addonName: 'DeepL',
            ref: jsonEncode({'a': r.addonId, 'r': r.ref, 'n': r.name, 'l': r.language, 'h': r.hashMatch}),
            language: target,
            name: '${r.name} · traducido del ${langName(r.language).toLowerCase()} (automático)',
            hashMatch: r.hashMatch,
          ),
      ];
    }
    return const [];
  }

  /// Exact hash matches first, then language preference, then popularity.
  static void rank(List<SubtitleResult> r, List<String> langs) {
    int langIdx(SubtitleResult s) {
      final i = langs.indexWhere((l) => langMatches(s.language, l));
      return i < 0 ? 999 : i;
    }

    r.sort((a, b) {
      final l = langIdx(a).compareTo(langIdx(b));
      if (l != 0) return l;
      if (a.hashMatch != b.hashMatch) return a.hashMatch ? -1 : 1;
      if (a.hearingImpaired != b.hearingImpaired) return a.hearingImpaired ? 1 : -1;
      return (b.downloads ?? 0).compareTo(a.downloads ?? 0);
    });
  }

  /// Downloads a result to a temporary file that the player can load.
  /// The same result is only downloaded once (quota-limited APIs): later
  /// requests get the stored file.
  Future<File> download(SubtitleResult r) async {
    final dir = Directory(
      '${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}subtitle_downloads',
    );
    await dir.create(recursive: true);
    final key = sha1.convert(utf8.encode('${r.addonId}|${r.ref}')).toString().substring(0, 20);
    for (final f in dir.listSync().whereType<File>()) {
      if (f.uri.pathSegments.last.startsWith('$key.')) return f;
    }
    final tmp = await _downloadFresh(r);
    final ext = tmp.path.substring(tmp.path.lastIndexOf('.') + 1);
    final kept = await tmp.copy('${dir.path}${Platform.pathSeparator}$key.$ext');
    _pruneDownloads(dir);
    return kept;
  }

  /// Downloads the original of a translated result and translates it.
  Future<File> _translated(SubtitleResult r, SubtitleTranslator t) async {
    final o = jsonDecode(r.ref) as Map<String, dynamic>;
    final original = SubtitleResult(
      addonId: o['a'] as String,
      addonName: '',
      ref: o['r'] as String,
      language: o['l'] as String,
      name: o['n'] as String,
      hashMatch: o['h'] == true,
    );
    final file = await download(original);
    final bytes = await file.readAsBytes();
    final content = utf8.decode(bytes, allowMalformed: true);
    final out = await translateSubtitle(
      content,
      (texts) => t.translate(texts, source: original.language, target: r.language),
    );
    if (out == null) throw AddonException('Ese subtítulo no se puede traducir (formato ASS/SSA)');
    final tmp = File(
      '${Directory.systemTemp.path}${Platform.pathSeparator}tr_${DateTime.now().microsecondsSinceEpoch}.srt',
    );
    await tmp.writeAsString(out);
    return tmp;
  }

  /// Keeps the download cache bounded (newest 300 files).
  void _pruneDownloads(Directory dir) {
    try {
      final files = dir.listSync().whereType<File>().toList()
        ..sort((a, b) => b.statSync().modified.compareTo(a.statSync().modified));
      for (final f in files.skip(300)) {
        f.deleteSync();
      }
    } catch (_) {}
  }

  Future<File> _downloadFresh(SubtitleResult r) async {
    final translator = _addons.where((a) => a.id == r.addonId).firstOrNull;
    if (translator is SubtitleTranslator) return _translated(r, translator as SubtitleTranslator);
    final p = _addons.firstWhere((a) => a.id == r.addonId) as SubtitleProvider;
    final f = await p.downloadSubtitle(r);
    var bytes = f.bytes;
    var fileName = f.fileName;
    if (bytes.length > 2 && bytes[0] == 0x1f && bytes[1] == 0x8b) bytes = gzip.decode(bytes);
    if (bytes.length > 4 && bytes[0] == 0x50 && bytes[1] == 0x4b) {
      // Zip (SubDL, Podnapisi): take the largest subtitle inside.
      final zip = ZipDecoder().decodeBytes(bytes);
      final subs =
          zip.files
              .where((e) => e.isFile && RegExp(r'\.(srt|ass|ssa|vtt|sub)$', caseSensitive: false).hasMatch(e.name))
              .toList()
            ..sort((a, b) => b.size.compareTo(a.size));
      if (subs.isEmpty) throw AddonException('El zip no contiene subtítulos');
      bytes = subs.first.content;
      fileName = subs.first.name.split('/').last;
    }
    final dir = Directory('${(await getTemporaryDirectory()).path}${Platform.pathSeparator}tripletv_subs');
    await dir.create(recursive: true);
    final safe = fileName.replaceAll(RegExp(r'[^\w.\-]'), '_');
    final ext = _extension(safe, bytes);
    final base = safe.contains('.') ? safe.substring(0, safe.lastIndexOf('.')) : safe;
    final file = File('${dir.path}${Platform.pathSeparator}${DateTime.now().millisecondsSinceEpoch}_$base.$ext');
    await file.writeAsBytes(bytes);
    return file;
  }

  static String _extension(String name, List<int> bytes) {
    final lower = name.toLowerCase();
    for (final e in ['srt', 'ass', 'ssa', 'vtt', 'sub']) {
      if (lower.endsWith('.$e')) return e;
    }
    final head = latin1.decode(bytes.take(200).toList(), allowInvalid: true);
    if (head.contains('WEBVTT')) return 'vtt';
    if (head.contains('[Script Info]')) return 'ass';
    return 'srt';
  }

  @override
  void dispose() {
    http.close();
    super.dispose();
  }
}
