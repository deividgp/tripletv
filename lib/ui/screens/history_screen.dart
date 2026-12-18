import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../addons/addon.dart';
import '../../state/watch_history.dart';
import '../catalog.dart';
import '../widgets/focusable.dart';
import '../widgets/tv_actions.dart';

/// Watched and in-progress items of the current list, newest first.
class HistoryScreen extends StatelessWidget {
  const HistoryScreen({super.key});

  Future<void> _clear(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('¿Vaciar el historial?'),
        content: const Text('Se borra lo visto y el punto donde lo dejaste en esta lista.'),
        actions: [
          TextButton(autofocus: true, onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Vaciar')),
        ],
      ),
    );
    if (ok == true && context.mounted) context.read<WatchHistory>().clear();
  }

  @override
  Widget build(BuildContext context) {
    final history = context.watch<WatchHistory>();
    final entries = history.entries;
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 24, 32, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Historial', style: Theme.of(context).textTheme.headlineSmall),
                    if (entries.isNotEmpty)
                      const Text(
                        'Mantén OK sobre uno para marcarlo como visto o quitarlo',
                        style: TextStyle(color: Colors.white54, fontSize: 14),
                      ),
                  ],
                ),
              ),
              if (entries.isNotEmpty)
                OutlinedButton.icon(
                  onPressed: () => _clear(context),
                  icon: const Icon(Icons.delete_sweep),
                  label: const Text('Vaciar historial'),
                ),
            ],
          ),
          const SizedBox(height: 16),
          if (entries.isEmpty)
            const Expanded(child: Center(child: Text('Aún no has visto nada en esta lista')))
          else
            Expanded(
              // → on a row did nothing useful and landed on "Vaciar historial",
              // one OK away from wiping it: it stays put. The button is still
              // there with ↑ from the first row.
              child: Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onKeyEvent: (_, e) => e.logicalKey == LogicalKeyboardKey.arrowRight && e is! KeyUpEvent
                    ? KeyEventResult.handled
                    : KeyEventResult.ignored,
                child: ListView.builder(
                  itemCount: entries.length,
                  itemBuilder: (context, i) => _HistoryTile(entries[i], autofocus: i == 0),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _HistoryTile extends StatelessWidget {
  final HistoryEntry e;
  final bool autofocus;
  const _HistoryTile(this.e, {this.autofocus = false});

  @override
  Widget build(BuildContext context) {
    final history = context.read<WatchHistory>();
    final kind = switch (e.item.content.kind) {
      ContentKind.live => 'Directo',
      ContentKind.movie => 'Película',
      ContentKind.episode => 'Episodio',
    };
    final status = e.item.isLive
        ? 'Visto ${_when(e.updatedAt)}'
        : e.watched
        ? 'Visto ${_when(e.updatedAt)}'
        : '${formatDuration(e.position)} de ${formatDuration(e.duration)} · ${_date(e.updatedAt)}';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: FocusableCard(
              autofocus: autofocus,
              focusScale: 1.01,
              onTap: () => openPlayer(context, [e.item], 0),
              onLongPress: () => showActionsMenu(context, e.item.title, [
                MenuAction(
                  Icons.play_arrow,
                  e.inProgress ? 'Reanudar' : 'Reproducir',
                  () => openPlayer(context, [e.item], 0),
                ),
                if (!e.item.isLive)
                  MenuAction(
                    e.watched ? Icons.remove_done : Icons.done_all,
                    e.watched ? 'Marcar como no visto' : 'Marcar como visto',
                    () => history.markWatched(e.item, !e.watched),
                  ),
                MenuAction(Icons.delete_outline, 'Quitar del historial', () => history.remove(e.item.id)),
              ]),
              child: SizedBox(
                height: 84,
                child: Row(
                  children: [
                    SizedBox(
                      width: 140,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          NetImage(e.item.logo, fit: e.item.isLive ? BoxFit.contain : BoxFit.cover),
                          if (!e.item.isLive && !e.watched)
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: 0,
                              child: LinearProgressIndicator(value: e.progress, minHeight: 4),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            e.item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 18),
                          ),
                          const SizedBox(height: 4),
                          Text('$kind · $status', style: const TextStyle(color: Colors.white60, fontSize: 14)),
                        ],
                      ),
                    ),
                    if (e.watched)
                      const Padding(
                        padding: EdgeInsets.all(12),
                        child: Icon(Icons.check_circle, color: Colors.green),
                      ),
                  ],
                ),
              ),
            ),
          ),
          // Mouse only: on the remote these are in the long-press menu. As
          // focus stops, one OK on ✕ removed the entry by surprise.
          ExcludeFocus(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!e.item.isLive)
                  IconButton(
                    tooltip: e.watched ? 'Marcar como no visto' : 'Marcar como visto',
                    icon: Icon(e.watched ? Icons.remove_done : Icons.done_all, color: Colors.white38),
                    onPressed: () => history.markWatched(e.item, !e.watched),
                  ),
                IconButton(
                  tooltip: 'Quitar del historial',
                  icon: const Icon(Icons.close, color: Colors.white38),
                  onPressed: () => history.remove(e.item.id),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// "hoy 14:02", "ayer 09:10" or "el 3/12/2026".
  static String _when(DateTime d) {
    final s = _date(d);
    return s.startsWith('hoy') || s.startsWith('ayer') ? s : 'el $s';
  }

  static String _date(DateTime d) {
    final now = DateTime.now();
    final hm = '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    if (d.year == now.year && d.month == now.month && d.day == now.day) return 'hoy $hm';
    final y = now.subtract(const Duration(days: 1));
    if (d.year == y.year && d.month == y.month && d.day == y.day) return 'ayer $hm';
    return '${d.day}/${d.month}/${d.year}';
  }
}
