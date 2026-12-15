import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/title_utils.dart';
import '../../state/app_state.dart';
import '../../state/catalog_index.dart';
import '../screens/catalog_browsers.dart';

/// "En tu catálogo: TOP MOVIES BLURAY · NETFLIX MOVIES": the categories the
/// title is in (the panel often has copies: 4K, other languages). Each one
/// opens Películas or Series there, on that copy.
class CatalogPlaces extends StatefulWidget {
  final bool series;
  final int id;
  final String name;
  final int? year;
  final String? categoryId;
  const CatalogPlaces({
    super.key,
    required this.series,
    required this.id,
    required this.name,
    this.year,
    this.categoryId,
  });

  @override
  State<CatalogPlaces> createState() => _CatalogPlacesState();
}

typedef _Place = ({int id, String categoryId, String category});

class _CatalogPlacesState extends State<CatalogPlaces> {
  late final Future<List<_Place>> _places = _load();
  bool _all = false;
  static const _shown = 6;

  /// After "+N más" the focus goes on to the first category it showed.
  final _firstMore = FocusNode();

  @override
  void dispose() {
    _firstMore.dispose();
    super.dispose();
  }

  Future<List<_Place>> _load() async {
    final client = context.read<AppState>().client!;
    final index = context.read<CatalogIndex>();
    final clean = cleanTitle(widget.name);
    final year = widget.year ?? clean.year;
    final List<(int, String?)> copies = widget.series
        ? [for (final s in (await index.series()).copies(clean.title, year)) (s.id, s.categoryId)]
        : [for (final m in (await index.movies()).copies(clean.title, year)) (m.id, m.categoryId)];
    // This very copy is always there, even if the index missed it.
    if (!copies.any((c) => c.$1 == widget.id)) copies.insert(0, (widget.id, widget.categoryId));
    final cats = {
      for (final c in await (widget.series ? client.seriesCategories() : client.vodCategories())) c.id: c.name,
    };
    final seen = <String>{};
    return [
      for (final (id, cat) in copies)
        if (cat != null && cats[cat] != null && seen.add(cat)) (id: id, categoryId: cat, category: cats[cat]!),
    ];
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<_Place>>(
    future: _places,
    builder: (context, snap) {
      final all = snap.data ?? const [];
      if (all.isEmpty) return const SizedBox.shrink();
      // This copy's category first; long lists folded behind "+N más".
      final ordered = [...all.where((p) => p.id == widget.id), ...all.where((p) => p.id != widget.id)];
      final fold = !_all && ordered.length > _shown + 1;
      final places = fold ? ordered.take(_shown).toList() : ordered;
      final scheme = Theme.of(context).colorScheme;
      // The remote's focus must be obvious on a TV (the default barely shows).
      final focusFill = WidgetStateProperty.resolveWith<Color?>(
        (s) => s.contains(WidgetState.focused) ? scheme.primary.withValues(alpha: 0.45) : null,
      );
      final focusSide = WidgetStateBorderSide.resolveWith(
        (s) => s.contains(WidgetState.focused)
            ? const BorderSide(color: Colors.white, width: 2)
            : BorderSide(color: scheme.outlineVariant),
      );
      return Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            all.length == 1 ? 'En tu catálogo:' : 'En tu catálogo (${all.length}):',
            style: const TextStyle(color: Colors.white60, fontSize: 15),
          ),
          for (final (i, p) in places.indexed)
            ActionChip(
              focusNode: i == _shown ? _firstMore : null,
              color: focusFill,
              side: focusSide,
              avatar: Icon(
                p.id == widget.id ? Icons.folder_open : Icons.folder_outlined,
                size: 18,
                color: p.id == widget.id ? scheme.primary : Colors.white60,
              ),
              label: Text(p.category, style: const TextStyle(fontSize: 14)),
              tooltip: p.id == widget.id ? 'Esta copia está aquí' : 'Otra copia del mismo título',
              onPressed: () => openCategory(
                context,
                series: widget.series,
                categoryId: p.categoryId,
                categoryName: p.category,
                focusId: p.id,
              ),
            ),
          if (fold)
            ActionChip(
              color: focusFill,
              side: focusSide,
              avatar: const Icon(Icons.expand_more, size: 18),
              label: Text('${ordered.length - _shown} más', style: const TextStyle(fontSize: 14)),
              onPressed: () {
                setState(() => _all = true);
                WidgetsBinding.instance.addPostFrameCallback((_) => _firstMore.requestFocus());
              },
            ),
        ],
      );
    },
  );
}
