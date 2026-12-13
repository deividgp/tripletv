import 'dart:math';

import 'package:flutter/scheduler.dart';

/// Frame timings in the log, for measuring smoothness on a TV box:
/// build with `--dart-define=PERF=true` and read `adb logcat -s flutter`.
/// Every 5 s with frames it prints how many, the build and raster time
/// percentiles and how many missed the 16.7 ms of a 60 Hz frame.
class PerfLog {
  static const enabled = bool.fromEnvironment('PERF');

  static final _build = <double>[];
  static final _raster = <double>[];
  static final _total = <double>[];
  static DateTime _since = DateTime.now();

  static void start() {
    if (!enabled) return;
    SchedulerBinding.instance.addTimingsCallback((timings) {
      for (final t in timings) {
        _build.add(t.buildDuration.inMicroseconds / 1000);
        _raster.add(t.rasterDuration.inMicroseconds / 1000);
        _total.add(t.totalSpan.inMicroseconds / 1000);
      }
      if (DateTime.now().difference(_since) >= const Duration(seconds: 5)) _flush();
    });
  }

  static double _p(List<double> v, double q) {
    final s = [...v]..sort();
    return s[min(s.length - 1, (s.length * q).floor())];
  }

  static void _flush() {
    _since = DateTime.now();
    if (_total.isEmpty) return;
    final janky = _total.where((t) => t > 16.7).length;
    // ignore: avoid_print
    print(
      'PERF frames=${_total.length} janky=$janky '
      'build p50=${_p(_build, .5).toStringAsFixed(1)} p90=${_p(_build, .9).toStringAsFixed(1)} max=${_build.reduce(max).toStringAsFixed(1)} '
      'raster p50=${_p(_raster, .5).toStringAsFixed(1)} p90=${_p(_raster, .9).toStringAsFixed(1)} max=${_raster.reduce(max).toStringAsFixed(1)}',
    );
    _build.clear();
    _raster.clear();
    _total.clear();
  }
}
