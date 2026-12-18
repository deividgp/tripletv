import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../addons/addon_manager.dart';
import '../state/content_filter.dart';
import '../ui/widgets/browse_pane.dart' show PosterCard;
import 'catalogs.dart';
import 'meta_screen.dart';

/// Explorar: the catalogs of the installed Stremio addons (popular, new…),
/// one row each. Titles open in [MetaScreen], which offers the IPTV list's
/// copy when there is one and otherwise the stream addons' sources.
class ExploreScreen extends StatelessWidget {
  const ExploreScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final addons = context.watch<AddonManager>();
    final catalogs = addons.stremioCatalogs;
    if (catalogs.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(40),
          child: Text(
            'Instala un addon de Stremio con catálogos en Ajustes → Addons → Instalar desde URL '
            '(por ejemplo Cinemeta, el catálogo oficial: v3-cinemeta.strem.io/manifest.json).',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.only(top: 10, bottom: 40),
      itemCount: catalogs.length,
      itemBuilder: (context, i) => _CatalogRow(catalog: catalogs[i], autofocus: i == 0),
    );
  }
}

class _CatalogRow extends StatefulWidget {
  final StremioCatalog catalog;
  final bool autofocus;
  const _CatalogRow({required this.catalog, this.autofocus = false});

  @override
  State<_CatalogRow> createState() => _CatalogRowState();
}

class _CatalogRowState extends State<_CatalogRow> {
  // Content filters apply here too (country prefixes, alphabets, patterns).
  late final Future<List<MetaPreview>> _items = () async {
    final filter = context.read<ContentFilter>();
    final all = await context.read<AddonManager>().catalogItems(widget.catalog);
    return filter.config.applyToItems ? all.where((m) => !filter.hidesName(m.name)).toList() : all;
  }();

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(28, 22, 28, 10),
        child: Text(widget.catalog.title, style: Theme.of(context).textTheme.titleLarge),
      ),
      SizedBox(
        height: 300,
        child: FutureBuilder<List<MetaPreview>>(
          future: _items,
          builder: (context, snap) {
            if (snap.hasError) {
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 28),
                child: Text('No se pudo cargar: ${snap.error}', style: const TextStyle(color: Colors.white54)),
              );
            }
            final items = snap.data;
            if (items == null) return const Center(child: CircularProgressIndicator());
            return FocusTraversalGroup(
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 6),
                scrollDirection: Axis.horizontal,
                itemCount: items.length,
                separatorBuilder: (_, _) => const SizedBox(width: 16),
                itemBuilder: (context, i) {
                  final m = items[i];
                  return SizedBox(
                    width: 160,
                    child: PosterCard(
                      autofocus: widget.autofocus && i == 0,
                      title: m.name,
                      image: m.poster,
                      year: m.year,
                      imdb: m.imdbRating,
                      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => MetaScreen(preview: m))),
                    ),
                  );
                },
              ),
            );
          },
        ),
      ),
    ],
  );
}
