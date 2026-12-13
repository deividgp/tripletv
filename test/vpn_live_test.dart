// End-to-end check of the tunnel: registers Cloudflare WARP, starts tvtunnel
// and makes the app's HttpClient go through it. Needs the network and a built
// tunnel, so it only runs with TRIPLETV_TUNNEL=<path to tvtunnel>.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tripletv/core/vpn.dart';

void main() {
  final bin = Platform.environment['TRIPLETV_TUNNEL'];
  test('WARP through tvtunnel', () async {
    Vpn.binaryOverride = bin;
    final tmp = await Directory.systemTemp.createTemp('vpn');
    Vpn.dataDir = () async => tmp;
    SharedPreferences.setMockInitialValues({});
    final vpn = Vpn.instance..init(await SharedPreferences.getInstance(), 'auto');
    Future<String> trace() async {
      final c = HttpClient();
      final res = await (await c.getUrl(Uri.parse('https://www.cloudflare.com/cdn-cgi/trace'))).close();
      final body = await res.transform(utf8.decoder).join();
      c.close();
      return RegExp(r'warp=(\w+)').firstMatch(body)!.group(1)!;
    }

    expect(await trace(), 'off');
    await vpn.addConfig(await Vpn.registerWarp(), 'Cloudflare WARP');
    expect(vpn.active, isFalse, reason: 'auto mode waits for a failure');
    expect(await vpn.recover(), isTrue, reason: '${vpn.lastError}');
    expect(await trace(), 'on');
    await vpn.stop();
    expect(await trace(), 'off');
  }, skip: bin == null ? 'set TRIPLETV_TUNNEL' : null, timeout: const Timeout(Duration(minutes: 1)));
}
