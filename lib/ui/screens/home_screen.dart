import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../l10n/localizations.dart';

import '../../addons/addon_manager.dart';
import '../../core/tv_home.dart';
import '../../stremio/explore_screen.dart';
import '../../stremio/catalogs.dart';
import '../../state/app_state.dart';
import '../../state/category_pins.dart';
import '../../state/channel_numbers.dart';
import '../../state/content_filter.dart';
import '../../state/epg_service.dart';
import '../../state/my_list.dart';
import '../../xtream/models.dart';
import '../catalog.dart';
import '../widgets/browse_pane.dart';
import '../widgets/focusable.dart';
import '../widgets/update_dialog.dart';
import 'content_filter_screen.dart';
import 'guide_screen.dart';
import 'history_screen.dart';
import 'catalog_browsers.dart';
import 'home_feed_screen.dart';
import 'my_list_screen.dart';
import 'search_screen.dart';
import 'settings_screen.dart';

enum HomeTab { feed, search, live, guide, movies, series, explore, myList, history, settings }

/// The side menu, top to bottom: search first (as on Google TV), then what is
/// used every day; configuration (addons included) lives in Ajustes.
const _destinations = [
  (HomeTab.search, Icons.search),
  (HomeTab.feed, Icons.home_rounded),
  (HomeTab.live, Icons.live_tv),
  (HomeTab.guide, Icons.view_timeline_outlined),
  (HomeTab.movies, Icons.movie),
  (HomeTab.series, Icons.video_library),
  (HomeTab.explore, Icons.explore_outlined),
  (HomeTab.myList, Icons.bookmarks),
  (HomeTab.history, Icons.history),
  (HomeTab.settings, Icons.settings),
];

/// The menu as shown: Explorar only with Stremio catalogs (lib/stremio).
List<(HomeTab, IconData)> _visibleDestinations(bool explore) =>
    _destinations.where((d) => d.$1 != HomeTab.explore || explore).toList();

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  HomeTab _tab = HomeTab.feed;
  List<(HomeTab, IconData)> _dests = _visibleDestinations(false);
  int _railIndex(HomeTab t) => _dests.indexWhere((d) => d.$1 == t);
  DateTime? _lastBack;
  int _voiceRequest = 0;
  String _numBuf = '';
  Timer? _numTimer;
  final _railNode = FocusNode(debugLabel: 'rail', skipTraversal: true, canRequestFocus: false);
  final _contentKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    // Opened from the TV home screen's "Continue watching": that title.
    WidgetsBinding.instance.addPostFrameCallback((_) => TvHome.openInitialLink());
    // New version on GitHub? (at most once a day, a few seconds after start)
    Future.delayed(const Duration(seconds: 4), () {
      if (mounted) checkForUpdatesQuietly(context);
    });
  }

  @override
  void dispose() {
    _numTimer?.cancel();
    _railNode.dispose();
    super.dispose();
  }

  /// Back on the remote: first to the side menu, then to "Inicio", then
  /// press twice to leave.
  void _onBack() {
    final f = FocusManager.instance.primaryFocus;
    if (f != null && !_railNode.descendants.contains(f)) {
      _focusRail();
      return;
    }
    if (_tab != HomeTab.feed) {
      setState(() => _tab = HomeTab.feed);
      return;
    }
    final now = DateTime.now();
    if (_lastBack != null && now.difference(_lastBack!) < const Duration(seconds: 2)) {
      SystemNavigator.pop();
      return;
    }
    _lastBack = now;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(context.l10n.backToExit), duration: const Duration(seconds: 2)));
  }

  // --- channel numbers typed anywhere -----------------------------------------

  static final _digits = {
    for (var i = 0; i <= 9; i++) LogicalKeyboardKey(LogicalKeyboardKey.digit0.keyId + i): i,
    for (var i = 0; i <= 9; i++) LogicalKeyboardKey(LogicalKeyboardKey.numpad0.keyId + i): i,
  };

  /// Arrows between the side menu and the section. The section has its own
  /// focus scope (so its autofocus works) and arrows do not cross scopes by
  /// themselves.
  KeyEventResult? _railKeys(KeyEvent e) {
    final f = FocusManager.instance.primaryFocus;
    if (f == null) return null;
    final inRail = _railNode.descendants.contains(f);
    if (e.logicalKey == LogicalKeyboardKey.arrowLeft && !inRail) {
      if (f.focusInDirection(TraversalDirection.left)) return KeyEventResult.handled;
      return _focusRail() ? KeyEventResult.handled : null;
    }
    if (e.logicalKey == LogicalKeyboardKey.arrowRight && inRail) {
      final ctx = _contentKey.currentContext;
      if (ctx == null) return null;
      final scope = FocusScope.of(ctx);
      final target = scope.focusedChild ?? startFocusIn(scope);
      target?.requestFocus();
      return target == null ? null : KeyEventResult.handled;
    }
    return null;
  }

  /// The side menu's entry for the section shown.
  bool _focusRail() {
    final items = _railNode.traversalDescendants.toList();
    if (items.isEmpty) return false;
    items[_railIndex(_tab).clamp(0, items.length - 1)].requestFocus();
    return true;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    // The remote's search (microphone) key, when it reaches the app: voice search.
    if (e is KeyDownEvent &&
        (e.logicalKey == LogicalKeyboardKey.browserSearch || e.logicalKey == LogicalKeyboardKey.microphoneToggle)) {
      setState(() {
        _tab = HomeTab.search;
        _voiceRequest++;
      });
      return KeyEventResult.handled;
    }
    final rail = _railKeys(e);
    if (rail != null) return rail;
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final d = _digits[e.logicalKey];
    if (d == null) return KeyEventResult.ignored;
    // Not while typing in a text field.
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx != null && ctx.findAncestorStateOfType<EditableTextState>() != null) return KeyEventResult.ignored;
    _numTimer?.cancel();
    setState(() => _numBuf = ('$_numBuf$d').substring(_numBuf.length >= 4 ? 1 : 0));
    _numTimer = Timer(const Duration(milliseconds: 1600), _goToNumber);
    return KeyEventResult.handled;
  }

  Future<void> _goToNumber() async {
    final n = int.tryParse(_numBuf);
    setState(() => _numBuf = '');
    if (n == null) return;
    final app = context.read<AppState>();
    final found = await channelForNumber(context, n);
    if (!mounted) return;
    if (found == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.l10n.channelNumberMissing(n))));
      return;
    }
    final (list, i) = found;
    openPlayer(context, livePlaylist(app.client!, app.settings, list), i);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    _dests = _visibleDestinations(context.watch<AddonManager>().stremioCatalogs.isNotEmpty);
    if (_railIndex(_tab) < 0) _tab = HomeTab.feed; // Explorar switched off while open

    final app = context.watch<AppState>();
    final client = app.client!;
    final myList = context.read<MyList>();
    final numbers = context.read<ChannelNumbers>();
    final filter = context.watch<ContentFilter>();
    final v = filter.version; // reload the lists when filters change
    final pins = context.read<CategoryPins>();
    final epg = context.read<EpgService>();

    final livePinned = [
      PinnedCategory<LiveChannel>(l10n.favoriteChannels, () => myList.favoriteChannels, myList),
      PinnedCategory<LiveChannel>(l10n.myNumbers, () => numbers.channels, numbers),
    ];

    Widget livePane({required bool guide}) {
      final from = guideStart();
      return BrowsePane<LiveChannel>(
        key: ValueKey('${guide ? 'guide' : 'live'}$v'),
        grid: false,
        // The guide lists only what has a programme guide (its own or a twin
        // channel's): the rest is in Directo.
        loadCategories: () async {
          final cats = filter.categories(CatalogKind.live, await client.liveCategories());
          if (!guide) return cats;
          await epg.loadSources();
          if (!epg.sourcesReady) return cats;
          return cats.where((c) => epg.guideCategories.contains(c.id)).toList();
        },
        loadItems: (id) async {
          final items = await filter.itemsAsync(
            CatalogKind.live,
            await client.liveChannels(id),
            (c) => c.name,
            (c) => c.categoryId,
          );
          if (!guide) return items;
          await epg.loadSources();
          return items.where((c) => epg.mayHaveGuide(c.id) != false).toList();
        },
        onManageCategories: guide ? null : () => manageCategories(context, CatalogKind.live, client.liveCategories),
        pins: pins,
        kind: CatalogKind.live,
        onHideCategory: (c) => filter.toggleCategory(CatalogKind.live, c.id, true),
        nameOf: (c) => c.name,
        pinned: livePinned,
        header: guide ? GuideHeader(from: from) : null,
        itemBuilder: (context, ch, all, i) {
          void play() => openPlayer(context, livePlaylist(client, app.settings, all), i);
          return guide ? GuideRow(channel: ch, from: from, onPlay: play) : ChannelTile(channel: ch, onTap: play);
        },
      );
    }

    final Widget body = switch (_tab) {
      // Keyed by the filters: changing them rebuilds the rows (they kept
      // showing what had just been hidden until the app restarted).
      HomeTab.feed => HomeFeedScreen(key: ValueKey('feed$v')),
      HomeTab.search => SearchScreen(key: ValueKey('search$_voiceRequest'), listenOnOpen: _voiceRequest > 0),
      HomeTab.live => livePane(guide: false),
      HomeTab.guide => livePane(guide: true),
      HomeTab.movies => moviesBrowser(context, key: ValueKey('vod$v')),
      HomeTab.explore => ExploreScreen(key: ValueKey('explore$v')),
      HomeTab.series => seriesBrowser(context, key: ValueKey('series$v')),
      HomeTab.myList => const MyListScreen(),
      HomeTab.history => const HistoryScreen(),
      HomeTab.settings => const SettingsScreen(),
    };

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onBack();
      },
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _onKey,
        child: Scaffold(
          body: SafeArea(
            child: Stack(
              children: [
                Row(
                  children: [
                    // Shrinks to fit when the screen is shorter than the menu (it used to
                    // scroll, and on some TVs the last entries showed cut off).
                    LayoutBuilder(
                      builder: (context, c) => FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.topCenter,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(minHeight: c.maxHeight),
                          child: IntrinsicHeight(
                            child: Focus(
                              focusNode: _railNode,
                              child: FocusTraversalGroup(
                                child: Theme(
                                  // The remote's focus (white) must not look like the
                                  // section you are in (accent colour).
                                  data: Theme.of(context).copyWith(
                                    focusColor: Colors.white.withValues(alpha: 0.30),
                                    navigationRailTheme: Theme.of(context).navigationRailTheme.copyWith(
                                      indicatorColor: Theme.of(context).colorScheme.primary.withValues(alpha: 0.28),
                                    ),
                                  ),
                                  child: NavigationRail(
                                    selectedIndex: _railIndex(_tab),
                                    onDestinationSelected: (i) => setState(() => _tab = _dests[i].$1),
                                    labelType: NavigationRailLabelType.all,
                                    minWidth: 84,
                                    // No logo here: Inicio shows it, and 10 entries need the room.
                                    destinations: [
                                      for (final d in _dests)
                                        // Tighter rows: 10 entries fit a 720 p TV screen.
                                        NavigationRailDestination(
                                          icon: Icon(d.$2),
                                          label: Text(switch (d.$1) {
                                            HomeTab.search => l10n.search,
                                            HomeTab.feed => l10n.home,
                                            HomeTab.live => l10n.live,
                                            HomeTab.guide => l10n.guide,
                                            HomeTab.movies => l10n.movies,
                                            HomeTab.series => l10n.series,
                                            HomeTab.explore => l10n.explore,
                                            HomeTab.myList => l10n.myList,
                                            HomeTab.history => l10n.history,
                                            HomeTab.settings => l10n.settings,
                                          }),
                                          padding: const EdgeInsets.symmetric(vertical: 0),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const VerticalDivider(width: 1),
                    // Each section gets a fresh focus scope, so its own autofocus (search field,
                    // selected category, first card...) takes the focus when it opens.
                    Expanded(
                      child: FocusScope(
                        key: ValueKey(_tab),
                        autofocus: true,
                        child: KeyedSubtree(key: _contentKey, child: body),
                      ),
                    ),
                  ],
                ),
                if (_numBuf.isNotEmpty)
                  Positioned(
                    top: 24,
                    right: 24,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
                      decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(10)),
                      child: Text(_numBuf, style: const TextStyle(fontSize: 56, fontWeight: FontWeight.w800)),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
