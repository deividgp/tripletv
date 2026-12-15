import 'dart:async';

import 'package:media_kit/media_kit.dart';

import '../core/lang.dart';
import '../core/vpn.dart';

/// The audio and subtitle tracks inside a video file.
class ProbedTracks {
  final List<String> audio;
  final List<String> subtitles;
  const ProbedTracks(this.audio, this.subtitles);
}

/// Reads a file's track list without playing it: a hidden player with no
/// video or sound opens it, reads the header and closes. Only one at a time,
/// and [cancel] (called before playing) frees the connection: IPTV accounts
/// often allow a single one.
class TrackProbe {
  TrackProbe._();

  static final Map<String, ProbedTracks?> _cache = {};
  static Player? _player;
  static int _gen = 0;

  static ProbedTracks? cached(String url) => _cache[url];
  static bool tried(String url) => _cache.containsKey(url);

  /// Null when the file could not be read in time.
  static Future<ProbedTracks?> probe(String url, {required String userAgent, Map<String, String>? headers}) async {
    if (_cache.containsKey(url)) return _cache[url];
    await cancel();
    final gen = ++_gen;
    // Small buffer: only the header is wanted, not minutes of video.
    final p = Player(configuration: const PlayerConfiguration(bufferSize: 512 * 1024, muted: true));
    _player = p;
    try {
      final native = p.platform;
      if (native is NativePlayer) {
        await native.setProperty('ao', 'null');
        await native.setProperty('cache', 'no');
        final proxy = Vpn.instance.proxy;
        await native.setProperty('http-proxy', proxy == null ? '' : 'http://$proxy');
      }
      await p.open(Media(url, httpHeaders: {'User-Agent': userAgent, ...?headers}), play: false);
      final tracks = await p.stream.tracks.firstWhere((t) => t.audio.any(_real)).timeout(const Duration(seconds: 20));
      final r = ProbedTracks(
        [for (final a in tracks.audio.where(_real)) audioLabel(a)],
        [for (final s in tracks.subtitle.where(_real)) subtitleLabel(s)],
      );
      _cache[url] = r;
      return r;
    } catch (_) {
      if (gen == _gen) _cache[url] = null;
      return null;
    } finally {
      if (identical(_player, p)) _player = null;
      await p.dispose();
    }
  }

  /// Stops a probe in progress (before playing, or when leaving the screen).
  static Future<void> cancel() async {
    final p = _player;
    _player = null;
    _gen++;
    if (p != null) await p.dispose();
  }

  /// A language code the app has no name for ("und" means unknown).
  static String? _rawLang(String? c) => c == null || c.isEmpty || c == 'und' ? null : c;

  static bool _real(dynamic t) => t.id != 'auto' && t.id != 'no';

  static String _channels(int? n) => switch (n) {
    null || 0 => '',
    1 => 'mono',
    2 => 'estéreo',
    6 => '5.1',
    8 => '7.1',
    _ => '$n canales',
  };

  static String _audioCodec(String? c) => switch (c?.toLowerCase()) {
    null => '',
    'eac3' => 'Dolby Digital Plus',
    'ac3' => 'Dolby Digital',
    'truehd' => 'Dolby TrueHD',
    'dts' => 'DTS',
    'aac' => 'AAC',
    'opus' => 'Opus',
    'mp3' => 'MP3',
    'flac' => 'FLAC',
    final x => x.toUpperCase(),
  };

  /// "Español (Latino, 5.1, Dolby Digital Plus)": the track's own title is
  /// kept when it says something more ("Latino", "Comentarios").
  static String audioLabel(AudioTrack a) {
    final lang = findLang(a.language)?.name;
    final title = a.title?.trim() ?? '';
    final name = lang ?? (title.isNotEmpty ? title : _rawLang(a.language) ?? 'Sin idioma indicado');
    final extra = [
      if (lang != null && title.isNotEmpty && !title.toLowerCase().contains(lang.toLowerCase())) title,
      _channels(a.channelscount),
      _audioCodec(a.codec),
    ].where((x) => x.isNotEmpty);
    return extra.isEmpty ? name : '$name (${extra.join(', ')})';
  }

  /// "Español (forzados)", "Inglés (para sordos)".
  static String subtitleLabel(SubtitleTrack s) {
    final lang = findLang(s.language)?.name;
    final title = s.title?.trim() ?? '';
    final low = title.toLowerCase();
    final tags = [
      if (low.contains('forced') || low.contains('forzad')) 'forzados',
      if (low.contains('sdh') || low.contains('sordos') || low.contains('hearing')) 'para sordos',
    ];
    final name = lang ?? (title.isNotEmpty ? title : _rawLang(s.language) ?? 'Sin idioma indicado');
    final extra = [
      if (lang != null && title.isNotEmpty && tags.isEmpty && !low.contains(lang.toLowerCase())) title,
      ...tags,
    ];
    return extra.isEmpty ? name : '$name (${extra.join(', ')})';
  }
}
