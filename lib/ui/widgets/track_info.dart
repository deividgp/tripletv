import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../player/track_probe.dart';
import '../../state/app_state.dart';

/// "Audio: Español · 5.1 · Dolby Digital Plus, Inglés…" and the subtitles
/// inside the file, read from the file itself (providers do not say). It
/// waits a moment before reading, so passing through a detail screen costs
/// nothing.
class TrackInfo extends StatefulWidget {
  final String url;

  /// "Pistas del episodio 3" for series (one episode stands for the rest).
  final String? caption;
  const TrackInfo({super.key, required this.url, this.caption});

  @override
  State<TrackInfo> createState() => _TrackInfoState();
}

class _TrackInfoState extends State<TrackInfo> {
  Timer? _wait;
  bool _reading = false;
  ProbedTracks? _tracks;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void didUpdateWidget(TrackInfo old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url) _start();
  }

  void _start() {
    _wait?.cancel();
    _tracks = TrackProbe.cached(widget.url);
    _failed = TrackProbe.tried(widget.url) && _tracks == null;
    _reading = false;
    if (TrackProbe.tried(widget.url)) return;
    _wait = Timer(const Duration(milliseconds: 1500), () async {
      if (!mounted) return;
      setState(() => _reading = true);
      final url = widget.url;
      final r = await TrackProbe.probe(url, userAgent: context.read<AppState>().settings.userAgent);
      if (!mounted || url != widget.url) return;
      setState(() {
        _reading = false;
        _tracks = r;
        _failed = r == null && TrackProbe.tried(url);
      });
    });
  }

  @override
  void dispose() {
    _wait?.cancel();
    // Leaving while reading: free the connection.
    if (_reading) TrackProbe.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const dim = TextStyle(color: Colors.white60, fontSize: 15);
    final t = _tracks;
    if (t == null) {
      if (_reading) {
        return const Row(
          children: [
            SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
            SizedBox(width: 10),
            Text('Leyendo las pistas del archivo…', style: dim),
          ],
        );
      }
      return _failed ? const Text('No se pudieron leer las pistas del archivo', style: dim) : const SizedBox.shrink();
    }
    Widget line(IconData icon, String label, List<String> items) => Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: Colors.white60),
          const SizedBox(width: 8),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '$label  ',
                    style: const TextStyle(color: Colors.white60),
                  ),
                  TextSpan(text: items.isEmpty ? 'ninguno' : items.join('  ·  ')),
                ],
              ),
              style: const TextStyle(fontSize: 15, height: 1.35),
            ),
          ),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.caption != null) Text(widget.caption!, style: dim),
        line(Icons.audiotrack, 'Audio', t.audio),
        line(Icons.subtitles, 'Subtítulos incluidos', t.subtitles),
      ],
    );
  }
}
