import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tripletv/core/vpn.dart';

const _conf = '''
[Interface]
PrivateKey = aGVsbG8taGVsbG8taGVsbG8taGVsbG8taGVsbG8tMTI=
Address = 10.2.0.2/32
DNS = 10.2.0.1

[Peer]
PublicKey = aGVsbG8taGVsbG8taGVsbG8taGVsbG8taGVsbG8tMTI=
AllowedIPs = 0.0.0.0/0
Endpoint = 185.159.158.1:51820
''';

void main() {
  test('validate accepts a wg-quick config and names what is missing', () {
    expect(Vpn.validate(_conf), isNull);
    expect(Vpn.validate('hola'), isNotNull);
    expect(Vpn.validate(_conf.replaceFirst(RegExp(r'Endpoint.*'), '')), contains('endpoint'));
  });

  test('endpoints that are already IPs are left alone', () async {
    expect(await Vpn.resolveEndpoints(_conf), _conf.trimRight());
  });

  test('configs: the old single one is migrated, same name replaces, removal moves on', () async {
    SharedPreferences.setMockInitialValues({'flutter.wireguard': _conf, 'flutter.wireguardName': 'proton-CA'});
    final prefs = await SharedPreferences.getInstance();
    final vpn = Vpn.instance..init(prefs, 'off');
    expect(vpn.configs.map((c) => c.name), ['proton-CA']);
    expect(prefs.getString('wireguard'), isNull);

    final warp = await vpn.addConfig(_conf, 'Cloudflare WARP');
    expect(vpn.current?.id, warp.id, reason: 'a new config is the one in use');
    await vpn.addConfig(_conf, 'Cloudflare WARP');
    expect(vpn.configs.map((c) => c.name), ['proton-CA', 'Cloudflare WARP']);

    await vpn.removeConfig(vpn.current!.id);
    expect(vpn.current?.name, 'proton-CA');
    expect(() => vpn.addConfig('basura', 'x'), throwsFormatException);
  });
}
