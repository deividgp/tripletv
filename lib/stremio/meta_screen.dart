import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../addons/addon.dart';
import '../core/device.dart';
import '../addons/addon_manager.dart';
import '../player/play_item.dart';
import '../state/catalog_index.dart';
import '../state/genre_index.dart' show runtimeLabel;
import '../ui/catalog.dart' show openPlayer;
import '../ui/screens/movie_detail_screen.dart';
import '../ui/screens/series_detail_screen.dart';
import '../ui/widgets/focusable.dart';
import '../xtream/models.dart';
import 'catalogs.dart';
import 'stremio.dart';
import 'sources_dialog.dart';

/// A title from a Stremio catalog. If the IPTV list has it, "Ver en tu lista"
/// comes first (the list is the backbone); otherwise, or as an alternative,
/// the stream addons' sources.
class MetaScreen extends StatefulWidget {
  final MetaPreview preview;
  const MetaScreen({super.key, required this.preview});

  @override
  State<MetaScreen> createState() => _MetaScreenState();
}

class _MetaScreenState extends State<MetaScreen> {
  late final Future<MetaDetail?> _detail = context.read<AddonManager>().meta(widget.preview.type, widget.preview.id);
  late final Future<Object?> _inList = _findInList();
  int? _season;

  bool get _series => widget.preview.type == 'series';

  /// The IPTV list's copy (VodItem / SeriesItem), by title and year.
  Future<Object?> _findInList() async {
    final index = context.read<CatalogIndex>();
    final p = widget.preview;
    try {
      return _series
          ? (await index.series()).match(titles: [p.name], year: p.year)
          : (await index.movies()).match(titles: [p.name], year: p.year);
    } catch (_) {
      return null;
    }
  }

  PlayItem _item({MetaVideo? episode}) {
    final p = widget.preview;
    final imdb = p.id.startsWith('tt') ? p.id.split(':').first : null;
    return PlayItem(
      id: 's:${episode?.id ?? p.id}',
      url: '',
      title: episode == null ? p.name : '${p.name} · T${episode.season}E${episode.episode} ${episode.title}',
      logo: episode?.thumbnail ?? p.poster,
      fromSource: true,
      content: ContentInfo(
        kind: episode == null ? ContentKind.movie : ContentKind.episode,
        title: p.name,
        year: p.year,
        imdbId: imdb,
        season: episode?.season,
        episode: episode?.episode,
        episodeTitle: episode?.title,
        streamUrl: '',
      ),
    );
  }

  Future<void> _play(PlayItem item) async {
    final s = await pickSource(context, item);
    if (s == null || !mounted) return;
    await openPlayer(context, [withSource(item, s)], 0);
  }

  void _openInList(Object it) => Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => it is SeriesItem ? SeriesDetailScreen(item: it) : MovieDetailScreen(item: it as VodItem),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final p = widget.preview;
    return Scaffold(
      appBar: AppBar(title: Text(p.name)),
      body: FutureBuilder<MetaDetail?>(
        future: _detail,
        builder: (context, snap) {
          final d = snap.data;
          final waiting = snap.connectionState != ConnectionState.done;
          final compact = Device.compact(context);
          return ListView(
            padding: compact ? const EdgeInsets.fromLTRB(14, 8, 14, 32) : const EdgeInsets.fromLTRB(32, 8, 32, 40),
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: compact ? 110 : 200,
                    child: AspectRatio(
                      aspectRatio: 2 / 3,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: NetImage(p.poster, fallback: Icons.movie, cacheWidth: 400),
                      ),
                    ),
                  ),
                  SizedBox(width: compact ? 14 : 28),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          [
                            if (p.year != null) '${p.year}',
                            if (d?.runtime != null) runtimeLabel(d!.runtime) ?? d.runtime!,
                            if (d != null && d.genres.isNotEmpty) d.genres.take(3).join(', '),
                            if (p.imdbRating != null) 'IMDb ${p.imdbRating!.toStringAsFixed(1)}',
                          ].join(' · '),
                          style: const TextStyle(color: Colors.white70, fontSize: 17),
                        ),
                        const SizedBox(height: 16),
                        FutureBuilder<Object?>(
                          future: _inList,
                          builder: (context, inList) {
                            final it = inList.data;
                            return Wrap(
                              spacing: 12,
                              runSpacing: 12,
                              children: [
                                if (it != null)
                                  FilledButton.icon(
                                    autofocus: true,
                                    onPressed: () => _openInList(it),
                                    icon: const Icon(Icons.live_tv),
                                    label: const Text('Ver en tu lista'),
                                  ),
                                if (!_series && context.read<AddonManager>().hasStreamAddons)
                                  (it == null ? FilledButton.icon : OutlinedButton.icon)(
                                    autofocus: it == null && inList.connectionState == ConnectionState.done,
                                    onPressed: () => _play(_item()),
                                    icon: const Icon(Icons.play_arrow),
                                    label: Text(it == null ? 'Buscar fuentes' : 'Otras fuentes'),
                                  ),
                              ],
                            );
                          },
                        ),
                        const SizedBox(height: 20),
                        if (waiting) const LinearProgressIndicator(),
                        if (d?.description != null)
                          Text(d!.description!, style: const TextStyle(fontSize: 20, height: 1.4)),
                        if (d != null && d.cast.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          Text('Reparto: ${d.cast.take(6).join(', ')}', style: const TextStyle(color: Colors.white60)),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              if (_series && d != null && d.videos.isNotEmpty) ..._episodes(d),
              if (!waiting && d == null)
                const Padding(
                  padding: EdgeInsets.only(top: 24),
                  child: Text('Ningún addon da la ficha de este título.', style: TextStyle(color: Colors.white54)),
                ),
            ],
          );
        },
      ),
    );
  }

  List<Widget> _episodes(MetaDetail d) {
    final seasons = d.seasons;
    final season = _season ?? seasons.firstWhere((s) => s != 0, orElse: () => seasons.first);
    final eps = d.videos.where((v) => v.season == season).toList();
    final scheme = Theme.of(context).colorScheme;
    return [
      const SizedBox(height: 28),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final s in seasons)
            ChoiceChip(
              label: Text(s == 0 ? 'Especiales' : 'Temporada $s'),
              selected: s == season,
              onSelected: (_) => setState(() => _season = s),
            ),
        ],
      ),
      const SizedBox(height: 12),
      for (final (i, e) in eps.indexed)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: FocusableCard(
            autofocus: i == 0 && _season == null,
            focusScale: 1.0,
            onTap: context.read<AddonManager>().hasStreamAddons ? () => _play(_item(episode: e)) : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  SizedBox(
                    width: 40,
                    child: Text(
                      '${e.episode}',
                      style: TextStyle(fontSize: 18, color: scheme.primary, fontWeight: FontWeight.w700),
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          e.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 18),
                        ),
                        if (e.overview != null)
                          Text(
                            e.overview!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white60, fontSize: 14),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
    ];
  }
}
