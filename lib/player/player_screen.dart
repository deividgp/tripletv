import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:provider/provider.dart';

import '../addons/addon.dart';
import '../addons/addon_manager.dart';
import '../core/desktop_window.dart';
import '../core/device.dart';
import '../core/lang.dart';
import '../core/vpn.dart';
import '../state/app_state.dart';
import '../state/channel_numbers.dart';
import '../state/epg_service.dart';
import '../state/my_list.dart';
import '../state/subtitle_memory.dart';
import '../state/watch_history.dart';
import '../xtream/models.dart';
import '../ui/catalog.dart' show channelForNumber, livePlaylist;
import '../ui/widgets/focusable.dart';
import '../ui/widgets/tv_text_field.dart';
import '../stremio/sources_dialog.dart';
import '../stremio/stremio.dart';
import 'android_video_surface.dart';
import 'net_health.dart';
import '../xtream/xtream_client.dart';
import 'play_item.dart';
import 'subtitle_style.dart';
import '../ui/screens/subtitle_style_screen.dart';
import 'subtitle_search_panel.dart';

/// The standard frame rate closest to a measured one (within 2 %), or null.
double? snapFrameRate(double fps) {
  const standard = [23.976, 24.0, 25.0, 29.97, 30.0, 48.0, 50.0, 59.94, 60.0];
  if (fps <= 0) return null;
  double? best;
  for (final r in standard) {
    final err = (fps - r).abs() / r;
    if (err < 0.02 && (best == null || err < (fps - best).abs() / best)) best = r;
  }
  return best;
}

enum _Panel { none, audio, subtitles, search, info, subStyle, channels }

class PlayerScreen extends StatefulWidget {
  final List<PlayItem> playlist;
  final int initialIndex;

  /// Resume position for the first item.
  final Duration? startAt;

  const PlayerScreen({super.key, required this.playlist, required this.initialIndex, this.startAt});

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

/// Floating cards over the video (messages, number, error, next episode):
/// one surface and one corner radius.
const _kChrome = Color(0xE6111216);
const _kChromeRadius = 12.0;

/// mpv's read-ahead buffer: more room on computers, where memory is plenty,
/// so a slow connection can preload further.
final int _kCacheBytes = (Platform.isAndroid ? 96 : 192) * 1024 * 1024;

class _PlayerScreenState extends State<PlayerScreen> {
  late final Player _player = Player(
    configuration: PlayerConfiguration(title: kAppName, bufferSize: _kCacheBytes),
  );

  /// Desktop: media_kit's texture output. Android uses [AndroidVideoSurface]
  /// instead (the texture output shows nothing on some TVs).
  late final VideoController _video = VideoController(_player);
  final _videoKey = GlobalKey<VideoState>();

  /// Bottom OSD, measured to lift the subtitles above it while it is shown.
  final _osdBottomKey = GlobalKey();
  final _retryFocus = FocusNode(debugLabel: 'player-retry');
  bool _errorFocused = false;

  /// Android: black over the video until its first frames play. When the
  /// native video view appears, Android swaps Flutter's layer and the last
  /// image before it (the list, the resume dialog) stayed frozen on screen
  /// under the controls until mpv drew.
  bool _cover = Platform.isAndroid;
  Duration? _coverPos;
  Timer? _coverTimer;
  double _subLift = 0;

  /// Player options that must be set before the first open().
  late final Future<void> _ready;
  final List<StreamSubscription> _subs = [];

  late int _index = widget.initialIndex;

  /// The list being zapped through (can change when jumping by channel number).
  late List<PlayItem> _playlist = widget.playlist;
  PlayItem get _item => _playlist[_index];

  /// Live: automatic reconnection.
  static const _maxRetries = 5;
  int _retries = 0;
  DateTime? _bufferingSince;
  Timer? _watchdog;

  /// Connection against the video's bitrate; the preload after a stall
  /// (seconds) follows it.
  NetHealth _net = NetHealth();
  NetVerdict _netVerdict = NetVerdict.unknown;
  double _pauseWait = 1;
  bool _netWarned = false;
  int _netSamples = 0;
  Timer? _netTimer;

  /// "Canal anterior".
  List<PlayItem>? _prevPlaylist;
  int? _prevIndex;

  /// Channel number being typed.
  String _numBuf = '';
  Timer? _numTimer;

  /// Next episode countdown (seconds left), or null.
  int? _nextIn;
  Timer? _nextTimer;
  final _nextFocus = FocusNode(debugLabel: 'player-next');

  /// Bumped on every [_open] so late async results for the previous item are dropped.
  int _gen = 0;
  ContentInfo? _enriched;
  bool _autoSubsDone = false;
  int _vpnTries = 0;

  Tracks _tracks = const Tracks();
  Track _track = const Track();
  bool _playing = false;
  bool _buffering = true;
  Duration _pos = Duration.zero;
  Duration _dur = Duration.zero;
  String? _error;
  double _subDelay = 0;
  // VLC-style sync: playback time when the line was heard / when its text appeared.
  Duration? _audioMark;
  Duration? _textMark;
  int? _channels;
  String? _appliedAf;

  bool _overlay = true;

  /// Live: the "what's on" banner shown on every channel change.
  bool _banner = false;
  Timer? _bannerTimer;
  _Panel _panel = _Panel.none;
  Timer? _hideTimer;
  String? _toast;
  Timer? _toastTimer;
  bool _fullscreen = false;

  final _rootFocus = FocusNode(debugLabel: 'player-root');
  final _playFocus = FocusNode(debugLabel: 'player-play');
  final _backFocus = FocusNode(debugLabel: 'player-back');
  final _sliderFocus = FocusNode(debugLabel: 'player-progress', skipTraversal: true);
  final _barKey = GlobalKey<_ProgressBarState>();

  // History / resume.
  // Read in initState: dispose() cannot look up providers (that threw, so the
  // player was never released and kept playing in the background).
  late final WatchHistory _history;

  // Android: pause when the app goes to the background; screen refresh rate.
  AppLifecycleListener? _lifecycle;
  bool _pausedInBackground = false;
  static const _display = MethodChannel('tripletv/display');
  int _fpsGen = -1;
  double? _displayHz;
  final _delayCtrl = TextEditingController(text: '0.00');
  Duration _lastSaved = Duration.zero;

  // Skip intro / credits.
  List<SkipSegment> _segments = const [];
  SkipSegment? _activeSegment;
  final Set<SkipSegment> _autoSkipped = {};
  bool _segmentsLoaded = false;
  Duration? _introMarkStart;
  final _skipFocus = FocusNode(debugLabel: 'player-skip');

  AppSettings get _settings => context.read<AppState>().settings;
  AddonManager get _addons => context.read<AddonManager>();

  /// Android: the screen stays on while playing (paused, it may sleep).
  void _keepScreenOn(bool on) {
    if (!Platform.isAndroid) return;
    _display.invokeMethod('keepScreenOn', on).catchError((_) {});
  }

  /// Phones: lying down and full screen while watching; upright again after.
  void _touchFullScreen(bool on) {
    if (!Device.touch) return;
    if (on) {
      SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else {
      SystemChrome.setPreferredOrientations(const []);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
  }

  /// Touch: a double tap on the left or right third goes back or forward 10 s.
  double? _doubleTapX;

  void _onDoubleTap() {
    if (!Device.touch) {
      _toggleFullscreen();
      return;
    }
    final x = _doubleTapX, w = MediaQuery.sizeOf(context).width;
    if (x == null || _item.isLive) return;
    if (x < w / 3) {
      _seek(-10);
      _showToast('−10 s', seconds: 1);
    } else if (x > w * 2 / 3) {
      _seek(10);
      _showToast('+10 s', seconds: 1);
    }
  }

  @override
  void initState() {
    super.initState();
    _touchFullScreen(true);
    // The video output must be set up before the first open().
    _ready = Platform.isAndroid ? AndroidVideoSurface.configure(_player) : Future.sync(() => _video);
    _history = context.read<WatchHistory>();
    final s = context.read<AppState>().settings;
    final native = _player.platform;
    if (native is NativePlayer) {
      // Preferred languages: mpv picks the matching audio/subtitle track itself.
      native.setProperty('alang', mpvLangList(s.audioLangs));
      native.setProperty('slang', mpvLangList(s.subtitleLangs));
      native.setProperty('network-timeout', '20');
      native.setProperty('sub-codepage', 'auto');
      // Live streams: let FFmpeg reconnect by itself on network hiccups.
      native.setProperty(
        'stream-lavf-o',
        'reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,reconnect_delay_max=4',
      );
    }
    _netTimer = Timer.periodic(const Duration(seconds: 2), (_) => _sampleNet());
    // Live: a stream stuck buffering for 20 s is reopened.
    _watchdog = Timer.periodic(const Duration(seconds: 5), (_) {
      final since = _bufferingSince;
      if (_item.isLive &&
          _buffering &&
          since != null &&
          DateTime.now().difference(since) > const Duration(seconds: 20)) {
        _bufferingSince = null;
        _retryLive('la señal se ha quedado parada');
      }
    });
    _applyAudio(s);
    _subs.addAll([
      _player.stream.tracks.listen((t) {
        setState(() => _tracks = t);
        _scheduleAutoSubs();
      }),
      _player.stream.track.listen((t) {
        final audioChanged = t.audio.id != _track.audio.id;
        setState(() => _track = t);
        if (audioChanged) _channels = null;
        _readSid();
      }),
      // A downloaded file is reported with its URI as id, the list has it by number.
      _player.stream.tracks.listen((_) => _readSid()),
      _player.stream.playing.listen((p) {
        setState(() => _playing = p);
        _keepScreenOn(p);
        if (p) _scheduleAutoSubs();
      }),
      _player.stream.buffering.listen((b) {
        _bufferingSince = b ? (_bufferingSince ?? DateTime.now()) : null;
        setState(() => _buffering = b);
      }),
      _player.stream.audioParams.listen((p) {
        if (p.channelCount != _channels) setState(() => _channels = p.channelCount);
      }),
      _player.stream.position.listen(_onPosition),
      _player.stream.duration.listen((d) {
        setState(() => _dur = d);
        if (d > Duration.zero && !_segmentsLoaded) _loadSegments();
      }),
      _player.stream.error.listen((raw) {
        final e = _withoutCredentials(raw);
        if (_handleAudioFilterError(e)) return;
        if (_item.isLive && _retryLive(e)) return;
        if (!_item.isLive && _tryVpn()) return;
        setState(() => _error = e);
        _explainError();
      }),
      _player.stream.completed.listen((c) {
        if (!c) return;
        if (_item.isLive) {
          _retryLive('el canal ha dejado de emitir');
          return;
        }
        _history.record(_item, _dur, _dur, completed: true);
        if (_index >= _playlist.length - 1) {
          // Nothing after it (a film, the last episode): back to where it was
          // opened from, instead of a paused black screen.
          final gen = _gen;
          Future.delayed(const Duration(milliseconds: 1500), () {
            if (mounted && gen == _gen && _player.state.completed) _exit();
          });
          return;
        }
        if (_item.content.kind == ContentKind.episode) {
          _startNextCountdown();
        } else {
          _open(_index + 1);
        }
      }),
    ]);
    if (Platform.isAndroid) {
      _lifecycle = AppLifecycleListener(onStateChange: _onLifecycle);
      _subs.add(
        _player.stream.width.listen((w) {
          if (w != null && w > 0) _matchFrameRate();
        }),
      );
    }
    HardwareKeyboard.instance.addHandler(_anyKey);
    _open(_index, start: widget.startAt);
    _fullscreen = DesktopWindow.isFullScreen;
  }

  @override
  void dispose() {
    // Not synchronously: listeners would rebuild while the tree is locked.
    final item = _item, pos = _pos, dur = _dur, history = _history;
    if (!item.isLive && dur > Duration.zero && pos >= const Duration(seconds: 5)) {
      Future.microtask(() => history.record(item, pos, dur));
    }
    _skipFocus.dispose();
    _nextFocus.dispose();
    _lifecycle?.dispose();
    _delayCtrl.dispose();
    _channelScroll?.dispose();
    if (_displayHz != null) _display.invokeMethod('matchFrameRate', 0).catchError((_) => null);
    _watchdog?.cancel();
    _netTimer?.cancel();
    _numTimer?.cancel();
    _nextTimer?.cancel();
    HardwareKeyboard.instance.removeHandler(_anyKey);
    for (final s in _subs) {
      s.cancel();
    }
    _hideTimer?.cancel();
    _bannerTimer?.cancel();
    _toastTimer?.cancel();
    _player.dispose();
    _rootFocus.dispose();
    _retryFocus.dispose();
    _panelScope.dispose();
    _coverTimer?.cancel();
    _playFocus.dispose();
    _backFocus.dispose();
    _sliderFocus.dispose();
    if (_fullscreen) DesktopWindow.setFullScreen(false);
    _keepScreenOn(false);
    _touchFullScreen(false);
    super.dispose();
  }

  // --- playback -----------------------------------------------------------

  /// [start]: explicit position; otherwise the saved one (next episode, zapping
  /// back to something half-watched).
  Future<void> _open(int index, {Duration? start, bool retry = false}) async {
    if (_gen > 0 && !retry) _saveProgress(); // the item we are leaving
    if (!retry) _retries = 0;
    _cancelNext();
    _coverVideo();
    _gen++;
    setState(() {
      _index = index;
      _enriched = null;
      _autoSubsDone = false;
      _error = null;
      _buffering = true;
      _pos = Duration.zero;
      _dur = Duration.zero;
      _subDelay = 0;
      _delayCtrl.text = '0.00';
      _channels = null;
      _audioMark = null;
      _textMark = null;
      _segments = const [];
      _activeSegment = null;
      _autoSkipped.clear();
      _segmentsLoaded = false;
      _introMarkStart = null;
      _lastSaved = Duration.zero;
      _net = NetHealth(live: _playlist[index].isLive);
      _netVerdict = NetVerdict.unknown;
      _netWarned = false;
      _netSamples = 0;
    });
    // Live: the cable-style banner (OK opens the controls); VOD: the controls.
    if (_item.isLive) {
      if (!retry) _showBanner();
    } else {
      _showOverlay(focusButtons: false);
    }
    final from = start ?? (_gen > 1 ? _history.resumePoint(_item.id) : null);
    if (from != null && _gen > 1) _showToast('Reanudando desde ${_fmt(from)}');
    if (_item.isLive && !retry) _history.record(_item, Duration.zero, Duration.zero);
    await _ready;
    if (!mounted) return;
    // Through the app's WireGuard tunnel when it is up (Ajustes → VPN).
    final proxy = Vpn.instance.proxy;
    final native = _player.platform;
    if (native is NativePlayer) {
      await native.setProperty('http-proxy', proxy == null ? '' : 'http://$proxy');
      await _setPauseWait(1);
    }
    await _player.open(
      Media(_rebased(_item.url), httpHeaders: {'User-Agent': _settings.userAgent, ...?_item.headers}, start: from),
    );
  }

  // --- connection ---------------------------------------------------------

  /// Reads mpv's download speed, bitrates and buffer; warns once when the
  /// connection is slower than the video and lengthens the preload after a
  /// stall so it stops less often.
  Future<void> _sampleNet() async {
    final native = _player.platform;
    if (native is! NativePlayer || _error != null || (!_playing && !_buffering)) return;
    final gen = _gen;
    Future<String?> get(String k) async {
      try {
        return await native.getProperty(k);
      } catch (_) {
        return null;
      }
    }

    double? num(String? v) => double.tryParse(v ?? '');
    final speed = num(await get('cache-speed'));
    final idle = await get('demuxer-cache-idle');
    final buffer = num(await get('demuxer-cache-duration'));
    final vbr = num(await get('video-bitrate'));
    final abr = num(await get('audio-bitrate'));
    if (!_item.isLive && _netSamples == 0) {
      _net.setFile(bytes: int.tryParse(await get('file-size') ?? ''), duration: _dur);
    }
    if (!mounted || gen != _gen) return;
    _net.add(speed: speed, videoBitrate: vbr, audioBitrate: abr, idle: idle == 'yes', buffer: buffer);
    _netSamples++;
    final v = _net.verdict;
    final wait = _net.pauseWait(cacheBytes: _kCacheBytes, live: _item.isLive);
    if (wait != _pauseWait) await _setPauseWait(wait);
    if (!mounted || gen != _gen) return;
    if (v != _netVerdict || _buffering) setState(() => _netVerdict = v);
    if (v == NetVerdict.short && !_netWarned && _netSamples >= 5) {
      _netWarned = true;
      final s = _net.speed, n = _net.need;
      if (s != null && n != null) {
        _showToast(
          'Tu conexión (${mbps(s)}) no llega a lo que pide el vídeo (${mbps(n)}): '
          'se parará a precargar ${_pauseWait.round()} s cuando haga falta.'
          '${_item.fromSource ? ' Una fuente de menos calidad irá más fluida.' : ''}',
          seconds: 10,
        );
      }
    }
    // Every minute, what the connection gave (live streams arrive at their own
    // pace, so they say nothing about it).
    final s = _net.speed;
    if (!_item.isLive && s != null && _netSamples % 30 == 0) {
      unawaited(LinkSpeeds.record(_item.fromSource ? 'debrid' : 'iptv', s));
    }
  }

  Future<void> _setPauseWait(double seconds) async {
    _pauseWait = seconds;
    final native = _player.platform;
    if (native is NativePlayer) {
      try {
        await native.setProperty('cache-pause-wait', seconds.toStringAsFixed(0));
      } catch (_) {}
    }
  }

  /// The spinner, and while preloading on a slow connection how far it got
  /// and why.
  Widget _bufferingView() {
    final s = _net.speed, n = _net.need;
    final slow = _netVerdict == NetVerdict.short || _netVerdict == NetVerdict.tight;
    if (!slow || s == null || n == null) return const CircularProgressIndicator();
    return Container(
      padding: const EdgeInsets.fromLTRB(28, 22, 28, 18),
      decoration: BoxDecoration(color: _kChrome, borderRadius: BorderRadius.circular(_kChromeRadius)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(),
          const SizedBox(height: 16),
          Text(
            _pauseWait > 1
                ? 'Precargando ${_net.buffer.floor().clamp(0, _pauseWait.round())} de ${_pauseWait.round()} s'
                : 'Cargando',
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          Text(
            'Tu conexión: ${mbps(s)} · el vídeo pide ${mbps(n)}',
            style: const TextStyle(color: Colors.white70, fontSize: 16),
          ),
        ],
      ),
    );
  }

  /// Top bar: "Conexión justa" / "Conexión lenta" when it is not keeping up.
  Widget? _netChip() {
    final (label, color) = switch (_netVerdict) {
      NetVerdict.tight => ('Conexión justa', Colors.amber),
      NetVerdict.short => ('Conexión lenta', Colors.redAccent),
      _ => (null, null),
    };
    if (label == null) return null;
    final s = _net.speed, n = _net.need;
    return Padding(
      padding: const EdgeInsets.only(left: 16),
      child: Tooltip(
        message: s != null && n != null ? '${mbps(s)} de ${mbps(n)} que pide el vídeo' : '',
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.network_check, color: color, size: 22),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(color: color, fontSize: 17, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }

  void _coverVideo() {
    if (!Platform.isAndroid) return;
    _cover = true;
    _coverPos = null;
    _coverTimer?.cancel();
  }

  void _uncover() {
    _coverTimer?.cancel();
    if (_cover && mounted) setState(() => _cover = false);
  }

  // --- progress -----------------------------------------------------------

  void _onPosition(Duration p) {
    if (_cover) {
      // Time moving on with a picture = frames are being shown. Audio-only
      // streams (radio) never have one: they stay on black.
      final first = _coverPos ??= p;
      final hasPicture = (_player.state.width ?? 0) > 0;
      if (hasPicture && (p - first).abs() > const Duration(milliseconds: 300)) _uncover();
    }
    setState(() => _pos = p);
    if (_item.isLive && _retries > 0 && p > const Duration(seconds: 20)) _retries = 0;
    if (_item.isLive || _dur == Duration.zero) return;
    if ((p - _lastSaved).abs() >= const Duration(seconds: 10)) _saveProgress();
    _checkSegments(p);
  }

  void _saveProgress() {
    if (_item.isLive || _dur == Duration.zero || _pos < const Duration(seconds: 5)) return;
    _lastSaved = _pos;
    _history.record(_item, _pos, _dur);
  }

  // --- skip intro ---------------------------------------------------------

  Future<void> _loadSegments() async {
    _segmentsLoaded = true;
    final provider = _addons.skipProvider;
    if (provider == null || _item.isLive) return;
    final gen = _gen;
    final chapters = <Chapter>[];
    final native = _player.platform;
    if (native is NativePlayer) {
      try {
        final n = int.tryParse(await native.getProperty('chapter-list/count')) ?? 0;
        final starts = <Duration>[];
        final titles = <String>[];
        for (var i = 0; i < n; i++) {
          final t = double.tryParse(await native.getProperty('chapter-list/$i/time')) ?? 0;
          starts.add(Duration(milliseconds: (t * 1000).round()));
          titles.add(await native.getProperty('chapter-list/$i/title'));
        }
        for (var i = 0; i < n; i++) {
          chapters.add(Chapter(titles[i], starts[i], i + 1 < n ? starts[i + 1] : _dur));
        }
      } catch (_) {}
    }
    final segs = await provider.segments(_item.content, chapters, _dur);
    if (mounted && gen == _gen) setState(() => _segments = segs);
  }

  void _checkSegments(Duration p) {
    final seg = _segments.where((s) => s.contains(p)).firstOrNull;
    if (seg == _activeSegment) return;
    setState(() => _activeSegment = seg);
    if (seg == null) return;
    final provider = _addons.skipProvider;
    if (provider != null && provider.autoSkip && !_autoSkipped.contains(seg)) {
      _autoSkipped.add(seg);
      _skip(seg);
      _showToast('${seg.label} ✓');
    } else if (!_overlay) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _activeSegment == seg) _skipFocus.requestFocus();
      });
    }
  }

  void _skip(SkipSegment seg) {
    setState(() => _activeSegment = null);
    if (seg.toNext && _index < _playlist.length - 1) {
      _history.record(_item, _dur, _dur, completed: true);
      _open(_index + 1);
    } else {
      _player.seek(seg.end);
    }
    _rootFocus.requestFocus();
  }

  /// Two presses: start of the intro, then its end. Remembered for the series.
  Future<void> _markIntro() async {
    final provider = _addons.skipProvider;
    if (provider == null) {
      _showToast('Activa el addon "Saltar intro"');
      return;
    }
    if (_introMarkStart == null) {
      setState(() => _introMarkStart = _pos);
      _showToast('Inicio de la intro marcado en ${_fmt(_pos)}. Pulsa otra vez cuando acabe.');
      return;
    }
    final start = _introMarkStart!;
    final end = _pos;
    setState(() => _introMarkStart = null);
    if (end - start < const Duration(seconds: 5)) {
      _showToast('La intro tiene que durar más de 5 segundos');
      return;
    }
    await provider.rememberIntro(_item.content, start, end);
    _showToast('Intro guardada (${_fmt(start)}–${_fmt(end)}) para todos los episodios');
    _segmentsLoaded = false;
    _loadSegments();
  }

  static String _fmt(Duration d) {
    final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
    final mm = m.toString().padLeft(2, '0'), ss = s.toString().padLeft(2, '0');
    return h > 0 ? '$h:$mm:$ss' : '$mm:$ss';
  }

  void _exit() {
    _saveProgress();
    Navigator.of(context).pop();
  }

  void _zap(int delta) {
    if (_playlist.length < 2) return;
    _go(_playlist, (_index + delta) % _playlist.length);
  }

  /// Opens [index] of [list], remembering the current channel for "Canal anterior".
  void _go(List<PlayItem> list, int index) {
    if (_item.isLive && (list[index].id != _item.id)) {
      _prevPlaylist = _playlist;
      _prevIndex = _index;
    }
    _playlist = list;
    _open(index);
  }

  void _previousChannel() {
    final list = _prevPlaylist, i = _prevIndex;
    if (list == null || i == null || i >= list.length) {
      _showToast('No hay canal anterior');
      return;
    }
    _go(list, i);
  }

  // --- live reconnection --------------------------------------------------

  /// Reopens a live channel that failed or stopped. False when giving up.
  bool _retryLive(String reason) {
    // Automatic VPN: a second failure in a row may be the connection itself.
    if (_retries >= 1 && _tryVpn()) return true;
    if (_retries >= _maxRetries) {
      _showToast('No se pudo recuperar la señal');
      return false;
    }
    _retries++;
    final gen = _gen;
    _showToast('Reconectando… ($_retries/$_maxRetries)');
    Future.delayed(Duration(seconds: 2 * _retries), () {
      if (mounted && gen == _gen) _open(_index, retry: true);
    });
    return true;
  }

  /// Automatic VPN mode brings the tunnel up and reopens the stream through
  /// it; with the tunnel already up, the next saved VPN is tried (rotation).
  /// False when it does not apply.
  /// mpv errors quote the stream URL, which carries the username and password
  /// (/live/user/pass/123.ts): they are shown on screen, so those go.
  /// mpv only says "Failed to open": ask the stream itself why. The usual
  /// cause is the account's connection limit (a series on another device).
  Future<void> _explainError() async {
    final app = context.read<AppState>();
    final client = app.client;
    final gen = _gen;
    // Only the list's own streams (not another source's links).
    if (client == null || !client.profile.bases.any(_item.url.startsWith) && !_item.url.startsWith(client.base)) return;
    final status = await client.streamStatus(_rebased(_item.url));
    if (!mounted || gen != _gen || _error == null || !XtreamClient.isConnectionLimit(status)) return;
    final max = int.tryParse('${app.userInfo?['max_connections'] ?? ''}');
    setState(
      () => _error =
          'Tu cuenta ya está en uso en otro aparato'
          '${max == null ? '' : ' (permite $max ${max == 1 ? 'reproducción' : 'reproducciones'} a la vez)'}. '
          'Cierra la reproducción allí y pulsa Reintentar.',
    );
  }

  String _withoutCredentials(String text) {
    final p = context.read<AppState>().client?.profile;
    var t = text;
    for (final secret in [p?.password, p?.username]) {
      if (secret != null && secret.length >= 3) t = t.replaceAll(secret, '…');
    }
    return t.replaceAll(RegExp(r'\?[^\s]*password=[^\s&]*'), '');
  }

  /// The list's link failed (or the user wants another): pick a Stremio
  /// source for this title and play it in its place.
  Future<void> _otherSource() async {
    final s = await pickSource(context, _item);
    if (s == null || !mounted) return;
    _playlist = [..._playlist]..[_index] = withSource(_item, s);
    _open(_index, retry: true);
  }

  /// [url] on the list's current address: the playlist was built before the
  /// client may have moved to an alternative one (see XtreamClient.findRoute).
  String _rebased(String url) {
    final client = context.read<AppState>().client;
    if (client == null) return url;
    for (final b in client.profile.bases) {
      if (b != client.base && url.startsWith('$b/')) return '${client.base}${url.substring(b.length)}';
    }
    return url;
  }

  /// The stream failed: if the list itself no longer answers on this route
  /// (operator block, VPN address refused), look for another route (other
  /// address, VPN) and reopen. A failure the list still answers to (a dead
  /// channel, the account's connection limit) is not a route problem.
  /// False when it does not apply.
  bool _tryVpn() {
    final client = context.read<AppState>().client;
    final vpn = Vpn.instance;
    if (client == null || _vpnTries >= 2) return false;
    if (client.profile.bases.length < 2 && !vpn.mayUse) return false;
    _vpnTries++;
    final gen = _gen;
    final before = (client.base, vpn.active ? vpn.current?.id : null);
    _showToast('Comprobando la conexión con la lista…');
    () async {
      if (await client.routeWorks()) return null;
      if (mounted && gen == _gen) _showToast('Buscando otra ruta (direcciones alternativas y VPN)…');
      return await client.findRoute();
    }().then((found) {
      if (!mounted || gen != _gen) return;
      if (found == null) {
        // The list answers: the problem is this stream.
        if (_item.isLive && _retryLive('el canal no responde')) return;
        setState(() => _error ??= 'La lista responde, pero este contenido no se puede abrir ahora');
        _explainError();
        return;
      }
      if (found) {
        final now = (client.base, vpn.active ? vpn.current?.id : null);
        final host = Uri.tryParse(client.base)?.host ?? client.base;
        _showToast(
          now == before ? 'Reintentando…' : 'Conectado por $host${vpn.active ? ' con VPN ${vpn.configName}' : ''}',
        );
        _open(_index, retry: true);
      } else {
        setState(() => _error = 'No se llega a la lista por ninguna dirección${vpn.configured ? ' ni VPN' : ''}');
      }
    });
    return true;
  }

  // --- next episode -------------------------------------------------------

  void _startNextCountdown() {
    _nextTimer?.cancel();
    setState(() => _nextIn = 10);
    _hideTimer?.cancel();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _nextFocus.requestFocus();
    });
    _nextTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      final left = (_nextIn ?? 0) - 1;
      if (left <= 0) {
        _playNext();
      } else {
        setState(() => _nextIn = left);
      }
    });
  }

  void _cancelNext() {
    _nextTimer?.cancel();
    _nextTimer = null;
    if (_nextIn != null && mounted) setState(() => _nextIn = null);
    _nextIn = null;
  }

  void _playNext() {
    _cancelNext();
    if (_index < _playlist.length - 1) _open(_index + 1);
  }

  // --- channel numbers ----------------------------------------------------

  void _typeDigit(int d) {
    _numTimer?.cancel();
    setState(() => _numBuf = ('$_numBuf$d').substring(_numBuf.length >= 4 ? 1 : 0));
    _numTimer = Timer(const Duration(milliseconds: 1600), _commitNumber);
  }

  void _commitNumber() {
    _numTimer?.cancel();
    final n = int.tryParse(_numBuf);
    setState(() => _numBuf = '');
    if (n != null) _jumpToNumber(n);
  }

  Future<void> _jumpToNumber(int n) async {
    final client = context.read<AppState>().client;
    final found = await channelForNumber(context, n);
    if (!mounted) return;
    if (found == null || client == null) {
      _showToast('No hay ningún canal con el número $n');
      return;
    }
    final (channels, i) = found;
    _go(livePlaylist(client, _settings, channels), i);
  }

  int? _digitOf(LogicalKeyboardKey k) {
    const digits = [
      LogicalKeyboardKey.digit0,
      LogicalKeyboardKey.digit1,
      LogicalKeyboardKey.digit2,
      LogicalKeyboardKey.digit3,
      LogicalKeyboardKey.digit4,
      LogicalKeyboardKey.digit5,
      LogicalKeyboardKey.digit6,
      LogicalKeyboardKey.digit7,
      LogicalKeyboardKey.digit8,
      LogicalKeyboardKey.digit9,
    ];
    const numpad = [
      LogicalKeyboardKey.numpad0,
      LogicalKeyboardKey.numpad1,
      LogicalKeyboardKey.numpad2,
      LogicalKeyboardKey.numpad3,
      LogicalKeyboardKey.numpad4,
      LogicalKeyboardKey.numpad5,
      LogicalKeyboardKey.numpad6,
      LogicalKeyboardKey.numpad7,
      LogicalKeyboardKey.numpad8,
      LogicalKeyboardKey.numpad9,
    ];
    final i = digits.indexOf(k);
    if (i >= 0) return i;
    final j = numpad.indexOf(k);
    return j >= 0 ? j : null;
  }

  /// Absolute seek. [fast]: to the nearest keyframe, which on long jumps
  /// in network streams is far quicker than a frame-exact seek.
  Future<void> _seekTo(Duration d, {bool fast = false}) async {
    final native = _player.platform;
    if (fast && native is NativePlayer) {
      await native.command(['seek', (d.inMilliseconds / 1000).toStringAsFixed(3), 'absolute+keyframes']);
    } else {
      await _player.seek(d);
    }
  }

  /// ←/→ with the controls hidden: the same as on the progress bar (move a
  /// marker, faster while held, one seek when the keys stop). Seeking on every
  /// press, and on every auto-repeat of a held key, reloaded the video over
  /// and over with no idea of where it was going.
  void _scrub(bool forward, {required bool repeat}) {
    if (_item.isLive || _dur == Duration.zero) return;
    final shown = _overlay && _barKey.currentState != null;
    if (!_overlay) setState(() => _overlay = true);
    _restartHideTimer();
    void go() {
      if (!mounted) return;
      _sliderFocus.requestFocus();
      _barKey.currentState?.nudge(forward, repeat: repeat);
    }

    shown ? go() : WidgetsBinding.instance.addPostFrameCallback((_) => go());
  }

  void _seek(int seconds) {
    if (_item.isLive || _dur == Duration.zero) return;
    var t = _pos + Duration(seconds: seconds);
    if (t < Duration.zero) t = Duration.zero;
    if (t > _dur) t = _dur;
    _player.seek(t);
    _showOverlay(focusButtons: false);
  }

  Future<void> _toggleFullscreen() async {
    if (!Platform.isWindows && !Platform.isLinux) return;
    _fullscreen = !_fullscreen;
    DesktopWindow.setFullScreen(_fullscreen);
    setState(() {});
  }

  void _showToast(String msg, {int seconds = 4}) {
    _toastTimer?.cancel();
    setState(() => _toast = msg);
    _toastTimer = Timer(Duration(seconds: seconds), () {
      if (mounted) setState(() => _toast = null);
    });
  }

  // --- audio output -------------------------------------------------------

  /// Downmix for stereo / 2.1 setups, done by mpv's resampler (libswresample).
  ///
  /// No `af=lavfi=[...]` filters on purpose: the libmpv bundled by media_kit is
  /// built without FFmpeg's audio filters (not even `volume`), and a filter it
  /// cannot build leaves the video with no audio ("Audio filter initialized
  /// failed"). Measured with that library on a 5.1 test file:
  ///  - `stereo`: the centre channel (dialogue) goes into both speakers at -3 dB.
  ///  - `voice`: centre mix level up (clev) and surrounds down (slev): dialogue
  ///    about +5 dB over the normal mix, rear effects -3 dB.
  ///  - night mode: the Dolby dynamic range compression of AC3/E-AC3 tracks
  ///    (decoder option), which is what IPTV 5.1 usually is.
  static const _voiceMix = 'clev=1.3,slev=0.5';

  void _applyAudio(AppSettings s, {bool reinit = false}) {
    final native = _player.platform;
    if (native is! NativePlayer) return;
    final key = '${s.audioOutput}|${s.nightMode}';
    if (key == _appliedAf && !reinit) return;
    _appliedAf = key;
    native.setProperty('af', '');
    native.setProperty('audio-channels', s.audioOutput == 'auto' ? 'auto-safe' : 'stereo');
    if (s.audioOutput != 'auto') native.setProperty('audio-spdif', ''); // no AC3/DTS passthrough
    native.setProperty('audio-swresample-o', s.audioOutput == 'voice' ? _voiceMix : '');
    native.setProperty('ad-lavc-ac3drc', s.nightMode ? '1' : '0');
    if (reinit) _reloadAudio(native);
  }

  /// Mixer and decoder options apply when the audio chain is rebuilt:
  /// re-select the current track (a short gap in the sound).
  Future<void> _reloadAudio(NativePlayer native) async {
    final aid = await native.getProperty('aid');
    if (aid.isEmpty || aid == 'no') return;
    await native.setProperty('aid', 'no');
    await native.setProperty('aid', aid);
  }

  /// Audio-filter errors are not playback failures: never show them as one.
  bool _handleAudioFilterError(String e) {
    if (!RegExp(r'audio filter|lavfi', caseSensitive: false).hasMatch(e)) return false;
    final native = _player.platform;
    if (native is NativePlayer) native.setProperty('af', '');
    return true;
  }

  Future<void> _updateAudioSettings(AppSettings s) async {
    await context.read<AppState>().updateSettings(s);
    _applyAudio(s, reinit: true);
    setState(() {});
  }

  // --- subtitles ----------------------------------------------------------

  Future<ContentInfo> _enrichedContent() async {
    final gen = _gen;
    final e = _enriched ?? await _addons.enrich(_item.content);
    if (gen == _gen) _enriched = e;
    return e;
  }

  void _scheduleAutoSubs() {
    if (_autoSubsDone || _item.isLive || !_playing) return;
    _autoSubsDone = true;
    final gen = _gen;
    // Give mpv a moment to report every embedded track.
    Future.delayed(const Duration(seconds: 2), () async {
      if (!mounted || gen != _gen) return;
      // Restore what was used last time. Addons are only searched on request.
      await _restoreSubtitles(gen);
    });
  }

  /// The subtitle (or "off") chosen the last time this item was played.
  /// Returns true when one was restored.
  Future<bool> _restoreSubtitles(int gen) async {
    final c = await SubtitleMemory.instance.get(_item.id);
    if (c == null || !mounted || gen != _gen) return false;
    if (c.delay != 0) _setSubDelay(c.delay, remember: false);
    if (c.off) {
      await _player.setSubtitleTrack(SubtitleTrack.no());
      return true;
    }
    final path = c.path;
    if (path == null) return false;
    await _player.setSubtitleTrack(SubtitleTrack.uri(path, title: c.title ?? 'Guardados', language: c.language));
    _showToast('Subtítulos de la última vez${c.title != null ? ': ${c.title}' : ''}');
    return true;
  }

  Future<void> _loadResult(SubtitleResult r, {int? gen}) async {
    final g = gen ?? _gen;
    final file = await _addons.download(r);
    if (!mounted || g != _gen) return;
    final title = '${r.addonName} · ${langName(r.language)}';
    await _player.setSubtitleTrack(SubtitleTrack.uri(file.path, title: title, language: r.language));
    if (!_item.isLive) {
      SubtitleMemory.instance.rememberFile(_item.id, file, title: title, language: r.language).ignore();
    }
    _showToast('Subtítulos: ${r.addonName} · ${langName(r.language)}${r.hashMatch ? ' (sincronizados)' : ''}');
  }

  Future<void> _loadLocalFile() async {
    final files = await FilePicker.pickFiles(
      dialogTitle: 'Elige un subtítulo',
      type: FileType.custom,
      allowedExtensions: const ['srt', 'ass', 'ssa', 'vtt', 'sub'],
    );
    final path = files.firstOrNull?.path;
    if (path == null) return;
    final title = path.split(RegExp(r'[\\/]')).last;
    await _player.setSubtitleTrack(SubtitleTrack.uri(path, title: title));
    if (!_item.isLive) SubtitleMemory.instance.rememberFile(_item.id, File(path), title: title).ignore();
    _closePanel();
  }

  /// Home / switching apps on the TV: stop the sound. Films stay paused where
  /// they were; live channels are re-tuned on return (a paused live stream
  /// would come back minutes late or broken).
  void _onLifecycle(AppLifecycleState st) {
    if (st == AppLifecycleState.hidden || st == AppLifecycleState.paused) {
      if (_playing || _item.isLive) {
        _pausedInBackground = true;
        _saveProgress();
        _player.pause();
      }
    } else if (st == AppLifecycleState.resumed && _pausedInBackground) {
      _pausedInBackground = false;
      if (_item.isLive) {
        _open(_index, retry: true);
      } else {
        _showOverlay();
      }
    }
  }

  /// Switch the TV to a refresh rate that fits the video (25 fps -> 50 Hz,
  /// 23.976 fps -> 23.976 Hz). At 59.94 Hz those repeat frames unevenly,
  /// which looks like small jumps.
  Future<void> _matchFrameRate() async {
    final native = _player.platform;
    if (!_settings.matchFrameRate || native is! NativePlayer || _fpsGen == _gen) return;
    final gen = _fpsGen = _gen;
    // container-fps is often missing in IPTV streams; mpv's estimate needs a
    // few seconds of video to settle (23.81 at first for a 23.976 episode).
    double? fps;
    for (var i = 0; i < 8 && fps == null; i++) {
      await Future<void>.delayed(Duration(milliseconds: i == 0 ? 500 : 1500));
      if (!mounted || gen != _gen) return;
      final c = double.tryParse(await native.getProperty('container-fps')) ?? 0;
      fps = snapFrameRate(c);
      if (fps == null && i >= 2) {
        fps = snapFrameRate(double.tryParse(await native.getProperty('estimated-vf-fps')) ?? 0);
      }
    }
    if (fps == null || !mounted || gen != _gen) return;
    try {
      final hz = await _display.invokeMethod<double>('matchFrameRate', fps);
      debugPrint('[display] ${fps.toStringAsFixed(3)} fps -> ${hz ?? 0} Hz');
      if (hz != null && hz > 0 && mounted) setState(() => _displayHz = hz);
    } catch (e) {
      debugPrint('[display] $e');
    }
  }

  /// Turned on: the screen follows this video now. Off: back to its own rate.
  Future<void> _setMatchFrameRate(bool on) async {
    final app = context.read<AppState>();
    app.updateSettings(app.settings.copyWith(matchFrameRate: on));
    if (on) {
      _fpsGen = -1;
      await _matchFrameRate();
    } else if (_displayHz != null) {
      try {
        await _display.invokeMethod('matchFrameRate', 0);
      } catch (_) {}
      if (mounted) setState(() => _displayHz = null);
    }
  }

  void _setSubDelay(double d, {bool remember = true}) {
    d = (d * 100).roundToDouble() / 100;
    if (remember && !_item.isLive) SubtitleMemory.instance.rememberDelay(_item.id, d).ignore();
    _delayCtrl.text = d.toStringAsFixed(2);
    _subDelay = d;
    final native = _player.platform;
    if (native is NativePlayer) native.setProperty('sub-delay', d.toStringAsFixed(2));
    setState(() {});
  }

  /// Like VLC's "audio/subtitle bookmarks" (Shift+H, Shift+J, Shift+K): mark when
  /// you hear a line and when its text appears, in any order; the difference
  /// is added to the subtitle delay. Positive mpv sub-delay = shown later.
  void _syncMark({required bool audio}) {
    setState(() => audio ? _audioMark = _pos : _textMark = _pos);
    final a = _audioMark, t = _textMark;
    if (a == null || t == null) {
      _showToast(
        audio
            ? 'Audio marcado. Pulsa "Texto visto" cuando salga el subtítulo de esa frase'
            : 'Texto marcado. Pulsa "Audio escuchado" cuando oigas esa frase',
      );
      return;
    }
    final diff = (a - t).inMilliseconds / 1000.0;
    setState(() {
      _audioMark = null;
      _textMark = null;
    });
    if (diff.abs() > 60) {
      _showToast('Diferencia de ${diff.toStringAsFixed(1)} s: demasiado grande, vuelve a marcar');
      return;
    }
    _setSubDelay(_subDelay + diff);
    _showToast(
      'Subtítulos ${diff >= 0 ? 'retrasados' : 'adelantados'} ${diff.abs().toStringAsFixed(2)} s '
      '(retraso total ${_subDelay.toStringAsFixed(2)} s)',
    );
  }

  void _resetSyncMarks() => setState(() {
    _audioMark = null;
    _textMark = null;
  });

  /// mpv's number for the subtitle shown ("no" when off).
  String? _sid;

  Future<void> _readSid() async {
    final native = _player.platform;
    if (native is! NativePlayer) return;
    try {
      final sid = await native.getProperty('sid');
      if (mounted && sid != _sid) setState(() => _sid = sid);
    } catch (_) {}
  }

  bool _isCurrentSub(SubtitleTrack t) => t.id == _track.subtitle.id || (_sid != null && t.id == _sid);

  Iterable<AudioTrack> get _realAudio => _tracks.audio.where((t) => t.id != 'auto' && t.id != 'no');
  Iterable<SubtitleTrack> get _realSubtitles => _tracks.subtitle.where((t) => t.id != 'auto' && t.id != 'no');

  // --- overlay & keys -----------------------------------------------------

  /// Keeps the subtitles clear of the bottom controls: they move up while the
  /// OSD is shown and back down when it hides. Runs after every frame; it only
  /// acts when the height changes.
  void _syncSubtitleLift() {
    if (!mounted) return;
    var lift = 0.0;
    if (_overlay) {
      final box = _osdBottomKey.currentContext?.findRenderObject() as RenderBox?;
      // The top of the bottom OSD is 48 px of fading gradient: text over it reads fine.
      if (box != null && box.hasSize) lift = (box.size.height - 40).clamp(0.0, double.infinity);
    }
    if ((lift - _subLift).abs() < 1) return;
    // Also places the skip and next-episode cards above the controls.
    setState(() => _subLift = lift);
  }

  void _showBanner() {
    _bannerTimer?.cancel();
    setState(() {
      _banner = true;
      _overlay = false; // the banner replaces the controls
    });
    _bannerTimer = Timer(const Duration(seconds: 7), () {
      if (mounted) setState(() => _banner = false);
    });
  }

  void _showOverlay({bool focusButtons = true}) {
    _bannerTimer?.cancel();
    _banner = false;
    setState(() => _overlay = true);
    if (focusButtons && _panel == _Panel.none) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _playFocus.requestFocus());
    }
    _restartHideTimer();
  }

  void _hideOverlay() {
    _hideTimer?.cancel();
    setState(() {
      _overlay = false;
      _panel = _Panel.none;
    });
    _rootFocus.requestFocus();
  }

  void _restartHideTimer() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 6), () {
      if (mounted && _panel == _Panel.none && _playing) _hideOverlay();
    });
  }

  /// Remote navigation inside the bottom button row: ←/→ always move between
  /// the buttons (sorted by position, so the Spacer gap doesn't matter) and ↑
  /// goes to the progress bar, which is otherwise unreachable.
  KeyEventResult _buttonRowKeys(FocusNode row, KeyEvent e, {required bool hasProgress}) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    final focused = FocusManager.instance.primaryFocus;
    if (focused == null || focused == row) return KeyEventResult.ignored;
    if (k == LogicalKeyboardKey.arrowUp) {
      (hasProgress ? _sliderFocus : _backFocus).requestFocus();
      _restartHideTimer();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowDown) {
      _restartHideTimer();
      return KeyEventResult.handled;
    }
    if (k != LogicalKeyboardKey.arrowLeft && k != LogicalKeyboardKey.arrowRight) {
      return KeyEventResult.ignored;
    }
    final buttons = row.traversalDescendants.where((n) => n.canRequestFocus && n.context != null).toList()
      ..sort((a, b) => a.rect.left.compareTo(b.rect.left));
    final i = buttons.indexOf(focused);
    if (i < 0) return KeyEventResult.ignored;
    final j = i + (k == LogicalKeyboardKey.arrowRight ? 1 : -1);
    if (j >= 0 && j < buttons.length) buttons[j].requestFocus();
    _restartHideTimer();
    return KeyEventResult.handled;
  }

  /// The control that opened the panel: the remote goes back to it on close
  /// (it went to Pause, and the next →+OK changed channel by surprise).
  FocusNode? _panelOpener;
  final _panelScope = FocusScopeNode(debugLabel: 'player-panel');

  /// The channel list's position, made when it opens (on the channel playing).
  ScrollController? _channelScroll;

  void _openPanel(_Panel p) {
    if (p == _Panel.channels) {
      _channelScroll?.dispose();
      _channelScroll = null;
    }
    _hideTimer?.cancel();
    final f = FocusManager.instance.primaryFocus;
    if (_panel == _Panel.none && f != null && !_panelScope.descendants.contains(f)) _panelOpener = f;
    setState(() {
      _overlay = true;
      _panel = p;
    });
    // Panels without a preselected row (one audio track…) left the focus on
    // the panel itself, invisible: put it on the first row.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final pf = FocusManager.instance.primaryFocus;
      if (!mounted || (pf != null && pf != _panelScope && _panelScope.descendants.contains(pf))) return;
      final rows = _panelScope.traversalDescendants.where((n) => n.canRequestFocus && !n.skipTraversal);
      // The track in use when there is one (Desactivados was taken first, one OK
      // away from turning the subtitles off).
      final current = rows.where(
        (n) =>
            n.context?.findAncestorWidgetOfExactType<_TrackTile>()?.selected == true ||
            n.context?.findAncestorWidgetOfExactType<_CurrentRow>() != null,
      );
      (current.firstOrNull ?? rows.firstOrNull)?.requestFocus();
    });
  }

  void _closePanel() {
    setState(() => _panel = _Panel.none);
    _showOverlay(focusButtons: false);
    final back = _panelOpener;
    _panelOpener = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      (back != null && back.context != null && back.context!.mounted ? back : _playFocus).requestFocus();
    });
  }

  void _back() {
    if (_nextIn != null) {
      _cancelNext();
      _showOverlay();
      return;
    }
    if (_numBuf.isNotEmpty) {
      _numTimer?.cancel();
      setState(() => _numBuf = '');
      return;
    }
    if (_panel == _Panel.search) {
      _openPanel(_Panel.subtitles);
    } else if (_panel != _Panel.none) {
      _closePanel();
    } else if (_overlay) {
      // Paused or not: Back first takes the controls away, then leaves.
      _hideOverlay();
    } else if (_banner) {
      _bannerTimer?.cancel();
      setState(() => _banner = false);
    } else {
      Navigator.of(context).pop();
    }
  }

  /// Any key keeps the overlay alive while it is visible.
  bool _anyKey(KeyEvent e) {
    if (_overlay && _panel == _Panel.none) _restartHideTimer();
    return false;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;

    // Keys that work everywhere.
    // Escape only: on Android the Back button also arrives as a system back
    // (PopScope below); handling its key event too made one press act twice.
    if (k == LogicalKeyboardKey.escape) {
      if (e is KeyDownEvent) _back();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.mediaPlayPause) {
      _player.playOrPause();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.channelUp) {
      _zap(-1);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.channelDown) {
      _zap(1);
      return KeyEventResult.handled;
    }
    if (_panel == _Panel.none && _item.isLive) {
      // Channel numbers ("Mis números") from a keyboard or a remote with digits.
      final d = _digitOf(k);
      if (d != null && e is KeyDownEvent) {
        _typeDigit(d);
        return KeyEventResult.handled;
      }
      if (_numBuf.isNotEmpty &&
          (k == LogicalKeyboardKey.select || k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter)) {
        _commitNumber();
        return KeyEventResult.handled;
      }
      // The remote's Info key (or I): what's on, again.
      if ((k == LogicalKeyboardKey.info || k == LogicalKeyboardKey.keyI) && e is KeyDownEvent) {
        if (_banner) {
          _bannerTimer?.cancel();
          setState(() => _banner = false);
        } else {
          _showBanner();
        }
        return KeyEventResult.handled;
      }
      // "Last channel" button of TV remotes, or Backspace on a keyboard.
      if ((k == LogicalKeyboardKey.mediaLast || k == LogicalKeyboardKey.backspace) && e is KeyDownEvent) {
        _previousChannel();
        return KeyEventResult.handled;
      }
    }

    // With a control focused, the controls handle the keys. While only the info
    // banner is showing (e.g. right after zapping) arrows keep zapping/seeking.
    if (!_rootFocus.hasPrimaryFocus) return KeyEventResult.ignored;

    final live = _item.isLive;
    final ok =
        k == LogicalKeyboardKey.select ||
        k == LogicalKeyboardKey.enter ||
        k == LogicalKeyboardKey.numpadEnter ||
        k == LogicalKeyboardKey.gameButtonA;
    final seg = _activeSegment;
    if (ok && seg != null) {
      _skip(seg);
    } else if (ok || k == LogicalKeyboardKey.contextMenu) {
      _showOverlay();
    } else if (k == LogicalKeyboardKey.space) {
      _player.playOrPause();
      _showOverlay(focusButtons: false);
    } else if (live && k == LogicalKeyboardKey.arrowLeft && _playlist.length > 1) {
      // ← in live: the channel list, to change without leaving the picture.
      _openPanel(_Panel.channels);
    } else if (k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.arrowRight) {
      live ? _showOverlay() : _scrub(k == LogicalKeyboardKey.arrowRight, repeat: e is KeyRepeatEvent);
    } else if (k == LogicalKeyboardKey.arrowUp || k == LogicalKeyboardKey.pageUp) {
      live ? _zap(-1) : _showOverlay();
    } else if (k == LogicalKeyboardKey.arrowDown || k == LogicalKeyboardKey.pageDown) {
      live ? _zap(1) : _showOverlay();
    } else if (k == LogicalKeyboardKey.keyF || k == LogicalKeyboardKey.f11) {
      _toggleFullscreen();
    } else if (k == LogicalKeyboardKey.keyA) {
      _openPanel(_Panel.audio);
    } else if (k == LogicalKeyboardKey.keyS) {
      _openPanel(_Panel.subtitles);
    } else if (k == LogicalKeyboardKey.keyH) {
      _syncMark(audio: true);
    } else if (k == LogicalKeyboardKey.keyJ) {
      _syncMark(audio: false);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  // --- UI -------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncSubtitleLift());
    // The error card takes the remote once, so OK retries.
    if (_error == null) {
      _errorFocused = false;
    } else if (!_errorFocused) {
      _errorFocused = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _error != null) _retryFocus.requestFocus();
      });
    }
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Focus(
          focusNode: _rootFocus,
          autofocus: true,
          onKeyEvent: _onKey,
          child: MouseRegion(
            onHover: (_) {
              if (!_overlay) _showOverlay(focusButtons: false);
              _restartHideTimer();
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _overlay ? _hideOverlay() : _showOverlay(focusButtons: false),
              onDoubleTapDown: (d) => _doubleTapX = d.localPosition.dx,
              onDoubleTap: _onDoubleTap,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (Platform.isAndroid)
                    AndroidVideoSurface(player: _player)
                  else
                    Video(
                      key: _videoKey,
                      controller: _video,
                      controls: NoVideoControls,
                      // Drawn below by SubtitleOverlay, the same on every platform.
                      subtitleViewConfiguration: const SubtitleViewConfiguration(visible: false),
                    ),
                  // Not a Selector: it would keep the built overlay and miss the
                  // panel opening (inset and sample line).
                  SubtitleOverlay(
                    key: const ValueKey('subtitles'),
                    player: _player,
                    style: context.select<AppState, SubtitleStyle>((a) => a.settings.subtitleStyle),
                    lift: _subLift,
                    // Adjusting the look: the subtitles move beside the panel, and a
                    // sample line stands in when none is on screen.
                    rightInset: _panel == _Panel.subStyle ? 460 : 0,
                    sample: _panel == _Panel.subStyle
                        ? '—Así se verán los subtítulos.\n—Cambia cada opción con ← y →.'
                        : null,
                  ),
                  if (_cover) const ColoredBox(key: ValueKey('cover'), color: Colors.black),
                  // Keys keep every layer matched to its element when the ones before it come and go (the
                  // spinner flickers on every live buffering): unkeyed, the controls were rebuilt from
                  // scratch and the focused button was lost, so the remote stopped moving between them.
                  if (_buffering && _error == null) Center(key: const ValueKey('spinner'), child: _bufferingView()),
                  if (_error != null) KeyedSubtree(key: const ValueKey('error'), child: _errorBox()),
                  if (_overlay) ..._overlayLayers(context),
                  if (_banner && !_overlay && _panel == _Panel.none && _error == null && _item.isLive)
                    Positioned(
                      key: const ValueKey('banner'),
                      left: 48,
                      right: 48,
                      bottom: 40,
                      child: Center(
                        child: _LiveBanner(
                          streamId: int.tryParse(_item.id.substring(2)) ?? 0,
                          title: _item.title,
                          number: _channelNumber(),
                          logo: _item.logo,
                        ),
                      ),
                    ),
                  if (_activeSegment != null && _panel == _Panel.none)
                    Positioned(
                      key: const ValueKey('skip'),
                      right: 40,
                      bottom: _overlay ? _subLift + 56 : 60,
                      child: FocusableCard(
                        focusNode: _skipFocus,
                        radius: 8,
                        onTap: () => _skip(_activeSegment!),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.skip_next),
                              const SizedBox(width: 8),
                              Text(_activeSegment!.label, style: const TextStyle(fontSize: 20)),
                            ],
                          ),
                        ),
                      ),
                    ),
                  if (_panel != _Panel.none) KeyedSubtree(key: const ValueKey('panel'), child: _sidePanel(context)),
                  if (_numBuf.isNotEmpty)
                    Positioned(
                      key: const ValueKey('number'),
                      top: _overlay ? 128 : 24,
                      right: 32,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
                        decoration: BoxDecoration(color: _kChrome, borderRadius: BorderRadius.circular(_kChromeRadius)),
                        child: Text(
                          _numBuf.padRight(1),
                          style: const TextStyle(fontSize: 56, fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                  if (_nextIn != null && _index < _playlist.length - 1)
                    Positioned(
                      key: const ValueKey('next'),
                      right: 40,
                      bottom: _overlay ? _subLift + 56 : 48,
                      child: _nextCard(),
                    ),
                  if (_toast != null)
                    Positioned(
                      key: const ValueKey('toast'),
                      // Below the top bar while it is shown, not on top of it.
                      top: _overlay ? 128 : 24,
                      right: 32,
                      child: Container(
                        constraints: const BoxConstraints(maxWidth: 560),
                        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                        decoration: BoxDecoration(color: _kChrome, borderRadius: BorderRadius.circular(_kChromeRadius)),
                        child: Text(_toast!, style: const TextStyle(fontSize: 17)),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// "12 · Canal" when the channel has a number in "Mis números".
  String _titleWithNumber() {
    final n = _item.isLive ? _channelNumber() : null;
    return n == null ? _item.title : '$n · ${_item.title}';
  }

  /// The channel's number in "Mis números", if it has one.
  String? _channelNumber() {
    final id = int.tryParse(_item.id.substring(2));
    final numbers = context.read<ChannelNumbers>();
    return numbers.entries.where((e) => e.value.id == id).firstOrNull?.key.toString();
  }

  Widget _nextCard() {
    final next = _playlist[_index + 1];
    return Material(
      color: _kChrome,
      borderRadius: BorderRadius.circular(_kChromeRadius),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: SizedBox(
          width: 420,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Siguiente episodio en $_nextIn s', style: const TextStyle(color: Colors.white70)),
              const SizedBox(height: 6),
              Text(
                next.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  FilledButton.icon(
                    focusNode: _nextFocus,
                    onPressed: _playNext,
                    icon: const Icon(Icons.skip_next),
                    label: const Text('Ver ahora'),
                  ),
                  const SizedBox(width: 12),
                  TextButton(
                    onPressed: () {
                      _cancelNext();
                      _showOverlay();
                    },
                    child: const Text('Cancelar'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _errorBox() => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    // Live: ↑/↓ still change channel from here.
    onKeyEvent: (node, e) {
      if (!_item.isLive || e is! KeyDownEvent) return KeyEventResult.ignored;
      final up = e.logicalKey == LogicalKeyboardKey.arrowUp, down = e.logicalKey == LogicalKeyboardKey.arrowDown;
      if (!up && !down) return KeyEventResult.ignored;
      _rootFocus.requestFocus();
      _zap(up ? -1 : 1);
      return KeyEventResult.handled;
    },
    child: Center(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 640),
        padding: const EdgeInsets.all(28),
        decoration: BoxDecoration(color: _kChrome, borderRadius: BorderRadius.circular(_kChromeRadius)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline, color: Theme.of(context).colorScheme.error, size: 40),
            const SizedBox(height: 12),
            Text(
              _item.isLive ? 'No se puede ver este canal' : 'No se puede reproducir',
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            Text(
              _error!,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 20),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton(onPressed: _exit, child: const Text('Volver')),
                const SizedBox(width: 12),
                if (!_item.isLive && context.read<AddonManager>().hasStreamAddons) ...[
                  OutlinedButton.icon(
                    onPressed: _otherSource,
                    icon: const Icon(Icons.swap_horiz),
                    label: const Text('Otras fuentes'),
                  ),
                  const SizedBox(width: 12),
                ],
                // The remote lands here: OK retries.
                FilledButton.icon(
                  focusNode: _retryFocus,
                  onPressed: () => _open(_index),
                  icon: const Icon(Icons.refresh),
                  label: const Text('Reintentar'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );

  List<Widget> _overlayLayers(BuildContext context) {
    final live = _item.isLive;
    String fmt(Duration d) {
      final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
      final mm = m.toString().padLeft(2, '0'), ss = s.toString().padLeft(2, '0');
      return h > 0 ? '$h:$mm:$ss' : '$mm:$ss';
    }

    return [
      // Top: title.
      Positioned(
        key: const ValueKey('osd-top'),
        top: 0,
        left: 0,
        right: 0,
        child: Container(
          padding: const EdgeInsets.fromLTRB(32, 24, 32, 48),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Colors.black87, Colors.transparent],
            ),
          ),
          child: Focus(
            canRequestFocus: false,
            skipTraversal: true,
            // ↓ from the top bar: the seek bar (films) or the buttons.
            onKeyEvent: (node, e) {
              if (e is! KeyDownEvent || e.logicalKey != LogicalKeyboardKey.arrowDown) return KeyEventResult.ignored;
              (!live && _dur > Duration.zero ? _sliderFocus : _playFocus).requestFocus();
              _restartHideTimer();
              return KeyEventResult.handled;
            },
            child: Row(
              children: [
                _OsdButton(
                  focusNode: _backFocus,
                  icon: Icons.arrow_back,
                  label: 'Volver',
                  tooltip: 'Volver a la lista',
                  onTap: _exit,
                ),
                const SizedBox(width: 16),
                if (_item.logo != null && live)
                  Padding(
                    padding: const EdgeInsets.only(right: 16),
                    child: SizedBox(width: 64, height: 40, child: NetImage(_item.logo, fit: BoxFit.contain)),
                  ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _titleWithNumber(),
                        style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w600),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (live) _LiveEpg(streamId: int.tryParse(_item.id.substring(2)) ?? 0),
                    ],
                  ),
                ),
                ?_netChip(),
                if (live && _playlist.length > 1)
                  Padding(
                    padding: const EdgeInsets.only(left: 16),
                    child: Text('${_index + 1}/${_playlist.length}', style: const TextStyle(color: Colors.white70)),
                  ),
              ],
            ),
          ),
        ),
      ),
      // Bottom: progress and buttons.
      Positioned(
        key: const ValueKey('osd-bottom'),
        left: 0,
        right: 0,
        bottom: 0,
        child: Container(
          key: _osdBottomKey,
          padding: const EdgeInsets.fromLTRB(32, 48, 32, 24),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: [Colors.black87, Colors.transparent],
            ),
          ),
          child: FocusTraversalGroup(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!live && _dur > Duration.zero)
                  Row(
                    children: [
                      Text(fmt(_pos), style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()])),
                      Expanded(
                        child: _ProgressBar(
                          key: _barKey,
                          focusNode: _sliderFocus,
                          position: _pos,
                          duration: _dur,
                          onSeekTo: (d, fast) {
                            _seekTo(d, fast: fast);
                            _restartHideTimer();
                          },
                          onActivity: _restartHideTimer,
                          onDown: () => _playFocus.requestFocus(),
                          onUp: () => _backFocus.requestFocus(),
                          onSelect: _player.playOrPause,
                        ),
                      ),
                      Text(fmt(_dur), style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()])),
                    ],
                  ),
                Focus(
                  canRequestFocus: false,
                  skipTraversal: true,
                  onKeyEvent: (node, e) => _buttonRowKeys(node, e, hasProgress: !live && _dur > Duration.zero),
                  child: Row(
                    children: [
                      if (_playlist.length > 1)
                        _OsdButton(icon: Icons.skip_previous, tooltip: 'Anterior', onTap: () => _zap(-1)),
                      if (live && _prevPlaylist != null)
                        _OsdButton(
                          icon: Icons.history,
                          label: 'Canal anterior',
                          tooltip: 'Volver al canal anterior',
                          onTap: _previousChannel,
                        ),
                      if (!live) _OsdButton(icon: Icons.replay_10, tooltip: '-10 s', onTap: () => _seek(-10)),
                      _OsdButton(
                        focusNode: _playFocus,
                        icon: _playing ? Icons.pause : Icons.play_arrow,
                        tooltip: _playing ? 'Pausa' : 'Reproducir',
                        onTap: _player.playOrPause,
                      ),
                      if (!live) _OsdButton(icon: Icons.forward_10, tooltip: '+10 s', onTap: () => _seek(10)),
                      if (_playlist.length > 1)
                        _OsdButton(icon: Icons.skip_next, tooltip: 'Siguiente', onTap: () => _zap(1)),
                      if (live && _playlist.length > 1)
                        _OsdButton(
                          icon: Icons.list,
                          label: 'Canales',
                          tooltip: 'Lista de canales (también con ←)',
                          onTap: () => _openPanel(_Panel.channels),
                        ),
                      const Spacer(),
                      _OsdButton(
                        icon: Icons.audiotrack,
                        label: _trackLabel(_track.audio, _realAudio.toList()),
                        tooltip: 'Audio',
                        onTap: () => _openPanel(_Panel.audio),
                      ),
                      _OsdButton(
                        icon: Icons.subtitles,
                        label: _track.subtitle.id == 'no'
                            ? 'No'
                            : _trackLabel(_track.subtitle, _realSubtitles.toList()),
                        tooltip: 'Subtítulos',
                        onTap: () => _openPanel(_Panel.subtitles),
                      ),
                      _OsdButton(
                        icon: Icons.info_outline,
                        tooltip: 'Información técnica del vídeo',
                        onTap: () => _openPanel(_Panel.info),
                      ),
                      if (live)
                        Builder(
                          builder: (context) {
                            final list = context.watch<MyList>();
                            final fav = list.contains(ListKind.favorites, _item.id);
                            return _OsdButton(
                              icon: fav ? Icons.favorite : Icons.favorite_border,
                              tooltip: fav ? 'Quitar de favoritos' : 'Añadir a favoritos',
                              onTap: () => list.toggle(
                                ListKind.favorites,
                                SavedItem(
                                  _item.id,
                                  DateTime.now(),
                                  channel: LiveChannel(
                                    id: int.parse(_item.id.substring(2)),
                                    name: _item.title,
                                    logo: _item.logo,
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      if (_item.content.kind == ContentKind.episode)
                        _OsdButton(
                          icon: _introMarkStart == null ? Icons.flag_outlined : Icons.flag,
                          label: _introMarkStart == null ? 'Marcar intro' : 'Fin de intro',
                          tooltip: 'Marca dónde empieza y acaba la intro para saltarla en todos los episodios',
                          onTap: _markIntro,
                        ),
                      if (Platform.isWindows || Platform.isLinux)
                        _OsdButton(
                          icon: _fullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
                          tooltip: 'Pantalla completa',
                          onTap: _toggleFullscreen,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ];
  }

  String? _trackLabel(dynamic t, List<dynamic> all) {
    if (t == null || t.id == 'auto' || t.id == 'no') return null;
    final match = all.where((e) => e.id == t.id).firstOrNull ?? t;
    final lang = match.language as String?;
    final title = match.title as String?;
    if (lang != null && findLang(lang) != null) return langName(lang);
    return title ?? lang;
  }

  Widget _sidePanel(BuildContext context) {
    final Widget body;
    final String title;
    switch (_panel) {
      case _Panel.audio:
        title = 'Audio';
        final audio = _realAudio.toList();
        final s = _settings;
        body = ListView(
          children: [
            if (audio.isEmpty) const ListTile(title: Text('Una sola pista de audio')),
            for (final (i, t) in audio.indexed)
              _TrackTile(
                autofocus: t.id == _track.audio.id || (i == 0 && !audio.any((a) => a.id == _track.audio.id)),
                selected: t.id == _track.audio.id,
                title: _describe(t.language, t.title, i),
                subtitle: [
                  t.codec,
                  if (t.channelscount != null) '${t.channelscount} canales',
                ].whereType<String>().join(' · '),
                onTap: () {
                  _player.setAudioTrack(t);
                  _closePanel();
                },
              ),
            const Divider(),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                _channels != null ? 'Salida · la pista actual tiene $_channels canales' : 'Salida',
                style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w600),
              ),
            ),
            for (final (v, l, d) in kAudioOutputChoices)
              _TrackTile(
                selected: s.audioOutput == v,
                title: l,
                subtitle: d,
                onTap: () => _updateAudioSettings(s.copyWith(audioOutput: v)),
              ),
            SwitchListTile(
              secondary: const Icon(Icons.nightlight_round),
              title: const Text('Modo noche'),
              subtitle: const Text('Pistas Dolby (AC3/E-AC3): menos explosiones, más voz'),
              value: s.nightMode,
              onChanged: (v) => _updateAudioSettings(s.copyWith(nightMode: v)),
            ),
          ],
        );
      case _Panel.subtitles:
        title = 'Subtítulos';
        final subs = _realSubtitles.toList();
        final hasProviders = !_item.isLive || _addons.hasSubtitleProviders(_item.content);
        body = ListView(
          children: [
            _TrackTile(
              autofocus: !subs.any(_isCurrentSub) && (_track.subtitle.id == 'no' || subs.isEmpty),
              selected: _track.subtitle.id == 'no' && !subs.any(_isCurrentSub),
              title: 'Desactivados',
              onTap: () {
                _player.setSubtitleTrack(SubtitleTrack.no());
                if (!_item.isLive) SubtitleMemory.instance.rememberOff(_item.id).ignore();
                _closePanel();
              },
            ),
            for (final (i, t) in subs.indexed)
              _TrackTile(
                autofocus: _isCurrentSub(t),
                selected: _isCurrentSub(t),
                title: _describe(t.language, t.title, i),
                subtitle: t.codec ?? (t.uri ? 'Externo' : null),
                onTap: () {
                  _player.setSubtitleTrack(t);
                  // An embedded track: mpv picks it again by language. A loaded
                  // file stays remembered.
                  if (!_item.isLive && !t.uri) SubtitleMemory.instance.forget(_item.id).ignore();
                  _closePanel();
                },
              ),
            const Divider(),
            if (hasProviders)
              ListTile(
                leading: const Icon(Icons.travel_explore),
                title: const Text('Buscar en addons…'),
                subtitle: const Text('OpenSubtitles y addons instalados'),
                onTap: () => _openPanel(_Panel.search),
              ),
            ListTile(
              leading: const Icon(Icons.folder_open),
              title: const Text('Cargar archivo…'),
              onTap: _loadLocalFile,
            ),
            ListTile(
              leading: const Icon(Icons.format_size),
              title: const Text('Aspecto…'),
              subtitle: const Text('Tipografía, tamaño, color, borde, fondo y posición'),
              onTap: () => _openPanel(_Panel.subStyle),
            ),
            ListTile(
              leading: const Icon(Icons.timer_outlined),
              title: const Text('Retraso (segundos)'),
              subtitle: const Text('Positivo: salen más tarde. Negativo: antes'),
              trailing: SizedBox(
                width: 120,
                child: TvTextField(
                  controller: _delayCtrl,
                  keyboardType: const TextInputType.numberWithOptions(signed: true, decimal: true),
                  textAlign: TextAlign.center,
                  decoration: const InputDecoration(isDense: true, suffixText: 's'),
                  onSubmitted: (v) {
                    final d = double.tryParse(v.trim().replaceAll(',', '.'));
                    if (d != null && d.abs() <= 600) {
                      _setSubDelay(d);
                    } else {
                      _delayCtrl.text = _subDelay.toStringAsFixed(2);
                    }
                  },
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text('Sincronizar como en VLC', style: Theme.of(context).textTheme.titleSmall),
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 6),
              child: Text(
                'Pulsa uno cuando oigas una frase y el otro cuando aparezca su texto, en cualquier orden. '
                'Teclas: H (audio) y J (texto).',
                style: TextStyle(color: Colors.white60, fontSize: 14),
              ),
            ),
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    autofocus: subs.isNotEmpty && _track.subtitle.id != 'no',
                    onPressed: () => _syncMark(audio: true),
                    icon: Icon(_audioMark != null ? Icons.check : Icons.hearing),
                    label: Text(_audioMark != null ? 'Audio ${_fmt(_audioMark!)}' : 'Audio escuchado'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: () => _syncMark(audio: false),
                    icon: Icon(_textMark != null ? Icons.check : Icons.subtitles),
                    label: Text(_textMark != null ? 'Texto ${_fmt(_textMark!)}' : 'Texto visto'),
                  ),
                ),
              ],
            ),
            if (_audioMark != null || _textMark != null)
              TextButton(onPressed: _resetSyncMarks, child: const Text('Borrar marcas')),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                OutlinedButton(onPressed: () => _setSubDelay(_subDelay - 0.1), child: const Text('-0.1')),
                const SizedBox(width: 8),
                OutlinedButton(onPressed: () => _setSubDelay(_subDelay - 0.5), child: const Text('-0.5 s')),
                const SizedBox(width: 8),
                OutlinedButton(onPressed: () => _setSubDelay(0), child: const Text('0')),
                const SizedBox(width: 8),
                OutlinedButton(onPressed: () => _setSubDelay(_subDelay + 0.5), child: const Text('+0.5 s')),
                const SizedBox(width: 8),
                OutlinedButton(onPressed: () => _setSubDelay(_subDelay + 0.1), child: const Text('+0.1')),
              ],
            ),
          ],
        );
      case _Panel.search:
        title = 'Buscar subtítulos';
        body = SubtitleSearchPanel(
          key: ValueKey(_gen),
          content: _item.content,
          languages: _settings.subtitleLangs,
          enrich: _enrichedContent,
          onPick: (r) async {
            await _loadResult(r);
            if (mounted) _closePanel();
          },
        );
      case _Panel.channels:
        title = 'Canales · ${_playlist.length}';
        const rowH = 64.0;
        body = ListView.builder(
          // Opens on the channel playing, a few rows down from the top.
          controller: _channelScroll ??= ScrollController(
            initialScrollOffset: ((_index - 3) * rowH).clamp(0, double.infinity),
          ),
          itemExtent: rowH,
          itemCount: _playlist.length,
          itemBuilder: (context, i) {
            final it = _playlist[i];
            final row = _ChannelRow(
              item: it,
              number: i + 1,
              playing: i == _index,
              onTap: () {
                _closePanel();
                if (i != _index) _go(_playlist, i);
              },
            );
            return i == _index ? _CurrentRow(child: row) : row;
          },
        );
      case _Panel.subStyle:
        title = 'Aspecto de los subtítulos';
        // Its own Builder: changing an option rebuilds the panel, not the player.
        body = Builder(builder: (context) => ListView(children: subtitleStyleRows(context, inPlayer: true)));
      case _Panel.info:
        title = 'Información técnica';
        final info = _VideoInfo(
          player: _player,
          displayHz: _displayHz,
          display: _display,
          matchEnabled: _settings.matchFrameRate,
        );
        body = !Device.isTv
            ? info
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // The same setting as in Ajustes, tried out on the video playing.
                  SwitchListTile(
                    autofocus: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                    secondary: const Icon(Icons.slow_motion_video),
                    title: const Text('Ajustar la frecuencia de la pantalla al vídeo'),
                    subtitle: const Text('23,976 / 25 / 50 Hz según el vídeo; la imagen puede ir a negro un segundo'),
                    value: _settings.matchFrameRate,
                    onChanged: _setMatchFrameRate,
                  ),
                  const Divider(),
                  Expanded(child: info),
                ],
              );
      case _Panel.none:
        return const SizedBox.shrink();
    }

    return Positioned(
      top: 0,
      bottom: 0,
      right: 0,
      width: 460,
      child: Material(
        color: const Color(0xEE15161A),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: FocusTraversalGroup(
              child: FocusScope(
                node: _panelScope,
                autofocus: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(child: Text(title, style: Theme.of(context).textTheme.titleLarge)),
                        // Mouse only: Back closes it from the remote.
                        ExcludeFocus(
                          child: IconButton(onPressed: _back, icon: const Icon(Icons.close)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Expanded(child: body),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _describe(String? lang, String? title, int i) {
    final parts = <String>[if (lang != null) langName(lang), if (title != null && title != lang) title];
    return parts.isEmpty ? 'Pista ${i + 1}' : parts.join(' · ');
  }
}

class _OsdButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final String? label;
  final VoidCallback onTap;
  final FocusNode? focusNode;

  const _OsdButton({required this.icon, required this.tooltip, required this.onTap, this.label, this.focusNode});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 6),
    child: Tooltip(
      message: tooltip,
      child: FocusableCard(
        focusNode: focusNode,
        radius: 28,
        focusScale: 1.12,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 30),
              if (label != null) ...[
                const SizedBox(width: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 140),
                  child: Text(label!, overflow: TextOverflow.ellipsis),
                ),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}

class _TrackTile extends StatelessWidget {
  final String title;
  final String? subtitle;
  final bool selected;
  final bool autofocus;
  final VoidCallback onTap;

  const _TrackTile({
    required this.title,
    required this.selected,
    required this.onTap,
    this.subtitle,
    this.autofocus = false,
  });

  @override
  Widget build(BuildContext context) => ListTile(
    autofocus: autofocus,
    leading: Icon(selected ? Icons.radio_button_checked : Icons.radio_button_unchecked),
    title: Text(title),
    subtitle: subtitle == null || subtitle!.isEmpty ? null : Text(subtitle!),
    onTap: onTap,
  );
}

/// "Ahora / Después" from the programme guide, under the channel name.
class _LiveEpg extends StatelessWidget {
  final int streamId;
  const _LiveEpg({required this.streamId});

  static String _hm(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final nn = context.watch<EpgService>().nowNext(streamId);
    final now = nn?.now, next = nn?.next;
    if (now == null && next == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (now != null)
            Row(
              children: [
                Text('${_hm(now.start)}–${_hm(now.end)}  ', style: const TextStyle(color: Colors.white70)),
                Flexible(
                  child: Text(
                    now.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 18),
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  width: 120,
                  child: LinearProgressIndicator(value: now.progressAt(DateTime.now()), minHeight: 4),
                ),
              ],
            ),
          if (next != null)
            Text(
              'Después ${_hm(next.start)} · ${next.title}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white60, fontSize: 15),
            ),
        ],
      ),
    );
  }
}

/// Seek bar for remote and mouse. Reachable with ↑ from the buttons.
///
/// ←/→ do not seek straight away: they move a target marker (with the time
/// and the jump shown above it) and the player seeks once, when the keys stop
/// for a moment or on OK. A short press moves 10 s (several quick presses add
/// up); holding the key accelerates (30 s/s up to 10 min/s), so any point of
/// a film is a few seconds away. ↓ confirms and goes back to the buttons.
class _ProgressBar extends StatefulWidget {
  final FocusNode focusNode;
  final Duration position;
  final Duration duration;

  /// [fast]: big jumps seek to the nearest keyframe (much quicker).
  final void Function(Duration to, bool fast) onSeekTo;
  final VoidCallback onActivity;
  final VoidCallback onDown;
  final VoidCallback onUp;
  final VoidCallback onSelect;

  const _ProgressBar({
    super.key,
    required this.focusNode,
    required this.position,
    required this.duration,
    required this.onSeekTo,
    required this.onActivity,
    required this.onDown,
    required this.onUp,
    required this.onSelect,
  });

  @override
  State<_ProgressBar> createState() => _ProgressBarState();
}

class _ProgressBarState extends State<_ProgressBar> {
  bool _focused = false;

  /// Where the marker is while choosing (not yet sought).
  Duration? _target;

  /// Sought, waiting for the player to get there (keeps the knob still).
  Duration? _pending;
  DateTime? _pendingSince;
  bool _pendingFast = false;
  Timer? _commitTimer;
  DateTime? _holdStart;
  DateTime? _lastRepeat;

  static const _commitDelay = Duration(milliseconds: 700);

  @override
  void didUpdateWidget(covariant _ProgressBar old) {
    super.didUpdateWidget(old);
    final p = _pending;
    // A fast (keyframe) seek lands up to a few seconds off the target: accept
    // that instead of holding the knob for 4 s and then jumping.
    final near = _pendingFast ? const Duration(seconds: 12) : const Duration(seconds: 3);
    if (p != null &&
        ((widget.position - p).abs() < near ||
            DateTime.now().difference(_pendingSince!) > const Duration(seconds: 4))) {
      _pending = null;
    }
  }

  @override
  void dispose() {
    _commitTimer?.cancel();
    super.dispose();
  }

  Duration get _shown => _target ?? _pending ?? widget.position;

  Duration _clamp(Duration d) {
    if (d < Duration.zero) return Duration.zero;
    final max = widget.duration - const Duration(seconds: 2);
    return d > max ? max : d;
  }

  /// Seconds of video per second of holding, growing with the hold time.
  double _rate(Duration held) {
    final s = held.inMilliseconds / 1000;
    if (s < 1) return 30;
    if (s < 2) return 90;
    if (s < 3.5) return 240;
    return 600;
  }

  /// A press (or auto-repeat) of ←/→ that reached the player before the bar
  /// had the focus.
  void nudge(bool forward, {required bool repeat}) => _move(forward, repeat: repeat && _holdStart != null);

  void _move(bool forward, {required bool repeat}) {
    final now = DateTime.now();
    double secs;
    if (!repeat) {
      _holdStart = now;
      _lastRepeat = now;
      secs = 10;
    } else {
      final dt = now.difference(_lastRepeat ?? now).inMilliseconds.clamp(0, 250) / 1000;
      _lastRepeat = now;
      secs = _rate(now.difference(_holdStart ?? now)) * dt;
    }
    final delta = Duration(milliseconds: (secs * 1000).round());
    setState(() => _target = _clamp(_shown + (forward ? delta : -delta)));
    _commitTimer?.cancel();
    _commitTimer = Timer(_commitDelay, _commit);
    widget.onActivity();
  }

  void _commit() {
    _commitTimer?.cancel();
    final t = _target;
    if (t == null) return;
    final jump = (t - widget.position).abs();
    final fast = jump > const Duration(minutes: 2);
    widget.onSeekTo(t, fast);
    if (!mounted) return;
    setState(() {
      _target = null;
      _pendingFast = fast;
      _pending = t;
      _pendingSince = DateTime.now();
    });
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    final k = e.logicalKey;
    final horizontal = k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.arrowRight;
    if (e is KeyUpEvent) {
      if (horizontal) _holdStart = null;
      return KeyEventResult.ignored;
    }
    if (horizontal) {
      _move(k == LogicalKeyboardKey.arrowRight, repeat: e is KeyRepeatEvent && _holdStart != null);
      return KeyEventResult.handled;
    }
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    if (k == LogicalKeyboardKey.arrowDown || k == LogicalKeyboardKey.arrowUp) {
      _commit();
      k == LogicalKeyboardKey.arrowDown ? widget.onDown() : widget.onUp();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.select || k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter) {
      if (_target != null) {
        _commit();
      } else {
        widget.onSelect();
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _seekAt(double dx, double width, {required bool drag}) {
    if (width <= 24) return;
    final f = ((dx - 12) / (width - 24)).clamp(0.0, 1.0);
    final t = Duration(milliseconds: (widget.duration.inMilliseconds * f).round());
    if (drag) {
      // Dragging only moves the marker; the seek happens on release.
      setState(() => _target = t);
    } else {
      setState(() => _target = t);
      _commit();
    }
  }

  static String _fmt(Duration d) {
    final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
    String two(int v) => v.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.duration.inMilliseconds;
    double frac(Duration d) => total <= 0 ? 0.0 : (d.inMilliseconds / total).clamp(0.0, 1.0);
    final accent = Theme.of(context).colorScheme.primary;
    final target = _target;
    return Focus(
      focusNode: widget.focusNode,
      onKeyEvent: _onKey,
      onFocusChange: (f) {
        if (!f) _commit();
        setState(() => _focused = f);
      },
      child: LayoutBuilder(
        builder: (context, c) {
          final w = c.maxWidth;
          final track = w - 24;
          final barH = _focused ? 8.0 : 4.0;
          final knob = _focused ? 22.0 : 12.0;
          final playedX = 12 + track * frac(target == null ? _shown : widget.position);
          final knobX = 12 + track * frac(_shown);
          final diff = target == null ? null : target - widget.position;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) => _seekAt(d.localPosition.dx, w, drag: false),
            onHorizontalDragUpdate: (d) => _seekAt(d.localPosition.dx, w, drag: true),
            onHorizontalDragEnd: (_) => _commit(),
            child: SizedBox(
              height: 40,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.centerLeft,
                children: [
                  Container(
                    height: barH,
                    margin: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(4)),
                  ),
                  // Played part (the real position while choosing a target).
                  Container(
                    height: barH,
                    width: playedX,
                    padding: const EdgeInsets.only(left: 12),
                    child: DecoratedBox(
                      decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(4)),
                    ),
                  ),
                  // The jump being chosen.
                  if (target != null)
                    Positioned(
                      left: knobX < playedX ? knobX : playedX,
                      width: (knobX - playedX).abs(),
                      child: Container(height: barH, color: Colors.white.withValues(alpha: 0.55)),
                    ),
                  Positioned(
                    left: knobX - knob / 2,
                    child: Container(
                      width: knob,
                      height: knob,
                      decoration: BoxDecoration(
                        color: _focused ? Colors.white : accent,
                        shape: BoxShape.circle,
                        boxShadow: _focused ? [BoxShadow(color: accent, blurRadius: 10, spreadRadius: 2)] : null,
                      ),
                    ),
                  ),
                  if (target != null)
                    Positioned(
                      left: (knobX - 70).clamp(0.0, w - 140),
                      bottom: 34,
                      width: 140,
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
                        decoration: BoxDecoration(
                          color: Colors.black87,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.white38),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(_fmt(target), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
                            Text(
                              '${diff!.isNegative ? '−' : '+'}${_fmt(diff.abs())}',
                              style: TextStyle(
                                fontSize: 14,
                                color: diff.isNegative ? Colors.orangeAccent : Colors.lightGreenAccent,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// mpv's playback statistics, refreshed every second: what the video is, how
/// it is decoded and whether frames are being dropped.
class _VideoInfo extends StatefulWidget {
  final Player player;
  final double? displayHz;
  final MethodChannel display;
  final bool matchEnabled;
  const _VideoInfo({required this.player, required this.displayHz, required this.display, required this.matchEnabled});

  @override
  State<_VideoInfo> createState() => _VideoInfoState();
}

class _VideoInfoState extends State<_VideoInfo> {
  Timer? _timer;
  Map<String, String> _p = const {};
  double? _screenHz;

  static const _props = [
    'video-codec',
    'video-params/w',
    'video-params/h',
    'video-params/pixelformat',
    'container-fps',
    'estimated-vf-fps',
    'hwdec-current',
    'frame-drop-count',
    'decoder-frame-drop-count',
    'mistimed-frame-count',
    'video-bitrate',
    'audio-codec-name',
    'audio-params/channel-count',
    'demuxer-cache-duration',
    'demuxer-cache-idle',
    'cache-speed',
    'avsync',
  ];

  @override
  void initState() {
    super.initState();
    _poll();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _poll());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _poll() async {
    final native = widget.player.platform;
    if (native is! NativePlayer) return;
    final m = <String, String>{};
    for (final k in _props) {
      try {
        m[k] = await native.getProperty(k);
      } catch (_) {}
    }
    double? hz;
    if (Platform.isAndroid) {
      try {
        hz = await widget.display.invokeMethod<double>('refreshRate');
      } catch (_) {}
    }
    if (mounted)
      setState(() {
        _p = m;
        _screenHz = hz;
      });
  }

  String _num(String k, int digits) {
    final v = double.tryParse(_p[k] ?? '');
    return v == null ? '—' : v.toStringAsFixed(digits);
  }

  @override
  Widget build(BuildContext context) {
    final br = double.tryParse(_p['video-bitrate'] ?? '');
    final hw = _p['hwdec-current'] ?? '';
    final fps =
        snapFrameRate(double.tryParse(_p['container-fps'] ?? '') ?? 0) ??
        snapFrameRate(double.tryParse(_p['estimated-vf-fps'] ?? '') ?? 0);
    final rows = <(String, String)>[
      ('Vídeo', '${_p['video-codec'] ?? '—'}'),
      (
        'Resolución',
        '${_p['video-params/w'] ?? '?'}×${_p['video-params/h'] ?? '?'} · ${_p['video-params/pixelformat'] ?? ''}',
      ),
      ('Fotogramas/s', '${_num('container-fps', 3)} (medidos ${_num('estimated-vf-fps', 2)})'),
      if (_screenHz != null) ('Pantalla', '${_screenHz!.toStringAsFixed(3)} Hz'),
      ('Decodificación', hw.isEmpty || hw == 'no' ? 'Software (CPU)' : 'Hardware ($hw)'),
      (
        'Fotogramas perdidos',
        '${_p['frame-drop-count'] ?? '0'} en pantalla · ${_p['decoder-frame-drop-count'] ?? '0'} al decodificar',
      ),
      ('Fuera de tiempo', _p['mistimed-frame-count'] ?? '—'),
      if (br != null) ('Bitrate', '${(br / 1e6).toStringAsFixed(1)} Mb/s'),
      ('Audio', '${_p['audio-codec-name'] ?? '—'} · ${_p['audio-params/channel-count'] ?? '?'} canales'),
      ('Búfer', '${_num('demuxer-cache-duration', 1)} s'),
      (
        'Descarga',
        _p['demuxer-cache-idle'] == 'yes'
            ? 'en pausa: el búfer está lleno'
            : switch (double.tryParse(_p['cache-speed'] ?? '')) {
                final v? when v > 0 => mbps(v * 8),
                _ => '—',
              },
      ),
      ('Desfase A/V', '${_num('avsync', 3)} s'),
    ];
    String? hint;
    if (fps != null && _screenHz != null) {
      final ratio = _screenHz! / fps;
      if ((ratio - ratio.round()).abs() > 0.02) {
        hint =
            'La pantalla (${_screenHz!.toStringAsFixed(2)} Hz) no es múltiplo de los ${fps.toStringAsFixed(2)} fps '
            'del vídeo: el movimiento irá a saltitos. '
            '${widget.matchEnabled ? 'La tele no ofrece un modo que encaje.' : 'Activa "Ajustar la frecuencia de la pantalla" aquí arriba.'}';
      }
    }
    return ListView(
      children: [
        for (final (k, v) in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 170,
                  child: Text(k, style: const TextStyle(color: Colors.white60)),
                ),
                Expanded(child: Text(v)),
              ],
            ),
          ),
        if (hint != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(hint, style: const TextStyle(color: Colors.amberAccent)),
          ),
      ],
    );
  }
}

/// Cable-TV style banner shown when a channel starts: number, logo, name,
/// the clock, what is on (times, progress, synopsis) and what comes next.
class _LiveBanner extends StatelessWidget {
  final int streamId;
  final String title;
  final String? number;
  final String? logo;
  const _LiveBanner({required this.streamId, required this.title, this.number, this.logo});

  static String _hm(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  static String _left(Duration d) {
    final m = d.inMinutes + (d.inSeconds % 60 > 0 ? 1 : 0);
    return m >= 60 ? 'Quedan ${m ~/ 60} h ${m % 60} min' : 'Quedan $m min';
  }

  @override
  Widget build(BuildContext context) {
    final epg = context.watch<EpgService>();
    final nn = epg.nowNext(streamId);
    final now = nn?.now, next = nn?.next;
    final t = DateTime.now();
    final accent = Theme.of(context).colorScheme.primary;
    final desc = now?.description?.trim();
    return Container(
      constraints: const BoxConstraints(maxWidth: 1200),
      padding: const EdgeInsets.fromLTRB(24, 18, 24, 20),
      decoration: BoxDecoration(color: _kChrome, borderRadius: BorderRadius.circular(_kChromeRadius)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              if (number != null) ...[
                Text(
                  number!,
                  style: TextStyle(fontSize: 34, fontWeight: FontWeight.w800, color: accent, height: 1),
                ),
                const SizedBox(width: 16),
              ],
              if (logo != null) ...[
                SizedBox(width: 72, height: 44, child: NetImage(logo, fit: BoxFit.contain)),
                const SizedBox(width: 16),
              ],
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(width: 16),
              Text(
                _hm(t),
                style: const TextStyle(
                  fontSize: 24,
                  color: Colors.white70,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          if (now != null) ...[
            const SizedBox(height: 14),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                _tag('AHORA', accent),
                const SizedBox(width: 12),
                Text(
                  '${_hm(now.start)} – ${_hm(now.end)}',
                  style: const TextStyle(fontSize: 17, color: Colors.white70),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    now.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w600),
                  ),
                ),
                const SizedBox(width: 16),
                Text(_left(now.end.difference(t)), style: const TextStyle(fontSize: 16, color: Colors.white60)),
              ],
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: now.progressAt(t),
                minHeight: 5,
                color: accent,
                backgroundColor: Colors.white12,
              ),
            ),
            if (desc != null && desc.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                desc,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 16, color: Colors.white70, height: 1.35),
              ),
            ],
          ],
          if (next != null) ...[
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                _tag('DESPUÉS', Colors.white38),
                const SizedBox(width: 12),
                Text(_hm(next.start), style: const TextStyle(fontSize: 17, color: Colors.white70)),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    next.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 18, color: Colors.white),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  static Widget _tag(String text, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    decoration: BoxDecoration(
      border: Border.all(color: color),
      borderRadius: BorderRadius.circular(4),
    ),
    child: Text(
      text,
      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 1.2, color: color),
    ),
  );
}

/// Marks the row the panel opens on (the channel playing).
class _CurrentRow extends StatelessWidget {
  final Widget child;
  const _CurrentRow({required this.child});
  @override
  Widget build(BuildContext context) => child;
}

/// A channel in the player's list: number, logo, name and what is on now.
class _ChannelRow extends StatelessWidget {
  final PlayItem item;
  final int number;
  final bool playing;
  final VoidCallback onTap;
  const _ChannelRow({required this.item, required this.number, required this.playing, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final streamId = int.tryParse(item.id.substring(2)) ?? 0;
    final now = context.watch<EpgService>().nowNext(streamId)?.now;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: FocusableCard(
        radius: 10,
        focusScale: 1.0,
        onTap: onTap,
        child: Container(
          color: playing ? accent.withValues(alpha: 0.18) : null,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            children: [
              SizedBox(
                width: 40,
                child: Text(
                  '$number',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: playing ? accent : Colors.white54, fontWeight: FontWeight.w700),
                ),
              ),
              SizedBox(width: 48, height: 32, child: NetImage(item.logo, fit: BoxFit.contain, cacheWidth: 96)),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 16, color: playing ? accent : null),
                    ),
                    if (now != null)
                      Text(
                        now.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13, color: Colors.white60),
                      ),
                  ],
                ),
              ),
              if (playing) Icon(Icons.play_arrow, size: 18, color: accent),
            ],
          ),
        ),
      ),
    );
  }
}
