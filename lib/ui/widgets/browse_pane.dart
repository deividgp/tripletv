import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../state/category_pins.dart';
import '../../state/content_filter.dart' show CatalogKind;
import '../../xtream/models.dart';
import 'focusable.dart';
import 'tv_actions.dart';
import 'tv_text_field.dart';

/// One way of ordering the items of a [BrowsePane].
class SortOption<T> {
  final String label;

  /// Null keeps the panel order.
  final int Function(T a, T b)? compare;

  /// Called with the shown items when this order is active, e.g. to fetch the
  /// ratings it needs.
  final void Function(List<T> items)? prepare;

  const SortOption(this.label, {this.compare, this.prepare});
}

/// A local category shown first (e.g. "★ Favoritos"), refreshed when
/// [listenable] notifies.
class PinnedCategory<T> {
  final String name;
  final List<T> Function() items;
  final Listenable listenable;
  const PinnedCategory(this.name, this.items, this.listenable);
}

/// "Only IMDb >= x" support for a [BrowsePane].
class RatingFilter<T> {
  /// IMDb rating if known (cached), without fetching.
  final double? Function(T) ratingOf;

  /// Asks for the ratings of these items.
  final void Function(List<T>) prefetch;

  /// Ratings still being fetched.
  final int Function() pending;

  /// Notifies when new ratings arrive.
  final Listenable listenable;

  const RatingFilter({required this.ratingOf, required this.prefetch, required this.pending, required this.listenable});
}

const kMinRatings = [0.0, 5.0, 6.0, 6.5, 7.0, 7.5, 8.0, 8.5];

/// Two-pane browser: categories on the left, items of the chosen category on
/// the right, with a text filter. Shared by live TV, movies and series.
class BrowsePane<T> extends StatefulWidget {
  final Future<List<Category>> Function() loadCategories;
  final Future<List<T>> Function(String? categoryId) loadItems;
  final String Function(T) nameOf;

  /// Builds one item. [all] is the filtered list being shown (for zapping).
  final Widget Function(BuildContext context, T item, List<T> all, int index) itemBuilder;

  /// Grid of posters (movies/series) or a list (channels).
  final bool grid;

  final List<SortOption<T>> sorts;

  /// Rebuilds (and re-sorts) the items when it notifies, e.g. new ratings.
  final Listenable? sortListenable;

  /// Local categories shown first (\"★ Favoritos\", \"# Mis números\"...).
  final List<PinnedCategory<T>> pinned;

  /// Shows an "Ocultar categorías" button above the categories.
  final VoidCallback? onManageCategories;

  /// Pin categories to the top (pin button and long-press menu).
  final CategoryPins? pins;
  final CatalogKind? kind;

  /// Hide one category from its long-press menu.
  final void Function(Category)? onHideCategory;

  final RatingFilter<T>? ratingFilter;

  /// Shown above the items (e.g. the time ruler of the guide).
  final Widget? header;

  /// Opens on this category (from a detail screen's "where it is") and
  /// scrolls to the first item [initialItem] accepts; [itemBuilder] gives
  /// that item the focus.
  final String? initialCategory;
  final bool Function(T)? initialItem;

  const BrowsePane({
    super.key,
    required this.loadCategories,
    required this.loadItems,
    required this.nameOf,
    required this.itemBuilder,
    this.grid = true,
    this.sorts = const [],
    this.sortListenable,
    this.pinned = const [],
    this.onManageCategories,
    this.pins,
    this.kind,
    this.onHideCategory,
    this.ratingFilter,
    this.header,
    this.initialCategory,
    this.initialItem,
  });

  @override
  State<BrowsePane<T>> createState() => _BrowsePaneState<T>();
}

class _BrowsePaneState<T> extends State<BrowsePane<T>> {
  static const _allId = '__all__';
  static const _pinnedPrefix = '__pinned__';
  static String _pinnedId(int i) => '$_pinnedPrefix$i';
  PinnedCategory<T>? _pinnedFor(String? id) {
    if (id == null || !id.startsWith(_pinnedPrefix)) return null;
    final i = int.tryParse(id.substring(_pinnedPrefix.length));
    return i == null || i >= widget.pinned.length ? null : widget.pinned[i];
  }

  List<Category>? _categories;
  Object? _catError;
  String? _selected;
  Future<List<T>>? _items;
  String _filter = '';
  int _sort = 0;
  double _minRating = 0;
  List<T>? _preparedFor;
  List<T>? _ratingsAskedFor;
  Timer? _debounce;

  /// Category the remote is resting on (auto-load only if it is still there).
  String? _focusedCategory;

  /// Back from the grid with ←, the remote returns to the category it came
  /// from, not to the one that happens to be at the same height.
  final _catNodes = <String, FocusNode>{};
  final _catsFocus = FocusNode(debugLabel: 'categories', skipTraversal: true, canRequestFocus: false);

  /// The items (grid or list) and the last one the remote was on: → from the
  /// categories and ↓ from the filter go there. By plain geometry, → from a
  /// category near the top landed on the "Filtrar" box instead.
  final _itemsFocus = FocusNode(debugLabel: 'items', skipTraversal: true, canRequestFocus: false);
  FocusNode? _lastItem;

  void _trackItemFocus() {
    final f = FocusManager.instance.primaryFocus;
    if (f != null && f != _itemsFocus && _itemsFocus.descendants.contains(f)) _lastItem = f;
  }

  bool _toItems() {
    final last = _lastItem;
    final target = last != null && last.context != null && _itemsFocus.descendants.contains(last)
        ? last
        : _itemsFocus.traversalDescendants.where((n) => n.canRequestFocus && !n.skipTraversal).firstOrNull;
    if (target == null) return false;
    target.requestFocus();
    return true;
  }

  KeyEventResult _arrowTo(KeyEvent e, LogicalKeyboardKey key) {
    if (e is! KeyDownEvent || e.logicalKey != key) return KeyEventResult.ignored;
    return _toItems() ? KeyEventResult.handled : KeyEventResult.ignored;
  }

  String? _lastCategory;
  String? _returnTo;

  FocusNode _catNode(String id) => _catNodes.putIfAbsent(id, () => FocusNode(debugLabel: 'cat $id'));

  void _onGridFocus(bool has) {
    if (has) {
      _returnTo = _lastCategory;
      return;
    }
    final back = _returnTo == null ? null : _catNodes[_returnTo];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = back?.context;
      if (!mounted || back == null || ctx == null || back.hasPrimaryFocus || !_catsFocus.hasFocus) return;
      back.requestFocus();
      Scrollable.ensureVisible(ctx, alignment: 0.5, duration: const Duration(milliseconds: 150));
    });
  }

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_trackItemFocus);
    for (final p in widget.pinned) {
      p.listenable.addListener(_onPinnedChanged);
    }
    _loadCategories();
  }

  void _onPinnedChanged() {
    final p = _pinnedFor(_selected);
    if (p != null && mounted) {
      setState(() => _items = Future.value(p.items()));
    }
  }

  @override
  void dispose() {
    for (final p in widget.pinned) {
      p.listenable.removeListener(_onPinnedChanged);
    }
    _debounce?.cancel();
    for (final n in _catNodes.values) {
      n.dispose();
    }
    _catsFocus.dispose();
    FocusManager.instance.removeListener(_trackItemFocus);
    _itemsFocus.dispose();
    _gridScroll?.dispose();
    super.dispose();
  }

  List<Category> _ordered(List<Category> cats) {
    final pins = widget.pins, kind = widget.kind;
    return pins == null || kind == null ? cats : pins.order(kind, cats);
  }

  Future<void> _loadCategories() async {
    setState(() => _catError = null);
    try {
      final c = await widget.loadCategories();
      if (!mounted) return;
      setState(() => _categories = c);
      final firstPinned = widget.pinned.indexWhere((p) => p.items().isNotEmpty);
      final ordered = _ordered(c);
      if (widget.initialCategory != null && c.any((x) => x.id == widget.initialCategory)) {
        _select(widget.initialCategory!);
      } else if (firstPinned >= 0) {
        _select(_pinnedId(firstPinned));
      } else if (ordered.isNotEmpty) {
        _select(ordered.first.id);
      }
    } catch (e) {
      if (mounted) setState(() => _catError = e);
    }
  }

  void _select(String id) {
    if (_selected == id) return;
    setState(() {
      _selected = id;
      final p = _pinnedFor(id);
      _items = p != null ? Future.value(p.items()) : widget.loadItems(id == _allId ? null : id);
    });
  }

  bool _isPinned(Category c) => widget.pins != null && widget.kind != null && widget.pins!.isPinned(widget.kind!, c.id);

  void _togglePin(Category c) => widget.pins?.toggle(widget.kind!, c.id);

  void _categoryMenu(Category c) {
    final pinned = _isPinned(c);
    showActionsMenu(context, c.name, [
      if (widget.pins != null && widget.kind != null)
        MenuAction(
          pinned ? Icons.push_pin_outlined : Icons.push_pin,
          pinned ? 'Quitar chincheta' : 'Fijar arriba',
          () => _togglePin(c),
        ),
      if (widget.onHideCategory != null)
        MenuAction(Icons.visibility_off, 'Ocultar categoría', () => widget.onHideCategory!(c)),
    ]);
  }

  Widget _categoryTile(Category c, ColorScheme scheme) {
    final sel = c.id == _selected;
    final special = c.id == _allId || c.id.startsWith(_pinnedPrefix);
    final canPin = !special && widget.pins != null && widget.kind != null;
    final pinned = canPin && _isPinned(c);
    return TvActions(
      onTap: () => _select(c.id),
      onLongPress: special || (!canPin && widget.onHideCategory == null) ? null : () => _categoryMenu(c),
      child: ListTile(
        // Start the remote on the selected category when the screen opens.
        // (Not when opened on an item: that item takes it.)
        autofocus: sel && widget.initialItem == null,
        focusNode: _catNode(c.id),
        visualDensity: VisualDensity.compact,
        selected: sel,
        selectedTileColor: scheme.primary.withValues(alpha: 0.15),
        focusColor: scheme.primary.withValues(alpha: 0.35),
        contentPadding: const EdgeInsets.only(left: 16, right: 4),
        title: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        // Mouse only: on the remote this is in the long-press menu, and an extra
        // focus stop per row made D-pad navigation jumpy.
        trailing: canPin
            ? ExcludeFocus(
                child: IconButton(
                  tooltip: pinned ? 'Quitar chincheta' : 'Fijar arriba',
                  visualDensity: VisualDensity.compact,
                  iconSize: 18,
                  icon: Icon(
                    pinned ? Icons.push_pin : Icons.push_pin_outlined,
                    color: pinned ? scheme.primary : Colors.white24,
                  ),
                  onPressed: () => _togglePin(c),
                ),
              )
            : null,
        onTap: () => _select(c.id),
        onFocusChange: (f) {
          if (!f) {
            if (_focusedCategory == c.id) _focusedCategory = null;
            return;
          }
          _focusedCategory = c.id;
          _lastCategory = c.id;
          // Load the category after resting on it, as TV launchers do; but not
          // if the remote has already moved on (reloading the grid under the
          // focus is what made navigation lose its place).
          if (c.id == _allId) return;
          _debounce?.cancel();
          _debounce = Timer(const Duration(milliseconds: 600), () {
            if (mounted && _focusedCategory == c.id) _select(c.id);
          });
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_catError != null) return ErrorView('$_catError', onRetry: _loadCategories);
    final cats = _categories;
    if (cats == null) return const Center(child: CircularProgressIndicator());

    final scheme = Theme.of(context).colorScheme;
    final rf = widget.ratingFilter;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: 300,
          child: Focus(
            focusNode: _catsFocus,
            onKeyEvent: (_, e) => _arrowTo(e, LogicalKeyboardKey.arrowRight),
            child: FocusTraversalGroup(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.onManageCategories != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 16, 10, 0),
                      child: TextButton.icon(
                        onPressed: widget.onManageCategories,
                        icon: const Icon(Icons.visibility_off, size: 18),
                        label: const Text('Ocultar categorías'),
                      ),
                    ),
                  Expanded(
                    child: ListenableBuilder(
                      listenable: widget.pins ?? const _NoListenable(),
                      builder: (context, _) {
                        final ordered = _ordered(cats);
                        final p = widget.pinned.length;
                        return ListView.builder(
                          // Inset from the menu's divider: the selected row's band
                          // touched it.
                          padding: const EdgeInsets.fromLTRB(10, 8, 10, 24),
                          itemCount: ordered.length + 1 + p,
                          itemBuilder: (context, i) {
                            final c = i < p
                                ? Category(_pinnedId(i), widget.pinned[i].name)
                                : i == p
                                ? const Category(_allId, 'Todos')
                                : ordered[i - 1 - p];
                            return _categoryTile(c, scheme);
                          },
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const VerticalDivider(width: 1),
        Expanded(
          child: Focus(
            skipTraversal: true,
            canRequestFocus: false,
            onFocusChange: _onGridFocus,
            child: FocusTraversalGroup(
              child: Column(
                children: [
                  Focus(
                    canRequestFocus: false,
                    skipTraversal: true,
                    onKeyEvent: (_, e) => _arrowTo(e, LogicalKeyboardKey.arrowDown),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 20, 28, 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: TvTextField(
                              decoration: const InputDecoration(
                                prefixIcon: Icon(Icons.search),
                                hintText: 'Filtrar',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                              onChanged: (v) => setState(() => _filter = v.trim().toLowerCase()),
                            ),
                          ),
                          if (rf != null) ...[
                            const SizedBox(width: 16),
                            const Text('IMDb ≥'),
                            const SizedBox(width: 8),
                            DropdownButton<double>(
                              value: _minRating,
                              underline: const SizedBox.shrink(),
                              items: [
                                for (final r in kMinRatings)
                                  DropdownMenuItem(value: r, child: Text(r == 0 ? 'Todas' : r.toStringAsFixed(1))),
                              ],
                              onChanged: (v) => setState(() {
                                _minRating = v ?? 0;
                                _ratingsAskedFor = null;
                              }),
                            ),
                          ],
                          if (widget.sorts.length > 1) ...[
                            const SizedBox(width: 16),
                            const Icon(Icons.sort),
                            const SizedBox(width: 8),
                            DropdownButton<int>(
                              value: _sort,
                              underline: const SizedBox.shrink(),
                              items: [
                                for (final (i, s) in widget.sorts.indexed)
                                  DropdownMenuItem(value: i, child: Text(s.label)),
                              ],
                              onChanged: (v) => setState(() {
                                _sort = v ?? 0;
                                _preparedFor = null;
                              }),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  ?widget.header,
                  Expanded(
                    child: FutureBuilder<List<T>>(
                      future: _items,
                      builder: (context, snap) {
                        if (snap.hasError) {
                          return ErrorView(
                            '${snap.error}',
                            onRetry: () {
                              final s = _selected;
                              _selected = null;
                              if (s != null) _select(s);
                            },
                          );
                        }
                        if (!snap.hasData) return const Center(child: CircularProgressIndicator());
                        var items = snap.data!;
                        if (_filter.isNotEmpty) {
                          items = items.where((e) => widget.nameOf(e).toLowerCase().contains(_filter)).toList();
                        }
                        if (items.isEmpty) return const Center(child: Text('Nada por aquí'));
                        final sort = widget.sorts.isEmpty
                            ? null
                            : widget.sorts[_sort.clamp(0, widget.sorts.length - 1)];
                        if (sort?.prepare != null && !identical(_preparedFor, snap.data)) {
                          _preparedFor = snap.data;
                          sort!.prepare!(items);
                        }
                        final filtering = rf != null && _minRating > 0;
                        if (filtering && !identical(_ratingsAskedFor, snap.data)) {
                          _ratingsAskedFor = snap.data;
                          rf.prefetch(items);
                        }
                        final listenable = Listenable.merge([?widget.sortListenable, if (filtering) rf.listenable]);
                        return ListenableBuilder(
                          listenable: listenable,
                          builder: (context, _) {
                            var shown = items;
                            if (filtering) {
                              shown = items.where((e) => (rf.ratingOf(e) ?? -1) >= _minRating).toList();
                            }
                            if (sort?.compare != null) shown = [...shown]..sort(sort!.compare);
                            final pending = filtering ? rf.pending() : 0;
                            return Column(
                              children: [
                                if (filtering)
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                                    child: Row(
                                      children: [
                                        Text(
                                          '${shown.length} con nota IMDb ≥ ${_minRating.toStringAsFixed(1)}',
                                          style: const TextStyle(color: Colors.white70),
                                        ),
                                        if (pending > 0) ...[
                                          const SizedBox(width: 12),
                                          const SizedBox(
                                            width: 14,
                                            height: 14,
                                            child: CircularProgressIndicator(strokeWidth: 2),
                                          ),
                                          const SizedBox(width: 8),
                                          Text(
                                            'consultando $pending notas…',
                                            style: const TextStyle(color: Colors.white54),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                Expanded(
                                  child: shown.isEmpty
                                      ? Center(child: Text(pending > 0 ? 'Consultando notas…' : 'Nada con esa nota'))
                                      : Focus(focusNode: _itemsFocus, child: _list(shown)),
                                ),
                              ],
                            );
                          },
                        );
                      },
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

  /// Opened on an item: the grid starts scrolled to its row (once).
  ScrollController? _startAt(List<T> items, double width) {
    final match = widget.initialItem;
    if (match == null || _started) return null;
    _started = true;
    final i = items.indexWhere(match);
    if (i < 0) return null;
    const extent = 170.0, gap = 16.0;
    final inner = width - _gridPad.horizontal;
    final cols = ((inner + gap) / (extent + gap)).ceil().clamp(1, 1000);
    final cellW = (inner - (cols - 1) * gap) / cols;
    final rowH = cellW / (2 / 3.7) + gap;
    return ScrollController(initialScrollOffset: ((i ~/ cols) - 1).clamp(0, 1 << 30) * rowH);
  }

  static const _gridPad = EdgeInsets.fromLTRB(20, 16, 28, 24);

  bool _started = false;
  ScrollController? _gridScroll;

  Widget _list(List<T> items) {
    return widget.grid
        ? LayoutBuilder(builder: (context, box) => _grid(items, _gridScroll ??= _startAt(items, box.maxWidth)))
        : ListView.builder(
            padding: const EdgeInsets.fromLTRB(16, 12, 24, 24),
            itemCount: items.length,
            itemBuilder: (c, i) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: widget.itemBuilder(c, items[i], items, i),
            ),
          );
  }

  Widget _grid(List<T> items, ScrollController? controller) => GridView.builder(
    // The start position belongs to the category it was opened on.
    controller: _selected == widget.initialCategory ? controller : null,
    padding: _gridPad,
    gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
      maxCrossAxisExtent: 170,
      childAspectRatio: 2 / 3.7,
      crossAxisSpacing: 16,
      mainAxisSpacing: 16,
    ),
    itemCount: items.length,
    itemBuilder: (c, i) => widget.itemBuilder(c, items[i], items, i),
  );
}

class _NoListenable implements Listenable {
  const _NoListenable();
  @override
  void addListener(VoidCallback listener) {}
  @override
  void removeListener(VoidCallback listener) {}
}

/// Poster card used by movies and series: cover, IMDb badge and year.
class PosterCard extends StatelessWidget {
  final String title;
  final String? image;
  final int? year;

  /// IMDb rating, when known.
  final double? imdb;

  /// The panel's own rating (usually TMDB), shown when there is no IMDb one.
  final double? panelRating;
  final bool loadingRating;
  final VoidCallback onTap;

  /// Already watched: dimmed cover with a check.
  final bool watched;

  /// Playback progress 0-1 when it was left half-way.
  final double? progress;

  /// Short status for series ("3 vistos").
  final String? statusLabel;

  /// In "Ver luego" / favourites.
  final bool later;
  final bool favorite;
  final VoidCallback? onLongPress;

  /// Where it comes from (the list's category), e.g. in search results.
  final String? section;
  final bool autofocus;

  const PosterCard({
    super.key,
    required this.title,
    required this.image,
    required this.onTap,
    this.year,
    this.imdb,
    this.panelRating,
    this.loadingRating = false,
    this.watched = false,
    this.progress,
    this.statusLabel,
    this.later = false,
    this.favorite = false,
    this.onLongPress,
    this.section,
    this.autofocus = false,
  });

  @override
  Widget build(BuildContext context) => FocusableCard(
    autofocus: autofocus,
    onTap: onTap,
    onLongPress: onLongPress,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Stack(
            fit: StackFit.expand,
            children: [
              Opacity(
                opacity: watched ? 0.45 : 1,
                child: NetImage(image, fallback: Icons.movie),
              ),
              Positioned(
                top: 6,
                left: 6,
                child: RatingBadge(imdb: imdb, panel: panelRating, loading: loadingRating),
              ),
              if (!watched && (later || favorite))
                Positioned(
                  top: 4,
                  right: 4,
                  child: Column(
                    children: [
                      if (favorite)
                        const Icon(Icons.favorite, color: Colors.redAccent, size: 20, shadows: [Shadow(blurRadius: 4)]),
                      if (later)
                        const Icon(Icons.bookmark, color: Colors.amber, size: 20, shadows: [Shadow(blurRadius: 4)]),
                    ],
                  ),
                ),
              if (watched)
                const Positioned(
                  top: 6,
                  right: 6,
                  child: CircleAvatar(
                    radius: 12,
                    backgroundColor: Colors.green,
                    child: Icon(Icons.check, size: 16, color: Colors.white),
                  ),
                ),
              if (statusLabel != null)
                Positioned(
                  right: 6,
                  bottom: 8,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.primary,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      statusLabel!,
                      style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onPrimary),
                    ),
                  ),
                ),
              if (progress != null)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: LinearProgressIndicator(value: progress, minHeight: 4, backgroundColor: Colors.black54),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 6, 6, 2),
          child: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 0, 6, 6),
          child: Text(
            year?.toString() ?? '',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: Colors.white70, height: 1.1),
          ),
        ),
        if (section != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 0, 6, 6),
            child: Text(
              section!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.primary),
            ),
          ),
      ],
    ),
  );
}

/// Yellow "IMDb 7.8" badge, or a grey star with the panel rating as fallback.
class RatingBadge extends StatelessWidget {
  final double? imdb;
  final double? panel;
  final bool loading;
  final double scale;
  const RatingBadge({super.key, this.imdb, this.panel, this.loading = false, this.scale = 1});

  @override
  Widget build(BuildContext context) {
    final i = imdb;
    if (i != null && i > 0) {
      return Container(
        padding: EdgeInsets.symmetric(horizontal: 6 * scale, vertical: 2 * scale),
        decoration: BoxDecoration(color: const Color(0xFFF5C518), borderRadius: BorderRadius.circular(4 * scale)),
        child: Text.rich(
          TextSpan(
            children: [
              const TextSpan(
                text: 'IMDb ',
                style: TextStyle(fontWeight: FontWeight.w900),
              ),
              TextSpan(
                text: i.toStringAsFixed(1),
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ],
          ),
          style: TextStyle(color: Colors.black, fontSize: 13 * scale),
        ),
      );
    }
    final p = panel;
    if (loading && (p == null || p <= 0)) {
      return SizedBox(width: 12 * scale, height: 12 * scale, child: const CircularProgressIndicator(strokeWidth: 1.5));
    }
    if (p == null || p <= 0) return const SizedBox.shrink();
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 6 * scale, vertical: 2 * scale),
      decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(4 * scale)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.star_rounded, size: 14 * scale, color: Colors.white70),
          SizedBox(width: 2 * scale),
          Text(
            p.toStringAsFixed(1),
            style: TextStyle(fontSize: 13 * scale, color: Colors.white70),
          ),
        ],
      ),
    );
  }
}
