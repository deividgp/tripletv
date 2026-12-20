import 'dart:convert';
import 'dart:math' as math;

import 'package:shared_preferences/shared_preferences.dart';

/// Whether the connection keeps up with what is playing.
enum NetVerdict {
  /// Not measured yet.
  unknown,

  /// Plenty of margin (or the buffer is full and waiting).
  ok,

  /// Just enough: a busy moment may stop it.
  tight,

  /// Slower than the video: it will stop now and then.
  short,
}

/// Download speed against the video's bitrate, from mpv's figures sampled
/// every couple of seconds while playing. Speed only counts while the buffer
/// is filling: once it is full mpv stops reading and the speed drops to zero
/// without the connection being slow.
class NetHealth {
  /// Samples kept (about half a minute at one every 2 s).
  static const window = 15;

  /// Margin over the bitrate that counts as comfortable.
  static const comfortable = 1.3;

  final List<double> _speeds = []; // bits/s
  final List<double> _rates = []; // bits/s
  double? _fileRate;
  bool _idle = false;
  double _buffer = 0;
  int _idleRun = 0;

  /// Live streams arrive at their own pace, about their bitrate: only clearly
  /// slower than it counts.
  final bool live;
  NetHealth({this.live = false});

  /// Average bitrate of the whole file (size × 8 / duration): steadier than
  /// mpv's moment-to-moment figure, used when both are known.
  void setFile({int? bytes, Duration? duration}) {
    if (bytes == null || bytes <= 0 || duration == null || duration.inSeconds < 60) return;
    _fileRate = bytes * 8 / duration.inSeconds;
  }

  /// One reading: [speed] in bytes/s (mpv's cache-speed), bitrates in bits/s,
  /// [idle] when the buffer is full, [buffer] in seconds of video ahead.
  void add({double? speed, double? videoBitrate, double? audioBitrate, bool? idle, double? buffer}) {
    _idle = idle ?? false;
    _buffer = buffer ?? 0;
    _idleRun = _idle ? _idleRun + 1 : 0;
    if (!_idle && speed != null && speed > 0) _push(_speeds, speed * 8);
    final rate = (videoBitrate ?? 0) + (audioBitrate ?? 0);
    if (rate > 0) _push(_rates, rate);
  }

  static void _push(List<double> l, double v) {
    l.add(v);
    if (l.length > window) l.removeAt(0);
  }

  static double _median(List<double> l) {
    final s = [...l]..sort();
    return s[s.length ~/ 2];
  }

  /// Download speed in bits/s; null until measured.
  double? get speed => _speeds.length < 3 ? null : _median(_speeds);

  /// What the video needs, in bits/s (with some room for its peaks when only
  /// the live figure is known).
  double? get need {
    if (_fileRate != null) return _fileRate;
    if (_rates.length < 3) return null;
    return _rates.reduce((a, b) => a + b) / _rates.length * (live ? 1.0 : 1.1);
  }

  /// Seconds of video in the buffer at the last reading.
  double get buffer => _buffer;

  NetVerdict get verdict {
    // Full buffer for a while: the connection is ahead, whatever the samples say.
    if (_idleRun >= 3 && _buffer >= 10) return NetVerdict.ok;
    final s = speed, n = need;
    if (s == null || n == null || n <= 0) return NetVerdict.unknown;
    final r = s / n;
    if (live) return r >= 0.95 ? NetVerdict.ok : NetVerdict.short;
    if (r >= comfortable) return NetVerdict.ok;
    return r >= 1.0 ? NetVerdict.tight : NetVerdict.short;
  }

  /// How long a stall should last before playing on (mpv's cache-pause-wait):
  /// mpv resumes after 1 s, which on a slow connection means a stop every few
  /// seconds; a longer preload gives fewer, longer stops. Capped by what fits
  /// in the [cacheBytes] buffer and, live, by how far behind it is fine to be.
  double pauseWait({required int cacheBytes, required bool live}) {
    final n = need;
    final fits = n == null || n <= 0 ? 60.0 : cacheBytes * 8 / n * 0.8;
    final want = switch (verdict) {
      NetVerdict.short => live ? 10.0 : 45.0,
      NetVerdict.tight => live ? 5.0 : 15.0,
      _ => 1.0,
    };
    return math.max(1.0, math.min(want, fits)).roundToDouble();
  }
}

/// "6,1 Mb/s".
String mbps(double bitsPerSecond) {
  final v = bitsPerSecond / 1e6;
  return '${v.toStringAsFixed(v >= 100 ? 0 : 1).replaceAll('.', ',')} Mb/s';
}

/// The download speeds measured while playing, kept per kind of source
/// ('iptv' for the list's server, 'debrid' for the addon sources) so the
/// sources list can tell beforehand which ones will play smoothly.
class LinkSpeeds {
  static const _key = 'linkSpeeds';

  /// Measurements older than this are not trusted.
  static const maxAge = Duration(days: 7);

  static Future<Map<String, dynamic>> _all() async {
    final p = await SharedPreferences.getInstance();
    try {
      return Map<String, dynamic>.from(jsonDecode(p.getString(_key) ?? '{}') as Map);
    } catch (_) {
      return {};
    }
  }

  /// Bits/s for [kind], if measured recently.
  static Future<double?> get(String kind, {DateTime? now}) async {
    final e = (await _all())[kind];
    if (e is! Map) return null;
    final at = DateTime.fromMillisecondsSinceEpoch((e['at'] as num?)?.toInt() ?? 0);
    if ((now ?? DateTime.now()).difference(at) > maxAge) return null;
    return (e['bps'] as num?)?.toDouble();
  }

  /// Keeps a new measurement, blended with the last one so one bad evening
  /// does not overrule a week of good ones.
  static Future<void> record(String kind, double bps, {DateTime? now}) async {
    if (bps <= 0) return;
    final all = await _all();
    final old = await get(kind, now: now);
    all[kind] = {
      'bps': old == null ? bps : old * 0.4 + bps * 0.6,
      'at': (now ?? DateTime.now()).millisecondsSinceEpoch,
    };
    final p = await SharedPreferences.getInstance();
    await p.setString(_key, jsonEncode(all));
  }
}
