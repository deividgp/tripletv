import 'package:flutter_test/flutter_test.dart';
import 'package:tripletv/core/crash_report.dart';

void main() {
  const secrets = ['myuser42', 'S3cretPass', 'iptv.example.org', 'ABCDEFGHIJKLMNOPQRSTUV0123456789'];

  test('nothing private survives', () {
    const text =
        'open http://iptv.example.org:8080/movie/myuser42/S3cretPass/123.mkv\n'
        'GET /player_api.php?username=other&password=pw2&action=x\n'
        'stremio https://torrentio.strem.fun/realdebrid=ABCDEFGHIJKLMNOPQRSTUV0123456789/manifest.json\n'
        'login MyUser42 from 192.168.1.20:5555 mail someone@example.com\n'
        'path /movie/myuser42/s3cretpass/9.ts';
    final out = CrashReport.redact(text, secrets);
    for (final s in [...secrets, 'other', 'pw2', '192.168', 'someone@', 'http']) {
      expect(out.toLowerCase(), isNot(contains(s.toLowerCase())), reason: s);
    }
    expect(out, contains('<url>'));
    expect(out, contains('password=•••'));
  });

  test('native crash: the signal and the frames', () {
    const trace = '''
1700000000.100  4321  4321 F DEBUG   : *** *** *** *** *** *** *** ***
1700000000.101  4321  4321 F DEBUG   : Build fingerprint: 'Amazon/mantis/mantis:9/PS7624/3337'
1700000000.102  4321  4321 F DEBUG   : pid: 4300, tid: 4310, name: mpv/demux  >>> com.tripletv.tripletv <<<
1700000000.103  4321  4321 F DEBUG   : signal 11 (SIGSEGV), code 1 (SEGV_MAPERR), fault addr 0x0
1700000000.104  4321  4321 F DEBUG   : backtrace:
1700000000.105  4321  4321 F DEBUG   :     #00 pc 0012abcd  /data/app/com.tripletv.tripletv-AbC==/lib/arm/libmpv.so (demux_read+40) (BuildId: 0123abcd)
1700000000.106  4321  4321 F DEBUG   :     #01 pc 00034567  /system/lib/libc.so (__start_thread+8)
''';
    final lines = CrashReport.keyLines(trace);
    expect(lines.first, startsWith('pid: 4300'));
    expect(lines, contains(startsWith('signal 11 (SIGSEGV)')));
    expect(lines, contains('    #00 pc 0012abcd  libmpv.so (demux_read+40)'));
    expect(lines.length, 4);
  });

  test('java crash: the exception and its first frames', () {
    final trace = [
      '1700000000.1  100  100 E AndroidRuntime: FATAL EXCEPTION: main',
      '1700000000.1  100  100 E AndroidRuntime: java.lang.IllegalStateException: boom',
      for (var i = 0; i < 20; i++) '1700000000.1  100  100 E AndroidRuntime: \tat a.b.C.m$i(C.java:$i)',
      '1700000000.1  100  100 E AndroidRuntime: Caused by: java.lang.NullPointerException',
    ].join('\n');
    final lines = CrashReport.keyLines(trace);
    expect(lines[0], 'FATAL EXCEPTION: main');
    expect(lines[1], 'java.lang.IllegalStateException: boom');
    expect(lines.where((l) => l.trim().startsWith('at ')).length, 10);
    expect(lines.last, 'Caused by: java.lang.NullPointerException');
  });

  test('the QR link stays short and private; the page has it all', () {
    final trace = [
      '1.0  1  1 F DEBUG   : signal 6 (SIGABRT), code -1 (SI_QUEUE), fault addr --------',
      for (var i = 0; i < 60; i++)
        '1.0  1  1 F DEBUG   :     #${i.toString().padLeft(2, '0')} pc 0000$i  /data/app/x/lib/arm/libmpv.so (f$i+1)',
    ].join('\n');
    final r = CrashReport.build(
      reason: 'Cierre nativo',
      device: 'Amazon AFTMM · Android 9 (API 28)',
      trace: trace,
      log: 'url http://iptv.example.org/live/myuser42/S3cretPass/1.ts',
      time: 1700000000000,
      secrets: secrets,
    );
    expect(r.qrUrl.length, lessThanOrEqualTo(900));
    expect(r.browserUrl.length, lessThanOrEqualTo(7000));
    expect(r.qrUrl, startsWith('https://github.com/'));
    expect(Uri.parse(r.qrUrl).queryParameters['title'], 'Cierre: Cierre nativo en Amazon AFTMM');
    final qrBody = Uri.parse(r.qrUrl).queryParameters['body']!;
    expect(qrBody, contains('signal 6 (SIGABRT)'));
    expect(qrBody, contains('(recortado)'));
    expect(r.body, contains('#59 pc'));
    for (final s in secrets) {
      expect(r.body, isNot(contains(s)));
      expect(r.browserUrl, isNot(contains(s)));
    }
  });
}
