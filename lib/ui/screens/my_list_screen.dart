import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../state/app_state.dart';
import '../../state/my_list.dart';
import '../catalog.dart';

/// "Ver luego" and "Favoritos".
class MyListScreen extends StatefulWidget {
  const MyListScreen({super.key});

  @override
  State<MyListScreen> createState() => _MyListScreenState();
}

class _MyListScreenState extends State<MyListScreen> {
  ListKind _kind = ListKind.later;

  Future<void> _clear() async {
    final name = _kind == ListKind.later ? '"Ver luego"' : 'favoritos';
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('¿Vaciar $name?'),
        actions: [
          TextButton(autofocus: true, onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Vaciar')),
        ],
      ),
    );
    if (ok == true && mounted) context.read<MyList>().clear(_kind);
  }

  @override
  Widget build(BuildContext context) {
    final list = context.watch<MyList>();
    final app = context.watch<AppState>();
    final items = list.items(_kind);
    final posters = items.where((s) => s.channel == null).toList();
    final liveItems = items.where((s) => s.channel != null).map((s) => s.channel!).toList();

    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 24, 32, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text('Mi lista', style: Theme.of(context).textTheme.headlineSmall)),
              SegmentedButton<ListKind>(
                segments: const [
                  ButtonSegment(value: ListKind.later, icon: Icon(Icons.bookmark), label: Text('Ver luego')),
                  ButtonSegment(value: ListKind.favorites, icon: Icon(Icons.favorite), label: Text('Favoritos')),
                ],
                selected: {_kind},
                onSelectionChanged: (s) => setState(() => _kind = s.first),
              ),
              const SizedBox(width: 12),
              if (items.isNotEmpty)
                OutlinedButton.icon(
                  onPressed: _clear,
                  icon: const Icon(Icons.delete_sweep),
                  label: const Text('Vaciar'),
                ),
            ],
          ),
          const SizedBox(height: 16),
          if (items.isEmpty)
            Expanded(
              child: Center(
                child: Text(
                  _kind == ListKind.later
                      ? 'Añade películas y series con el botón "Ver luego" de su ficha.\nLas películas se quitan solas al terminarlas.'
                      : 'Marca canales, películas y series con el corazón.\nLos canales favoritos salen también arriba en Directo.',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          else
            Expanded(
              child: ListView(
                children: [
                  if (posters.isNotEmpty)
                    Wrap(
                      spacing: 16,
                      runSpacing: 16,
                      children: [
                        for (final s in posters)
                          SizedBox(
                            width: 160,
                            height: 290,
                            child: s.movie != null ? MoviePoster(s.movie!) : SeriesPoster(s.series!),
                          ),
                      ],
                    ),
                  if (liveItems.isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 24, 4, 8),
                      child: Text('Canales', style: Theme.of(context).textTheme.titleMedium),
                    ),
                    for (final (i, c) in liveItems.indexed)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: ChannelTile(
                          channel: c,
                          onTap: () => openPlayer(context, livePlaylist(app.client!, app.settings, liveItems), i),
                        ),
                      ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}
