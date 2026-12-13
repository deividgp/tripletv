import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:http/http.dart' as http;

import '../core/json_utils.dart';
import '../core/vpn.dart';
import 'epg.dart';
import 'models.dart';

class XtreamException implements Exception {
  final String message;

  /// The server could not be reached, or refused this address (as opposed to
  /// an error about the request): another route may work.
  final bool network;
  XtreamException(this.message, {this.network = false});
  @override
  String toString() => message;
}

/// Client for the Xtream Codes `player_api.php` API.
///
/// Catalogue responses (categories, channels, movies, series, details) are
/// kept in memory for the session and on disk in [cacheDir]: a copy younger
/// than [diskFresh] is used without asking the server, and an older one is
/// still used when the server cannot be reached.
class XtreamClient {
  final XtreamProfile profile;
  final String userAgent;
  final Directory? cacheDir;
  final http.Client _http;
  final Map<String, Object> _cache = {};

  static const diskFresh = Duration(hours: 12);

  XtreamClient(this.profile, {required this.userAgent, this.cacheDir, http.Client? client})
    : _http = client ?? http.Client();

  void dispose() => _http.close();

  /// Automatic VPN: when the server cannot be reached, the tunnel comes up
  /// and the request is repeated through it.
  /// With the tunnel already up and the list still unreachable (a VPN address
  /// the provider blocks), the next saved VPN is tried.
  Future<List<int>> _fetch(Map<String, String> params) async {
    final vpn = Vpn.instance;
    while (true) {
      try {
        return await _fetchOnce(params);
      } on XtreamException catch (e) {
        if (!e.network) rethrow;
        final retry = vpn.active ? await vpn.next() : await vpn.recover();
        if (!retry) rethrow;
      }
    }
  }

  Future<List<int>> _fetchOnce(Map<String, String> params) async {
    final uri = Uri.parse('${profile.base}/player_api.php')
        .replace(queryParameters: {'username': profile.username, 'password': profile.password, ...params});
    final http.Response res;
    try {
      res = await _http.get(uri, headers: {'User-Agent': userAgent}).timeout(const Duration(seconds: 40));
    } on TimeoutException {
      throw XtreamException('El servidor no responde', network: true);
    } catch (e) {
      throw XtreamException('No se pudo conectar: $e', network: true);
    }
    if (res.statusCode != 200) {
      // 403/451: what a provider answers to addresses it blocks (VPN ranges,
      // countries); 502/504: the tunnel could not reach it.
      final blocked = const {403, 451, 502, 504}.contains(res.statusCode);
      throw XtreamException(
        res.statusCode == 403 ? 'Error HTTP 403: el servidor rechaza esta conexión' : 'Error HTTP ${res.statusCode}',
        network: blocked,
      );
    }
    return res.bodyBytes;
  }

  File? _diskFile(Map<String, String> params) {
    final dir = cacheDir;
    if (dir == null) return null;
    final name = (params.entries.toList()..sort((a, b) => a.key.compareTo(b.key)))
        .map((e) => '${e.key}-${e.value}')
        .join('_')
        .replaceAll(RegExp(r'[^\w\-]'), '_');
    return File('${dir.path}${Platform.pathSeparator}${name.isEmpty ? 'root' : name}.json');
  }

  /// Network with a disk copy: fresh copy first, network next, stale copy if offline.
  Future<List<int>> _fetchCached(Map<String, String> params) async {
    final file = _diskFile(params);
    if (file != null && await file.exists()) {
      final age = DateTime.now().difference(await file.lastModified());
      if (age < diskFresh) {
        try {
          return await file.readAsBytes();
        } catch (_) {}
      }
    }
    try {
      final bytes = await _fetch(params);
      if (file != null) {
        try {
          await file.parent.create(recursive: true);
          await file.writeAsBytes(bytes);
        } catch (_) {}
      }
      return bytes;
    } catch (e) {
      if (file != null && await file.exists()) return file.readAsBytes();
      rethrow;
    }
  }

  dynamic _decode(List<int> bytes) {
    try {
      return jsonDecode(utf8.decode(bytes, allowMalformed: true));
    } catch (_) {
      throw XtreamException('Respuesta no válida del servidor');
    }
  }

  Future<dynamic> _get(Map<String, String> params, {bool cache = false}) async =>
      _decode(cache ? await _fetchCached(params) : await _fetch(params));

  /// Lists can be tens of MB of JSON: decode and build the models in a
  /// background isolate so the UI does not freeze.
  Future<List<T>> _getList<T>(Map<String, String> params, T Function(Map<String, dynamic>) parse) async {
    final bytes = await _fetchCached(params);
    try {
      return bytes.length < 64 * 1024 ? _parseList(bytes, parse) : await _parseInBackground(bytes, parse);
    } catch (_) {
      throw XtreamException('Respuesta no válida del servidor');
    }
  }

  Future<T> _cached<T extends Object>(String key, Future<T> Function() load) async {
    final hit = _cache[key];
    if (hit is T) return hit;
    final v = await load();
    _cache[key] = v;
    return v;
  }

  /// Forgets the catalogue (memory and disk): the next requests go to the server.
  Future<void> clearCache() async {
    _cache.clear();
    final dir = cacheDir;
    if (dir != null && await dir.exists()) {
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    }
  }

  /// When the cached catalogue was downloaded (null if never).
  Future<DateTime?> catalogDate() async {
    final f = _diskFile({'action': 'get_vod_streams'});
    return f != null && await f.exists() ? f.lastModified() : null;
  }

  /// Validates the credentials. Returns `user_info`.
  Future<Map<String, dynamic>> authenticate() async {
    final j = asMap(await _get({}));
    final user = asMap(j['user_info']);
    if (asInt(user['auth']) != 1) {
      throw XtreamException('Usuario o contraseña incorrectos');
    }
    final status = asStr(user['status']);
    if (status != null && status.toLowerCase() != 'active') {
      throw XtreamException('Cuenta no activa ($status)');
    }
    return user;
  }

  Future<List<Category>> _categories(String action) =>
      _cached(action, () => _getList({'action': action}, Category.fromJson));

  Future<List<Category>> liveCategories() => _categories('get_live_categories');
  Future<List<Category>> vodCategories() => _categories('get_vod_categories');
  Future<List<Category>> seriesCategories() => _categories('get_series_categories');

  Map<String, String> _cat(String action, String? categoryId) => {'action': action, 'category_id': ?categoryId};

  Future<List<LiveChannel>> liveChannels(String? categoryId) =>
      _cached('live:$categoryId', () => _getList(_cat('get_live_streams', categoryId), LiveChannel.fromJson));

  Future<List<VodItem>> vodItems(String? categoryId) =>
      _cached('vod:$categoryId', () => _getList(_cat('get_vod_streams', categoryId), VodItem.fromJson));

  Future<List<SeriesItem>> seriesItems(String? categoryId) =>
      _cached('series:$categoryId', () => _getList(_cat('get_series', categoryId), SeriesItem.fromJson));

  Future<VodInfo> vodInfo(VodItem item) => _cached('vodinfo:${item.id}', () async {
    final j = await _get({'action': 'get_vod_info', 'vod_id': '${item.id}'}, cache: true);
    return VodInfo.fromJson(asMap(j), item);
  });

  Future<SeriesInfo> seriesInfo(SeriesItem item) => _cached('seriesinfo:${item.id}', () async {
    final j = await _get({'action': 'get_series_info', 'series_id': '${item.id}'}, cache: true);
    return SeriesInfo.fromJson(asMap(j), item);
  });

  // --- EPG (never cached on disk: it changes all the time) -------------------

  /// Current and next programmes of a channel.
  Future<List<EpgProgram>> shortEpg(int streamId, {int limit = 4}) async {
    final j = await _get({'action': 'get_short_epg', 'stream_id': '$streamId', 'limit': '$limit'});
    return EpgProgram.listFrom(asMap(j)['epg_listings']);
  }

  /// The whole programme listing the panel has for a channel (usually a few days).
  Future<List<EpgProgram>> fullEpg(int streamId) async {
    final j = await _get({'action': 'get_simple_data_table', 'stream_id': '$streamId'});
    return EpgProgram.listFrom(asMap(j)['epg_listings']);
  }

  String get _auth => '${Uri.encodeComponent(profile.username)}/${Uri.encodeComponent(profile.password)}';

  String liveUrl(LiveChannel c, {String format = 'ts'}) => '${profile.base}/live/$_auth/${c.id}.$format';

  String movieUrl(int streamId, String ext) => '${profile.base}/movie/$_auth/$streamId.$ext';

  String episodeUrl(Episode e) => '${profile.base}/series/$_auth/${e.id}.${e.extension}';
}

// Top level, so the isolate closure does not capture the client (its HTTP
// client cannot cross isolates).
Future<List<T>> _parseInBackground<T>(List<int> bytes, T Function(Map<String, dynamic>) parse) =>
    Isolate.run(() => _parseList(bytes, parse));

List<T> _parseList<T>(List<int> bytes, T Function(Map<String, dynamic>) parse) =>
    asList(jsonDecode(utf8.decode(bytes, allowMalformed: true))).map((e) => parse(asMap(e))).toList();
