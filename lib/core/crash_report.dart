import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../core/updater.dart' show kRepoUrl;
import '../state/app_state.dart' show kAppVersion;

/// One error report: what happened, on which device, and the log around it.
/// Never carries a user, password, list address or key: see [CrashReport.redact].
class Report {
  /// "Cierre nativo", or null for a report made by hand.
  final String? reason;

  /// One line about the device ("Amazon AFTMM · Android 9 · 1,9 GB").
  final String device;

  /// Everything, for "Ver informe" and "Copiar".
  final String body;

  /// The GitHub "new issue" page with the report filled in: short enough for a
  /// QR a phone reads off a TV ([qrUrl]) or for a browser ([browserUrl]).
  final String qrUrl;
  final String browserUrl;

  /// The crash's time (ms since epoch): marks it as shown.
  final int time;

  const Report({
    required this.reason,
    required this.device,
    required this.body,
    required this.qrUrl,
    required this.browserUrl,
    this.time = 0,
  });
}

/// Error reports. On Android the system keeps how the last run ended and the
/// app's own log, so a crash is found on the next start ([pendingCrash]).
/// Dart errors are kept as they happen ([install]). Reports go out only when
/// the user opens the GitHub page they are written into.
class CrashReport {
  static const _channel = MethodChannel('tripletv/crash');

  /// Users, passwords, servers and keys to blank out (set once the app's state
  /// is loaded).
  static Iterable<String> Function() secrets = () => const [];

  static final _errors = <String>[];
  static Timer? _save;

  /// Keeps Dart errors (the last 20, also on disk for the next run).
  static void install() {
    unawaited(_loadErrors());
    final previous = FlutterError.onError;
    FlutterError.onError = (details) {
      // A poster that does not load is not an error of the app.
      if (details.library != 'image resource service') _record(details.exceptionAsString(), details.stack);
      previous?.call(details);
    };
    final platform = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (error, stack) {
      _record('$error', stack);
      return platform?.call(error, stack) ?? false;
    };
  }

  static void _record(String error, StackTrace? stack) {
    final frames = (stack?.toString() ?? '').split('\n').where((l) => l.trim().isNotEmpty).take(12).join('\n');
    _errors.add('${DateTime.now().toIso8601String().substring(0, 19)} $error\n$frames');
    if (_errors.length > 20) _errors.removeAt(0);
    _save?.cancel();
    _save = Timer(const Duration(seconds: 2), () => unawaited(_saveErrors()));
  }

  static Future<File> _errorsFile() async => File('${(await getApplicationSupportDirectory()).path}/errors.log');

  static Future<void> _loadErrors() async {
    try {
      final file = await _errorsFile();
      if (!await file.exists()) return;
      final old = (await file.readAsString()).split('\n␞\n').where((e) => e.trim().isNotEmpty);
      _errors.insertAll(0, old);
      while (_errors.length > 20) {
        _errors.removeAt(0);
      }
    } catch (_) {}
  }

  static Future<void> _saveErrors() async {
    try {
      await (await _errorsFile()).writeAsString(_errors.join('\n␞\n'));
    } catch (_) {}
  }

  /// The crash of a past run not shown yet (Android), else null.
  static Future<Report?> pendingCrash() async {
    if (!Platform.isAndroid) return null;
    try {
      final crash = await _channel.invokeMapMethod<String, dynamic>('lastCrash').timeout(const Duration(seconds: 8));
      if (crash == null) return null;
      return build(
        reason: crash['reason'] as String,
        device: await _device(),
        trace: crash['trace'] as String? ?? '',
        log: crash['log'] as String? ?? '',
        time: (crash['time'] as num?)?.toInt() ?? 0,
      );
    } catch (_) {
      return null;
    }
  }

  /// A crash was shown (sent or not): it is not offered again.
  static Future<void> markSeen(Report report) async {
    if (!Platform.isAndroid || report.time == 0) return;
    try {
      await _channel.invokeMethod('markSeen', report.time);
    } catch (_) {}
  }

  /// A report made by hand from Ajustes: the recent errors and log.
  static Future<Report> manual() async {
    var log = '';
    if (Platform.isAndroid) {
      try {
        log = await _channel.invokeMethod<String>('recentLog').timeout(const Duration(seconds: 8)) ?? '';
      } catch (_) {}
    }
    return build(reason: null, device: await _device(), trace: '', log: log);
  }

  static Future<String> _device() async {
    if (!Platform.isAndroid) return '${Platform.operatingSystem} · ${Platform.operatingSystemVersion}';
    try {
      final d = await _channel.invokeMapMethod<String, dynamic>('device') ?? {};
      final ram = ((d['ramMb'] as num? ?? 0) / 1024).toStringAsFixed(1).replaceAll('.', ',');
      final libs = await const MethodChannel('tripletv/display').invokeMethod<String>('nativeLibraryDir') ?? '';
      return [
        '${d['maker']} ${d['model']}',
        'Android ${d['android']} (API ${d['sdk']})',
        if (d['fireOs'] != null) '${d['fireOs']}',
        '$ram GB${d['lowRam'] == true ? ' (poca memoria)' : ''}',
        'CPU ${d['abis']}',
        'APK ${libs.split('/').last}',
      ].join(' · ');
    } catch (_) {
      return 'Android';
    }
  }

  /// The report, with everything private blanked out.
  @visibleForTesting
  static Report build({
    required String? reason,
    required String device,
    required String trace,
    required String log,
    int time = 0,
    Iterable<String>? secrets,
  }) {
    final hide = (secrets ?? CrashReport.secrets()).toList();
    final cleanTrace = redact(trace, hide);
    final errors = redact(_errors.join('\n\n'), hide);
    final cleanLog = redact(log, hide);
    final when = time > 0 ? DateTime.fromMillisecondsSinceEpoch(time).toIso8601String().substring(0, 16) : null;
    final head = [
      '**Versión:** TripleTV $kAppVersion',
      '**Aparato:** $device',
      if (reason != null) '**Qué pasó:** $reason${when != null ? ' ($when)' : ''}',
    ].join('\n');
    String section(String title, String text) => text.trim().isEmpty ? '' : '\n\n**$title**\n```\n${text.trim()}\n```';
    final body =
        '$head\n\n**Qué estaba haciendo:** \n'
        '${section('Traza', cleanTrace)}${section('Errores de la app', errors)}${section('Log', cleanLog)}';
    final title = reason != null
        ? 'Cierre: ${reason.split(' · ').first} en ${device.split(' · ').first}'
        : 'Problema en ${device.split(' · ').first}';
    final key = keyLines(cleanTrace.isNotEmpty ? cleanTrace : errors);
    String url(int max) {
      // Whole lines of the trace, as many as fit.
      var lines = key;
      while (true) {
        final short =
            '$head\n\n**Qué estaba haciendo:** \n${section('Traza', lines.join('\n'))}'
            '${lines.length < key.length ? '\n(recortado)' : ''}';
        final u = issueUrl(title, short);
        if (u.length <= max || lines.isEmpty) return u;
        lines = lines.sublist(0, lines.length - 1);
      }
    }

    return Report(reason: reason, device: device, body: body, qrUrl: url(900), browserUrl: url(7000), time: time);
  }

  static String issueUrl(String title, String body) =>
      '$kRepoUrl/issues/new?title=${Uri.encodeQueryComponent(title)}&body=${Uri.encodeQueryComponent(body)}';

  /// The lines that say where it broke: the signal and the native frames, or
  /// the exception and the first frames, without log prefixes and long paths.
  @visibleForTesting
  static List<String> keyLines(String trace) {
    final lines = trace.split('\n').map(_strip).where((l) => l.trim().isNotEmpty).toList();
    if (lines.any((l) => RegExp(r'#\d\d pc ').hasMatch(l))) {
      return lines
          .where((l) => RegExp(r'signal \d+|Abort message|Cause:|#\d\d pc |>>> .* <<<').hasMatch(l))
          .take(28)
          .toList();
    }
    final out = <String>[];
    var frames = 0;
    for (final l in lines) {
      final frame = l.trimLeft().startsWith('at ') || RegExp(r'^#\d+\s').hasMatch(l.trimLeft());
      if (frame && frames >= 10) continue;
      if (frame) frames++;
      if (frame || RegExp(r'Exception|Error|Caused by|FATAL', caseSensitive: false).hasMatch(l)) out.add(l);
      if (out.length >= 28) break;
    }
    return out;
  }

  /// A log line without its "time pid tid level tag:" prefix, with library
  /// paths cut to the file name.
  static String _strip(String line) => line
      .replaceFirst(RegExp(r'^\s*\d+\.\d+\s+\d+\s+\d+\s+[VDIWEFA]\s+[^:]*?:\s?'), '')
      .replaceAll(RegExp(r'\s*\(BuildId: \w+\)'), '')
      .replaceAllMapped(RegExp(r'/[^\s()]*/([^/\s()]+\.(so|apk|oat|odex|vdex|jar))'), (m) => m[1]!);

  /// [text] without anything private: the [secrets] given (users, passwords,
  /// servers, keys), addresses (URLs, IPs, emails) and credentials in queries.
  static String redact(String text, Iterable<String> secrets) {
    var s = text;
    final hide = secrets.map((e) => e.trim()).where((e) => e.length >= 4).toSet().toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    for (final x in hide) {
      s = s.replaceAll(RegExp(RegExp.escape(x), caseSensitive: false), '•••');
    }
    s = s.replaceAll(RegExp(r'\b[a-zA-Z][a-zA-Z0-9+.-]*://[^\s"<>]+'), '<url>');
    s = s.replaceAllMapped(
      RegExp(r'\b(user(name)?|pass(word)?|token|api_?key|key|auth)=[^&\s]+', caseSensitive: false),
      (m) => '${m[1]}=•••',
    );
    s = s.replaceAll(RegExp(r'[\w.+-]+@[\w-]+\.[\w.-]+'), '<email>');
    s = s.replaceAll(RegExp(r'\b\d{1,3}(\.\d{1,3}){3}(:\d+)?\b'), '<ip>');
    return s;
  }
}
