import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/device.dart';
import '../../addons/addon_manager.dart';
import '../../core/voice.dart';
import '../../state/app_state.dart';
import '../../state/content_filter.dart';
import '../../stremio/catalogs.dart';
import '../../stremio/meta_screen.dart';
import '../../stremio/stremio.dart';
import '../../state/catalog_index.dart';
import '../../xtream/models.dart';
import '../catalog.dart';
import '../widgets/browse_pane.dart' show PosterCard;
import '../widgets/tv_text_field.dart';

/// [sources]: titles from Cinemeta (Stremio's catalogue) for the stream
/// addons (Torrentio…), outside the IPTV list. Only with one installed.
enum SearchScope { all, live, movies, series, sources }

/// Search over the whole list or one catalogue.
/// The search, opened with [query] already typed (from a detail screen).
Future<void> searchEverywhere(BuildContext context, String query) => Navigator.push(
  context,
  MaterialPageRoute(
    builder: (_) => Scaffold(
      appBar: AppBar(title: Text('Buscar «$query»')),
      body: SearchScreen(initialQuery: query),
    ),
  ),
);

class SearchScreen extends StatefulWidget {
  /// Typed in from the start; the first result gets the focus.
  final String? initialQuery;

  /// Starts listening right away (the remote's search/microphone key).
  final bool listenOnOpen;
  const SearchScreen({super.key, this.initialQuery, this.listenOnOpen = false});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  static const _limit = 120;

  final _query = TextEditingController();
  SearchScope _scope = SearchScope.all;
  Timer? _debounce;
  bool _loading = false;
  String? _error;
  List<LiveChannel> _live = [];
  List<VodItem> _movies = [];
  List<SeriesItem> _series = [];
  List<MetaPreview> _metas = [];

  /// Category id → name per catalogue, to say where each result comes from.
  Map<String, String> _liveCats = const {}, _movieCats = const {}, _seriesCats = const {};

  Future<void> _loadCategories() async {
    final c = context.read<AppState>().client;
    if (c == null) return;
    Map<String, String> m(List<Category> l) => {for (final x in l) x.id: x.name};
    try {
      final r = await Future.wait([c.liveCategories(), c.vodCategories(), c.seriesCategories()]);
      if (!mounted) return;
      setState(() {
        _liveCats = m(r[0]);
        _movieCats = m(r[1]);
        _seriesCats = m(r[2]);
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  void _schedule() {
    _debounce?.cancel();
    // The sources search goes to the internet: wait for a pause in the typing.
    _debounce = Timer(Duration(milliseconds: _scope == SearchScope.sources ? 600 : 200), _run);
  }

  bool _voice = false;

  /// Speak instead of typing: what is recognised is searched at once.
  Future<void> _listen() async {
    final t = await Voice.listen();
    if (t == null || !mounted) return;
    _query.text = t;
    _query.selection = TextSelection.collapsed(offset: t.length);
    _run();
  }

  @override
  void initState() {
    super.initState();
    Voice.available().then((v) {
      if (!mounted) return;
      setState(() => _voice = v);
      if (v && widget.listenOnOpen) _listen();
    });
    // Build the indexes while the user types the first letters.
    context.read<CatalogIndex>().warm();
    _loadCategories();
    if (widget.initialQuery case final q?) {
      _query.text = q;
      _run();
    }
  }

  Future<void> _run() async {
    final q = _query.text.trim();
    if (q.length < 2) {
      setState(() {
        _live = [];
        _movies = [];
        _series = [];
        _metas = [];
      });
      return;
    }
    if (_scope == SearchScope.sources) return _runSources(q);
    final index = context.read<CatalogIndex>();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final all = _scope == SearchScope.all;
      final live = all || _scope == SearchScope.live ? (await index.live()).search(q, limit: _limit) : <LiveChannel>[];
      final movies = all || _scope == SearchScope.movies
          ? (await index.movies()).search(q, limit: _limit)
          : <VodItem>[];
      final series = all || _scope == SearchScope.series
          ? (await index.series()).search(q, limit: _limit)
          : <SeriesItem>[];
      if (!mounted || _query.text.trim() != q) return;
      setState(() {
        _live = live;
        _movies = movies;
        _series = series;
        _metas = [];
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '$e';
          _loading = false;
        });
      }
    }
  }

  Future<void> _runSources(String q) async {
    final addons = context.read<AddonManager>();
    final filter = context.read<ContentFilter>();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final found = await addons.searchCinemeta(q);
      if (!mounted || _query.text.trim() != q || _scope != SearchScope.sources) return;
      setState(() {
        // Without a poster Cinemeta's hits are stubs with no page ("Tulsa King 4.7 2026").
        _metas = found
            .where((m) => m.poster != null && !(filter.config.applyToItems && filter.hidesName(m.name)))
            .toList();
        _live = [];
        _movies = [];
        _series = [];
        _loading = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'No se pudo buscar en el catálogo de Stremio (Cinemeta)';
          _loading = false;
        });
      }
    }
  }

  /// The tab's name: the installed stream addon when it is Torrentio.
  static String _sourcesLabel(AddonManager a) {
    final names = a.streamAddons.map((x) => x.name).toList();
    // Without any stream addon the tab is still "Torrentio": it says how to add it.
    return names.isEmpty || names.any((n) => n.toLowerCase().contains('torrentio')) ? 'Torrentio' : 'Fuentes';
  }

  /// Opened with a query: the first result takes the focus.
  bool get _focusFirst => widget.initialQuery != null && _query.text.trim() == widget.initialQuery;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final addons = context.watch<AddonManager>();
    // Always there while Stremio is on (Ajustes → Addons): without Torrentio
    // installed it explains how to add it (on a new device it was missing).
    final withSources = addons.stremioEnabled;
    final noAddon = !addons.hasStreamAddons;
    if (!withSources && _scope == SearchScope.sources) _scope = SearchScope.all;
    final sourcesLabel = _sourcesLabel(addons);
    final empty = _live.isEmpty && _movies.isEmpty && _series.isEmpty && _metas.isEmpty;
    final metaMovies = _metas.where((m) => m.type == 'movie').toList();
    final metaSeries = _metas.where((m) => m.type != 'movie').toList();
    final compact = Device.compact(context);
    return Padding(
      padding: compact ? const EdgeInsets.fromLTRB(12, 12, 12, 8) : const EdgeInsets.fromLTRB(28, 24, 32, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (compact) ...[
            // Phone: the field on its own line, the scopes below it.
            Row(
              children: [
                Expanded(
                  child: TvTextField(
                    controller: _query,
                    // From a detail screen the results take the focus (no keyboard).
                    autofocus: widget.initialQuery == null,
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: 'Busca un canal, una película o una serie',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (_) => _schedule(),
                    onSubmitted: (_) => _run(),
                  ),
                ),
                if (_voice) ...[
                  const SizedBox(width: 10),
                  IconButton.outlined(tooltip: 'Buscar con la voz', icon: const Icon(Icons.mic), onPressed: _listen),
                ],
              ],
            ),
            const SizedBox(height: 10),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SegmentedButton<SearchScope>(
                segments: [
                  const ButtonSegment(value: SearchScope.all, label: Text('Todo')),
                  const ButtonSegment(value: SearchScope.live, label: Text('Directo')),
                  const ButtonSegment(value: SearchScope.movies, label: Text('Películas')),
                  const ButtonSegment(value: SearchScope.series, label: Text('Series')),
                  if (withSources)
                    ButtonSegment(
                      value: SearchScope.sources,
                      icon: const Icon(Icons.travel_explore, size: 18),
                      label: Text(sourcesLabel),
                      tooltip: 'Películas y series fuera de tu lista, con las fuentes de $sourcesLabel',
                    ),
                ],
                selected: {_scope},
                onSelectionChanged: (s) {
                  setState(() => _scope = s.first);
                  _run();
                },
              ),
            ),
          ] else
            Row(
              children: [
                Expanded(
                  child: TvTextField(
                    controller: _query,
                    // From a detail screen the results take the focus (no keyboard).
                    autofocus: widget.initialQuery == null,
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: 'Busca un canal, una película o una serie',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (_) => _schedule(),
                    onSubmitted: (_) => _run(),
                  ),
                ),
                if (_voice) ...[
                  const SizedBox(width: 10),
                  IconButton.outlined(tooltip: 'Buscar con la voz', icon: const Icon(Icons.mic), onPressed: _listen),
                ],
                const SizedBox(width: 16),
                SegmentedButton<SearchScope>(
                  segments: [
                    const ButtonSegment(value: SearchScope.all, label: Text('Todo')),
                    const ButtonSegment(value: SearchScope.live, label: Text('Directo')),
                    const ButtonSegment(value: SearchScope.movies, label: Text('Películas')),
                    const ButtonSegment(value: SearchScope.series, label: Text('Series')),
                    if (withSources)
                      ButtonSegment(
                        value: SearchScope.sources,
                        icon: const Icon(Icons.travel_explore, size: 18),
                        label: Text(sourcesLabel),
                        tooltip: 'Películas y series fuera de tu lista, con las fuentes de $sourcesLabel',
                      ),
                  ],
                  selected: {_scope},
                  onSelectionChanged: (s) {
                    setState(() => _scope = s.first);
                    _run();
                  },
                ),
              ],
            ),
          const SizedBox(height: 12),
          if (_loading) const LinearProgressIndicator(),
          if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          Expanded(
            child: empty
                ? Center(
                    child: Text(
                      _query.text.trim().length < 2
                          ? (_scope == SearchScope.sources
                                ? (noAddon
                                      ? 'Para ver fuentes de películas y series que no están en tu lista, instala Torrentio:\n'
                                            'configúralo en torrentio.strem.fun con tu cuenta de Real-Debrid y pega la URL de '
                                            'su manifest.json en Ajustes → Addons → Instalar desde URL.\n\n'
                                            'Mientras, aquí puedes buscar títulos y ver si están en tu lista.'
                                      : 'Escribe el título de una película o serie para buscar sus fuentes en $sourcesLabel')
                                : 'Escribe al menos 2 letras')
                          : (_loading ? '' : 'Sin resultados'),
                      textAlign: TextAlign.center,
                    ),
                  )
                : ListView(
                    children: [
                      if (metaMovies.isNotEmpty) ...[
                        _header('Películas · $sourcesLabel', metaMovies.length),
                        _posterWrap([
                          for (final (i, m) in metaMovies.indexed) _metaCard(m, autofocus: i == 0 && _focusFirst),
                        ]),
                      ],
                      if (metaSeries.isNotEmpty) ...[
                        _header('Series · $sourcesLabel', metaSeries.length),
                        _posterWrap([
                          for (final (i, m) in metaSeries.indexed)
                            _metaCard(m, autofocus: i == 0 && metaMovies.isEmpty && _focusFirst),
                        ]),
                      ],
                      // Films and series are one row each: first, so a long channel
                      // list does not push them out of sight.
                      if (_movies.isNotEmpty) ...[
                        _header('Películas', _movies.length),
                        _posterWrap([
                          for (final (i, m) in _movies.indexed)
                            MoviePoster(m, section: _movieCats[m.categoryId], autofocus: i == 0 && _focusFirst),
                        ]),
                      ],
                      if (_series.isNotEmpty) ...[
                        _header('Series', _series.length),
                        _posterWrap([
                          for (final (i, s) in _series.indexed)
                            SeriesPoster(
                              s,
                              section: _seriesCats[s.categoryId],
                              autofocus: i == 0 && _movies.isEmpty && _focusFirst,
                            ),
                        ]),
                      ],
                      if (_live.isNotEmpty) ...[
                        _header('Directo', _live.length),
                        for (final (i, c) in _live.indexed)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 3),
                            child: ChannelTile(
                              channel: c,
                              section: _liveCats[c.categoryId],
                              onTap: () => openPlayer(context, livePlaylist(app.client!, app.settings, _live), i),
                            ),
                          ),
                      ],
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  /// A Cinemeta title: its page offers the IPTV list's copy when there is
  /// one, otherwise the stream addons' sources.
  Widget _metaCard(MetaPreview m, {bool autofocus = false}) => PosterCard(
    autofocus: autofocus,
    title: m.name,
    image: m.poster,
    year: m.year,
    imdb: m.imdbRating,
    onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => MetaScreen(preview: m))),
  );

  Widget _header(String title, int n) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
    child: Text('$title (${n >= _limit ? '$_limit+' : n})', style: Theme.of(context).textTheme.titleMedium),
  );

  /// One horizontal row per section: only the visible posters are built.
  Widget _posterWrap(List<Widget> cards) => SizedBox(
    // Smaller on a phone, as in Inicio.
    height: Device.compact(context) ? 262 : 330,
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      itemCount: cards.length,
      separatorBuilder: (_, _) => SizedBox(width: Device.compact(context) ? 10 : 16),
      itemBuilder: (_, i) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: SizedBox(width: Device.compact(context) ? 118 : 160, child: cards[i]),
      ),
    ),
  );
}
