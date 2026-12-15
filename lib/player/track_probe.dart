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
        labels([for (final a in tracks.audio.where(_real)) audioParts(a)]),
        labels([for (final s in tracks.subtitle.where(_real)) subtitleParts(s)]),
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

  /// The region a track's title names, in Spanish ("Spanish (Latin
  /// America)" → "Latinoamérica").
  static String? _region(String low) {
    const regions = {
      'Latinoamérica': ['latin', 'latino', 'latam', '419', 'mexic', 'méxic'],
      'España': ['spain', 'españa', 'espana', 'castellano', 'castilian', 'european spanish'],
      'Brasil': ['brazil', 'brasil'],
      'Portugal': ['portugal', 'european portuguese'],
      'Canadá': ['canada', 'canadá', 'canadien', 'québec', 'quebec'],
      'Francia': ['france'],
      'Bélgica': ['belgi'],
      'Suiza': ['switzerland', 'swiss', 'suisse'],
      'Austria': ['austria'],
      'EE. UU.': ['united states', 'american', '(us)'],
      'Reino Unido': ['united kingdom', 'british', '(uk)'],
      'China continental': ['simplified', 'mainland'],
      'Taiwán / Hong Kong': ['traditional', 'taiwan', 'hong kong', 'cantonese'],
    };
    for (final e in regions.entries) {
      if (e.value.any(low.contains)) return e.key;
    }
    return null;
  }

  /// Language name, region (if the title says one) and notes of a track.
  static ({String name, String? region, List<String> notes}) _parts(String? code, String? rawTitle) {
    final lang = findLang(code)?.name;
    final title = rawTitle?.trim() ?? '';
    final low = title.toLowerCase();
    final notes = [
      if (low.contains('forced') || low.contains('forzad')) 'forzados',
      if (low.contains('sdh') || low.contains('sordos') || low.contains('hearing') || low.contains('cc)'))
        'para sordos',
      if (low.contains('comment') || low.contains('comentario')) 'comentarios',
      if (low.contains('descri')) 'audiodescripción',
    ];
    // Without a known language the title is all there is.
    final name = lang ?? (title.isNotEmpty ? title : _rawLang(code) ?? 'Sin idioma indicado');
    return (name: name, region: lang == null ? null : _region(low), notes: notes);
  }

  static ({String name, String? region, List<String> notes}) audioParts(AudioTrack a) {
    final p = _parts(a.language, a.title);
    return (
      name: p.name,
      region: p.region,
      notes: [...p.notes, _channels(a.channelscount), _audioCodec(a.codec)].where((x) => x.isNotEmpty).toList(),
    );
  }

  static ({String name, String? region, List<String> notes}) subtitleParts(SubtitleTrack s) =>
      _parts(s.language, s.title);

  /// "Español (Latinoamérica, 5.1, Dolby Digital Plus)". The region only when
  /// the language appears more than once (Spain's and Latin America's
  /// Spanish); the track's title otherwise just repeats the language.
  static List<String> labels(List<({String name, String? region, List<String> notes})> parts) {
    final count = <String, int>{};
    for (final p in parts) {
      count[p.name] = (count[p.name] ?? 0) + 1;
    }
    return [
      for (final p in parts)
        () {
          final extra = [if (p.region != null && count[p.name]! > 1) p.region!, ...p.notes];
          return extra.isEmpty ? p.name : '${p.name} (${extra.join(', ')})';
        }(),
    ];
  }
}
