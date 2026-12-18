import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../state/app_state.dart';
import '../../state/catalog_index.dart';
import '../../xtream/models.dart';
import '../catalog.dart';
import '../widgets/tv_text_field.dart';

enum SearchScope { all, live, movies, series }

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
  const SearchScreen({super.key, this.initialQuery});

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
    _debounce = Timer(const Duration(milliseconds: 200), _run);
  }

  @override
  void initState() {
    super.initState();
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
      });
      return;
    }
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

  /// Opened with a query: the first result takes the focus.
  bool get _focusFirst => widget.initialQuery != null && _query.text.trim() == widget.initialQuery;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final empty = _live.isEmpty && _movies.isEmpty && _series.isEmpty;
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 24, 32, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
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
              const SizedBox(width: 16),
              SegmentedButton<SearchScope>(
                segments: const [
                  ButtonSegment(value: SearchScope.all, label: Text('Todo')),
                  ButtonSegment(value: SearchScope.live, label: Text('Directo')),
                  ButtonSegment(value: SearchScope.movies, label: Text('Películas')),
                  ButtonSegment(value: SearchScope.series, label: Text('Series')),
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
                      _query.text.trim().length < 2 ? 'Escribe al menos 2 letras' : (_loading ? '' : 'Sin resultados'),
                    ),
                  )
                : ListView(
                    children: [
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

  Widget _header(String title, int n) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
    child: Text('$title (${n >= _limit ? '$_limit+' : n})', style: Theme.of(context).textTheme.titleMedium),
  );

  /// One horizontal row per section: only the visible posters are built.
  Widget _posterWrap(List<Widget> cards) => SizedBox(
    height: 330,
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      itemCount: cards.length,
      separatorBuilder: (_, _) => const SizedBox(width: 16),
      itemBuilder: (_, i) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: SizedBox(width: 160, child: cards[i]),
      ),
    ),
  );
}
