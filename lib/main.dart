import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'addons/addon_manager.dart';
import 'addons/ratings_service.dart';
import 'core/crash_report.dart';
import 'core/desktop_window.dart';
import 'core/perf_log.dart';
import 'core/tv_home.dart';
import 'core/vpn.dart';
import 'state/app_state.dart';
import 'state/catalog_index.dart';
import 'state/category_pins.dart';
import 'state/channel_numbers.dart';
import 'state/epg_service.dart';
import 'state/genre_index.dart';
import 'state/progress_sync.dart';
import 'state/reminders.dart';
import 'ui/reminder_notice.dart';
import 'state/content_filter.dart';
import 'state/my_list.dart';
import 'state/watch_history.dart';
import 'ui/screens/home_screen.dart';
import 'ui/screens/profiles_screen.dart';
import 'ui/screens/report_screen.dart';
import 'core/device.dart';
import 'ui/widgets/brand.dart';
import 'ui/widgets/focusable.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  CrashReport.install();
  PerfLog.start();
  // A TV is driven by the remote: always show where the focus is. Flutter's
  // automatic mode stays in "touch" on Android, which hides the focus of list
  // rows (ListTile, switches, checkboxes): only buttons showed it.
  await Device.init();
  if (Device.isTv) FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
  DesktopWindow.setTitle(kAppName);

  final prefs = await SharedPreferences.getInstance();
  final app = AppState(prefs)..load();
  AddonManager? addons;
  // What an error report must never show.
  CrashReport.secrets = () => [
    for (final p in app.profiles) ...[p.username, p.password, for (final b in p.bases) Uri.tryParse(b)?.host ?? b],
    ...?addons?.secrets(),
  ];
  // The last run crashed: offer the report before anything else starts, so it
  // shows even when the app dies while starting (e.g. in the video player).
  final crash = await CrashReport.pendingCrash();
  if (crash != null) await _showCrash(crash, app);
  MediaKit.ensureInitialized();
  // The app's WireGuard tunnel follows the VPN setting.
  Vpn.instance.init(prefs, app.settings.vpnMode);
  app.addListener(() {
    if (app.settings.vpnMode != Vpn.instance.mode) Vpn.instance.setMode(app.settings.vpnMode);
  });
  addons = AddonManager(prefs, () => app.settings.userAgent);
  await addons.load();
  final ratings = RatingsService(addons);
  await ratings.load();
  final history = WatchHistory();
  await history.load();
  TvHome.start(history);
  final progressSync = ProgressSync(prefs, history, () => app.settings.userAgent);
  final myList = MyList();
  await myList.load();
  final filter = ContentFilter(prefs);
  final catalogIndex = CatalogIndex(app, filter);
  final pins = CategoryPins(prefs);
  final numbers = ChannelNumbers(prefs);
  final epg = EpgService(app);
  final genres = GenreIndex(app);
  final reminders = Reminders(prefs)..onDue = showReminderNotice;
  // History and lists are kept per Xtream list.
  app.addListener(() {
    history.setProfile(app.active?.id);
    myList.setProfile(app.active?.id);
    filter.setProfile(app.active?.id);
    pins.setProfile(app.active?.id);
    numbers.setProfile(app.active?.id);
    reminders.setProfile(app.active?.id);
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
        ChangeNotifierProvider.value(value: genres),
        ChangeNotifierProvider.value(value: reminders),
        ChangeNotifierProvider.value(value: progressSync),
      ],
      child: const TripleTvApp(),
    ),
  );
}

/// The report of the last crash, alone, until it is closed.
Future<void> _showCrash(Report crash, AppState app) async {
  final closed = Completer<void>();
  final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF00B4D8), brightness: Brightness.dark);
  runApp(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildTheme(scheme),
      shortcuts: {
        ...WidgetsApp.defaultShortcuts,
        const SingleActivator(LogicalKeyboardKey.select): const ActivateIntent(),
      },
      builder: (context, child) => UiScale(
        margin: Device.touch ? 0 : app.settings.screenMargin / 100,
        child: SpaceBackground(styleId: app.settings.background, child: child),
      ),
      home: ReportScreen(
        report: crash,
        closeLabel: 'Continuar',
        onClose: () {
          if (!closed.isCompleted) closed.complete();
        },
      ),
    ),
  );
  await closed.future;
  await CrashReport.markSeen(crash);
}

class TripleTvApp extends StatelessWidget {
  const TripleTvApp({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF00B4D8), brightness: Brightness.dark);
    return MaterialApp(
      navigatorKey: TvHome.navigatorKey,
      title: kAppName,
      debugShowCheckedModeBanner: false,
      theme: buildTheme(scheme),
      // Space background behind every screen (the player paints its own black).
      builder: (context, child) => Selector<AppState, int>(
        selector: (_, s) => s.settings.screenMargin,
        builder: (_, margin, _) => UiScale(
          margin: Device.touch ? 0 : margin / 100,
          child: FocusRescue(
            child: Selector<AppState, String>(
              selector: (_, s) => s.settings.background,
              builder: (_, bg, _) => SpaceBackground(styleId: bg, child: child),
            ),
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
class FocusRescue extends StatefulWidget {
  final Widget child;
  const FocusRescue({super.key, required this.child});

  @override
  State<FocusRescue> createState() => _FocusRescueState();
}

class _FocusRescueState extends State<FocusRescue> {
  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_onFocusChange);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_onFocusChange);
    super.dispose();
  }

  /// Moving up a list, Flutter scrolls just enough to show the focused row, so
  /// a title or header above the first row never came back into view. When
  /// the focused item fits on screen with the list at its very top, go to
  /// the top, header included.
  void _onFocusChange() {
    if (!Device.focusVisible) return;
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!ctx.mounted) return;
      final scrollable = Scrollable.maybeOf(ctx, axis: Axis.vertical);
      final ro = ctx.findRenderObject();
      if (scrollable == null || ro == null || !ro.attached) return;
      final pos = scrollable.position;
      if (!pos.hasPixels || pos.pixels <= pos.minScrollExtent + 0.5) return;
      // The vertical one (a card in a horizontal row sits in two viewports).
      var viewport = RenderAbstractViewport.maybeOf(ro);
      while (viewport is RenderViewportBase && viewport.axis != Axis.vertical) {
        viewport = RenderAbstractViewport.maybeOf(viewport.parent);
      }
      if (viewport == null) return;
      // The scroll offset that puts the item at the bottom edge: at or below
      // the start, it is fully visible with the list at the top.
      final atBottom = viewport.getOffsetToReveal(ro, 1.0).offset;
      if (atBottom > pos.minScrollExtent + 1) return;
      pos.animateTo(pos.minScrollExtent, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
    });
  }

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
      final target = startFocusIn(scope);
      if (target == null) return KeyEventResult.ignored;
      target.requestFocus();
      return KeyEventResult.handled;
    },
    child: widget.child,
  );
}

/// TVs report all kinds of logical screens: a 1080p Shield is 960x540 dp,
/// other TVs 1280x720 or even 1920x1080 (density 1), where everything came
/// out tiny. On Android the UI is always laid out 1280 dp wide and scaled to
/// fill the screen, so it looks the same on every TV. Desktops are scaled
/// only below 1200 dp (a small window).
///
/// [margin] shrinks the whole picture by that share on every side, for TVs
/// that crop the edges (overscan).
class UiScale extends StatelessWidget {
  final Widget child;
  final double margin;
  const UiScale({super.key, required this.child, this.margin = 0});

  static const _target = 1280.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      if (!c.hasBoundedWidth || !c.hasBoundedHeight || c.maxWidth <= 0 || c.maxHeight <= 0) return child;
      final mx = c.maxWidth * margin, my = c.maxHeight * margin;
      final w = c.maxWidth - 2 * mx, fullH = c.maxHeight - 2 * my;
      // Phones and tablets keep their own size: their layouts adapt instead.
      final scaled = Device.touch ? false : (Platform.isAndroid ? (w - _target).abs() > 1 : w < 1200);
      final mq = MediaQuery.of(context);
      Widget out = child;
      if (scaled) {
        final s = w / _target;
        final h = fullH / s;
        out = FittedBox(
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
      } else if (margin > 0) {
        out = MediaQuery(
          data: mq.copyWith(size: Size(w, fullH)),
          child: child,
        );
      }
      if (margin <= 0) return out;
      return ColoredBox(
        color: Colors.black,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: mx, vertical: my),
          child: out,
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
