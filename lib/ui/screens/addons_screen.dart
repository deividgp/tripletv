import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../addons/addon.dart';
import '../../addons/addon_manager.dart';
import '../../addons/remote/stremio_addon.dart';
import '../../stremio/stremio.dart';
import '../widgets/settings_kit.dart';
import '../widgets/tv_text_field.dart';

class AddonsScreen extends StatelessWidget {
  const AddonsScreen({super.key});

  Future<void> _uninstall(BuildContext context, Addon a) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('¿Desinstalar ${a.name}?'),
        actions: [
          TextButton(autofocus: true, onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Desinstalar')),
        ],
      ),
    );
    if (ok == true && context.mounted) context.read<AddonManager>().uninstall(a);
  }

  Future<void> _install(BuildContext context) async {
    final ctrl = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Instalar addon'),
        content: SizedBox(
          width: 480,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'URL del manifest de un addon de subtítulos compatible con el protocolo de Stremio '
                '(https://…/manifest.json o stremio://…).',
              ),
              TvTextField(
                controller: ctrl,
                autofocus: true,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(labelText: 'URL'),
                onSubmitted: (v) => Navigator.pop(context, v),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(context, ctrl.text), child: const Text('Instalar')),
        ],
      ),
    );
    if (url == null || url.trim().isEmpty || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final a = await context.read<AddonManager>().installRemote(url);
      messenger.showSnackBar(SnackBar(content: Text('Instalado: ${a.name}')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final mgr = context.watch<AddonManager>();
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Addons')),
      body: SettingsBody(
        children: [
          const SettingsNote(
            'Fuentes de subtítulos, notas y fichas. Las integradas necesitan su API key (botón de ajustes de cada una).',
          ),
          ListTile(
            leading: const Icon(Icons.add),
            title: const Text('Instalar desde URL'),
            subtitle: const Text('Addons de Stremio (manifest.json): subtítulos, fuentes o catálogos'),
            onTap: () => _install(context),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.hub_outlined),
            title: const Text('Fuentes y catálogos Stremio'),
            subtitle: const Text(
              '"Otras fuentes" en las fichas y la sección Explorar, con addons que den enlaces directos. '
              'Los de torrent solo sirven configurados con Real-Debrid o un servicio parecido.',
            ),
            value: mgr.stremioEnabled,
            onChanged: mgr.setStremioEnabled,
          ),
          const SettingsSection('Instalados'),
          for (final a in mgr.addons)
            Card(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: SwitchListTile(
                        title: Text('${a.name}  ·  v${a.version}'),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              [
                                // Only the server: the URL can carry a key (debrid token, API key).
                                a.builtin
                                    ? 'Integrado'
                                    : Uri.tryParse((a as StremioAddon).manifestUrl)?.host ?? 'Remoto',
                                a.description.length > 140 ? '${a.description.substring(0, 140)}…' : a.description,
                                [
                                  if (a is SubtitleProvider && (a is! StremioAddon || a.providesSubtitles))
                                    'Subtítulos',
                                  if (a is RatingProvider) 'Valoraciones',
                                  if (a is MetadataProvider) 'Fichas',
                                  if (a is SkipProvider) 'Saltar intro',
                                  if (a is StremioAddon && resourceOf(a.manifest, 'stream') != null) 'Fuentes',
                                  if (a is StremioAddon && resourceOf(a.manifest, 'catalog') != null) 'Catálogos',
                                ].join(' · '),
                              ].join('\n'),
                            ),
                            if (!mgr.isConfigured(a))
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Row(
                                  children: [
                                    Icon(Icons.warning_amber_rounded, size: 18, color: scheme.error),
                                    const SizedBox(width: 6),
                                    Flexible(
                                      child: Text(
                                        'Falta la API key: pulsa el botón de ajustes',
                                        style: TextStyle(color: scheme.error),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                        isThreeLine: true,
                        value: mgr.isEnabled(a),
                        onChanged: (v) => mgr.setEnabled(a, v),
                      ),
                    ),
                    if (a.settingDefs.isNotEmpty)
                      IconButton(
                        tooltip: 'Ajustes',
                        icon: const Icon(Icons.tune),
                        onPressed: () => showDialog(
                          context: context,
                          builder: (_) => AddonSettingsDialog(addon: a),
                        ),
                      ),
                    if (!a.builtin)
                      IconButton(
                        tooltip: 'Desinstalar',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () => _uninstall(context, a),
                      ),
                    const SizedBox(width: 8),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class AddonSettingsDialog extends StatefulWidget {
  final Addon addon;
  const AddonSettingsDialog({super.key, required this.addon});

  @override
  State<AddonSettingsDialog> createState() => _AddonSettingsDialogState();
}

class _AddonSettingsDialogState extends State<AddonSettingsDialog> {
  late final Map<String, TextEditingController> _text = {
    for (final d in widget.addon.settingDefs.where((d) => d.type != AddonSettingType.toggle))
      d.key: TextEditingController(text: widget.addon.setting(d.key)),
  };
  late final Map<String, bool> _toggles = {
    for (final d in widget.addon.settingDefs.where((d) => d.type == AddonSettingType.toggle))
      d.key: widget.addon.setting(d.key) == 'true',
  };

  Future<void> _save() async {
    final mgr = context.read<AddonManager>();
    for (final e in _text.entries) {
      await mgr.setSetting(widget.addon.id, e.key, e.value.text.trim().isEmpty ? null : e.value.text.trim());
    }
    for (final e in _toggles.entries) {
      await mgr.setSetting(widget.addon.id, e.key, e.value ? 'true' : 'false');
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.addon.name),
    content: SizedBox(
      width: 460,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (i, d) in widget.addon.settingDefs.indexed)
              if (d.type == AddonSettingType.toggle)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(d.label),
                  subtitle: d.help == null ? null : Text(d.help!),
                  value: _toggles[d.key]!,
                  onChanged: (v) => setState(() => _toggles[d.key] = v),
                )
              else
                TvTextField(
                  autofocus: i == 0,
                  controller: _text[d.key],
                  obscureText: d.type == AddonSettingType.password,
                  decoration: InputDecoration(labelText: d.label, helperText: d.help, helperMaxLines: 2),
                ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
      FilledButton(onPressed: _save, child: const Text('Guardar')),
    ],
  );
}
