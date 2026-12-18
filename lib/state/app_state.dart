import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/vpn.dart';
import '../player/subtitle_style.dart';

import '../xtream/models.dart';
import '../xtream/xtream_client.dart';

const kAppName = 'TripleTV';

/// Must match `version:` in pubspec.yaml (checked by test/version_test.dart).
const kAppVersion = '1.0.9';

class AppSettings {
  final String uiLanguage;

  /// Preferred audio languages, in order (ISO 639-1).
  final List<String> audioLangs;

  /// Preferred subtitle languages, in order (ISO 639-1).
  final List<String> subtitleLangs;

  /// Container for live channels: `ts` or `m3u8`.
  final String liveFormat;

  final String userAgent;

  /// Audio output: `auto` (as the stream comes), `stereo` (downmix 5.1/7.1 to
  /// 2.0 keeping the centre/dialogue channel) or `voice` (stereo with the
  /// dialogue boosted).
  final String audioOutput;

  /// Compress the dynamic range: quieter explosions, clearer dialogue.
  final bool nightMode;

  /// Space background id (see kSpaceStyles) or "none".
  final String background;

  /// Android TV: switch the screen's refresh rate to the video's frame rate
  /// (smooth 23.976/25 fps playback instead of judder at 60 Hz).
  final bool matchFrameRate;

  /// WireGuard tunnel: off, auto (on a connection failure) or always.
  final String vpnMode;

  /// Size, colour and placement of the subtitles.
  final SubtitleStyle subtitleStyle;

  /// Empty border around the whole UI, in % of the screen on each side, for
  /// TVs that crop the edges (overscan). 0 to 5.
  final int screenMargin;

  const AppSettings({
    this.uiLanguage = 'es',
    this.audioLangs = const ['es'],
    this.subtitleLangs = const ['es'],
    this.liveFormat = 'ts',
    this.userAgent = '$kAppName/$kAppVersion',
    this.audioOutput = 'auto',
    this.nightMode = false,
    this.background = 'nebula',
    this.matchFrameRate = true,
    this.vpnMode = 'off',
    this.subtitleStyle = const SubtitleStyle(),
    this.screenMargin = 0,
  });

  AppSettings copyWith({
    String? uiLanguage,
    List<String>? audioLangs,
    List<String>? subtitleLangs,
    String? liveFormat,
    String? userAgent,
    String? audioOutput,
    bool? nightMode,
    String? background,
    bool? matchFrameRate,
    String? vpnMode,
    SubtitleStyle? subtitleStyle,
    int? screenMargin,
  }) => AppSettings(
    uiLanguage: uiLanguage ?? this.uiLanguage,
    audioLangs: audioLangs ?? this.audioLangs,
    subtitleLangs: subtitleLangs ?? this.subtitleLangs,
    liveFormat: liveFormat ?? this.liveFormat,
    userAgent: userAgent ?? this.userAgent,
    audioOutput: audioOutput ?? this.audioOutput,
    nightMode: nightMode ?? this.nightMode,
    background: background ?? this.background,
    matchFrameRate: matchFrameRate ?? this.matchFrameRate,
    vpnMode: vpnMode ?? this.vpnMode,
    subtitleStyle: subtitleStyle ?? this.subtitleStyle,
    screenMargin: screenMargin ?? this.screenMargin,
  );

  Map<String, dynamic> toJson() => {
    'uiLanguage': uiLanguage,
    'audioLangs': audioLangs,
    'subtitleLangs': subtitleLangs,
    'liveFormat': liveFormat,
    'userAgent': userAgent,
    'audioOutput': audioOutput,
    'nightMode': nightMode,
    'background': background,
    'matchFrameRate': matchFrameRate,
    'vpnMode': vpnMode,
    'subtitleStyle': subtitleStyle.toJson(),
    'screenMargin': screenMargin,
  };

  factory AppSettings.fromJson(Map<String, dynamic> j) {
    const d = AppSettings();
    List<String>? l(dynamic v) => v is List ? v.map((e) => e.toString()).toList() : null;
    return AppSettings(
      uiLanguage: j['uiLanguage'] == 'en' ? 'en' : d.uiLanguage,
      audioLangs: l(j['audioLangs']) ?? d.audioLangs,
      subtitleLangs: l(j['subtitleLangs']) ?? d.subtitleLangs,
      liveFormat: j['liveFormat'] as String? ?? d.liveFormat,
      userAgent: j['userAgent'] as String? ?? d.userAgent,
      audioOutput: j['audioOutput'] as String? ?? d.audioOutput,
      nightMode: j['nightMode'] as bool? ?? d.nightMode,
      background: j['background'] as String? ?? d.background,
      matchFrameRate: j['matchFrameRate'] as bool? ?? d.matchFrameRate,
      vpnMode: kVpnModeKeys.contains(j['vpnMode']) ? j['vpnMode'] as String : d.vpnMode,
      subtitleStyle: SubtitleStyle.fromJson(j['subtitleStyle']),
      screenMargin: ((j['screenMargin'] as num?)?.toInt() ?? d.screenMargin).clamp(0, 5),
    );
  }
}

enum ConnectionStatus { idle, connecting, connected, error }

class AppState extends ChangeNotifier {
  final SharedPreferences prefs;

  AppState(this.prefs);

  List<XtreamProfile> profiles = [];
  AppSettings settings = const AppSettings();
  XtreamClient? client;
  XtreamProfile? active;
  ConnectionStatus status = ConnectionStatus.idle;
  String? error;
  Map<String, dynamic>? userInfo;

  void load() {
    profiles = [];
    settings = const AppSettings();
    final raw = prefs.getString('profiles');
    if (raw != null) {
      profiles = (jsonDecode(raw) as List)
          .map((e) => XtreamProfile.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    }
    final s = prefs.getString('settings');
    if (s != null) settings = AppSettings.fromJson(jsonDecode(s) as Map<String, dynamic>);
  }

  String? get lastProfileId => prefs.getString('lastProfile');

  /// Address and VPN that last reached a list: {base, vpn}.
  Map<String, dynamic>? _route(XtreamProfile p) {
    final raw = prefs.getString('route:${p.id}');
    if (raw == null) return null;
    try {
      return jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  void _saveRoute(XtreamProfile p, XtreamClient c) {
    final vpn = Vpn.instance;
    prefs.setString('route:${p.id}', jsonEncode({'base': c.base, 'vpn': vpn.active ? vpn.current?.id : null}));
  }

  Future<void> _saveProfiles() => prefs.setString('profiles', jsonEncode(profiles.map((p) => p.toJson()).toList()));

  Future<void> saveProfile(XtreamProfile p) async {
    final i = profiles.indexWhere((e) => e.id == p.id);
    if (i >= 0) {
      profiles[i] = p;
    } else {
      profiles.add(p);
    }
    await _saveProfiles();
    notifyListeners();
  }

  Future<void> deleteProfile(XtreamProfile p) async {
    profiles.removeWhere((e) => e.id == p.id);
    await _saveProfiles();
    notifyListeners();
  }

  Future<bool> connect(XtreamProfile p) async {
    status = ConnectionStatus.connecting;
    error = null;
    notifyListeners();
    final support = await getApplicationSupportDirectory();
    // The route that worked last time (address and VPN) goes first.
    final route = _route(p);
    final vpn = Vpn.instance;
    final routeVpn = route?['vpn'] as String?;
    if (routeVpn != null && vpn.mayUse && vpn.configs.any((c) => c.id == routeVpn)) {
      await vpn.startOnly(routeVpn);
    }
    final c = XtreamClient(
      p,
      userAgent: settings.userAgent,
      cacheDir: Directory('${support.path}${Platform.pathSeparator}catalog${Platform.pathSeparator}${p.id}'),
      initialBase: route?['base'] as String?,
    );
    c.onRoute = () => _saveRoute(p, c);
    try {
      userInfo = await c.authenticate();
      _saveRoute(p, c);
      client?.dispose();
      client = c;
      active = p;
      status = ConnectionStatus.connected;
      await prefs.setString('lastProfile', p.id);
      notifyListeners();
      return true;
    } catch (e) {
      c.dispose();
      status = ConnectionStatus.error;
      // Never the raw exception: it can carry the URL with the password.
      error = e is XtreamException ? e.message : describeNetworkError(e);
      notifyListeners();
      return false;
    }
  }

  /// Leaves the current list without forgetting it (used after restoring a
  /// backup, before connecting to the restored list).
  void dropConnection() {
    client?.dispose();
    client = null;
    active = null;
    userInfo = null;
    status = ConnectionStatus.idle;
    notifyListeners();
  }

  Future<void> disconnect() async {
    client?.dispose();
    client = null;
    active = null;
    userInfo = null;
    status = ConnectionStatus.idle;
    await prefs.remove('lastProfile');
    notifyListeners();
  }

  Future<void> updateSettings(AppSettings s) async {
    settings = s;
    await prefs.setString('settings', jsonEncode(s.toJson()));
    notifyListeners();
  }
}

const kVpnModeKeys = {'off', 'auto', 'always'};

/// Audio output modes: (value, name, what it does). Ajustes and the player
/// show the same three.
const kAudioOutputChoices = [
  ('auto', 'Automática', 'Como viene el stream'),
  ('stereo', 'Estéreo', 'Mezcla 5.1/7.1 a 2.0 sin perder la voz: para equipos 2.0/2.1'),
  ('voice', 'Estéreo con voz realzada', 'Como Estéreo, con los diálogos 5 dB más altos'),
];
