// Screenshots of the settings-type screens, with the real fonts, at the TV's
// logical size (1280×720, what UiScale gives a 1080p Shield). For design
// review only: runs with SHOTS=<output dir>, e.g.
//   SHOTS=build/shots flutter test test/ui_shots_test.dart
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tripletv/addons/addon_manager.dart';
import 'package:tripletv/core/vpn.dart';
import 'package:tripletv/main.dart';
import 'package:tripletv/state/app_state.dart';
import 'package:tripletv/state/catalog_index.dart';
import 'package:tripletv/state/content_filter.dart';
import 'package:tripletv/ui/screens/addons_screen.dart';
import 'package:tripletv/ui/screens/content_filter_screen.dart';
import 'package:tripletv/ui/screens/profiles_screen.dart';
import 'package:tripletv/ui/screens/settings_screen.dart';
import 'package:tripletv/ui/screens/sync_screen.dart';
import 'package:tripletv/ui/screens/vpn_screen.dart';
import 'package:tripletv/ui/widgets/brand.dart';

const _wg = '''
[Interface]
PrivateKey = aGVsbG8taGVsbG8taGVsbG8taGVsbG8taGVsbG8tMTI=
Address = 10.2.0.2/32
[Peer]
PublicKey = aGVsbG8taGVsbG8taGVsbG8taGVsbG8taGVsbG8tMTI=
Endpoint = 185.159.158.1:51820
''';

Future<void> _loadFonts() async {
  final manrope = FontLoader('Manrope');
  for (final w in [400, 500, 600, 700, 800]) {
    manrope.addFont(Future.value(ByteData.sublistView(File('assets/fonts/Manrope-$w.ttf').readAsBytesSync())));
  }
  await manrope.load();
  final flutterRoot = Platform.environment['FLUTTER_ROOT'] ?? 'E:/flutter';
  final icons = FontLoader('MaterialIcons')
    ..addFont(
      Future.value(
        ByteData.sublistView(
          File('$flutterRoot/bin/cache/artifacts/material_fonts/materialicons-regular.otf').readAsBytesSync(),
        ),
      ),
    );
  await icons.load();
}

void main() {
  final out = Platform.environment['SHOTS'];

  Future<void> shot(
    WidgetTester t,
    String name,
    Widget screen, {
    Map<String, Object> prefs = const {},
    void Function(AppState app)? setup,
    Future<void> Function(WidgetTester t)? act,
    String bg = 'none',
  }) async {
    SharedPreferences.setMockInitialValues(prefs);
    final p = await SharedPreferences.getInstance();
    final app = AppState(p)..load();
    setup?.call(app);
    Vpn.instance.init(p, app.settings.vpnMode);
    final addons = AddonManager(p, () => 'x');
    await t.runAsync(addons.load);
    final filter = ContentFilter(p);
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1.5;
    final key = GlobalKey();
    await t.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: app),
          ChangeNotifierProvider.value(value: Vpn.instance),
          ChangeNotifierProvider.value(value: addons),
          ChangeNotifierProvider.value(value: filter),
          ChangeNotifierProvider.value(value: CatalogIndex(app, filter)),
        ],
        child: RepaintBoundary(
          key: key,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: buildTheme(ColorScheme.fromSeed(seedColor: const Color(0xFF00B4D8), brightness: Brightness.dark)),
            builder: (context, child) => SpaceBackground(styleId: bg, child: child),
            home: Scaffold(body: screen),
          ),
        ),
      ),
    );
    await t.pump(const Duration(milliseconds: 300));
    if (bg != 'none') {
      // The sky is rasterised asynchronously after the first frame.
      for (var i = 0; i < 3; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
        await t.pump();
      }
    }
    if (act != null) {
      await act(t);
      await t.pump(const Duration(milliseconds: 400));
    }
    await t.runAsync(() async {
      final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final img = await boundary.toImage(pixelRatio: 1.5);
      final png = await img.toByteData(format: ui.ImageByteFormat.png);
      Directory(out!).createSync(recursive: true);
      File('$out/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
    });
  }

  final profile = jsonEncode([
    {'id': '1', 'name': 'strong8k', 'server': 'http://example.xyz', 'username': 'u', 'password': 'p'},
    {'id': '2', 'name': 'strong8k-VPN', 'server': 'http://apps.example.xyz', 'username': 'u', 'password': 'p'},
  ]);
  final vpnList = jsonEncode([
    {'id': 'a', 'name': 'tripletv-CA-FREE-15', 'text': _wg},
    {'id': 'b', 'name': 'Cloudflare WARP', 'text': _wg},
  ]);

  setUpAll(_loadFonts);
  final skip = out == null ? 'set SHOTS=<dir>' : null;
  void connected(AppState app) {
    app.active = app.profiles.first;
    app.userInfo = {'username': 'demo', 'exp_date': '1798675200', 'max_connections': '1'};
  }

  for (final st in kSpaceStyles) {
    testWidgets(
      'bg ${st.id}',
      (t) => shot(
        t,
        'bg_${st.id}',
        const SettingsScreen(),
        prefs: {'flutter.profiles': profile},
        setup: connected,
        bg: st.id,
      ),
      skip: skip != null,
    );
  }

  testWidgets(
    'settings',
    (t) => shot(t, 'settings', const SettingsScreen(), prefs: {'flutter.profiles': profile}, setup: connected),
    skip: skip != null,
  );
  testWidgets(
    'settings-bottom',
    (t) => shot(
      t,
      'settings_bottom',
      const SettingsScreen(),
      prefs: {'flutter.profiles': profile},
      setup: connected,
      act: (t) async => t.drag(find.byType(Scrollable).first, const Offset(0, -2000)),
    ),
    skip: skip != null,
  );
  testWidgets(
    'settings-backgrounds',
    (t) => shot(
      t,
      'settings_backgrounds',
      const SettingsScreen(),
      bg: 'nebula',
      act: (t) async {
        await t.tap(find.text('Fondo'));
        for (var i = 0; i < 4; i++) {
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400)));
          await t.pump(const Duration(milliseconds: 200));
        }
      },
    ),
    skip: skip != null,
  );
  testWidgets(
    'settings-choice',
    (t) => shot(
      t,
      'settings_choice',
      const SettingsScreen(),
      act: (t) async {
        await t.tap(find.text('Salida de audio'));
        await t.pumpAndSettle();
        expect(find.byType(SimpleDialog), findsOneWidget);
      },
    ),
    skip: skip != null,
  );
  testWidgets(
    'vpn',
    (t) => shot(t, 'vpn', const VpnScreen(), prefs: {'flutter.wireguardList': vpnList}),
    skip: skip != null,
  );
  testWidgets('vpn-empty', (t) => shot(t, 'vpn_empty', const VpnScreen()), skip: skip != null);
  testWidgets(
    'profiles',
    (t) => shot(t, 'profiles', const ProfilesScreen(), prefs: {'flutter.profiles': profile}),
    skip: skip != null,
  );
  testWidgets('sync', (t) => shot(t, 'sync', const SyncScreen()), skip: skip != null);
  testWidgets('addons', (t) => shot(t, 'addons', const AddonsScreen()), skip: skip != null);
  testWidgets('filters', (t) => shot(t, 'filters', const ContentFilterScreen()), skip: skip != null);
}
