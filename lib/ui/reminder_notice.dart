import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/tv_home.dart';
import '../state/app_state.dart';
import '../state/reminders.dart';
import 'catalog.dart' show livePlaylist, openPlayer;

String _hm(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// The notice of a reminder that is due, over whatever is on screen.
void showReminderNotice(Reminder r) {
  final ctx = TvHome.navigatorKey.currentContext;
  if (ctx == null || !ctx.mounted) return;
  final app = ctx.read<AppState>();
  if (app.client == null) return;
  showDialog<void>(
    context: ctx,
    builder: (context) => AlertDialog(
      icon: const Icon(Icons.notifications_active, size: 36),
      title: Text('Empieza «${r.title}»'),
      content: Text('${r.channel.name} · ${_hm(r.start)}–${_hm(r.end)}', textAlign: TextAlign.center),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Ahora no')),
        FilledButton.icon(
          autofocus: true,
          icon: const Icon(Icons.live_tv),
          label: const Text('Ver ahora'),
          onPressed: () {
            final nav = TvHome.navigatorKey.currentState;
            // Out of whatever is open (another channel playing…) first.
            nav?.popUntil((route) => route.isFirst);
            final home = TvHome.navigatorKey.currentContext;
            final client = app.client;
            if (home != null && client != null) {
              openPlayer(home, livePlaylist(client, app.settings, [r.channel]), 0);
            }
          },
        ),
      ],
    ),
  );
}
