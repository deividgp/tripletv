import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../addons/addon_manager.dart';
import '../player/net_health.dart';
import '../player/play_item.dart';
import '../state/genre_index.dart' show formatRuntime, parseRuntime;
import '../state/watch_history.dart';
import 'catalogs.dart';
import 'stremio.dart';

/// "Otras fuentes": asks the Stremio stream addons for [item] and lets the
/// remote pick one. Null when cancelled or there is none. With the speed of
/// the connection to the debrid service (measured while playing, or now on
/// one of the sources) and the running time, each source says whether it
/// will play smoothly.
Future<StreamSource?> pickSource(BuildContext context, PlayItem item) {
  final addons = context.read<AddonManager>();
  final search = addons.findSources(item.content);
  final watched = context.read<WatchHistory>().entry(item.id)?.duration;
  return showDialog<StreamSource>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('Otras fuentes · ${item.content.title}', maxLines: 1, overflow: TextOverflow.ellipsis),
      contentPadding: const EdgeInsets.fromLTRB(12, 16, 12, 8),
      content: SizedBox(
        width: 720,
        height: 460,
        child: _Sources(search: search, item: item, watched: watched),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar'))],
    ),
  );
}

class _Sources extends StatefulWidget {
  final Future<SourcesResult> search;
  final PlayItem item;
  final Duration? watched;
  const _Sources({required this.search, required this.item, this.watched});

  @override
  State<_Sources> createState() => _SourcesState();
}

class _SourcesState extends State<_Sources> {
  SourcesResult? _r;
  int? _minutes;
  ({double bps, DateTime at})? _speed;
  bool _measuring = false;

  @override
  void initState() {
    super.initState();
    final w = widget.watched;
    if (w != null && w.inMinutes >= 10) _minutes = w.inMinutes;
    widget.search.then((r) {
      if (!mounted) return;
      setState(() => _r = r);
      _runtime(r);
      _connection(r);
    });
  }

  /// Running time: from the last viewing, else from Cinemeta.
  Future<void> _runtime(SourcesResult r) async {
    if (_minutes != null || r.type == null || r.imdb == null) return;
    try {
      final d = await context.read<AddonManager>().meta(r.type!, r.imdb!);
      final m = parseRuntime(d?.runtime);
      if (m != null && mounted) setState(() => _minutes = m);
    } catch (_) {}
  }

  /// The last week's measurement, or a few seconds of the first instant source.
  Future<void> _connection(SourcesResult r) async {
    final known = await LinkSpeeds.entry('debrid');
    if (!mounted) return;
    if (known != null) {
      setState(() => _speed = known);
      return;
    }
    final probe = r.sources.where((s) => s.cached).firstOrNull;
    if (probe == null) return;
    setState(() => _measuring = true);
    final bps = await measureDownload(probe.url, headers: probe.headers);
    if (!mounted) return;
    if (bps != null) await LinkSpeeds.record('debrid', bps);
    setState(() {
      _measuring = false;
      if (bps != null) _speed = (bps: bps, at: DateTime.now());
    });
  }

  double? _bitrate(StreamSource s) {
    final b = s.sizeBytes, m = _minutes;
    return b == null || b <= 0 || m == null || m <= 0 ? null : fileBitrate(b, m);
  }

  NetVerdict _verdict(StreamSource s) {
    final br = _bitrate(s), sp = _speed?.bps;
    return br == null || sp == null ? NetVerdict.unknown : predict(bitrate: br, speed: sp);
  }

  String _when(DateTime at) {
    final d = DateTime.now().difference(at);
    if (d.inMinutes < 2) return 'ahora';
    if (d.inHours < 1) return 'hace ${d.inMinutes} min';
    if (d.inDays < 1) return 'hace ${d.inHours} h';
    return d.inDays == 1 ? 'ayer' : 'hace ${d.inDays} días';
  }

  @override
  Widget build(BuildContext context) {
    final r = _r;
    if (r == null) {
      return Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const CircularProgressIndicator(),
          const SizedBox(height: 16),
          Text('Buscando en ${context.read<AddonManager>().streamAddons.length} addon(s)…'),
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
    final shown = r.sources.length > 80 ? r.sources.sublist(0, 80) : r.sources; // the best 80 are plenty
    // The focus starts on the best source that will play smoothly.
    final first = shown.indexWhere((s) => s.cached && _verdict(s) == NetVerdict.ok);
    final header = _measuring
        ? 'Midiendo tu conexión con el servicio…'
        : _speed == null
        ? null
        : 'Tu conexión con el servicio: ${mbps(_speed!.bps)} (medida ${_when(_speed!.at)})'
              '${_minutes == null ? '' : ' · ${formatRuntime(_minutes!)}'}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (header != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Row(
              children: [
                if (_measuring)
                  const Padding(
                    padding: EdgeInsets.only(right: 10),
                    child: SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                  )
                else
                  const Padding(
                    padding: EdgeInsets.only(right: 8),
                    child: Icon(Icons.network_check, size: 18, color: Colors.white54),
                  ),
                Expanded(
                  child: Text(header, style: const TextStyle(color: Colors.white60)),
                ),
              ],
            ),
          ),
        Expanded(
          child: ListView.builder(
            itemCount: shown.length,
            itemBuilder: (context, i) {
              final s = shown[i];
              final br = _bitrate(s);
              return ListTile(
                autofocus: i == (first < 0 ? 0 : first),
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
                    if (br != null) '≈ ${mbps(br)}',
                    s.details.replaceAll('\n', ' · '),
                  ].join(' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: _VerdictTag(_verdict(s)),
                onTap: () => Navigator.pop(context, s),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// "Fluida" / "Justa" / "Se cortará" beside a source.
class _VerdictTag extends StatelessWidget {
  final NetVerdict v;
  const _VerdictTag(this.v);

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (v) {
      NetVerdict.ok => ('Fluida', Colors.greenAccent),
      NetVerdict.tight => ('Justa', Colors.amber),
      NetVerdict.short => ('Se cortará', Colors.redAccent),
      NetVerdict.unknown => (null, null),
    };
    if (label == null) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        border: Border.all(color: color!.withValues(alpha: 0.7)),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: TextStyle(color: color, fontWeight: FontWeight.w600),
      ),
    );
  }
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
