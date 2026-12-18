import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../player/play_item.dart';

class HistoryEntry {
  final String profileId;
  final PlayItem item;
  final Duration position;
  final Duration duration;
  final bool watched;
  final DateTime updatedAt;

  const HistoryEntry({
    required this.profileId,
    required this.item,
    required this.position,
    required this.duration,
    required this.watched,
    required this.updatedAt,
  });

  double get progress =>
      duration.inMilliseconds <= 0 ? 0 : (position.inMilliseconds / duration.inMilliseconds).clamp(0, 1);

  bool get inProgress => !watched && position > const Duration(seconds: 30);

  Map<String, dynamic> toJson() => {
    'p': profileId,
    'item': item.toJson(),
    'pos': position.inMilliseconds,
    'dur': duration.inMilliseconds,
    'w': watched,
    'at': updatedAt.millisecondsSinceEpoch,
  };

  factory HistoryEntry.fromJson(Map<String, dynamic> j) => HistoryEntry(
    profileId: j['p'] as String,
    item: PlayItem.fromJson(Map<String, dynamic>.from(j['item'] as Map)),
    position: Duration(milliseconds: j['pos'] as int),
    duration: Duration(milliseconds: j['dur'] as int),
    watched: j['w'] as bool,
    updatedAt: DateTime.fromMillisecondsSinceEpoch(j['at'] as int),
  );
}

/// What has been watched, per Xtream profile: progress for resuming, "watched"
/// marks for the lists, and the history screen.
class WatchHistory extends ChangeNotifier {
  static const _watchedRatio = 0.92;
  static const _maxEntries = 1000;

  final Map<String, HistoryEntry> _entries = {}; // "<profile>|<item id>"
  String? profileId;
  File? _file;
  Timer? _saveTimer;

  Future<void> load() async {
    _entries.clear();
    try {
      final dir = await getApplicationSupportDirectory();
      _file = File('${dir.path}${Platform.pathSeparator}watch_history.json');
      if (await _file!.exists()) {
        for (final e in jsonDecode(await _file!.readAsString()) as List) {
          final h = HistoryEntry.fromJson(Map<String, dynamic>.from(e as Map));
          _entries['${h.profileId}|${h.item.id}'] = h;
        }
      }
    } catch (_) {}
    notifyListeners();
  }

  void setProfile(String? id) {
    if (profileId == id) return;
    profileId = id;
    notifyListeners();
  }

  HistoryEntry? entry(String itemId) => _entries['$profileId|$itemId'];

  double? progress(String itemId) => entry(itemId)?.progress;
  bool isWatched(String itemId) => entry(itemId)?.watched ?? false;
  bool isInProgress(String itemId) => entry(itemId)?.inProgress ?? false;

  /// "Watched" or "in progress" for a series, from its episodes.
  ({bool started, int watchedEpisodes}) seriesState(int seriesId) {
    var started = false;
    var watched = 0;
    for (final e in entries) {
      if (e.item.seriesId != seriesId) continue;
      started = true;
      if (e.watched) watched++;
    }
    return (started: started, watchedEpisodes: watched);
  }

  /// Where to resume, if it is worth asking.
  Duration? resumePoint(String itemId) {
    final e = entry(itemId);
    if (e == null || e.item.isLive || !e.inProgress) return null;
    if (e.duration > Duration.zero && e.position > e.duration - const Duration(seconds: 60)) return null;
    return e.position;
  }

  /// Current profile, most recent first.
  List<HistoryEntry> get entries =>
      _entries.values.where((e) => e.profileId == profileId).toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

  /// Told of every progress saved here (not of what [mergeRemote] brings),
  /// to share it with the other devices (ProgressSync).
  void Function(HistoryEntry e)? onLocalChange;

  /// An entry from another device: kept when it is newer than ours.
  bool mergeRemote(HistoryEntry e) {
    final key = '${e.profileId}|${e.item.id}';
    final mine = _entries[key];
    if (mine != null && !mine.updatedAt.isBefore(e.updatedAt)) return false;
    _entries[key] = e;
    notifyListeners();
    _scheduleSave();
    return true;
  }

  void record(PlayItem item, Duration position, Duration duration, {bool completed = false}) {
    final p = profileId;
    if (p == null) return;
    final key = '$p|${item.id}';
    final prev = _entries[key];
    final ratio = duration.inMilliseconds <= 0 ? 0 : position.inMilliseconds / duration.inMilliseconds;
    final watched = completed || ratio >= _watchedRatio || (prev?.watched ?? false) && ratio < 0.05;
    _entries[key] = HistoryEntry(
      profileId: p,
      item: item.forHistory(),
      position: watched && ratio >= _watchedRatio ? Duration.zero : position,
      duration: duration,
      watched: watched,
      updatedAt: DateTime.now(),
    );
    if (_entries.length > _maxEntries) {
      final oldest = _entries.entries.reduce((a, b) => a.value.updatedAt.isBefore(b.value.updatedAt) ? a : b);
      _entries.remove(oldest.key);
    }
    notifyListeners();
    _scheduleSave();
    onLocalChange?.call(_entries[key]!);
  }

  /// Manual "mark as watched / not watched".
  void markWatched(PlayItem item, bool watched) {
    final p = profileId;
    if (p == null) return;
    _entries['$p|${item.id}'] = HistoryEntry(
      profileId: p,
      item: item,
      position: Duration.zero,
      duration: entry(item.id)?.duration ?? Duration.zero,
      watched: watched,
      updatedAt: DateTime.now(),
    );
    notifyListeners();
    _scheduleSave();
    onLocalChange?.call(_entries['$p|${item.id}']!);
  }

  void remove(String itemId) {
    _entries.remove('$profileId|$itemId');
    notifyListeners();
    _scheduleSave();
  }

  void clear() {
    _entries.removeWhere((_, e) => e.profileId == profileId);
    notifyListeners();
    _scheduleSave();
  }

  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 2), save);
  }

  Future<void> save() async {
    final f = _file;
    if (f == null) return;
    try {
      await f.writeAsString(jsonEncode(_entries.values.map((e) => e.toJson()).toList()));
    } catch (_) {}
  }
}
