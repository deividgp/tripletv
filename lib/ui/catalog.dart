import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../addons/addon.dart';
import '../addons/ratings_service.dart';
import '../core/title_utils.dart';
import '../player/play_item.dart';
import '../player/track_probe.dart';
import '../player/player_screen.dart';
import '../state/app_state.dart';
import '../state/genre_index.dart';
import '../state/catalog_index.dart';
import '../state/channel_numbers.dart';
import '../state/epg_service.dart';
import '../state/my_list.dart';
import '../state/watch_history.dart';
import '../xtream/models.dart';
import '../xtream/xtream_client.dart';
import '../stremio/sources_dialog.dart';
import 'screens/movie_detail_screen.dart';
import 'screens/series_detail_screen.dart';
import 'widgets/browse_pane.dart';
import 'widgets/focusable.dart';
import 'widgets/tv_actions.dart';
import 'widgets/tv_text_field.dart';

// --- play items -------------------------------------------------------------

List<PlayItem> livePlaylist(XtreamClient client, AppSettings s, List<LiveChannel> channels) => [
  for (final c in channels)
    PlayItem(
      id: 'l:${c.id}',
      url: client.liveUrl(c, format: s.liveFormat),
      title: c.name,
      logo: c.logo,
      content: ContentInfo(
        kind: ContentKind.live,
        title: cleanTitle(c.name).title,
        streamUrl: client.liveUrl(c, format: s.liveFormat),
      ),
    ),
];

/// The channel typed on the remote: "Mis números" first, then the provider's
/// own number (the grey one in the list), zapping then within its category.
/// Null when no channel has it.
Future<(List<LiveChannel>, int)?> channelForNumber(BuildContext context, int n) async {
  final numbers = context.read<ChannelNumbers>();
  final mine = numbers.channelFor(n);
  if (mine != null) {
    final list = numbers.channels;
    final i = list.indexWhere((c) => c.id == mine.id);
    if (i >= 0) return (list, i);
  }
  final all = (await context.read<CatalogIndex>().live()).items;
  final ch = all.where((c) => c.number == n).firstOrNull;
  if (ch == null) return null;
  final list = all.where((c) => c.categoryId == ch.categoryId).toList();
  return (list, list.indexWhere((c) => c.id == ch.id));
}

PlayItem moviePlayItem(XtreamClient client, VodInfo info, {String? imdbId}) {
  final url = client.movieUrl(info.streamId, info.extension);
  final clean = cleanTitle(info.name);
  return PlayItem(
    id: 'm:${info.streamId}',
    url: url,
    title: info.name,
    logo: info.cover,
    content: ContentInfo(
      kind: ContentKind.movie,
      title: clean.title,
      year: info.year ?? clean.year,
      tmdbId: info.tmdbId,
      imdbId: info.imdbId ?? imdbId,
      streamUrl: url,
      fileName: '${info.name}.${info.extension}',
    ),
  );
}

List<PlayItem> episodePlaylist(
  XtreamClient client,
  SeriesItem series,
  SeriesInfo info,
  List<Episode> eps, {
  String? imdbId,
}) {
  final clean = cleanTitle(info.name);
  return [
    for (final e in eps)
      PlayItem(
        id: 'e:${e.id}',
        url: client.episodeUrl(e),
        // Panels often put the series name in the episode title already.
        title: e.title.toLowerCase().contains(clean.title.toLowerCase())
            ? e.title
            : '${info.name} · T${e.season}E${e.number} ${e.title}',
        logo: e.image ?? info.cover,
        seriesId: series.id,
        content: ContentInfo(
          kind: ContentKind.episode,
          title: clean.title,
          year: info.year ?? clean.year,
          tmdbId: info.tmdbId,
          imdbId: info.imdbId ?? imdbId,
          season: e.season,
          episode: e.number,
          episodeTitle: e.title,
          streamUrl: client.episodeUrl(e),
          fileName: '${e.title}.${e.extension}',
        ),
      ),
  ];
}

String formatDuration(Duration d) {
  final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
  final mm = m.toString().padLeft(2, '0'), ss = s.toString().padLeft(2, '0');
  return h > 0 ? '$h:$mm:$ss' : '$mm:$ss';
}

/// A lone episode (from "Seguir viendo", the history…) is played within its
/// series, so the next-episode countdown and ⏮/⏭ work. Unchanged when the
/// series cannot be found or loaded.
Future<(List<PlayItem>, int)> _withSeries(BuildContext context, List<PlayItem> playlist, int index) async {
  final item = playlist[index];
  final seriesId = item.seriesId;
  final client = context.read<AppState>().client;
  if (playlist.length != 1 || seriesId == null || client == null) return (playlist, index);
  try {
    final series = (await context.read<CatalogIndex>().series()).items.where((s) => s.id == seriesId).firstOrNull;
    if (series == null) return (playlist, index);
    final info = await client.seriesInfo(series);
    final eps = [for (final season in info.seasons.keys.toList()..sort()) ...info.seasons[season]!];
    final all = episodePlaylist(client, series, info, eps);
    final i = all.indexWhere((p) => p.id == item.id);
    return i < 0 ? (playlist, index) : (all, i);
  } catch (_) {
    return (playlist, index);
  }
}

/// "Otras fuentes" from a detail screen: pick a Stremio source and play it
/// (progress is shared with the list's copy of the title).
Future<void> playOtherSource(BuildContext context, PlayItem item) async {
  final s = await pickSource(context, item);
  if (s == null || !context.mounted) return;
  await openPlayer(context, [withSource(item, s)], 0);
}

/// Opens the player; offers to resume when there is saved progress.
Future<void> openPlayer(BuildContext context, List<PlayItem> playlist, int index) async {
  // A detail screen may be reading the file's tracks: one connection only.
  await TrackProbe.cancel();
  if (!context.mounted) return;
  (playlist, index) = await _withSeries(context, playlist, index);
  if (!context.mounted) return;
  final history = context.read<WatchHistory>();
  final item = playlist[index];
  final resume = history.resumePoint(item.id);
  // Last watched from a Stremio source (and not a source chosen just now):
  // say so, and let the user pick the list or that source.
  final last = item.fromSource && item.listUrl != null ? null : history.entry(item.id)?.item.source;
  if (resume != null && last != null) {
    final r = await resumeFromSource(context, item, resume, last);
    if (r == null || !context.mounted) return;
    playlist = [...playlist]..[index] = r.$1;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PlayerScreen(playlist: playlist, initialIndex: index, startAt: r.$2),
      ),
    );
    return;
  }
  // A title that only came from a Stremio source and has no saved one:
  // choose a source again.
  if (item.fromSource && item.listUrl == null) {
    final s = await pickSource(context, item);
    if (s == null || !context.mounted) return;
    playlist = [...playlist]..[index] = withSource(item, s);
  }
  Duration? start;
  if (resume != null) {
    final choice = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(playlist[index].title, maxLines: 2, overflow: TextOverflow.ellipsis),
        content: Text('Lo dejaste en ${formatDuration(resume)}'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Desde el principio')),
          FilledButton.icon(
            autofocus: true,
            onPressed: () => Navigator.pop(context, true),
            icon: const Icon(Icons.play_arrow),
            label: Text('Reanudar (${formatDuration(resume)})'),
          ),
        ],
      ),
    );
    if (choice == null) return;
    if (choice) start = resume;
  }
  if (!context.mounted) return;
  await Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => PlayerScreen(playlist: playlist, initialIndex: index, startAt: start),
    ),
  );
}

enum _ResumeWith { list, same, other, start }

/// The resume question when the title was last watched from a Stremio
/// source: the item to play (list or source) and where to start.
@visibleForTesting
Future<(PlayItem, Duration?)?> resumeFromSource(
  BuildContext context,
  PlayItem item,
  Duration resume,
  SavedSource last,
) async {
  // Seguir viendo of a title that is not in the list: there is only the source.
  final hasList = !item.fromSource;
  final label = last.label.isEmpty ? 'otra fuente' : last.label;
  final choice = await showDialog<_ResumeWith>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      content: Text(
        'Lo dejaste en ${formatDuration(resume)} viéndolo desde otra fuente:\n$label'
        '${hasList ? '\n\nPuedes seguir con ella o volver a tu lista IPTV.' : ''}',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, _ResumeWith.start), child: const Text('Desde el principio')),
        TextButton(onPressed: () => Navigator.pop(context, _ResumeWith.other), child: const Text('Elegir otra fuente')),
        if (hasList)
          OutlinedButton.icon(
            onPressed: () => Navigator.pop(context, _ResumeWith.list),
            icon: const Icon(Icons.list),
            label: const Text('Reanudar en la lista IPTV'),
          ),
        FilledButton.icon(
          autofocus: true,
          onPressed: () => Navigator.pop(context, _ResumeWith.same),
          icon: const Icon(Icons.play_arrow),
          label: Text('Reanudar con la misma fuente (${formatDuration(resume)})'),
        ),
      ],
    ),
  );
  if (choice == null || !context.mounted) return null;
  switch (choice) {
    case _ResumeWith.same:
      return (withSaved(item, last), resume);
    case _ResumeWith.list:
      return (item, resume);
    case _ResumeWith.other || _ResumeWith.start:
      if (choice == _ResumeWith.start && hasList) return (item, null);
      final s = await pickSource(context, item);
      if (s == null) return null;
      return (withSource(item, s), choice == _ResumeWith.start ? null : resume);
  }
}

// --- ratings & sorting ------------------------------------------------------

RatingRequest vodRatingRequest(VodItem v) {
  final c = cleanTitle(v.name);
  return RatingRequest(series: false, title: c.title, year: v.year ?? c.year, tmdbId: v.tmdbId);
}

RatingRequest seriesRatingRequest(SeriesItem s) {
  final c = cleanTitle(s.name);
  return RatingRequest(series: true, title: c.title, year: s.year ?? c.year, tmdbId: s.tmdbId);
}

/// Orders offered for movies and series. Unknown values always go last.
List<SortOption<T>> catalogSorts<T>({
  required RatingsService ratings,
  required RatingRequest Function(T) request,
  required String Function(T) name,
  required DateTime? Function(T) added,
  required int? Function(T) year,
  required double? Function(T) panelRating,
}) {
  int desc<V extends Comparable>(V? a, V? b) {
    if (a == null && b == null) return 0;
    if (a == null) return 1;
    if (b == null) return -1;
    return b.compareTo(a);
  }

  int byImdb(T a, T b) {
    final r = desc(ratings.cached(request(a)), ratings.cached(request(b)));
    return r != 0 ? r : desc(panelRating(a), panelRating(b));
  }

  // Ask for the ratings of what is listed (capped to spare the daily quota).
  void prefetch(List<T> items) => ratings.prefetch(items.take(400).map(request));

  return [
    const SortOption('Por defecto'),
    SortOption('Nota IMDb', compare: byImdb, prepare: prefetch),
    SortOption(
      'Año de estreno + nota IMDb',
      compare: (a, b) {
        final y = desc(year(a), year(b));
        return y != 0 ? y : byImdb(a, b);
      },
      prepare: prefetch,
    ),
    SortOption('Añadidas recientemente', compare: (a, b) => desc(added(a), added(b))),
    SortOption('Año de estreno', compare: (a, b) => desc(year(a), year(b))),
    // One heading per year, the best rated first within it.
    SortOption(
      'Agrupadas por año',
      compare: (a, b) {
        final y = desc(year(a), year(b));
        return y != 0 ? y : byImdb(a, b);
      },
      prepare: prefetch,
      section: (t) => year(t)?.toString() ?? 'Sin año',
    ),
    SortOption('Nombre (A-Z)', compare: (a, b) => name(a).toLowerCase().compareTo(name(b).toLowerCase())),
  ];
}

// --- cards ------------------------------------------------------------------

class MoviePoster extends StatelessWidget {
  final VodItem item;

  /// The category it belongs to, shown under the year (search results).
  final String? section;
  final bool autofocus;
  final VoidCallback? onFocused;
  const MoviePoster(this.item, {super.key, this.section, this.autofocus = false, this.onFocused});

  @override
  Widget build(BuildContext context) {
    final ratings = context.watch<RatingsService>();
    final history = context.watch<WatchHistory>();
    final list = context.watch<MyList>();
    final req = vodRatingRequest(item);
    final id = 'm:${item.id}';
    final client = context.read<AppState>().client;
    return PosterCard(
      genres: context.watch<GenreIndex>().movie(item),
      onFocused: onFocused,
      loadPlot: client == null ? null : () async => (await client.vodInfo(item)).plot,
      minutes: context.read<GenreIndex>().minutes(item),
      loadMinutes: client == null ? null : () async => parseRuntime((await client.vodInfo(item)).duration),
      title: item.name,
      image: item.cover,
      year: item.year,
      imdb: ratings.get(req),
      loadingRating: ratings.isPending(req),
      panelRating: item.rating,
      watched: history.isWatched(id),
      progress: history.isInProgress(id) ? history.progress(id) : null,
      later: list.contains(ListKind.later, id),
      favorite: list.contains(ListKind.favorites, id),
      onLongPress: () => movieMenu(context, item),
      section: section,
      autofocus: autofocus,
      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => MovieDetailScreen(item: item))),
    );
  }
}

class SeriesPoster extends StatelessWidget {
  final SeriesItem item;
  final String? section;
  final bool autofocus;
  final VoidCallback? onFocused;
  const SeriesPoster(this.item, {super.key, this.section, this.autofocus = false, this.onFocused});

  @override
  Widget build(BuildContext context) {
    final ratings = context.watch<RatingsService>();
    final state = context.watch<WatchHistory>().seriesState(item.id);
    final list = context.watch<MyList>();
    final req = seriesRatingRequest(item);
    return PosterCard(
      genres: context.read<GenreIndex>().series(item),
      onFocused: onFocused,
      plot: item.plot ?? '',
      title: item.name,
      image: item.cover,
      year: item.year,
      imdb: ratings.get(req),
      loadingRating: ratings.isPending(req),
      panelRating: item.rating,
      statusLabel: state.started ? (state.watchedEpisodes > 0 ? '${state.watchedEpisodes} vistos' : 'Empezada') : null,
      later: list.contains(ListKind.later, seriesKey(item)),
      favorite: list.contains(ListKind.favorites, seriesKey(item)),
      onLongPress: () => seriesMenu(context, item),
      section: section,
      autofocus: autofocus,
      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SeriesDetailScreen(item: item))),
    );
  }
}

class ChannelTile extends StatelessWidget {
  final LiveChannel channel;
  final VoidCallback onTap;

  /// The category it belongs to (search results).
  final String? section;
  const ChannelTile({super.key, required this.channel, required this.onTap, this.section});

  @override
  Widget build(BuildContext context) {
    final list = context.watch<MyList>();
    final numbers = context.watch<ChannelNumbers>();
    final fav = list.contains(ListKind.favorites, channelKey(channel));
    final myNumber = numbers.numberOf(channel);
    return SizedBox(
      height: 58,
      child: Row(
        children: [
          Expanded(
            child: FocusableCard(
              focusScale: 1.01,
              onTap: onTap,
              onLongPress: () => channelMenu(context, channel, onTap),
              child: Row(
                children: [
                  SizedBox(
                    width: 56,
                    child: myNumber != null
                        ? Text(
                            '$myNumber',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.primary,
                              fontSize: 19,
                              fontWeight: FontWeight.w800,
                            ),
                          )
                        : Text(
                            channel.number?.toString() ?? '',
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white54, fontSize: 16),
                          ),
                  ),
                  SizedBox(width: 60, height: 38, child: NetImage(channel.logo, fit: BoxFit.contain, cacheWidth: 120)),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          channel.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 19),
                        ),
                        // Its own guide or a twin channel's (EpgService decides; no request
                        // for channels that have neither).
                        _NowLine(streamId: channel.id),
                      ],
                    ),
                  ),
                  _GuideBadge(streamId: channel.id),
                  if (section != null)
                    Padding(
                      padding: const EdgeInsets.only(left: 12, right: 12),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 260),
                        child: Text(
                          section!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 14, color: Theme.of(context).colorScheme.primary),
                        ),
                      ),
                    ),
                  if (fav)
                    const Padding(
                      padding: EdgeInsets.only(right: 12),
                      child: Icon(Icons.favorite, color: Colors.redAccent, size: 18),
                    ),
                ],
              ),
            ),
          ),
          // Mouse only (long press on the remote), see BrowsePane.
          ExcludeFocus(
            child: IconButton(
              tooltip: fav ? 'Quitar de favoritos' : 'Añadir a favoritos',
              icon: Icon(fav ? Icons.favorite : Icons.favorite_border, color: fav ? Colors.redAccent : null),
              onPressed: () =>
                  list.toggle(ListKind.favorites, SavedItem(channelKey(channel), DateTime.now(), channel: channel)),
            ),
          ),
        ],
      ),
    );
  }
}

/// "GUÍA" on channels whose programme guide arrived, so they can be told
/// apart at a glance from the ones without.
class _GuideBadge extends StatelessWidget {
  final int streamId;
  const _GuideBadge({required this.streamId});

  @override
  Widget build(BuildContext context) {
    if (context.watch<EpgService>().hasGuide(streamId) != true) return const SizedBox.shrink();
    final accent = Theme.of(context).colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.only(left: 12, right: 8),
      child: Tooltip(
        message: 'Tiene guía de programación',
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(
            border: Border.all(color: accent.withValues(alpha: 0.7)),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.view_timeline_outlined, size: 14, color: accent),
              const SizedBox(width: 4),
              Text(
                'GUÍA',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: accent, letterSpacing: 0.6),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Programa actual" with a small progress bar, from the guide.
class _NowLine extends StatelessWidget {
  final int streamId;
  const _NowLine({required this.streamId});

  @override
  Widget build(BuildContext context) {
    final now = context.watch<EpgService>().nowNext(streamId)?.now;
    if (now == null) return const SizedBox.shrink();
    return Row(
      children: [
        SizedBox(width: 48, child: LinearProgressIndicator(value: now.progressAt(DateTime.now()), minHeight: 3)),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            now.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 14, color: Colors.white60),
          ),
        ),
      ],
    );
  }
}

void channelMenu(BuildContext context, LiveChannel channel, VoidCallback play) {
  final list = context.read<MyList>();
  final numbers = context.read<ChannelNumbers>();
  final fav = list.contains(ListKind.favorites, channelKey(channel));
  final n = numbers.numberOf(channel);
  showActionsMenu(context, channel.name, [
    MenuAction(Icons.play_arrow, 'Ver', play),
    MenuAction(
      fav ? Icons.heart_broken : Icons.favorite,
      fav ? 'Quitar de favoritos' : 'Añadir a favoritos',
      () => list.toggle(ListKind.favorites, SavedItem(channelKey(channel), DateTime.now(), channel: channel)),
    ),
    MenuAction(
      Icons.pin,
      n == null ? 'Asignar número…' : 'Cambiar número ($n)…',
      () => assignChannelNumber(context, channel),
    ),
    if (n != null) MenuAction(Icons.backspace_outlined, 'Quitar el número $n', () => numbers.removeChannel(channel)),
  ]);
}

/// Number picker that works with a remote without digits: ±1 / ±10 buttons,
/// or typing it with a keyboard / remote that has digits.
Future<void> assignChannelNumber(BuildContext context, LiveChannel channel) async {
  final numbers = context.read<ChannelNumbers>();
  var value = numbers.numberOf(channel) ?? numbers.firstFree;
  final ctrl = TextEditingController(text: '$value');
  final result = await showDialog<int>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        void set(int v) => setState(() {
          value = v.clamp(1, 9999);
          ctrl.text = '$value';
        });
        final taken = numbers.channelFor(value);
        return AlertDialog(
          title: Text('Número para ${channel.name}', maxLines: 2, overflow: TextOverflow.ellipsis),
          content: SizedBox(
            width: 460,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    OutlinedButton(onPressed: () => set(value - 10), child: const Text('−10')),
                    const SizedBox(width: 8),
                    OutlinedButton(onPressed: () => set(value - 1), child: const Text('−1')),
                    const SizedBox(width: 16),
                    SizedBox(
                      width: 120,
                      child: TvTextField(
                        controller: ctrl,
                        textAlign: TextAlign.center,
                        keyboardType: TextInputType.number,
                        style: const TextStyle(fontSize: 40, fontWeight: FontWeight.w800),
                        onChanged: (t) => setState(() => value = (int.tryParse(t) ?? value).clamp(1, 9999)),
                      ),
                    ),
                    const SizedBox(width: 16),
                    OutlinedButton(autofocus: true, onPressed: () => set(value + 1), child: const Text('+1')),
                    const SizedBox(width: 8),
                    OutlinedButton(onPressed: () => set(value + 10), child: const Text('+10')),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  taken == null || taken.id == channel.id ? 'Libre' : 'Ahora es de ${taken.name}: pasará a este canal',
                  style: TextStyle(
                    color: taken == null || taken.id == channel.id ? Colors.white60 : Colors.orangeAccent,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.pop(context, value), child: const Text('Asignar')),
          ],
        );
      },
    ),
  );
  if (result != null) await numbers.assign(result, channel);
}

/// "Ver luego" and "Favoritos" toggles for detail screens.
// --- long-press menus -----------------------------------------------------------

void movieMenu(BuildContext context, VodItem item) {
  final list = context.read<MyList>();
  final history = context.read<WatchHistory>();
  final client = context.read<AppState>().client!;
  final id = movieKey(item);
  final later = list.contains(ListKind.later, id);
  final fav = list.contains(ListKind.favorites, id);
  final watched = history.isWatched(id);
  SavedItem saved() => SavedItem(id, DateTime.now(), movie: item);
  final play = moviePlayItem(
    client,
    VodInfo(streamId: item.id, name: item.name, extension: item.extension ?? 'mp4', tmdbId: item.tmdbId),
  );
  showActionsMenu(context, item.name, [
    MenuAction(
      Icons.info_outline,
      'Ver ficha',
      () => Navigator.push(context, MaterialPageRoute(builder: (_) => MovieDetailScreen(item: item))),
    ),
    MenuAction(
      later ? Icons.bookmark_remove : Icons.bookmark_add,
      later ? 'Quitar de "Ver luego"' : 'Ver luego',
      () => list.toggle(ListKind.later, saved()),
    ),
    MenuAction(
      fav ? Icons.heart_broken : Icons.favorite,
      fav ? 'Quitar de favoritos' : 'Añadir a favoritos',
      () => list.toggle(ListKind.favorites, saved()),
    ),
    MenuAction(
      watched ? Icons.remove_done : Icons.done_all,
      watched ? 'Marcar como no vista' : 'Marcar como vista',
      () => history.markWatched(play, !watched),
    ),
  ]);
}

void seriesMenu(BuildContext context, SeriesItem item) {
  final list = context.read<MyList>();
  final id = seriesKey(item);
  final later = list.contains(ListKind.later, id);
  final fav = list.contains(ListKind.favorites, id);
  SavedItem saved() => SavedItem(id, DateTime.now(), series: item);
  showActionsMenu(context, item.name, [
    MenuAction(
      Icons.info_outline,
      'Ver ficha',
      () => Navigator.push(context, MaterialPageRoute(builder: (_) => SeriesDetailScreen(item: item))),
    ),
    MenuAction(
      later ? Icons.bookmark_remove : Icons.bookmark_add,
      later ? 'Quitar de "Ver luego"' : 'Ver luego',
      () => list.toggle(ListKind.later, saved()),
    ),
    MenuAction(
      fav ? Icons.heart_broken : Icons.favorite,
      fav ? 'Quitar de favoritos' : 'Añadir a favoritos',
      () => list.toggle(ListKind.favorites, saved()),
    ),
  ]);
}
