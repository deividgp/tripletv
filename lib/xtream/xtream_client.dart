import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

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

  /// The address in use: the profile's main one or one of its alternatives
  /// (see [findRoute]). Stream URLs are built on it too.
  String get base => _base;
  late String _base;

  /// Called when a different route (address and VPN) starts working, to
  /// remember it for the next start.
  void Function()? onRoute;

  XtreamClient(this.profile, {required this.userAgent, this.cacheDir, http.Client? client, String? initialBase})
    : _http =
          client ??
          // A blocked server never answers the connection: give up on it in
          // seconds (big catalogue downloads keep the long request timeout).
          IOClient(HttpClient()..connectionTimeout = const Duration(seconds: 8)) {
    _base = profile.bases.contains(initialBase) ? initialBase! : profile.base;
  }

  void dispose() => _http.close();

  /// When the server cannot be reached (or refuses this address), another
  /// route is looked for (see [findRoute]) and the request repeated on it.
  Future<List<int>> _fetch(Map<String, String> params) async {
    try {
      return await _fetchOnce(params);
    } on XtreamException catch (e) {
      if (!e.network) rethrow;
      if (!await findRoute()) throw XtreamException('${e.message}. $lastRouteSummary', network: true);
      return _fetchOnce(params);
    }
  }

  /// What the last failed route search tried, for the error message.
  String lastRouteSummary = '';

  Future<bool>? _searching;

  /// Looks for a way to reach the list: first its other addresses as things
  /// are, then, if the VPN may be used, every saved VPN with every address
  /// (providers often accept a VPN only on their "VPN" address, and block
  /// some VPNs but not others). The first pair whose login answers stays in
  /// use. Concurrent callers share one search.
  Future<bool> findRoute() => _searching ??= _findRoute().whenComplete(() => _searching = null);

  Future<bool> _findRoute() async {
    final vpn = Vpn.instance;
    final bases = [_base, ...profile.bases.where((b) => b != _base)];
    // 1. Same connection, the other addresses.
    final other = await _firstAnswering(bases.skip(1).toList());
    if (other != null) return _use(other);
    if (!vpn.mayUse) {
      final n = bases.length;
      lastRouteSummary = 'Probadas ${n == 1 ? 'la dirección' : 'sus $n direcciones'}; la VPN está desactivada.';
      return false;
    }
    // 2. Each VPN (the one in use first) with each address.
    final wasActive = vpn.active;
    final first = vpn.current;
    final order = [?first, ...vpn.configs.where((c) => c.id != first?.id)];
    for (final c in order) {
      // The one already up was just tried with every address in step 1.
      if (wasActive && c.id == first?.id) continue;
      if (!await vpn.startOnly(c.id)) continue;
      final b = await _firstAnswering(bases);
      if (b != null) return _use(b);
    }
    // Nothing works: leave the VPN as it was.
    final n = bases.length;
    final tried = vpn.mayUse ? vpn.configs.length : 0;
    lastRouteSummary =
        'Probadas ${n == 1 ? 'la dirección' : 'sus $n direcciones'}'
        '${tried == 0 ? ' sin VPN' : ' sin VPN y con ${tried == 1 ? 'la VPN' : 'las $tried VPN'} guardada${tried == 1 ? '' : 's'}'}.';
    if (first != null && wasActive) {
      await vpn.startOnly(first.id);
    } else {
      await vpn.stop();
    }
    return false;
  }

  /// The first of [bases] (in their order) whose login answers; all are
  /// asked at once so blocked ones cost one timeout, not one each.
  Future<String?> _firstAnswering(List<String> bases) async {
    if (bases.isEmpty) return null;
    final ok = await Future.wait(bases.map(_probe));
    for (var i = 0; i < bases.length; i++) {
      if (ok[i]) return bases[i];
    }
    return null;
  }

  /// Whether the list answers on the address and connection in use.
  Future<bool> routeWorks() => _probe(_base);

  bool _use(String b) {
    _base = b;
    onRoute?.call();
    return true;
  }

  /// Whether the login answers on [b] through the current connection.
  Future<bool> _probe(String b) async {
    final uri = Uri.parse('$b/player_api.php')
        .replace(queryParameters: {'username': profile.username, 'password': profile.password});
    try {
      final res = await _http.get(uri, headers: {'User-Agent': userAgent}).timeout(const Duration(seconds: 12));
      return res.statusCode == 200 && utf8.decode(res.bodyBytes, allowMalformed: true).contains('user_info');
    } catch (_) {
      return false;
    }
  }

  Future<List<int>> _fetchOnce(Map<String, String> params, {String? base}) async {
    final uri = Uri.parse('${base ?? _base}/player_api.php')
        .replace(queryParameters: {'username': profile.username, 'password': profile.password, ...params});
    final http.Response res;
    try {
      res = await _http.get(uri, headers: {'User-Agent': userAgent}).timeout(const Duration(seconds: 40));
    } on TimeoutException {
      throw XtreamException('El servidor no responde', network: true);
    } catch (e) {
      throw XtreamException(describeNetworkError(e), network: true);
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
    // The login answer has the server clock: no separate request for the
    // guide's time zone (that one failed on some mirrors and blocked the guide).
    final offset = utcOffsetOf(asMap(j['server_info']));
    if (offset != null) _offset = Future.value(offset);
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
    // Both at once: the clock (usually known already) never delays the listing.
    final (offset, j) = await (
      serverUtcOffset(),
      _getGuide({'action': 'get_short_epg', 'stream_id': '$streamId', 'limit': '$limit'}),
    ).wait;
    return EpgProgram.listFrom(asMap(j)['epg_listings'], serverOffset: offset);
  }

  /// The whole programme listing the panel has for a channel (usually a few days).
  Future<List<EpgProgram>> fullEpg(int streamId) async {
    final (offset, j) = await (
      serverUtcOffset(),
      _getGuide({'action': 'get_simple_data_table', 'stream_id': '$streamId'}),
    ).wait;
    return EpgProgram.listFrom(asMap(j)['epg_listings'], serverOffset: offset);
  }

  /// The address that answers the guide, when the one in use does not.
  String? _guideBase;
  Future<String?>? _guideSearch;
  DateTime? _guideSearchFailed;

  /// Guide requests: some mirrors serve the lists and the streams but answer
  /// the guide with an error (HTTP 500), so every channel showed no guide.
  /// Then the panel's other addresses are asked and the first that answers
  /// the guide is kept for it.
  Future<dynamic> _getGuide(Map<String, String> params) async {
    final known = _guideBase;
    if (known != null) {
      try {
        return _decode(await _fetchOnce(params, base: known));
      } on XtreamException {
        _guideBase = null;
      }
    }
    try {
      return _decode(await _fetchOnce(params));
    } on XtreamException {
      final failedAt = _guideSearchFailed;
      if (profile.bases.length < 2 || (failedAt != null && DateTime.now().difference(failedAt).inMinutes < 10)) {
        rethrow;
      }
      final other = await (_guideSearch ??= _findGuideBase(params).whenComplete(() => _guideSearch = null));
      if (other == null) rethrow;
      return _decode(await _fetchOnce(params, base: other));
    }
  }

  Future<String?> _findGuideBase(Map<String, String> params) async {
    for (final b in profile.bases.where((b) => b != _base)) {
      try {
        final j = _decode(await _fetchOnce(params, base: b));
        if (j is Map && j.containsKey('epg_listings')) return _guideBase = b;
      } catch (_) {}
    }
    // None answers: not asked again on every channel for a while.
    _guideSearchFailed = DateTime.now();
    return null;
  }

  Future<Duration?>? _offset;

  /// The server clock's offset from UTC (its `time_now` against its
  /// `timestamp_now`). Guide times are written in the server's time zone;
  /// some panels get the unix timestamps next to them wrong by that offset.
  Future<Duration?> serverUtcOffset() => _offset ??= () async {
    // Some mirrors answer every action but the bare login (HTTP 404): ask
    // the others of the same panel, which share its clock.
    for (final b in [_base, ...profile.bases.where((b) => b != _base)]) {
      try {
        final uri = Uri.parse('$b/player_api.php')
            .replace(queryParameters: {'username': profile.username, 'password': profile.password});
        final res = await _http.get(uri, headers: {'User-Agent': userAgent}).timeout(const Duration(seconds: 8));
        if (res.statusCode != 200) continue;
        final o = utcOffsetOf(asMap(asMap(jsonDecode(utf8.decode(res.bodyBytes)))['server_info']));
        if (o != null) return o;
      } catch (_) {}
    }
    // Unknown: the guide uses the listings' timestamps. Asked again in ten
    // minutes, not on every listing (each one waited for every mirror).
    Timer(const Duration(minutes: 10), () => _offset = null);
    return null;
  }();

  /// From a `server_info` map; null when it lacks the clock fields.
  static Duration? utcOffsetOf(Map<String, dynamic> info) {
    final local = DateTime.tryParse('${asStr(info['time_now'])?.replaceFirst(' ', 'T')}Z');
    final ts = asInt(info['timestamp_now']);
    if (local == null || ts == null || ts <= 0) return null;
    final minutes = local.difference(DateTime.fromMillisecondsSinceEpoch(ts * 1000, isUtc: true)).inMinutes;
    // Clocks drift a little: round to the quarter hour.
    final q = (minutes / 15).round() * 15;
    return q.abs() > 14 * 60 ? null : Duration(minutes: q);
  }

  String get _auth => '${Uri.encodeComponent(profile.username)}/${Uri.encodeComponent(profile.password)}';

  /// HTTP status of a stream of this list, asking for its first byte only
  /// (null if it does not answer). Says why mpv could not open it.
  Future<int?> streamStatus(String url) async {
    try {
      final req = http.Request('GET', Uri.parse(url))
        ..headers.addAll({'User-Agent': userAgent, 'Range': 'bytes=0-0'})
        ..followRedirects = true;
      final res = await _http.send(req).timeout(const Duration(seconds: 8));
      res.stream.listen((_) {}).cancel();
      return res.statusCode;
    } catch (_) {
      return null;
    }
  }

  /// Statuses panels give when the account's simultaneous connections are in
  /// use (another device watching).
  static bool isConnectionLimit(int? status) => const {429, 456, 458, 460}.contains(status);

  String liveUrl(LiveChannel c, {String format = 'ts'}) => '$_base/live/$_auth/${c.id}.$format';

  String movieUrl(int streamId, String ext) => '$_base/movie/$_auth/$streamId.$ext';

  String episodeUrl(Episode e) => '$_base/series/$_auth/${e.id}.${e.extension}';
}

// Top level, so the isolate closure does not capture the client (its HTTP
// client cannot cross isolates).
/// A connection error in words, without the URL: it carries the username and
/// password, and the message is shown on screen.
String describeNetworkError(Object e) {
  final t = '$e';
  if (t.contains('timed out') || e is TimeoutException) return 'El servidor no responde (¿lo bloquea tu operador?)';
  if (t.contains('Failed host lookup') || t.contains('No address associated'))
    return 'No se encuentra el servidor (DNS)';
  if (t.contains('Connection refused')) return 'El servidor rechaza la conexión';
  if (t.contains('Connection reset') || t.contains('Connection closed')) return 'El servidor cortó la conexión';
  if (t.contains('Network is unreachable')) return 'Sin conexión a internet';
  if (t.contains('Handshake') || t.contains('CERTIFICATE')) return 'Error de seguridad (certificado) con el servidor';
  return 'No se pudo conectar con el servidor';
}

Future<List<T>> _parseInBackground<T>(List<int> bytes, T Function(Map<String, dynamic>) parse) =>
    Isolate.run(() => _parseList(bytes, parse));

List<T> _parseList<T>(List<int> bytes, T Function(Map<String, dynamic>) parse) =>
    asList(jsonDecode(utf8.decode(bytes, allowMalformed: true))).map((e) => parse(asMap(e))).toList();
