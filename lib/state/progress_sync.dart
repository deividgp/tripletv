import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'watch_history.dart';

/// "Progreso compartido": what is left half-way on one device can be
/// resumed on another at the same minute.
///
/// Each progress saved here goes, encrypted (AES-256-GCM, a key of the pair
/// of devices), as a small message to a ntfy.sh topic named after that key;
/// the other devices read the topic every couple of minutes and keep what is
/// newer than theirs. The key travels with the settings when the data is
/// passed from one device to another ("Copia y sincronización"), so there is
/// no pairing step and no account. ntfy.sh keeps messages 12 h: at start a
/// device republishes what it saved earlier than that, for devices that were
/// off.
class ProgressSync extends ChangeNotifier {
  final SharedPreferences prefs;
  final WatchHistory history;
  final String Function() userAgent;
  final http.Client _http;

  ProgressSync(this.prefs, this.history, this.userAgent, {http.Client? client, @visibleForTesting String? device})
    : _http = client ?? http.Client(),
      _deviceOverride = device {
    history.onLocalChange = _onLocal;
    if (enabled) _start();
  }

  static const server = 'https://ntfy.sh';
  static const _keyPref = 'progressSync.key';
  static const _devicePref = 'progressSync.device';
  static const _sincePref = 'progressSync.since';

  Timer? _poll;
  Timer? _flush;
  final Map<String, HistoryEntry> _pending = {};

  /// When the other devices were last heard from (this session).
  DateTime? lastReceived;
  int received = 0;
  String? error;

  bool get enabled => prefs.getString(_keyPref) != null;

  final String? _deviceOverride;

  String get _device {
    if (_deviceOverride != null) return _deviceOverride;
    var d = prefs.getString(_devicePref);
    if (d == null) {
      d = _random(8);
      prefs.setString(_devicePref, d);
    }
    return d;
  }

  static String _random(int bytes) => base64Url.encode(List.generate(bytes, (_) => Random.secure().nextInt(256)));

  Future<void> setEnabled(bool on) async {
    if (on && !enabled) {
      await prefs.setString(_keyPref, _random(32));
      await prefs.remove(_sincePref);
      _start();
    } else if (!on) {
      await prefs.remove(_keyPref);
      _poll?.cancel();
      _flush?.cancel();
      _pending.clear();
    }
    notifyListeners();
  }

  /// Settings restored from another device bring its key: start with it.
  void reload() {
    _poll?.cancel();
    if (enabled) _start();
    notifyListeners();
  }

  void _start() {
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(minutes: 2), (_) => pull());
    pull();
    // Once the list is connected (history.entries is the active list's).
    Timer(const Duration(seconds: 30), _republishOld);
  }

  SecretKey get _key => SecretKey(base64Url.decode(prefs.getString(_keyPref)!));

  Future<String> get _topic async {
    final h = await Sha256().hash(utf8.encode('tripletv-progress:${prefs.getString(_keyPref)}'));
    return 'tripletv_p_${h.bytes.take(12).map((b) => b.toRadixString(16).padLeft(2, '0')).join()}';
  }

  void _onLocal(HistoryEntry e) {
    if (!enabled || e.item.isLive) return;
    // The player saves every few seconds: the latest of each title, every 20 s.
    _pending[e.item.id] = e;
    _flush ??= Timer(const Duration(seconds: 20), () {
      _flush = null;
      final list = _pending.values.toList();
      _pending.clear();
      for (final x in list) {
        _publish(x).ignore();
      }
    });
  }

  /// Sends what is waiting now (tests; normally 20 s after the last save).
  @visibleForTesting
  Future<void> flushNow() async {
    _flush?.cancel();
    _flush = null;
    final list = _pending.values.toList();
    _pending.clear();
    for (final x in list) {
      await _publish(x);
    }
  }

  Future<void> _publish(HistoryEntry e) async {
    if (!enabled) return;
    try {
      final clear = gzip.encode(utf8.encode(jsonEncode({'d': _device, 'e': e.toJson()})));
      final box = await AesGcm.with256bits().encrypt(clear, secretKey: _key);
      final res = await _http
          .post(
            Uri.parse('$server/${await _topic}'),
            headers: {'User-Agent': userAgent(), 'Cache': 'yes'},
            body: base64.encode(box.concatenation()),
          )
          .timeout(const Duration(seconds: 15));
      error = res.statusCode == 200 ? null : 'El servidor de sincronización respondió ${res.statusCode}';
    } catch (_) {
      error = 'Sin conexión con el servidor de sincronización';
    }
  }

  /// What the other devices sent since the last time; the newer progress wins.
  Future<void> pull() async {
    if (!enabled) return;
    try {
      final since = prefs.getString(_sincePref) ?? '12h';
      final res = await _http
          .get(Uri.parse('$server/${await _topic}/json?poll=1&since=$since'), headers: {'User-Agent': userAgent()})
          .timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) {
        error = 'El servidor de sincronización respondió ${res.statusCode}';
        notifyListeners();
        return;
      }
      String? last;
      for (final line in const LineSplitter().convert(utf8.decode(res.bodyBytes))) {
        if (line.trim().isEmpty) continue;
        final m = jsonDecode(line) as Map<String, dynamic>;
        if (m['event'] != 'message') continue;
        last = m['id'] as String?;
        final e = await _open(m['message'] as String?);
        if (e != null && history.mergeRemote(e)) received++;
      }
      if (last != null) await prefs.setString(_sincePref, last);
      lastReceived = DateTime.now();
      error = null;
    } catch (_) {
      error = 'Sin conexión con el servidor de sincronización';
    }
    notifyListeners();
  }

  /// A message of another device (ours and foreign ones are skipped).
  Future<HistoryEntry?> _open(String? text) async {
    if (text == null) return null;
    try {
      final box = SecretBox.fromConcatenation(base64.decode(text), nonceLength: 12, macLength: 16);
      final clear = await AesGcm.with256bits().decrypt(box, secretKey: _key);
      final j = jsonDecode(utf8.decode(gzip.decode(clear))) as Map<String, dynamic>;
      if (j['d'] == _device) return null;
      return HistoryEntry.fromJson(Map<String, dynamic>.from(j['e'] as Map));
    } catch (_) {
      return null;
    }
  }

  /// At start: titles in progress saved here more than 10 h ago and less
  /// than a week (their message has expired, or will soon), sent again.
  void _republishOld() {
    final now = DateTime.now();
    final old = history.entries
        .where((e) => !e.item.isLive && e.inProgress)
        .where((e) => now.difference(e.updatedAt) > const Duration(hours: 10))
        .where((e) => now.difference(e.updatedAt) < const Duration(days: 7))
        .take(15);
    for (final e in old) {
      _publish(e).ignore();
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    _flush?.cancel();
    super.dispose();
  }
}
