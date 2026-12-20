import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../addons/ratings_service.dart';
import '../../state/app_state.dart';
import '../../state/catalog_index.dart';
import '../../state/channel_numbers.dart';
import '../../state/epg_service.dart';
import '../../core/device.dart';
import '../../state/genre_index.dart';
import '../../state/reminders.dart';
import '../../state/my_list.dart';
import '../../state/watch_history.dart';
import '../../xtream/models.dart';
import '../catalog.dart';
import '../widgets/browse_pane.dart' show cleanCardTitle;
import '../widgets/focusable.dart';
import '../widgets/hero_banner.dart';

/// "Para ti": the start screen. Rows of what is most likely wanted now.
class HomeFeedScreen extends StatefulWidget {
  const HomeFeedScreen({super.key});

  @override
  State<HomeFeedScreen> createState() => _HomeFeedScreenState();
}

class _HomeFeedScreenState extends State<HomeFeedScreen> {
  late Future<(IndexedCatalog<VodItem>, IndexedCatalog<SeriesItem>)> _catalog;
  bool _askedRatings = false;
  bool _askedGenres = false;
  bool _focused = false;

  /// The title focused below, shown big at the top.
  final _hero = ValueNotifier<HeroData?>(null);

  @override
  void dispose() {
    _hero.dispose();
    super.dispose();
  }

  HeroData _movieHero(VodItem m) {
    final ratings = context.read<RatingsService>();
    final genres = context.read<GenreIndex>().movie(m);
    final client = context.read<AppState>().client;
    final info = client?.vodInfo(m);
    final min = context.read<GenreIndex>().minutes(m);
    return HeroData(
      key: 'm:${m.id}',
      title: cleanCardTitle(m.name, m.year),
      meta: [
        if (m.year != null) '${m.year}',
        if (genres != null && genres.isNotEmpty) genres.take(3).join(', '),
        if (min != null) formatRuntime(min),
      ].join(' · '),
      imdb: ratings.cached(vodRatingRequest(m)),
      panelRating: m.rating,
      poster: m.cover,
      loadPlot: info == null ? null : () async => (await info).plot,
      loadBackdrop: info == null ? null : () async => (await info).backdrop,
    );
  }

  HeroData _seriesHero(SeriesItem s) {
    final genres = context.read<GenreIndex>().series(s);
    return HeroData(
      key: 's:${s.id}',
      title: cleanCardTitle(s.name, s.year),
      meta: [if (s.year != null) '${s.year}', if (genres.isNotEmpty) genres.take(3).join(', ')].join(' · '),
      imdb: context.read<RatingsService>().cached(seriesRatingRequest(s)),
      panelRating: s.rating,
      poster: s.cover,
      plot: s.plot,
      backdrop: s.backdrop,
    );
  }

  void _show(HeroData d) {
    if (_hero.value?.key != d.key) _hero.value = d;
  }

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
    final genreIndex = context.watch<GenreIndex>();
    final reminders = context.watch<Reminders>().upcoming;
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
        final rows = <Widget>[];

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
                      onFocusChange: (f) {
                        if (!f) return;
                        final movieId = e.item.id.startsWith('m:') ? int.tryParse(e.item.id.substring(2)) : null;
                        final movie = movieId == null
                            ? null
                            : snap.data?.$1.items.where((m) => m.id == movieId).firstOrNull;
                        _show(
                          movie != null
                              ? _movieHero(movie)
                              : HeroData(
                                  key: 'r:${e.item.id}',
                                  title: e.item.title,
                                  meta: 'Quedan ${formatDuration(e.duration - e.position)}',
                                  poster: e.item.logo,
                                  backdrop: e.item.seriesId == null ? null : e.item.logo,
                                ),
                        );
                      },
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

        if (reminders.isNotEmpty) rows.add(_remindersRow(context, reminders));

        if (later.isNotEmpty) {
          rows.add(
            _Row(
              title: 'Ver luego',
              icon: Icons.bookmark,
              children: [
                for (final s in later)
                  SizedBox(
                    width: 160,
                    child: s.movie != null
                        ? MoviePoster(s.movie!, onFocused: () => _show(_movieHero(s.movie!)))
                        : SeriesPoster(s.series!, onFocused: () => _show(_seriesHero(s.series!))),
                  ),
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
                children: [for (final m in best.take(30)) _moviePoster(m)],
              ),
            );
          }
          rows.addAll(_smartRows(recentMovies, genreIndex));
          final now = DateTime.now();
          final week = recentMovies.where((m) => m.added != null && now.difference(m.added!).inDays < 7).toList();
          rows.add(
            week.length >= 8
                ? _Row(
                    title: 'Esta semana en tu lista · ${week.length >= 300 ? '300+' : week.length}',
                    icon: Icons.new_releases_outlined,
                    children: [for (final m in week.take(40)) _moviePoster(m)],
                  )
                : _Row(
                    title: 'Películas recién añadidas',
                    icon: Icons.new_releases_outlined,
                    children: [for (final m in recentMovies.take(30)) _moviePoster(m)],
                  ),
          );
          if (_hero.value == null && recentMovies.isNotEmpty) {
            final first = best.isNotEmpty ? best.first : recentMovies.first;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && _hero.value == null) _show(_movieHero(first));
            });
          }
          final recentSeries = _recentOnce(series.items, (s) => s.added, 30);
          if (recentSeries.isNotEmpty) {
            rows.add(
              _Row(
                title: 'Series recién actualizadas',
                icon: Icons.video_library_outlined,
                children: [
                  for (final s in recentSeries)
                    SizedBox(
                      width: _posterW,
                      child: SeriesPoster(s, onFocused: () => _show(_seriesHero(s))),
                    ),
                ],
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

        // Phone held upright: a lower banner that scrolls away with the rows
        // (fixed, it took half the screen).
        if (Device.compact(context)) {
          return ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              HeroBanner(
                data: _hero,
                height: 230,
                trailing: Text(app.active?.name ?? '', style: const TextStyle(color: Colors.white54)),
              ),
              ...rows,
            ],
          );
        }
        // The banner stays put; the rows scroll under it.
        return Column(
          children: [
            HeroBanner(
              data: _hero,
              trailing: Text(app.active?.name ?? '', style: const TextStyle(color: Colors.white54)),
            ),
            Expanded(
              child: ListView(padding: const EdgeInsets.only(bottom: 32), children: rows),
            ),
          ],
        );
      },
    );
  }

  /// Programmes with "Recordármelo": channel, title and when. OK: watch it
  /// if it is on, or take the reminder away.
  Widget _remindersRow(BuildContext context, List<Reminder> list) {
    final app = context.read<AppState>();
    String hm(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    String day(DateTime t) {
      final now = DateTime.now();
      final d = DateTime(t.year, t.month, t.day).difference(DateTime(now.year, now.month, now.day)).inDays;
      return d == 0 ? 'Hoy' : (d == 1 ? 'Mañana' : '${t.day}/${t.month}');
    }

    return _Row(
      title: 'Recordatorios',
      icon: Icons.notifications_active_outlined,
      height: 130,
      children: [
        for (final r in list)
          SizedBox(
            width: 300,
            child: FocusableCard(
              onFocusChange: (f) {
                if (f) {
                  _show(
                    HeroData(
                      key: 'rem:${r.key}',
                      title: r.title,
                      meta: '${r.channel.name} · ${day(r.start)} ${hm(r.start)}',
                      poster: r.channel.logo,
                    ),
                  );
                }
              },
              onTap: () {
                if (!r.start.isAfter(DateTime.now())) {
                  openPlayer(context, livePlaylist(app.client!, app.settings, [r.channel]), 0);
                  return;
                }
                showDialog<void>(
                  context: context,
                  builder: (dialog) => AlertDialog(
                    title: Text(r.title),
                    content: Text('${r.channel.name} · ${day(r.start)} ${hm(r.start)}–${hm(r.end)}'),
                    actions: [
                      TextButton(
                        onPressed: () {
                          context.read<Reminders>().remove(r);
                          Navigator.pop(dialog);
                        },
                        child: const Text('Quitar el aviso'),
                      ),
                      FilledButton(
                        autofocus: true,
                        onPressed: () => Navigator.pop(dialog),
                        child: const Text('Cerrar'),
                      ),
                    ],
                  ),
                );
              },
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    SizedBox(
                      width: 64,
                      height: 44,
                      child: NetImage(r.channel.logo, fit: BoxFit.contain, cacheWidth: 128),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            r.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 16),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${day(r.start)} ${hm(r.start)} · ${r.channel.name}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.primary),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// Poster width in the rows: smaller on a phone so two and a half fit.
  double get _posterW => Device.compact(context) ? 118 : 160;

  Widget _moviePoster(VodItem m) => SizedBox(
    width: _posterW,
    child: MoviePoster(m, onFocused: () => _show(_movieHero(m))),
  );

  /// Rows made from the newest films' genres and running times: what suits
  /// the time of day, the most common genres, and short ones.
  List<Widget> _smartRows(List<VodItem> recent, GenreIndex gi) {
    final ratings = context.read<RatingsService>();
    if (!_askedGenres) {
      _askedGenres = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => gi.want(recent.take(200)));
    }
    final pool = recent.take(300).toList();
    double score(VodItem m) => ratings.cached(vodRatingRequest(m)) ?? m.rating ?? 0;
    List<VodItem> of(Set<String> gs) {
      final l = pool.where((m) => gi.movie(m)?.any(gs.contains) ?? false).toList()
        ..sort((a, b) => score(b).compareTo(score(a)));
      return l;
    }

    final out = <Widget>[];
    final used = <String>{};
    final now = DateTime.now();
    final weekend = now.weekday >= DateTime.saturday;
    if (now.hour >= 20 || now.hour < 2) {
      const gs = {'Terror', 'Suspense', 'Misterio'};
      final l = of(gs);
      if (l.length >= 6) {
        used.addAll(gs);
        out.add(
          _Row(
            title: 'Para esta noche: terror y suspense',
            icon: Icons.nightlight_round,
            children: [for (final m in l.take(30)) _moviePoster(m)],
          ),
        );
      }
    } else if (weekend && now.hour >= 9 && now.hour < 16) {
      const gs = {'Familia', 'Animación', 'Infantil'};
      final l = of(gs);
      if (l.length >= 6) {
        used.addAll(gs);
        out.add(
          _Row(
            title: 'En familia',
            icon: Icons.family_restroom,
            children: [for (final m in l.take(30)) _moviePoster(m)],
          ),
        );
      }
    }
    // The three genres most present among the newest titles.
    final counts = <String, int>{};
    for (final m in pool) {
      for (final g in gi.movie(m) ?? const <String>[]) {
        if (!used.contains(g)) counts[g] = (counts[g] ?? 0) + 1;
      }
    }
    final top = counts.keys.toList()..sort((a, b) => counts[b]!.compareTo(counts[a]!));
    for (final g in top.take(3)) {
      final l = of({g});
      if (l.length < 6) continue;
      out.add(
        _Row(
          title: 'Novedades de ${g.toLowerCase()}',
          icon: Icons.local_movies_outlined,
          children: [for (final m in l.take(30)) _moviePoster(m)],
        ),
      );
    }
    final short = pool.where((m) {
      final t = gi.minutes(m);
      return t != null && t <= 90;
    }).toList()..sort((a, b) => score(b).compareTo(score(a)));
    if (short.length >= 6) {
      out.add(
        _Row(
          title: 'De una sentada: menos de 90 minutos',
          icon: Icons.timer_outlined,
          children: [for (final m in short.take(30)) _moviePoster(m)],
        ),
      );
    }
    return out;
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
                        final now = context.watch<EpgService>().nowNext(c.id)?.now;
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
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    // Entering a row: the whole row (its title too) comes into view, at the top
    // under Inicio's banner; scrolling only to the card left the title cut.
    onFocusChange: (has) {
      if (!has || !Device.focusVisible) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) {
          Scrollable.ensureVisible(context, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
        }
      });
    },
    child: _content(context),
  );

  Widget _content(BuildContext context) {
    final compact = Device.compact(context);
    final side = compact ? 16.0 : 28.0;
    // The poster rows (300) shrink with their posters on a phone.
    final h = compact && height == 300 ? 237.0 : height;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(side, compact ? 16 : 22, side, compact ? 6 : 10),
          child: Row(
            children: [
              Icon(icon, size: 22, color: Theme.of(context).colorScheme.primary),
              const SizedBox(width: 10),
              Text(title, style: Theme.of(context).textTheme.titleLarge),
            ],
          ),
        ),
        SizedBox(
          height: h,
          child: FocusTraversalGroup(
            child: ListView.separated(
              padding: EdgeInsets.symmetric(horizontal: side, vertical: 6),
              scrollDirection: Axis.horizontal,
              itemCount: children.length,
              separatorBuilder: (_, _) => SizedBox(width: compact ? 10 : 16),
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
}

/// [HomeFeedScreen]'s selection of the newest titles, for tests.
@visibleForTesting
List<DateTime> recentForTest(List<DateTime> all, int n) => _HomeFeedScreenState._recent(all, (d) => d, n);
