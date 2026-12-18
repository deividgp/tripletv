import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../xtream/epg.dart';
import '../xtream/models.dart';

/// A programme of the guide to be told about when it starts.
class Reminder {
  final String profileId;
  final LiveChannel channel;
  final String title;
  final DateTime start;
  final DateTime end;
  const Reminder(this.profileId, this.channel, this.title, this.start, this.end);

  String get key => '${channel.id}|${start.millisecondsSinceEpoch}';

  Map<String, dynamic> toJson() => {
    'profile': profileId,
    'channel': channel.toJson(),
    'title': title,
    'start': start.millisecondsSinceEpoch,
    'end': end.millisecondsSinceEpoch,
  };

  static Reminder? fromJson(Object? j) {
    if (j is! Map) return null;
    try {
      return Reminder(
        j['profile'] as String,
        LiveChannel.fromJson(Map<String, dynamic>.from(j['channel'] as Map)),
        j['title'] as String,
        DateTime.fromMillisecondsSinceEpoch(j['start'] as int),
        DateTime.fromMillisecondsSinceEpoch(j['end'] as int),
      );
    } catch (_) {
      return null;
    }
  }
}

/// "Avísame cuando empiece": guide reminders, kept on the device. A minute
/// before the start [onDue] is called (the app shows the notice with
/// "Ver ahora"); while TripleTV is closed nothing is shown.
class Reminders extends ChangeNotifier {
  final SharedPreferences prefs;
  Reminders(this.prefs) {
    _load();
    _timer = Timer.periodic(const Duration(seconds: 20), (_) => _check());
  }

  static const _key = 'reminders';
  static const lead = Duration(minutes: 1);

  final List<Reminder> _all = [];
  String? _profile;
  Timer? _timer;

  /// Shows the notice for a reminder that is due.
  void Function(Reminder r)? onDue;

  void setProfile(String? id) {
    if (id == _profile) return;
    _profile = id;
    notifyListeners();
  }

  /// The active list's reminders still to come, soonest first.
  List<Reminder> get upcoming =>
      _all.where((r) => r.profileId == _profile && r.end.isAfter(DateTime.now())).toList()
        ..sort((a, b) => a.start.compareTo(b.start));

  bool has(LiveChannel c, EpgProgram p) => _all.any((r) => r.key == '${c.id}|${p.start.millisecondsSinceEpoch}');

  void toggle(LiveChannel c, EpgProgram p) {
    final key = '${c.id}|${p.start.millisecondsSinceEpoch}';
    if (_all.any((r) => r.key == key)) {
      _all.removeWhere((r) => r.key == key);
    } else if (_profile != null) {
      _all.add(Reminder(_profile!, c, p.title, p.start, p.end));
    }
    _save();
    notifyListeners();
  }

  void remove(Reminder r) {
    _all.removeWhere((x) => x.key == r.key);
    _save();
    notifyListeners();
  }

  void _check() {
    final now = DateTime.now();
    final due = _all.where((r) => r.profileId == _profile && !now.isBefore(r.start.subtract(lead))).toList();
    if (due.isEmpty) return;
    _all.removeWhere(due.contains);
    _save();
    notifyListeners();
    for (final r in due) {
      // Started long ago (the app was closed): not worth a notice any more.
      if (r.end.isAfter(now) && now.difference(r.start) < const Duration(minutes: 15)) onDue?.call(r);
    }
  }

  void _load() {
    final raw = prefs.getString(_key);
    if (raw == null) return;
    try {
      for (final j in jsonDecode(raw) as List) {
        final r = Reminder.fromJson(j);
        if (r != null && r.end.isAfter(DateTime.now())) _all.add(r);
      }
    } catch (_) {}
  }

  void _save() => prefs.setString(_key, jsonEncode([for (final r in _all) r.toJson()]));

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
