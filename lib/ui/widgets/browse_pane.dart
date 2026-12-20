import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/device.dart';
import '../../state/category_pins.dart';
import '../../state/content_filter.dart' show CatalogKind;
import '../../xtream/models.dart';
import 'focusable.dart';
import 'poster_preview.dart';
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

  /// Groups the sorted items under headings (the year…); null: one grid.
  final String Function(T)? section;
  const SortOption(this.label, {this.compare, this.prepare, this.section});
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
/// Genres of the items, for the row of genre chips: the chosen one stays
/// lit and the rest of the posters dim.
class GenreSupport<T> {
  /// Null while unknown (being read).
  final List<String>? Function(T) of;

  /// Starts reading the genres of [items] that are not known yet.
  final void Function(List<T> items) want;

  /// How many of [items] are still being read.
  final int Function(List<T> items) pending;
  final Listenable listenable;
  const GenreSupport({required this.of, required this.want, required this.pending, required this.listenable});
}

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

  /// Genre chips over the grid (films and series).
  final GenreSupport<T>? genres;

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
    this.genres,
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

  /// The genre lit (the rest dims); null: all.
  String? _genre;
  Object? _genresAskedFor;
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
  final _headerFocus = FocusNode(debugLabel: 'header', skipTraversal: true, canRequestFocus: false);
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
    _headerFocus.dispose();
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

  /// Phone: the chosen category as a button that opens the list of them.
  Widget _categoryButton(List<Category> cats) {
    final name = switch (_selected) {
      null => 'Categorías',
      _allId => 'Todos',
      final id when id.startsWith(_pinnedPrefix) => _pinnedFor(id)?.name ?? 'Categorías',
      final id => cats.where((c) => c.id == id).firstOrNull?.name ?? 'Categorías',
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
      child: Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(alignment: Alignment.centerLeft),
              icon: const Icon(Icons.folder_open, size: 20),
              label: Row(
                children: [
                  Expanded(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis)),
                  const Icon(Icons.expand_more),
                ],
              ),
              onPressed: () => _pickCategory(cats),
            ),
          ),
          if (widget.onManageCategories != null)
            IconButton(
              tooltip: 'Ocultar categorías',
              icon: const Icon(Icons.visibility_off_outlined),
              onPressed: widget.onManageCategories,
            ),
        ],
      ),
    );
  }

  void _pickCategory(List<Category> cats) {
    final scheme = Theme.of(context).colorScheme;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        maxChildSize: 0.95,
        builder: (context, scroll) {
          final ordered = _ordered(cats);
          final p = widget.pinned.length;
          final all = [
            for (var i = 0; i < p; i++) Category(_pinnedId(i), widget.pinned[i].name),
            const Category(_allId, 'Todos'),
            ...ordered,
          ];
          return ListView.builder(
            controller: scroll,
            itemCount: all.length,
            itemBuilder: (context, i) {
              final c = all[i];
              final special = c.id == _allId || c.id.startsWith(_pinnedPrefix);
              return ListTile(
                selected: c.id == _selected,
                selectedTileColor: scheme.primary.withValues(alpha: 0.15),
                title: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: !special && _isPinned(c) ? Icon(Icons.push_pin, size: 18, color: scheme.primary) : null,
                onTap: () {
                  Navigator.pop(sheet);
                  _select(c.id);
                },
                onLongPress: special
                    ? null
                    : () {
                        Navigator.pop(sheet);
                        _categoryMenu(c);
                      },
              );
            },
          );
        },
      ),
    );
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
    // A phone held upright: no category column; a button above opens them.
    final compact = Device.compact(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!compact)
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
        if (!compact) const VerticalDivider(width: 1),
        Expanded(
          child: Focus(
            skipTraversal: true,
            canRequestFocus: false,
            onFocusChange: _onGridFocus,
            child: FocusTraversalGroup(
              child: Column(
                children: [
                  if (compact) _categoryButton(cats),
                  Focus(
                    focusNode: _headerFocus,
                    canRequestFocus: false,
                    skipTraversal: true,
                    onKeyEvent: (_, e) => _arrowTo(e, LogicalKeyboardKey.arrowDown),
                    child: Padding(
                      padding: compact
                          ? const EdgeInsets.fromLTRB(12, 8, 12, 4)
                          : const EdgeInsets.fromLTRB(20, 20, 28, 4),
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
                            SizedBox(width: compact ? 8 : 16),
                            Text(compact ? '≥' : 'IMDb ≥'),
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
                            SizedBox(width: compact ? 4 : 16),
                            if (!compact) ...[const Icon(Icons.sort), const SizedBox(width: 8)],
                            DropdownButton<int>(
                              value: _sort,
                              underline: const SizedBox.shrink(),
                              // On a phone only the icon: the names do not fit beside the field.
                              selectedItemBuilder: compact
                                  ? (_) => [for (final _ in widget.sorts) const Icon(Icons.sort)]
                                  : null,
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
                        final gs = widget.genres;
                        if (gs != null && !identical(_genresAskedFor, snap.data)) {
                          _genresAskedFor = snap.data;
                          gs.want(items);
                        }
                        final listenable = Listenable.merge([
                          ?widget.sortListenable,
                          if (filtering) rf.listenable,
                          ?gs?.listenable,
                        ]);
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
                                if (gs != null) _genreRow(gs, shown),
                                Expanded(
                                  child: shown.isEmpty
                                      ? Center(child: Text(pending > 0 ? 'Consultando notas…' : 'Nada con esa nota'))
                                      : Focus(focusNode: _itemsFocus, child: _list(shown, sort?.section)),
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
    final extent = _extent, gap = 16.0;
    final inner = width - _gridPad.horizontal;
    final cols = ((inner + gap) / (extent + gap)).ceil().clamp(1, 1000);
    final cellW = (inner - (cols - 1) * gap) / cols;
    final rowH = cellW / (2 / 3.7) + gap;
    return ScrollController(initialScrollOffset: ((i ~/ cols) - 1).clamp(0, 1 << 30) * rowH);
  }

  bool get _compact => Device.compact(context);

  EdgeInsets get _gridPad =>
      _compact ? const EdgeInsets.fromLTRB(12, 12, 12, 24) : const EdgeInsets.fromLTRB(20, 16, 28, 24);

  /// Poster width: three columns on a phone held upright.
  double get _extent => _compact ? 130 : 170;

  bool _started = false;
  ScrollController? _gridScroll;

  /// "Todos · Drama 120 · Acción 80…": the genres of what is listed, most
  /// common first. Choosing one dims the posters of the others.
  Widget _genreRow(GenreSupport<T> gs, List<T> items) {
    final counts = <String, int>{};
    for (final it in items) {
      for (final g in gs.of(it) ?? const <String>[]) {
        counts[g] = (counts[g] ?? 0) + 1;
      }
    }
    final pending = gs.pending(items);
    if (counts.isEmpty && pending == 0) return const SizedBox.shrink();
    final genres = counts.keys.toList()..sort((a, b) => counts[b]!.compareTo(counts[a]!));
    if (_genre != null && !genres.contains(_genre)) genres.insert(0, _genre!);
    final lit = _genre == null ? null : items.where((it) => gs.of(it)?.contains(_genre) ?? false).length;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      // ↑ to the filter and sort row (the horizontal list kept it), ↓ to the posters.
      onKeyEvent: (_, e) {
        if (e is! KeyDownEvent) return KeyEventResult.ignored;
        if (e.logicalKey == LogicalKeyboardKey.arrowDown)
          return _toItems() ? KeyEventResult.handled : KeyEventResult.ignored;
        if (e.logicalKey != LogicalKeyboardKey.arrowUp) return KeyEventResult.ignored;
        final first = _headerFocus.traversalDescendants.where((n) => n.canRequestFocus && !n.skipTraversal).firstOrNull;
        first?.requestFocus();
        return first == null ? KeyEventResult.ignored : KeyEventResult.handled;
      },
      child: SizedBox(
        height: 52,
        child: FocusTraversalGroup(
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(20, 8, 28, 4),
            children: [
              _GenreChip(
                label: 'Todos los géneros',
                selected: _genre == null,
                onTap: () => setState(() => _genre = null),
              ),
              for (final g in genres)
                _GenreChip(
                  label: '$g · ${counts[g] ?? 0}',
                  selected: g == _genre,
                  onTap: () => setState(() => _genre = g == _genre ? null : g),
                ),
              if (pending > 0)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children: [
                      const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                      const SizedBox(width: 8),
                      Text('leyendo géneros, faltan $pending', style: const TextStyle(color: Colors.white54)),
                    ],
                  ),
                )
              else if (lit != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  child: Text('$lit de ${items.length}', style: const TextStyle(color: Colors.white54)),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// The poster of [item], dimmed when a genre is chosen and it is not of it.
  Widget _item(BuildContext c, List<T> items, int i) {
    final w = widget.itemBuilder(c, items[i], items, i);
    final gs = widget.genres, g = _genre;
    if (gs == null || g == null) return w;
    final match = gs.of(items[i])?.contains(g) ?? false;
    return AnimatedOpacity(opacity: match ? 1 : 0.18, duration: const Duration(milliseconds: 200), child: w);
  }

  Widget _list(List<T> items, [String Function(T)? section]) {
    if (widget.grid && section != null) return _groupedGrid(items, section);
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
    gridDelegate: _gridDelegate,
    itemCount: items.length,
    itemBuilder: (c, i) => _item(c, items, i),
  );

  SliverGridDelegate get _gridDelegate => SliverGridDelegateWithMaxCrossAxisExtent(
    maxCrossAxisExtent: _extent,
    childAspectRatio: _compact ? 2 / 4.1 : 2 / 3.7,
    crossAxisSpacing: _compact ? 10 : 16,
    mainAxisSpacing: _compact ? 12 : 16,
  );

  /// The items (already sorted) under a heading per [section] value: "2026",
  /// "2025"… with how many there are.
  Widget _groupedGrid(List<T> items, String Function(T) section) {
    final groups = <(String, int, int)>[]; // label, start, end
    for (var i = 0; i < items.length; i++) {
      final s = section(items[i]);
      if (groups.isEmpty || groups.last.$1 != s) {
        groups.add((s, i, i + 1));
      } else {
        final g = groups.removeLast();
        groups.add((g.$1, g.$2, i + 1));
      }
    }
    final theme = Theme.of(context);
    return CustomScrollView(
      slivers: [
        for (final (label, start, end) in groups) ...[
          SliverPadding(
            padding: EdgeInsets.fromLTRB(_gridPad.left + 4, start == 0 ? 12 : 28, _gridPad.right, 12),
            sliver: SliverToBoxAdapter(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(label, style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(width: 10),
                  Text('${end - start}', style: const TextStyle(color: Colors.white54)),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(_gridPad.left, 0, _gridPad.right, 0),
            sliver: SliverGrid.builder(
              gridDelegate: _gridDelegate,
              itemCount: end - start,
              itemBuilder: (c, i) => _item(c, items, start + i),
            ),
          ),
        ],
        const SliverToBoxAdapter(child: SizedBox(height: 24)),
      ],
    );
  }
}

/// A genre in the row over the grid: outlined, filled when chosen.
class _GenreChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _GenreChip({required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // Always the same button (a different one when chosen would drop the focus).
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: OutlinedButton(
        onPressed: onTap,
        style: ButtonStyle(
          visualDensity: VisualDensity.compact,
          backgroundColor: WidgetStatePropertyAll(selected ? scheme.primary : null),
          foregroundColor: WidgetStatePropertyAll(selected ? scheme.onPrimary : Colors.white),
          // The remote's white ring when focused, as every other button.
          side: WidgetStateProperty.resolveWith(
            (st) => st.contains(WidgetState.focused)
                ? const BorderSide(color: Colors.white, width: 3)
                : BorderSide(color: selected ? scheme.primary : scheme.outlineVariant),
          ),
        ),
        child: Text(label),
      ),
    );
  }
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

  /// Genres, shown after the year ("2024 · Drama").
  final List<String>? genres;

  /// Synopsis for the enlarged card shown after a few seconds on it: given
  /// ([plot]) or loaded when needed ([loadPlot]). Neither: no enlarged card.
  final String? plot;
  final Future<String?> Function()? loadPlot;

  /// Running time in minutes for the enlarged card: known ([minutes]) or
  /// read with the synopsis ([loadMinutes]).
  final int? minutes;
  final Future<int?> Function()? loadMinutes;

  /// Called when it takes the focus (Inicio's banner follows it).
  final VoidCallback? onFocused;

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
    this.genres,
    this.plot,
    this.loadPlot,
    this.minutes,
    this.loadMinutes,
    this.onFocused,
  });

  /// The title without the year in brackets, which goes on the line below.
  String get _shownTitle => cleanCardTitle(title, year);

  String get _yearLine =>
      [if (year != null) '$year', if (genres != null && genres!.isNotEmpty) genres!.take(2).join(', ')].join(' · ');

  @override
  Widget build(BuildContext context) {
    // With a banner following the focus (Inicio) the enlarged card would repeat it.
    if ((plot == null && loadPlot == null) || onFocused != null) return _card(context, null);
    return DwellPreview(
      builder: (f) => _card(context, f),
      preview: (context) => PosterPreviewCard(
        title: _shownTitle,
        image: image,
        subtitle: [if (year != null) '$year', if (genres != null && genres!.isNotEmpty) genres!.join(', ')].join(' · '),
        rating: imdb != null || panelRating != null ? RatingBadge(imdb: imdb, panel: panelRating, scale: 1.3) : null,
        plotNow: plot,
        plot: loadPlot,
        minutes: minutes,
        loadMinutes: loadMinutes,
      ),
    );
  }

  Widget _card(BuildContext context, ValueChanged<bool>? onFocusChange) => FocusableCard(
    autofocus: autofocus,
    onTap: () {
      DwellPreview.dismiss();
      onTap();
    },
    onLongPress: onLongPress,
    onFocusChange: (f) {
      onFocusChange?.call(f);
      if (f) onFocused?.call();
    },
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
          child: Text(_shownTitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 0, 6, 6),
          child: Text(
            _yearLine,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: Colors.white70, height: 1.1),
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

/// [title] without "([year])": cards show the year on a line of its own.
String cleanCardTitle(String title, int? year) {
  if (year == null) return title;
  final t = title.replaceAll(RegExp(r'\s*\(\s*' + year.toString() + r'\s*\)'), '').trim();
  return t.isEmpty ? title : t;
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
