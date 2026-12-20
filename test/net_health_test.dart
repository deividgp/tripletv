import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tripletv/player/net_health.dart';

void main() {
  // speed in bytes/s, bitrates in bits/s: 1 MB/s = 8 Mb/s.
  NetHealth fed(double mbSpeed, double mbRate, {bool live = false, int n = 5}) {
    final h = NetHealth(live: live);
    for (var i = 0; i < n; i++) {
      h.add(speed: mbSpeed * 1e6 / 8, videoBitrate: mbRate * 1e6, audioBitrate: 0, idle: false, buffer: 4);
    }
    return h;
  }

  test('verdict from speed against bitrate', () {
    expect(NetHealth().verdict, NetVerdict.unknown);
    expect(fed(20, 8).verdict, NetVerdict.ok); // 20 Mb/s for an 8.8 one
    expect(fed(10, 8.5).verdict, NetVerdict.tight); // 10 vs 9.35
    expect(fed(6, 9).verdict, NetVerdict.short);
  });

  test('the file average wins over the moment figure', () {
    final h = fed(10, 3); // mpv says 3 Mb/s…
    h.setFile(bytes: 9000000000, duration: const Duration(minutes: 100)); // …the file needs 12
    expect(h.need, closeTo(12e6, 1e5));
    expect(h.verdict, NetVerdict.short);
  });

  test('a full buffer means the connection is ahead', () {
    final h = fed(2, 9);
    for (var i = 0; i < 3; i++) {
      h.add(speed: 0, videoBitrate: 9e6, idle: true, buffer: 30);
    }
    expect(h.verdict, NetVerdict.ok);
  });

  test('live: only clearly slower than the stream is short', () {
    expect(fed(8, 8, live: true).verdict, NetVerdict.ok);
    expect(fed(5, 8, live: true).verdict, NetVerdict.short);
  });

  test('preload after a stall follows the verdict and fits the buffer', () {
    const cache = 96 * 1024 * 1024;
    expect(fed(20, 8).pauseWait(cacheBytes: cache, live: false), 1);
    expect(fed(10, 8.5).pauseWait(cacheBytes: cache, live: false), 15);
    expect(fed(6, 9).pauseWait(cacheBytes: cache, live: false), 45);
    expect(fed(6, 9, live: true).pauseWait(cacheBytes: cache, live: true), 10);
    // 4K at 60 Mb/s: 96 MB hold ~12 s, so it waits ~10 s, not 45.
    expect(fed(30, 60).pauseWait(cacheBytes: cache, live: false), 10);
  });

  test('speeds are kept per kind, blended and forgotten after a week', () async {
    SharedPreferences.setMockInitialValues({});
    final t0 = DateTime(2026, 12, 1);
    await LinkSpeeds.record('debrid', 100e6, now: t0);
    expect(await LinkSpeeds.get('debrid', now: t0), 100e6);
    await LinkSpeeds.record('debrid', 50e6, now: t0);
    expect(await LinkSpeeds.get('debrid', now: t0), closeTo(70e6, 1));
    expect(await LinkSpeeds.get('iptv', now: t0), isNull);
    expect(await LinkSpeeds.get('debrid', now: t0.add(const Duration(days: 8))), isNull);
  });

  test('mbps', () {
    expect(mbps(6.1e6), '6,1 Mb/s');
    expect(mbps(250e6), '250 Mb/s');
  });

  test('a source: size and running time against the connection', () {
    // 12 GB over 2 h 28 min is ~11.6 Mb/s.
    final br = fileBitrate(12 << 30, 148);
    expect(br, closeTo(11.6e6, 0.1e6));
    expect(predict(bitrate: br, speed: 50e6), NetVerdict.ok);
    expect(predict(bitrate: br, speed: 13e6), NetVerdict.tight);
    expect(predict(bitrate: br, speed: 8e6), NetVerdict.short);
    expect(predict(bitrate: br, speed: 0), NetVerdict.unknown);
  });

  test('measuring a download leaves out the start', () async {
    final client = MockClient.streaming((req, _) async {
      expect(req.headers['Range'], startsWith('bytes=0-'));
      Stream<List<int>> body() async* {
        for (var i = 0; i < 40; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          yield List.filled(64 << 10, 0); // 64 KB every 25 ms ≈ 21 Mb/s
        }
      }

      return http.StreamedResponse(body(), 206);
    });
    final bps = await measureDownload('http://x/f.mkv', time: const Duration(seconds: 2), client: client);
    expect(bps, isNotNull);
    expect(bps!, inInclusiveRange(8e6, 30e6));
  });
}
