import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'addons/addon_manager.dart';
import 'addons/ratings_service.dart';
import 'core/desktop_window.dart';
import 'core/perf_log.dart';
import 'core/vpn.dart';
import 'state/app_state.dart';
import 'state/catalog_index.dart';
import 'state/category_pins.dart';
import 'state/channel_numbers.dart';
import 'state/epg_service.dart';
import 'state/content_filter.dart';
import 'state/my_list.dart';
import 'state/watch_history.dart';
import 'ui/screens/home_screen.dart';
import 'ui/screens/profiles_screen.dart';
import 'ui/widgets/brand.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  PerfLog.start();
  // A TV is driven by the remote: always show where the focus is. Flutter's
  // automatic mode stays in "touch" on Android, which hides the focus of list
  // rows (ListTile, switches, checkboxes): only buttons showed it.
  if (Platform.isAndroid) FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
  DesktopWindow.setTitle(kAppName);

  final prefs = await SharedPreferences.getInstance();
  final app = AppState(prefs)..load();
  // The app's WireGuard tunnel follows the VPN setting.
  Vpn.instance.init(prefs, app.settings.vpnMode);
  app.addListener(() {
    if (app.settings.vpnMode != Vpn.instance.mode) Vpn.instance.setMode(app.settings.vpnMode);
  });
  final addons = AddonManager(prefs, () => app.settings.userAgent);
  await addons.load();
  final ratings = RatingsService(addons);
  await ratings.load();
  final history = WatchHistory();
  await history.load();
  final myList = MyList();
  await myList.load();
  final filter = ContentFilter(prefs);
  final catalogIndex = CatalogIndex(app, filter);
  final pins = CategoryPins(prefs);
  final numbers = ChannelNumbers(prefs);
  final epg = EpgService(app);
  // History and lists are kept per Xtream list.
  app.addListener(() {
    history.setProfile(app.active?.id);
    myList.setProfile(app.active?.id);
    filter.setProfile(app.active?.id);
    pins.setProfile(app.active?.id);
    numbers.setProfile(app.active?.id);
  });
  // A finished movie leaves "Ver luego".
  history.addListener(() {
    for (final s in myList.items(ListKind.later)) {
      if (s.movie != null && history.isWatched(s.id)) myList.remove(ListKind.later, s.id);
    }
  });

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: app),
        ChangeNotifierProvider.value(value: Vpn.instance),
        ChangeNotifierProvider.value(value: addons),
        ChangeNotifierProvider.value(value: ratings),
        ChangeNotifierProvider.value(value: history),
        ChangeNotifierProvider.value(value: myList),
        ChangeNotifierProvider.value(value: filter),
        ChangeNotifierProvider.value(value: catalogIndex),
        ChangeNotifierProvider.value(value: pins),
        ChangeNotifierProvider.value(value: numbers),
        ChangeNotifierProvider.value(value: epg),
      ],
      child: const TripleTvApp(),
    ),
  );
}

class TripleTvApp extends StatelessWidget {
  const TripleTvApp({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF00B4D8), brightness: Brightness.dark);
    return MaterialApp(
      title: kAppName,
      debugShowCheckedModeBanner: false,
      theme: buildTheme(scheme),
      // Space background behind every screen (the player paints its own black).
      builder: (context, child) => UiScale(
        child: FocusRescue(
          child: Selector<AppState, String>(
            selector: (_, s) => s.settings.background,
            builder: (_, bg, _) => SpaceBackground(styleId: bg, child: child),
          ),
        ),
      ),
      // Android TV remotes send "select" for the OK button; make sure it activates
      // buttons everywhere, like Enter does.
      shortcuts: {
        ...WidgetsApp.defaultShortcuts,
        const SingleActivator(LogicalKeyboardKey.select): const ActivateIntent(),
      },
      home: Selector<AppState, bool>(
        selector: (_, s) => s.client != null,
        builder: (_, connected, _) => connected ? const HomeScreen() : const ProfilesScreen(),
      ),
    );
  }
}

/// Manrope everywhere, every text style 2 points bigger than Material's.
ThemeData buildTheme(ColorScheme scheme) {
  final base = ThemeData(
    colorScheme: scheme,
    fontFamily: 'Manrope',
    scaffoldBackgroundColor: Colors.transparent,
    // Transparent over the background, but solid once content scrolls under
    // it (titles were drawn on top of the rows).
    appBarTheme: AppBarTheme(
      backgroundColor: WidgetStateColor.resolveWith(
        (s) => s.contains(WidgetState.scrolledUnder) ? const Color(0xF00C0D14) : Colors.transparent,
      ),
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
    ),
    navigationRailTheme: NavigationRailThemeData(backgroundColor: Colors.black.withValues(alpha: 0.28)),
    // Lists 2-3 px bigger than Material's defaults, dense ones included.
    listTileTheme: ListTileThemeData(
      // The focus band of rows, rounded like the cards and buttons.
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      titleTextStyle: const TextStyle(fontFamily: 'Manrope', fontSize: 19, fontWeight: FontWeight.w500),
      subtitleTextStyle: const TextStyle(fontFamily: 'Manrope', fontSize: 15, color: Colors.white70),
      leadingAndTrailingTextStyle: const TextStyle(fontFamily: 'Manrope', fontSize: 15, color: Colors.white70),
    ),
    // A focus you can see from the sofa: white ring + light overlay on every
    // kind of button (Material's default focus is a barely visible tint).
    filledButtonTheme: FilledButtonThemeData(style: _focusRing(scheme)),
    outlinedButtonTheme: OutlinedButtonThemeData(style: _focusRing(scheme)),
    textButtonTheme: TextButtonThemeData(style: _focusRing(scheme)),
    iconButtonTheme: IconButtonThemeData(style: _focusRing(scheme)),
    segmentedButtonTheme: SegmentedButtonThemeData(style: _focusRing(scheme)),
    cardTheme: CardThemeData(color: scheme.surfaceContainerHigh.withValues(alpha: 0.72)),
    focusColor: scheme.primary.withValues(alpha: 0.35),
    visualDensity: VisualDensity.standard,
  );
  // The base text themes carry no sizes yet (Flutter adds them later per
  // locale), so take Material 2021 sizes first and then add 2 points.
  TextTheme bigger(TextTheme t) => Typography.englishLike2021.merge(t).apply(fontSizeDelta: 2);
  return base.copyWith(textTheme: bigger(base.textTheme), primaryTextTheme: bigger(base.primaryTextTheme));
}

/// If the focused widget disappears (a list reloads, a dialog closes...), the
/// focus can end up on nothing and the remote stops responding. The next arrow
/// or OK press then puts it back on the first focusable control of the screen.
class FocusRescue extends StatelessWidget {
  final Widget child;
  const FocusRescue({super.key, required this.child});

  static final _keys = {
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
    LogicalKeyboardKey.select,
    LogicalKeyboardKey.enter,
  };

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onKeyEvent: (node, e) {
      if (e is! KeyDownEvent || !_keys.contains(e.logicalKey)) return KeyEventResult.ignored;
      final f = FocusManager.instance.primaryFocus;
      // In a text field ↑/↓ would only move the cursor: with a remote they must
      // leave the field (to the results below, the buttons above...).
      final up = e.logicalKey == LogicalKeyboardKey.arrowUp, down = e.logicalKey == LogicalKeyboardKey.arrowDown;
      if ((up || down) && f != null && f.context?.findAncestorStateOfType<EditableTextState>() != null) {
        final moved = f.focusInDirection(up ? TraversalDirection.up : TraversalDirection.down);
        return moved ? KeyEventResult.handled : KeyEventResult.ignored;
      }
      final lost = f == null || f is FocusScopeNode || !f.canRequestFocus || f.context == null;
      if (!lost) return KeyEventResult.ignored;
      final scope = f is FocusScopeNode ? f : FocusManager.instance.rootScope;
      final target = scope.traversalDescendants.where((n) => n.canRequestFocus && !n.skipTraversal).firstOrNull;
      if (target == null) return KeyEventResult.ignored;
      target.requestFocus();
      return KeyEventResult.handled;
    },
    child: child,
  );
}

/// TVs report a small logical screen (a 1080p Android TV is 960x540 dp), so a
/// layout made for desktop windows comes out huge and the side menu does not
/// fit. Below 1200 dp wide, lay the UI out at 1280 dp and scale it to fill the
/// screen; desktops are left untouched.
class UiScale extends StatelessWidget {
  final Widget child;
  const UiScale({super.key, required this.child});

  static const _target = 1280.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final w = c.maxWidth;
      if (!c.hasBoundedWidth || !c.hasBoundedHeight || w >= 1200 || w <= 0) return child;
      final s = w / _target;
      final h = c.maxHeight / s;
      final mq = MediaQuery.of(context);
      return FittedBox(
        fit: BoxFit.fill,
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: _target,
          height: h,
          child: MediaQuery(
            data: mq.copyWith(
              size: Size(_target, h),
              devicePixelRatio: mq.devicePixelRatio * s,
              padding: mq.padding / s,
              viewPadding: mq.viewPadding / s,
              viewInsets: mq.viewInsets / s,
            ),
            child: child,
          ),
        ),
      );
    },
  );
}

ButtonStyle _focusRing(ColorScheme scheme) => ButtonStyle(
  side: WidgetStateProperty.resolveWith(
    (s) => s.contains(WidgetState.focused) ? const BorderSide(color: Colors.white, width: 3) : null,
  ),
  overlayColor: WidgetStateProperty.resolveWith(
    (s) => s.contains(WidgetState.focused) ? Colors.white.withValues(alpha: 0.18) : null,
  ),
);
