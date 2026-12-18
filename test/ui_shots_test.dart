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
import 'package:tripletv/state/channel_numbers.dart';
import 'package:tripletv/state/content_filter.dart';
import 'package:tripletv/state/epg_service.dart';
import 'package:tripletv/state/genre_index.dart';
import 'package:tripletv/state/reminders.dart';
import 'package:tripletv/ui/widgets/browse_pane.dart';
import 'package:tripletv/xtream/epg.dart';
import 'package:tripletv/xtream/models.dart';
import 'package:tripletv/ui/screens/guide_screen.dart';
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
          Directory('$flutterRoot/bin/cache/artifacts/material_fonts')
              .listSync()
              .whereType<File>()
              .firstWhere((f) => f.path.toLowerCase().endsWith('materialicons-regular.otf'))
              .readAsBytesSync(),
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
    void Function(EpgService epg)? epgSetup,
  }) async {
    SharedPreferences.setMockInitialValues(prefs);
    final p = await SharedPreferences.getInstance();
    final app = AppState(p)..load();
    setup?.call(app);
    Vpn.instance.init(p, app.settings.vpnMode);
    final addons = AddonManager(p, () => 'x');
    await t.runAsync(addons.load);
    final filter = ContentFilter(p);
    final epg = EpgService(app);
    epgSetup?.call(epg);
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
          ChangeNotifierProvider.value(value: epg),
          ChangeNotifierProvider(create: (_) => GenreIndex(app)),
          ChangeNotifierProvider(create: (_) => Reminders(p)),
          ChangeNotifierProvider.value(value: ChannelNumbers(p)),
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

  // Only when taking screenshots (CI has no SHOTS and may lack the files).
  setUpAll(() async {
    if (out != null) await _loadFonts();
  });
  final skip = out == null ? 'set SHOTS=<dir>' : null;
  // A believable evening of TV for the guide.
  const channels = [
    ('La 1 HD', ['Telediario 2', 'El tiempo', 'La Revuelta', 'Cine: Origen', 'Noticias 24h']),
    ('La 2', ['Documental: Planeta Tierra', 'Días de cine', 'Versión española', 'Conciertos de Radio 3']),
    ('Antena 3 HD', ['Noticias', 'El hormiguero', 'Película: Misión imposible', 'Noticias de madrugada']),
    ('Cuatro', ['First Dates', 'Callejeros viajeros', 'Cuarto milenio']),
    ('Telecinco HD', ['Informativos', 'Supervivientes: conexión', 'La mirada crítica']),
    ('laSexta', ['laSexta Noticias', 'El intermedio', 'Salvados', 'Equipo de investigación']),
    ('Movistar Plus+', ['Cine: Dune parte dos', 'La resistencia', 'Late motiv']),
    ('DAZN LaLiga', ['Previa', 'Real Madrid - Barcelona', 'Postpartido', 'Resumen de la jornada']),
    ('Canal Sur Andalucía', ['Noticias', 'Andalucía directo', 'Cómetelo']),
    ('TV3 HD', ['Telenotícies', 'Està passant', 'Polònia', 'Cinema 3']),
  ];
  void guideData(EpgService epg) {
    final from = guideStart();
    for (final (i, (_, shows)) in channels.indexed) {
      var t = from.subtract(Duration(minutes: 20 + i * 7));
      final list = <EpgProgram>[];
      for (final (k, title) in shows.indexed) {
        final len = Duration(minutes: [35, 60, 90, 45, 120][(i + k) % 5]);
        list.add(EpgProgram(title: title, start: t, end: t.add(len), description: 'Sinopsis de $title.'));
        t = t.add(len);
      }
      epg.seed(100 + i, list);
    }
  }

  Widget guide() => BrowsePane<LiveChannel>(
    grid: false,
    loadCategories: () async => const [
      Category('1', 'España'),
      Category('2', 'Deportes'),
      Category('3', 'Cine y series'),
    ],
    loadItems: (_) async => [
      for (final (i, (name, _)) in channels.indexed)
        LiveChannel(id: 100 + i, name: name, number: i + 1, epgChannelId: 'c$i'),
    ],
    nameOf: (c) => c.name,
    header: GuideHeader(from: guideStart()),
    itemBuilder: (context, ch, all, i) => GuideRow(channel: ch, from: guideStart(), onPlay: () {}),
  );

  testWidgets(
    'guide',
    (t) => shot(t, 'guide', guide(), bg: 'nebula', epgSetup: guideData),
    skip: skip != null,
  );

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
    'focus-row',
    (t) => shot(
      t,
      'focus_row',
      const VpnScreen(),
      bg: 'nebula',
      act: (t) async {
        FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
        final el = t.element(find.text('Cloudflare WARP'));
        Focus.of(el).requestFocus();
        await t.pump(const Duration(milliseconds: 300));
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
