import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../state/app_state.dart';
import '../../state/content_filter.dart';
import '../../xtream/models.dart';
import '../widgets/settings_kit.dart';
import '../widgets/tv_text_field.dart';

/// Settings for hiding content: writing systems, country prefixes, patterns,
/// and the categories hidden by hand.
class ContentFilterScreen extends StatefulWidget {
  const ContentFilterScreen({super.key});

  @override
  State<ContentFilterScreen> createState() => _ContentFilterScreenState();
}

class _ContentFilterScreenState extends State<ContentFilterScreen> {
  final _pattern = TextEditingController();
  Map<String, int>? _prefixes;
  Map<Script, int>? _scripts;
  bool _analyzing = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _analyze();
  }

  /// Looks at every category name of the list to suggest what to hide.
  Future<void> _analyze() async {
    final client = context.read<AppState>().client;
    if (client == null) return;
    setState(() {
      _analyzing = true;
      _error = null;
    });
    try {
      final names = [
        ...(await client.liveCategories()).map((c) => c.name),
        ...(await client.vodCategories()).map((c) => c.name),
        ...(await client.seriesCategories()).map((c) => c.name),
      ];
      if (!mounted) return;
      setState(() {
        _prefixes = ContentFilter.detectPrefixes(names);
        _scripts = ContentFilter.detectScripts(names);
        _analyzing = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '$e';
          _analyzing = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final filter = context.watch<ContentFilter>();
    final c = filter.config;
    final hiddenCount = c.hiddenCategories.values.fold<int>(0, (a, s) => a + s.length);

    return Scaffold(
      appBar: AppBar(title: const Text('Filtros de contenido')),
      body: SettingsBody(
        children: [
          const SettingsNote(
            'Lo que ocultes aquí desaparece de categorías, listas y búsquedas de esta lista Xtream. '
            'Tus favoritos y tu historial no se tocan.',
          ),
          SwitchListTile(
            title: const Text('Aplicar también a canales y títulos'),
            subtitle: const Text('Si no, solo se filtran los nombres de las categorías'),
            value: c.applyToItems,
            onChanged: (v) => filter.update(c.copyWith(applyToItems: v)),
          ),

          _section(context, 'Otros alfabetos (automático)'),
          if (_analyzing) const LinearProgressIndicator(),
          for (final s in kScripts)
            CheckboxListTile(
              value: c.scripts.contains(s.id),
              title: Text(s.name),
              subtitle: _scripts?[s] != null ? Text('${_scripts![s]} categorías en tu lista') : null,
              onChanged: (v) =>
                  filter.update(c.copyWith(scripts: v! ? {...c.scripts, s.id} : ({...c.scripts}..remove(s.id)))),
            ),
          if (_scripts != null && _scripts!.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => filter.update(c.copyWith(scripts: {...c.scripts, ..._scripts!.keys.map((s) => s.id)})),
                icon: const Icon(Icons.auto_fix_high),
                label: const Text('Ocultar todos los alfabetos no latinos detectados'),
              ),
            ),

          _section(context, 'Países e idiomas detectados (automático)'),
          const Text(
            'Prefijos que aparecen al principio de las categorías, como "AR |", "|TR|" o "FR:". '
            'Marca los que quieras ocultar.',
            style: TextStyle(color: Colors.white70),
          ),
          const SizedBox(height: 8),
          if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          if (_prefixes != null && _prefixes!.isEmpty) const Text('No se han detectado prefijos de país.'),
          if (_prefixes != null && _prefixes!.isNotEmpty) ...[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final e in _prefixes!.entries)
                  FilterChip(
                    label: Text('${e.key} (${e.value})'),
                    selected: c.prefixes.contains(e.key),
                    selectedColor: Colors.red.withValues(alpha: 0.35),
                    avatar: c.prefixes.contains(e.key) ? const Icon(Icons.visibility_off, size: 16) : null,
                    showCheckmark: false,
                    onSelected: (v) => filter.update(
                      c.copyWith(prefixes: v ? {...c.prefixes, e.key} : ({...c.prefixes}..remove(e.key))),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                TextButton.icon(
                  onPressed: () => _keepOnly(filter),
                  icon: const Icon(Icons.filter_alt),
                  label: const Text('Quedarme solo con algunos…'),
                ),
                if (c.prefixes.isNotEmpty)
                  TextButton(
                    onPressed: () => filter.update(c.copyWith(prefixes: {})),
                    child: const Text('Mostrar todos'),
                  ),
              ],
            ),
          ],
          // Prefixes hidden earlier that are no longer detected.
          for (final p in c.prefixes.where((p) => _prefixes != null && !_prefixes!.containsKey(p)))
            ListTile(
              visualDensity: VisualDensity.compact,
              title: Text('Prefijo $p (oculto)'),
              trailing: IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => filter.update(c.copyWith(prefixes: {...c.prefixes}..remove(p))),
              ),
            ),

          _section(context, 'Patrones'),
          const Text(
            'Uno por línea. * vale por cualquier texto y no distingue mayúsculas:\n'
            '  AR*        empieza por AR\n'
            '  *ADULT*    contiene ADULT\n'
            '  *4K        acaba en 4K\n'
            'Entre barras, expresión regular: /^(TR|AR|IN)\\b/',
            style: TextStyle(color: Colors.white70, fontFamily: 'monospace', height: 1.4),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TvTextField(
                  controller: _pattern,
                  decoration: const InputDecoration(
                    labelText: 'Nuevo patrón',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  onSubmitted: (_) => _addPattern(filter),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(onPressed: () => _addPattern(filter), child: const Text('Añadir')),
            ],
          ),
          for (final p in c.patterns)
            ListTile(
              visualDensity: VisualDensity.compact,
              leading: Icon(
                compilePattern(p) == null ? Icons.error_outline : Icons.block,
                color: compilePattern(p) == null ? Theme.of(context).colorScheme.error : null,
              ),
              title: Text(p, style: const TextStyle(fontFamily: 'monospace')),
              subtitle: compilePattern(p) == null ? const Text('Expresión no válida') : null,
              trailing: IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => filter.update(c.copyWith(patterns: [...c.patterns]..remove(p))),
              ),
            ),

          _section(context, 'Categorías ocultadas a mano'),
          Text(
            hiddenCount == 0
                ? 'Ninguna. Usa "Ocultar categorías" encima de la lista de categorías de Directo, Películas o Series.'
                : '$hiddenCount categorías ocultas.',
          ),
          if (hiddenCount > 0)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => filter.update(c.copyWith(hiddenCategories: {})),
                child: const Text('Mostrar todas otra vez'),
              ),
            ),
        ],
      ),
    );
  }

  void _addPattern(ContentFilter filter) {
    final p = _pattern.text.trim();
    if (p.isEmpty) return;
    if (compilePattern(p) == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Ese patrón no es válido')));
      return;
    }
    filter.update(filter.config.copyWith(patterns: [...filter.config.patterns, p]));
    _pattern.clear();
  }

  /// Pick the prefixes to keep; every other detected one gets hidden.
  Future<void> _keepOnly(ContentFilter filter) async {
    final all = _prefixes!.keys.toList();
    final keep = all.where((p) => !filter.config.prefixes.contains(p)).toSet();
    final r = await showDialog<Set<String>>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('¿Qué países o idiomas quieres ver?'),
          content: SizedBox(
            width: 420,
            height: 420,
            child: ListView(
              children: [
                for (final (i, p) in all.indexed)
                  CheckboxListTile(
                    autofocus: i == 0, // the remote starts on the list
                    value: keep.contains(p),
                    title: Text('$p  (${_prefixes![p]} categorías)'),
                    onChanged: (v) => setState(() => v! ? keep.add(p) : keep.remove(p)),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.pop(context, keep), child: const Text('Aplicar')),
          ],
        ),
      ),
    );
    if (r != null) filter.update(filter.config.copyWith(prefixes: all.where((p) => !r.contains(p)).toSet()));
  }

  Widget _section(BuildContext context, String title) => SettingsSection(title);
}

/// Dialog to hide/show categories of one catalogue by hand.
Future<void> manageCategories(BuildContext context, CatalogKind kind, Future<List<Category>> Function() load) async {
  final all = await load();
  if (!context.mounted) return;
  final filter = context.read<ContentFilter>();
  // Applied when the dialog closes: applying each tap rebuilt the catalogue
  // behind the dialog, which then took the focus away from the list.
  final before = {...?filter.config.hiddenCategories[kind]};
  final hidden = {...before};
  await showDialog<void>(
    context: context,
    builder: (context) {
      var query = '';
      return StatefulBuilder(
        builder: (context, setState) {
          final shown = all.where((c) => c.name.toLowerCase().contains(query)).toList();
          return AlertDialog(
            title: const Text('Ocultar categorías'),
            content: SizedBox(
              width: 480,
              height: 520,
              child: Column(
                children: [
                  TvTextField(
                    autofocus: true,
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: 'Filtrar',
                      isDense: true,
                    ),
                    onChanged: (v) => setState(() => query = v.trim().toLowerCase()),
                  ),
                  Expanded(
                    child: ListView.builder(
                      itemCount: shown.length,
                      itemBuilder: (context, i) {
                        final c = shown[i];
                        final manual = hidden.contains(c.id);
                        final byPattern = filter.hidesName(c.name);
                        // Only a pattern hides it: nothing to switch here. One hidden by
                        // hand when the dialog opened stays switchable even if a pattern
                        // hides it too (it used to lock, and the focus was lost).
                        final locked = byPattern && !before.contains(c.id);
                        return CheckboxListTile(
                          visualDensity: VisualDensity.compact,
                          value: locked ? false : !manual,
                          title: Text(c.name),
                          subtitle: byPattern
                              ? Text(
                                  locked
                                      ? 'Oculta por un filtro automático o un patrón'
                                      : 'También la oculta un filtro automático o un patrón',
                                )
                              : null,
                          onChanged: locked ? null : (v) => setState(() => v! ? hidden.remove(c.id) : hidden.add(c.id)),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            actions: [FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Hecho'))],
          );
        },
      );
    },
  );
  if (hidden.length != before.length || !hidden.containsAll(before)) {
    filter.update(filter.config.copyWith(hiddenCategories: {...filter.config.hiddenCategories, kind: hidden}));
  }
}
