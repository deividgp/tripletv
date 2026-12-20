import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Everything worth carrying to another device: settings, Xtream lists, addon
/// settings and keys, filters, history, "my list" and the ratings cache.
class Backup {
  static const _files = ['watch_history.json', 'my_list.json', 'imdb_ratings.json'];
  // Everything travels, including the list in use, so the other device opens it.
  /// This device's own: never copied to another (the progress sync tells
  /// devices apart by its id, and each keeps where it read up to).
  static const _skipKeys = <String>{'progressSync.device', 'progressSync.since', 'linkSpeeds'};
  static const format = 1;

  final Map<String, dynamic> data;
  Backup(this.data);

  int get profiles => (jsonDecode(data['prefs']?['profiles']?['v'] as String? ?? '[]') as List).length;
  DateTime get createdAt => DateTime.fromMillisecondsSinceEpoch(data['at'] as int? ?? 0);
  String get device => data['device'] as String? ?? '?';

  static Future<Directory> _dir() => getApplicationSupportDirectory();

  static Future<Backup> create(SharedPreferences prefs, {Directory? dataDir}) async {
    final p = <String, dynamic>{};
    for (final k in prefs.getKeys()) {
      if (_skipKeys.contains(k)) continue;
      final v = prefs.get(k);
      p[k] = switch (v) {
        String s => {'t': 's', 'v': s},
        bool b => {'t': 'b', 'v': b},
        int i => {'t': 'i', 'v': i},
        double d => {'t': 'd', 'v': d},
        List l => {'t': 'l', 'v': l.map((e) => '$e').toList()},
        _ => null,
      };
    }
    final dir = dataDir ?? await _dir();
    final files = <String, String>{};
    for (final f in _files) {
      final file = File('${dir.path}${Platform.pathSeparator}$f');
      if (await file.exists()) files[f] = await file.readAsString();
    }
    return Backup({
      'format': format,
      'app': 'TripleTV',
      'at': DateTime.now().millisecondsSinceEpoch,
      'device': Platform.isAndroid ? 'Android' : Platform.operatingSystem,
      'prefs': p..removeWhere((_, v) => v == null),
      'files': files,
    });
  }

  /// Replaces local data with the backup. The caller reloads the services.
  ///
  /// Safe: the backup is validated and converted first; if writing fails half
  /// way, the previous preferences are put back. Returns what was restored.
  Future<RestoreReport> restore(SharedPreferences prefs, {Directory? dataDir}) async {
    if (data['app'] != 'TripleTV') throw const FormatException('No es una copia de TripleTV');
    final src = data['prefs'];
    if (src is! Map || src.isEmpty) throw const FormatException('La copia no trae ajustes');

    // 1. Convert everything before touching anything.
    final incoming = <String, Object>{};
    for (final e in src.entries) {
      final m = Map<String, dynamic>.from(e.value as Map);
      final v = m['v'];
      final Object? value = switch (m['t']) {
        's' => v as String,
        'b' => v as bool,
        'i' => (v as num).toInt(),
        'd' => (v as num).toDouble(),
        'l' => (v as List).map((x) => '$x').toList(),
        _ => null,
      };
      if (value != null) incoming['${e.key}'] = value;
    }
    debugPrint('[backup] restaurando ${incoming.length} claves; listas en la copia: $profiles');

    // 2. Snapshot of the current state, for rollback.
    final before = {for (final k in prefs.getKeys()) k: prefs.get(k)};

    Future<void> write(Map<String, Object?> values) async {
      for (final k in prefs.getKeys().toList()) {
        if (!_skipKeys.contains(k)) await prefs.remove(k);
      }
      for (final e in values.entries) {
        final ok = switch (e.value) {
          String s => await prefs.setString(e.key, s),
          bool b => await prefs.setBool(e.key, b),
          int i => await prefs.setInt(e.key, i),
          double d => await prefs.setDouble(e.key, d),
          List l => await prefs.setStringList(e.key, l.map((x) => '$x').toList()),
          _ => true,
        };
        if (!ok) throw StateError('No se pudo guardar "${e.key}"');
      }
    }

    try {
      await write(incoming);
      await prefs.reload();
      final saved = prefs.getString('profiles');
      if (incoming.containsKey('profiles') && saved != incoming['profiles']) {
        throw StateError('Las listas no quedaron guardadas');
      }
    } catch (e, st) {
      debugPrint('[backup] fallo al restaurar: $e\n$st');
      try {
        await write(before);
      } catch (_) {}
      rethrow;
    }

    // 3. Data files (history, my list, ratings).
    final dir = dataDir ?? await _dir();
    final files = Map<String, dynamic>.from(data['files'] as Map? ?? const {});
    var restoredFiles = 0;
    for (final f in _files) {
      final file = File('${dir.path}${Platform.pathSeparator}$f');
      if (files[f] is String) {
        await file.writeAsString(files[f] as String);
        restoredFiles++;
      } else if (await file.exists()) {
        await file.delete();
      }
    }
    debugPrint('[backup] restaurado: ${incoming.length} claves, $restoredFiles archivos');
    return RestoreReport(settings: incoming.length, files: restoredFiles, profiles: profiles);
  }

  Uint8List toBytes() => Uint8List.fromList(gzip.encode(utf8.encode(jsonEncode(data))));

  static Backup fromBytes(List<int> bytes) {
    final raw = bytes.length > 2 && bytes[0] == 0x1f && bytes[1] == 0x8b ? gzip.decode(bytes) : bytes;
    return Backup(Map<String, dynamic>.from(jsonDecode(utf8.decode(raw)) as Map));
  }
}

/// Moves a backup between devices with a short code, through ntfy.sh (public,
/// no account; attachments are kept 3 hours). The payload is encrypted with
/// AES-256-GCM using a key derived from the code, so the server only sees
/// random bytes. Topic name and key both come from the code.
class CodeTransfer {
  static const server = 'https://ntfy.sh';
  static const validFor = Duration(hours: 3);
  static const _alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; // no 0/O, 1/I

  final http.Client client;
  final String userAgent;
  CodeTransfer(this.client, this.userAgent);

  /// 10 random characters (50 bits), shown as XXXX-XXXX-XX.
  static String newCode() {
    final r = Random.secure();
    final s = List.generate(10, (_) => _alphabet[r.nextInt(_alphabet.length)]).join();
    return '${s.substring(0, 4)}-${s.substring(4, 8)}-${s.substring(8)}';
  }

  static String normalize(String code) => code.toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');

  static Future<String> _topic(String code) async {
    final h = await Sha256().hash(utf8.encode('tripletv-topic:${normalize(code)}'));
    return 'tripletv_${h.bytes.take(12).map((b) => b.toRadixString(16).padLeft(2, '0')).join()}';
  }

  static Future<SecretKey> _key(String code) => Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: 120000,
    bits: 256,
  ).deriveKeyFromPassword(password: normalize(code), nonce: utf8.encode('tripletv-sync-v1'));

  Future<String> send(Backup backup) async {
    final code = newCode();
    final box = await AesGcm.with256bits().encrypt(backup.toBytes(), secretKey: await _key(code));
    final res = await client.put(
      Uri.parse('$server/${await _topic(code)}'),
      headers: {'Filename': 'tripletv.bin', 'User-Agent': userAgent, 'Cache': 'yes'},
      body: box.concatenation(),
    );
    if (res.statusCode != 200) {
      throw HttpException('No se pudo subir la copia (${res.statusCode}): ${res.body}');
    }
    return code;
  }

  Future<Backup> receive(String code) async {
    final topic = await _topic(code);
    final res = await client.get(
      Uri.parse('$server/$topic/json?poll=1&since=${validFor.inHours}h'),
      headers: {'User-Agent': userAgent},
    );
    if (res.statusCode != 200) throw HttpException('Error ${res.statusCode} al buscar la copia');
    String? url;
    for (final line in const LineSplitter().convert(res.body)) {
      if (line.trim().isEmpty) continue;
      final m = jsonDecode(line) as Map<String, dynamic>;
      final att = m['attachment'] as Map<String, dynamic>?;
      if (m['event'] == 'message' && att?['url'] != null) url = att!['url'] as String; // keep the newest
    }
    if (url == null) throw const FormatException('No hay ninguna copia con ese código (o ya caducó)');
    final file = await client.get(Uri.parse(url), headers: {'User-Agent': userAgent});
    if (file.statusCode != 200) throw HttpException('Error ${file.statusCode} al descargar la copia');
    try {
      final box = SecretBox.fromConcatenation(file.bodyBytes, nonceLength: 12, macLength: 16);
      final clear = await AesGcm.with256bits().decrypt(box, secretKey: await _key(code));
      return Backup.fromBytes(clear);
    } on SecretBoxAuthenticationError {
      throw const FormatException('El código no es correcto');
    }
  }
}

class RestoreReport {
  final int settings;
  final int files;
  final int profiles;
  const RestoreReport({required this.settings, required this.files, required this.profiles});
}
