import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../stremio/stremio.dart';
import '../../addons/addon.dart';
import '../../addons/addon_manager.dart';
import '../../core/device.dart';
import '../../core/title_utils.dart';
import '../../state/app_state.dart';
import '../../state/my_list.dart';
import '../../state/watch_history.dart';
import '../../xtream/models.dart';
import '../catalog.dart';
import 'search_screen.dart';
import '../widgets/action_bar.dart';
import '../widgets/catalog_places.dart';
import '../widgets/focusable.dart';
import '../widgets/track_info.dart';
import '../widgets/similar_section.dart';
import '../widgets/tv_actions.dart';

class SeriesDetailScreen extends StatefulWidget {
  final SeriesItem item;
  const SeriesDetailScreen({super.key, required this.item});

  @override
  State<SeriesDetailScreen> createState() => _SeriesDetailScreenState();
}

class _SeriesDetailScreenState extends State<SeriesDetailScreen> {
  late Future<SeriesInfo> _info;
  MediaDetails? _details;
  int? _season;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    _info = context.read<AppState>().client!.seriesInfo(widget.item);
    final addons = context.read<AddonManager>();
    final history = context.read<WatchHistory>();
    _info
        .then((info) async {
          // Start on the season of the last episode watched.
          final last = history.entries.where((e) => e.item.seriesId == widget.item.id).firstOrNull;
          if (last?.item.content.season != null && mounted) setState(() => _season ??= last!.item.content.season);
          if (!addons.hasMetadata) return;
          final clean = cleanTitle(info.name);
          final d = await addons.details(
            series: true,
            title: clean.title,
            year: info.year ?? clean.year,
            tmdbId: info.tmdbId,
            imdbId: info.imdbId,
          );
          if (mounted) setState(() => _details = d);
        })
        .catchError((_) {});
  }

  /// Ver luego, favoritos, buscar en el catálogo.
  Widget _actions() => Builder(
    builder: (context) {
      final list = context.watch<MyList>();
      final key = seriesKey(widget.item);
      SavedItem saved() => SavedItem(key, DateTime.now(), series: widget.item);
      final later = list.contains(ListKind.later, key);
      final fav = list.contains(ListKind.favorites, key);
      // The episode list keeps the first focus.
      return ActionBar(
        autofocus: false,
        actions: [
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
            Icons.manage_search,
            'Buscar en todo el catálogo',
            () => searchEverywhere(context, cleanTitle(widget.item.name).title),
          ),
        ],
      );
    },
  );

  /// Phone: poster and actions side by side, then the seasons as chips.
  List<Widget> _compactHeader(SeriesInfo info, int season, WatchHistory history) => [
    Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(
            width: 110,
            height: 165,
            child: NetImage(info.cover ?? _details?.poster, fallback: Icons.video_library, cacheWidth: 330),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(child: _actions()),
      ],
    ),
    const SizedBox(height: 12),
    SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final s in info.seasons.keys)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                selected: s == season,
                label: Text(
                  '${s == 0 ? 'Especiales' : 'T$s'} · '
                  '${info.seasons[s]!.where((e) => history.isWatched('e:${e.id}')).length}/${info.seasons[s]!.length}',
                ),
                onSelected: (_) => setState(() => _season = s),
              ),
            ),
        ],
      ),
    ),
    const SizedBox(height: 12),
  ];

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.item.name)),
    body: FutureBuilder<SeriesInfo>(
      future: _info,
      builder: (context, snap) {
        if (snap.hasError) return ErrorView('${snap.error}', onRetry: () => setState(_load));
        final info = snap.data;
        if (info == null) return const Center(child: CircularProgressIndicator());
        if (info.seasons.isEmpty) return const Center(child: Text('Esta serie no tiene episodios'));
        return _body(context, info);
      },
    ),
  );

  Widget _body(BuildContext context, SeriesInfo info) {
    final client = context.read<AppState>().client!;
    final history = context.watch<WatchHistory>();
    final season = info.seasons.containsKey(_season) ? _season! : info.seasons.keys.first;
    final eps = info.seasons[season] ?? const <Episode>[];
    final playlist = episodePlaylist(client, widget.item, info, eps, imdbId: _details?.imdbId);
    final plot = (_details?.overview?.isNotEmpty ?? false) ? _details!.overview : info.plot;
    // Focus the first episode not yet watched.
    final firstPending = playlist.indexWhere((p) => !history.isWatched(p.id));

    // A phone held upright: no side column; poster, actions and seasons go
    // at the top of the episode list.
    final compact = Device.compact(context);
    return Padding(
      padding: EdgeInsets.all(compact ? 12 : 24),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!compact)
            SizedBox(
              width: 220,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: AspectRatio(
                      aspectRatio: 2 / 3,
                      child: NetImage(info.cover ?? _details?.poster, fallback: Icons.video_library, cacheWidth: 440),
                    ),
                  ),
                  const SizedBox(height: 12),
                  _actions(),
                  const SizedBox(height: 8),
                  Expanded(
                    child: FocusTraversalGroup(
                      child: ListView(
                        children: [
                          for (final s in info.seasons.keys)
                            ListTile(
                              visualDensity: VisualDensity.compact,
                              selected: s == season,
                              title: Text(s == 0 ? 'Especiales' : 'Temporada $s'),
                              trailing: Text(
                                '${info.seasons[s]!.where((e) => history.isWatched('e:${e.id}')).length}/${info.seasons[s]!.length}',
                                style: const TextStyle(fontSize: 14, color: Colors.white54),
                              ),
                              onTap: () => setState(() => _season = s),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (!compact) const SizedBox(width: 24),
          Expanded(
            child: FocusTraversalGroup(
              child: ListView.builder(
                itemCount: eps.length + 2,
                itemBuilder: (context, i) {
                  if (i == eps.length + 1) {
                    final clean = cleanTitle(info.name);
                    return SimilarSection(
                      key: ValueKey('similar-s${widget.item.id}'),
                      selfId: widget.item.id,
                      query: SimilarQuery(
                        series: true,
                        title: clean.title,
                        year: info.year ?? clean.year,
                        tmdbId: info.tmdbId,
                        imdbId: info.imdbId,
                      ),
                    );
                  }
                  if (i == 0) {
                    // One episode stands for the season: the next to watch.
                    final probe = playlist.isEmpty ? null : playlist[firstPending < 0 ? 0 : firstPending];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (compact) ..._compactHeader(info, season, history),
                          Text(
                            plot ?? '',
                            maxLines: 5,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: compact ? 16 : 20, height: 1.4),
                          ),
                          const SizedBox(height: 12),
                          CatalogPlaces(
                            series: true,
                            id: widget.item.id,
                            name: widget.item.name,
                            year: info.year,
                            categoryId: widget.item.categoryId,
                          ),
                          if (probe != null) ...[
                            const SizedBox(height: 12),
                            TrackInfo(
                              url: probe.url,
                              caption:
                                  'Pistas de ${probe.content.season != null && probe.content.episode != null ? 'S${probe.content.season.toString().padLeft(2, '0')}E${probe.content.episode.toString().padLeft(2, '0')}' : 'este episodio'} (suelen ser las mismas en toda la temporada)',
                            ),
                          ],
                        ],
                      ),
                    );
                  }
                  final e = eps[i - 1];
                  final p = playlist[i - 1];
                  final watched = history.isWatched(p.id);
                  final inProgress = history.isInProgress(p.id);
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: FocusableCard(
                            autofocus: i - 1 == (firstPending < 0 ? 0 : firstPending),
                            focusScale: 1.01,
                            onTap: () => openPlayer(context, playlist, i - 1),
                            onLongPress: () => showActionsMenu(context, '${e.number}. ${e.title}', [
                              MenuAction(
                                Icons.play_arrow,
                                inProgress ? 'Seguir viendo' : 'Reproducir',
                                () => openPlayer(context, playlist, i - 1),
                              ),
                              if (context.read<AddonManager>().hasStreamAddons)
                                MenuAction(Icons.swap_horiz, 'Otras fuentes…', () => playOtherSource(context, p)),
                              MenuAction(
                                watched ? Icons.remove_done : Icons.done_all,
                                watched ? 'Marcar como no visto' : 'Marcar como visto',
                                () => history.markWatched(p, !watched),
                              ),
                              MenuAction(Icons.playlist_add_check, 'Marcar como vistos hasta aquí', () {
                                for (final q in playlist.take(i)) {
                                  history.markWatched(q, true);
                                }
                              }),
                            ]),
                            child: Column(
                              children: [
                                Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Row(
                                    children: [
                                      SizedBox(
                                        width: 48,
                                        child: watched
                                            ? const Icon(Icons.check_circle, color: Colors.green)
                                            : Text('${e.number}', style: const TextStyle(fontSize: 22)),
                                      ),
                                      Expanded(
                                        child: Opacity(
                                          opacity: watched ? 0.55 : 1,
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                '${e.number}. ${e.title}',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                              if (e.plot != null)
                                                Text(
                                                  e.plot!,
                                                  maxLines: 2,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: const TextStyle(color: Colors.white60, fontSize: 14),
                                                ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      if (inProgress)
                                        Text(
                                          'Seguir · ${formatDuration(history.entry(p.id)!.position)}',
                                          style: TextStyle(color: Theme.of(context).colorScheme.primary, fontSize: 14),
                                        )
                                      else if (e.duration != null)
                                        Text(e.duration!, style: const TextStyle(color: Colors.white54)),
                                    ],
                                  ),
                                ),
                                if (inProgress) LinearProgressIndicator(value: history.progress(p.id), minHeight: 3),
                              ],
                            ),
                          ),
                        ),
                        // Mouse only: on the remote it is in the long-press menu. A
                        // focus stop per row, and a ✓ that read as "already seen".
                        ExcludeFocus(
                          child: IconButton(
                            tooltip: watched ? 'Marcar como no visto' : 'Marcar como visto',
                            icon: Icon(
                              watched ? Icons.remove_done : Icons.check_circle_outline,
                              size: 20,
                              color: Colors.white38,
                            ),
                            onPressed: () => history.markWatched(p, !watched),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}
