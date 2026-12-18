import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../state/watch_history.dart';
import '../ui/catalog.dart' show openPlayer;

/// Android TV / Google TV home screen: the "Continue watching" row gets what
/// was left half-way here (WatchNext.kt), and choosing one there opens
/// TripleTV on it (tripletv://resume?id=...).
class TvHome {
  static const _channel = MethodChannel('tripletv/tv_home');

  /// The app's navigator, to open the player from a link.
  static final navigatorKey = GlobalKey<NavigatorState>();

  static WatchHistory? _history;
  static Timer? _debounce;

  static void start(WatchHistory history) {
    if (!Platform.isAndroid) return;
    _history = history;
    history.addListener(_schedule);
    _schedule();
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'open') open(call.arguments as String);
    });
  }

  /// The player saves the position every few seconds: publish calmly.
  static void _schedule() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 8), _sync);
  }

  static Future<void> _sync() async {
    final h = _history;
    if (h == null) return;
    try {
      await _channel.invokeMethod('sync', watchNextItems(h.entries));
    } catch (_) {}
  }

  /// The link TripleTV was started with (from the home screen), handled once
  /// the list is connected.
  static Future<void> openInitialLink() async {
    if (!Platform.isAndroid) return;
    try {
      final link = await _channel.invokeMethod<String>('initialLink');
      if (link != null) open(link);
    } catch (_) {}
  }

  static void open(String link) {
    final id = Uri.tryParse(link)?.queryParameters['id'];
    final entry = id == null ? null : _history?.entry(id);
    final nav = navigatorKey.currentState;
    if (entry == null || nav == null) return;
    // Over whatever was open (another title playing…).
    nav.popUntil((r) => r.isFirst);
    final ctx = navigatorKey.currentContext;
    if (ctx != null && ctx.mounted) openPlayer(ctx, [entry.item], 0);
  }
}

/// What goes to the home screen row: titles in progress, newest first, one
/// per series, at most 12.
@visibleForTesting
List<Map<String, Object?>> watchNextItems(List<HistoryEntry> entries) {
  final seen = <String>{};
  final out = <Map<String, Object?>>[];
  for (final e in entries) {
    if (e.item.isLive || !e.inProgress) continue;
    if (e.item.seriesId != null && !seen.add('s${e.item.seriesId}')) continue;
    out.add({
      'id': e.item.id,
      'title': e.item.title,
      'description': e.item.source == null ? null : 'Desde ${e.item.source!.label}',
      'image': e.item.logo,
      'wide': false,
      'episode': e.item.seriesId != null,
      'position': e.position.inMilliseconds,
      'duration': e.duration.inMilliseconds,
      'updatedAt': e.updatedAt.millisecondsSinceEpoch,
    });
    if (out.length == 12) break;
  }
  return out;
}
