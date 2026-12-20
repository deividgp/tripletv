import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../stremio/stremio.dart';
import '../../addons/addon.dart';
import '../../addons/addon_manager.dart';
import '../../addons/ratings_service.dart';
import '../../core/title_utils.dart';
import '../../state/app_state.dart';
import '../../state/genre_index.dart' show formatRuntime, runtimeLabel;
import '../../state/my_list.dart';
import '../../state/watch_history.dart';
import '../../xtream/models.dart';
import '../catalog.dart';
import 'search_screen.dart';
import '../widgets/action_bar.dart';
import '../widgets/browse_pane.dart';
import '../widgets/catalog_places.dart';
import '../widgets/focusable.dart';
import '../widgets/track_info.dart';
import '../widgets/similar_section.dart';

class MovieDetailScreen extends StatefulWidget {
  final VodItem item;
  const MovieDetailScreen({super.key, required this.item});

  @override
  State<MovieDetailScreen> createState() => _MovieDetailScreenState();
}

class _MovieDetailScreenState extends State<MovieDetailScreen> {
  late Future<VodInfo> _info;
  MediaDetails? _details;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    _info = context.read<AppState>().client!.vodInfo(widget.item);
    final addons = context.read<AddonManager>();
    _info
        .then((info) async {
          if (!addons.hasMetadata) return;
          final clean = cleanTitle(info.name);
          final d = await addons.details(
            series: false,
            title: clean.title,
            year: info.year ?? clean.year,
            tmdbId: info.tmdbId,
            imdbId: info.imdbId,
          );
          if (mounted) setState(() => _details = d);
        })
        .catchError((_) {});
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.item.name)),
    body: FutureBuilder<VodInfo>(
      future: _info,
      builder: (context, snap) {
        if (snap.hasError) return ErrorView('${snap.error}', onRetry: () => setState(_load));
        final info = snap.data;
        if (info == null) return const Center(child: CircularProgressIndicator());
        return _body(context, info);
      },
    ),
  );

  Widget _body(BuildContext context, VodInfo info) {
    final client = context.read<AppState>().client!;
    final d = _details;
    final item = moviePlayItem(client, info, imdbId: d?.imdbId);
    final history = context.watch<WatchHistory>();
    final ratings = context.watch<RatingsService>();
    final req = vodRatingRequest(widget.item);
    final resume = history.resumePoint(item.id);
    final watched = history.isWatched(item.id);
    final others = ratings.others(req);
    final votes = ratings.votes(req);
    final plot = (d?.overview?.isNotEmpty ?? false) ? d!.overview : info.plot;
    final backdrop = d?.backdrop ?? info.backdrop;

    return Stack(
      fit: StackFit.expand,
      children: [
        if (backdrop != null) Opacity(opacity: 0.18, child: NetImage(backdrop, cacheWidth: 1280)),
        Padding(
          padding: const EdgeInsets.all(32),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  width: 240,
                  height: 360,
                  child: NetImage(info.cover ?? d?.poster, fallback: Icons.movie, cacheWidth: 480),
                ),
              ),
              const SizedBox(width: 32),
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(info.name, style: Theme.of(context).textTheme.headlineMedium),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 16,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          RatingBadge(
                            imdb: ratings.get(req),
                            panel: info.rating,
                            loading: ratings.isPending(req),
                            scale: 1.4,
                          ),
                          if (votes != null) Text('$votes votos', style: const TextStyle(color: Colors.white54)),
                          for (final o in others.entries) Text('${o.key} ${_fmt(o.key, o.value)}'),
                          if ((info.year ?? d?.year) != null) Text('${info.year ?? d?.year}'),
                          if (runtimeLabel(info.duration) case final t?)
                            Text(t)
                          else if (d?.runtimeMinutes case final m? when m > 0)
                            Text(formatRuntime(m)),
                          if (info.genre != null || (d?.genres.isNotEmpty ?? false))
                            Text(info.genre ?? d!.genres.join(', ')),
                          if (watched) const Chip(avatar: Icon(Icons.check, size: 16), label: Text('Vista')),
                        ],
                      ),
                      const SizedBox(height: 24),
                      Builder(
                        builder: (context) {
                          final list = context.watch<MyList>();
                          final key = movieKey(widget.item);
                          SavedItem saved() => SavedItem(key, DateTime.now(), movie: widget.item);
                          final later = list.contains(ListKind.later, key);
                          final fav = list.contains(ListKind.favorites, key);
                          return ActionBar(
                            primary: BarAction(
                              Icons.play_arrow,
                              resume != null ? 'Reanudar (${formatDuration(resume)})' : 'Reproducir',
                              () => openPlayer(context, [item], 0),
                            ),
                            actions: [
                              if (resume != null)
                                BarAction(Icons.replay, 'Desde el principio', () {
                                  history.markWatched(item, false); // forget the position
                                  openPlayer(context, [item], 0);
                                }),
                              if (d?.trailerUrl != null)
                                BarAction(
                                  Icons.smart_display,
                                  'Tráiler',
                                  () => launchUrl(Uri.parse(d!.trailerUrl!), mode: LaunchMode.externalApplication),
                                ),
                              if (context.watch<AddonManager>().hasStreamAddons)
                                BarAction(Icons.swap_horiz, 'Otras fuentes', () => playOtherSource(context, item)),
                              BarAction(
                                later ? Icons.bookmark : Icons.bookmark_border,
                                later ? 'Quitar de "Ver luego"' : 'Ver luego',
                                () => list.toggle(ListKind.later, saved()),
                                color: later ? Colors.amber : null,
                              ),
                              BarAction(
                                fav ? Icons.favorite : Icons.favorite_border,
                                fav ? 'Quitar de favoritos' : 'Favorito',
                                () => list.toggle(ListKind.favorites, saved()),
                                color: fav ? Colors.redAccent : null,
                              ),
                              BarAction(
                                watched ? Icons.remove_done : Icons.done_all,
                                watched ? 'Marcar como no vista' : 'Marcar como vista',
                                () => history.markWatched(item, !watched),
                                color: watched ? Colors.lightGreenAccent : null,
                              ),
                              BarAction(
                                Icons.manage_search,
                                'Buscar este título en todo el catálogo',
                                () => searchEverywhere(context, cleanTitle(info.name).title),
                              ),
                            ],
                          );
                        },
                      ),
                      CatalogPlaces(
                        series: false,
                        id: widget.item.id,
                        name: info.name,
                        year: info.year,
                        categoryId: widget.item.categoryId,
                      ),
                      if (resume != null) ...[
                        const SizedBox(height: 12),
                        SizedBox(width: 360, child: LinearProgressIndicator(value: history.progress(item.id))),
                        if (history.entry(item.id)?.item.source case final s?) ...[
                          const SizedBox(height: 6),
                          Text(
                            'Lo dejaste viéndolo desde otra fuente${s.label.isEmpty ? '' : ': ${s.label}'}',
                            style: const TextStyle(color: Colors.white60),
                          ),
                        ],
                      ],
                      const SizedBox(height: 16),
                      TrackInfo(url: item.url),
                      const SizedBox(height: 16),
                      if (plot != null) Text(plot, style: const TextStyle(fontSize: 20, height: 1.4)),
                      if (info.director != null || d?.director != null) ...[
                        const SizedBox(height: 16),
                        Text(
                          'Dirección: ${info.director ?? d!.director}',
                          style: const TextStyle(color: Colors.white70),
                        ),
                      ],
                      if (info.cast != null || (d?.cast.isNotEmpty ?? false)) ...[
                        const SizedBox(height: 8),
                        Text(
                          'Reparto: ${info.cast ?? d!.cast.join(', ')}',
                          style: const TextStyle(color: Colors.white70),
                        ),
                      ],
                      SimilarSection(
                        key: ValueKey('similar-m${widget.item.id}'),
                        selfId: widget.item.id,
                        query: SimilarQuery(
                          series: false,
                          title: cleanTitle(info.name).title,
                          year: info.year ?? cleanTitle(info.name).year,
                          tmdbId: info.tmdbId,
                          imdbId: info.imdbId,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// MDBList mixes scales: 0-10 (Letterboxd 0-5) and 0-100 (RT, Trakt, TMDB...).
  static String _fmt(String source, double v) {
    if (source == 'Metacritic') return '${v.round()}';
    if (v > 10) return '${v.round()}%';
    return v.toStringAsFixed(1);
  }
}
