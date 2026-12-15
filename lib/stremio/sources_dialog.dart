import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../addons/addon_manager.dart';
import '../player/play_item.dart';
import 'stremio.dart';

/// "Otras fuentes": asks the Stremio stream addons for [item] and lets the
/// remote pick one. Null when cancelled or there is none.
Future<StreamSource?> pickSource(BuildContext context, PlayItem item) {
  final addons = context.read<AddonManager>();
  final search = addons.findSources(item.content);
  return showDialog<StreamSource>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('Otras fuentes · ${item.content.title}', maxLines: 1, overflow: TextOverflow.ellipsis),
      contentPadding: const EdgeInsets.fromLTRB(12, 16, 12, 8),
      content: SizedBox(
        width: 720,
        height: 460,
        child: FutureBuilder<SourcesResult>(
          future: search,
          builder: (context, snap) {
            final r = snap.data;
            if (r == null) {
              return Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const CircularProgressIndicator(),
                  const SizedBox(height: 16),
                  Text('Buscando en ${addons.streamAddons.length} addon(s)…'),
                ],
              );
            }
            if (r.sources.isEmpty) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    [
                      r.missing ?? 'Ninguna fuente con enlace directo.',
                      if (r.missing == null)
                        'Las de torrent solo sirven con el addon configurado con Real-Debrid u otro servicio parecido.',
                      for (final e in r.errors.entries) '${e.key}: ${e.value}',
                    ].join('\n\n'),
                    textAlign: TextAlign.center,
                  ),
                ),
              );
            }
            final scheme = Theme.of(context).colorScheme;
            return ListView.builder(
              itemCount: r.sources.length > 80 ? 80 : r.sources.length, // the best 80 are plenty
              itemBuilder: (context, i) {
                final s = r.sources[i];
                return ListTile(
                  autofocus: i == 0,
                  leading: SizedBox(
                    width: 64,
                    child: Text(
                      s.qualityLabel,
                      textAlign: TextAlign.center,
                      style: TextStyle(fontWeight: FontWeight.w700, color: scheme.primary, fontSize: 17),
                    ),
                  ),
                  title: Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                    [
                      if (!s.cached && r.sources.any((x) => x.cached)) 'No inmediata: el servicio la descarga primero',
                      if (s.dolbyVisionOnly) 'Dolby Vision sin HDR: colores raros en algunos equipos',
                      if (s.sizeLabel != null) s.sizeLabel!,
                      s.details.replaceAll('\n', ' · '),
                    ].join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () => Navigator.pop(context, s),
                );
              },
            );
          },
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar'))],
    ),
  );
}

/// [item] played from [source] instead of its own link. The history keeps the
/// list's link when [item] has one (sources' links expire).
PlayItem withSource(PlayItem item, StreamSource source) => PlayItem(
  id: item.id,
  url: source.url,
  title: item.title,
  logo: item.logo,
  seriesId: item.seriesId,
  content: item.content.copyWith(streamUrl: source.url, fileName: source.fileName),
  fromSource: true,
  listUrl: item.fromSource ? item.listUrl : item.url,
  headers: source.headers.isEmpty ? null : source.headers,
  source: SavedSource(sourceLabel(source), source.url, source.headers.isEmpty ? null : source.headers),
);

/// "Torrentio 4k HDR": the addon's label without the debrid tag.
String sourceLabel(StreamSource s) =>
    s.name.replaceAll(RegExp(r'\[[A-Z]{2}\+?\]\s*'), '').replaceAll(RegExp(r'\s+'), ' ').trim();

/// [item] played again from the [saved] source of its last viewing.
PlayItem withSaved(PlayItem item, SavedSource saved) => PlayItem(
  id: item.id,
  url: saved.url,
  title: item.title,
  logo: item.logo,
  seriesId: item.seriesId,
  content: item.content.copyWith(streamUrl: saved.url),
  fromSource: true,
  listUrl: item.fromSource ? item.listUrl : item.url,
  headers: saved.headers,
  source: saved,
);
