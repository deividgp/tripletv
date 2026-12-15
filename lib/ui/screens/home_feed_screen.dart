import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../addons/ratings_service.dart';
import '../../state/app_state.dart';
import '../../state/catalog_index.dart';
import '../../state/channel_numbers.dart';
import '../../state/epg_service.dart';
import '../../state/my_list.dart';
import '../../state/watch_history.dart';
import '../../xtream/models.dart';
import '../catalog.dart';
import '../widgets/brand.dart';
import '../widgets/focusable.dart';

/// "Para ti": the start screen. Rows of what is most likely wanted now.
class HomeFeedScreen extends StatefulWidget {
  const HomeFeedScreen({super.key});

  @override
  State<HomeFeedScreen> createState() => _HomeFeedScreenState();
}

class _HomeFeedScreenState extends State<HomeFeedScreen> {
  late Future<(IndexedCatalog<VodItem>, IndexedCatalog<SeriesItem>)> _catalog;
  bool _askedRatings = false;
  bool _focused = false;

  /// With no "Seguir viendo" or favourite channels nothing had the initial
  /// focus, and the first arrow landed on whatever card geometry picked: put it
  /// on the first card of the feed once there is one.
  void _ensureFocus() {
    if (_focused || !mounted) return;
    final f = FocusManager.instance.primaryFocus;
    final scope = FocusScope.of(context);
    // Something real on this screen already has it (a card, the side
    // menu…): leave it. Right after connecting it is still on the previous
    // screen's card, which does not count.
    final route = ModalRoute.of(context);
    final fc = f?.context;
    if (f != null && f is! FocusScopeNode && fc != null && fc.mounted && ModalRoute.of(fc) == route) {
      _focused = true;
      return;
    }
    final first = scope.traversalDescendants.where((n) => n.canRequestFocus && !n.skipTraversal).firstOrNull;
    if (first != null) {
      _focused = true;
      first.requestFocus();
    }
  }

  @override
  void initState() {
    super.initState();
    final index = context.read<CatalogIndex>();
    _catalog = _load(index);
  }

  static Future<(IndexedCatalog<VodItem>, IndexedCatalog<SeriesItem>)> _load(CatalogIndex index) async =>
      (await index.movies(), await index.series());

  /// The [n] most recently added, newest first. One pass keeping the best n
  /// (sorting the whole catalogue, tens of thousands of titles, froze the TV
  /// for ~0.8 s), and computed once per catalogue: the feed rebuilds on every
  /// progress save of the player running above it.
  static List<T> _recent<T>(List<T> all, DateTime? Function(T) added, int n) {
    final top = <(int, T)>[]; // ascending by date; top.first is the oldest kept
    for (final e in all) {
      final d = added(e);
      if (d == null) continue;
      final t = d.millisecondsSinceEpoch;
      if (top.length == n && t <= top.first.$1) continue;
      // Insert in order (n is small).
      var i = top.length;
      while (i > 0 && top[i - 1].$1 > t) {
        i--;
      }
      top.insert(i, (t, e));
      if (top.length > n) top.removeAt(0);
    }
    return [for (final x in top.reversed) x.$2];
  }

  final _recentCache = Expando<List<Object?>>();

  List<T> _recentOnce<T>(List<T> all, DateTime? Function(T) added, int n) {
    final cached = _recentCache[all];
    if (cached != null) return cached.cast<T>();
    final r = _recent<T>(all, added, n);
    _recentCache[all] = r;
    return r;
  }

  @override
  Widget build(BuildContext context) {
    final history = context.watch<WatchHistory>();
    final myList = context.watch<MyList>();
    final numbers = context.watch<ChannelNumbers>();
    final ratings = context.watch<RatingsService>();
    final app = context.read<AppState>();

    // One card per series: its most recent episode (entries are newest first).
    // By id and by title: a provider may list the same series twice.
    final seenSeries = <String>{};
    final resume = history.entries
        .where((e) => !e.item.isLive && e.inProgress)
        .where(
          (e) =>
              e.item.seriesId == null ||
              (seenSeries.add('id:${e.item.seriesId}') & seenSeries.add('t:${e.item.content.title.toLowerCase()}')),
        )
        .take(20)
        .toList();
    final later = myList.items(ListKind.later);
    final favChannels = myList.favoriteChannels;
    final numbered = numbers.channels;

    return FutureBuilder(
      future: _catalog,
      builder: (context, snap) {
        // Here, not in build(): the catalogue arriving rebuilds only this part.
        WidgetsBinding.instance.addPostFrameCallback((_) => _ensureFocus());
        final rows = <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 24, 28, 4),
            child: Row(
              children: [
                const Wordmark(height: 40),
                const Spacer(),
                Text(app.active?.name ?? '', style: const TextStyle(color: Colors.white54)),
              ],
            ),
          ),
        ];

        if (resume.isNotEmpty) {
          rows.add(
            _Row(
              title: 'Seguir viendo',
              icon: Icons.play_circle_outline,
              height: 230,
              children: [
                for (final (i, e) in resume.indexed)
                  SizedBox(
                    width: 300,
                    child: FocusableCard(
                      autofocus: i == 0,
                      onTap: () => openPlayer(context, [e.item], 0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                NetImage(e.item.logo, fallback: Icons.movie, cacheWidth: 600),
                                Positioned(
                                  left: 0,
                                  right: 0,
                                  bottom: 0,
                                  child: LinearProgressIndicator(value: e.progress, minHeight: 5),
                                ),
                              ],
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.all(8),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(e.item.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                                Text(
                                  'Quedan ${formatDuration(e.duration - e.position)}'
                                  '${e.item.source == null ? '' : ' · otra fuente'}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 13, color: Colors.white60),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          );
        }

        if (favChannels.isNotEmpty) {
          rows.add(_channelRow(context, 'Canales favoritos', Icons.favorite, favChannels, autofocus: resume.isEmpty));
        }
        if (numbered.isNotEmpty) {
          rows.add(
            _channelRow(
              context,
              'Mis números',
              Icons.pin,
              numbered,
              numberOf: numbers.numberOf,
              autofocus: resume.isEmpty && favChannels.isEmpty,
            ),
          );
        }

        if (later.isNotEmpty) {
          rows.add(
            _Row(
              title: 'Ver luego',
              icon: Icons.bookmark,
              children: [
                for (final s in later)
                  SizedBox(width: 160, child: s.movie != null ? MoviePoster(s.movie!) : SeriesPoster(s.series!)),
              ],
            ),
          );
        }

        final data = snap.data;
        if (data != null) {
          final (movies, series) = data;
          final recentMovies = _recentOnce(movies.items, (m) => m.added, 300);
          if (!_askedRatings && ratings.available) {
            // Ratings of the newest titles, for the "best rated" row (cached for 30 days).
            _askedRatings = true;
            WidgetsBinding.instance.addPostFrameCallback(
              (_) => ratings.prefetch(recentMovies.take(150).map(vodRatingRequest)),
            );
          }
          final best = recentMovies.where((m) => (ratings.cached(vodRatingRequest(m)) ?? 0) >= 7.0).toList()
            ..sort((a, b) => ratings.cached(vodRatingRequest(b))!.compareTo(ratings.cached(vodRatingRequest(a))!));

          if (best.isNotEmpty) {
            rows.add(
              _Row(
                title: 'Mejor valoradas (IMDb ≥ 7) entre las novedades',
                icon: Icons.star,
                children: [for (final m in best.take(30)) SizedBox(width: 160, child: MoviePoster(m))],
              ),
            );
          }
          rows.add(
            _Row(
              title: 'Películas recién añadidas',
              icon: Icons.new_releases_outlined,
              children: [for (final m in recentMovies.take(30)) SizedBox(width: 160, child: MoviePoster(m))],
            ),
          );
          final recentSeries = _recentOnce(series.items, (s) => s.added, 30);
          if (recentSeries.isNotEmpty) {
            rows.add(
              _Row(
                title: 'Series recién actualizadas',
                icon: Icons.video_library_outlined,
                children: [for (final s in recentSeries) SizedBox(width: 160, child: SeriesPoster(s))],
              ),
            );
          }
        } else if (snap.hasError) {
          rows.add(Padding(padding: const EdgeInsets.all(28), child: Text('${snap.error}')));
        } else {
          rows.add(
            const Padding(
              padding: EdgeInsets.all(28),
              child: Row(
                children: [
                  SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                  SizedBox(width: 12),
                  Text('Cargando el catálogo…'),
                ],
              ),
            ),
          );
        }

        return ListView(padding: const EdgeInsets.only(bottom: 32), children: rows);
      },
    );
  }

  Widget _channelRow(
    BuildContext context,
    String title,
    IconData icon,
    List<LiveChannel> channels, {
    int? Function(LiveChannel)? numberOf,
    bool autofocus = false,
  }) {
    final app = context.read<AppState>();
    return _Row(
      title: title,
      icon: icon,
      height: 150,
      children: [
        for (final (i, c) in channels.indexed)
          SizedBox(
            width: 220,
            child: FocusableCard(
              autofocus: autofocus && i == 0,
              onTap: () => openPlayer(context, livePlaylist(app.client!, app.settings, channels), i),
              onLongPress: () => channelMenu(
                context,
                c,
                () => openPlayer(context, livePlaylist(app.client!, app.settings, channels), i),
              ),
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (numberOf?.call(c) != null)
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: Text(
                              '${numberOf!(c)}',
                              style: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                                color: Theme.of(context).colorScheme.primary,
                              ),
                            ),
                          ),
                        Expanded(
                          child: SizedBox(height: 44, child: NetImage(c.logo, fit: BoxFit.contain, cacheWidth: 200)),
                        ),
                      ],
                    ),
                    const Spacer(),
                    Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                    Builder(
                      builder: (context) {
                        final now = c.epgChannelId == null ? null : context.watch<EpgService>().nowNext(c.id)?.now;
                        return Text(
                          now?.title ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13, color: Colors.white60),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _Row extends StatelessWidget {
  final String title;
  final IconData icon;
  final List<Widget> children;
  final double height;
  const _Row({required this.title, required this.icon, required this.children, this.height = 300});

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(28, 22, 28, 10),
        child: Row(
          children: [
            Icon(icon, size: 22, color: Theme.of(context).colorScheme.primary),
            const SizedBox(width: 10),
            Text(title, style: Theme.of(context).textTheme.titleLarge),
          ],
        ),
      ),
      SizedBox(
        height: height,
        child: FocusTraversalGroup(
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 6),
            scrollDirection: Axis.horizontal,
            itemCount: children.length,
            separatorBuilder: (_, _) => const SizedBox(width: 16),
            // → on the last card stays there: the nearest card to the right
            // was in another row, so the focus jumped rows.
            itemBuilder: (_, i) => i < children.length - 1
                ? children[i]
                : Focus(
                    canRequestFocus: false,
                    skipTraversal: true,
                    onKeyEvent: (_, e) => e is! KeyUpEvent && e.logicalKey == LogicalKeyboardKey.arrowRight
                        ? KeyEventResult.handled
                        : KeyEventResult.ignored,
                    child: children[i],
                  ),
          ),
        ),
      ),
    ],
  );
}

/// [HomeFeedScreen]'s selection of the newest titles, for tests.
@visibleForTesting
List<DateTime> recentForTest(List<DateTime> all, int n) => _HomeFeedScreenState._recent(all, (d) => d, n);
