import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/device.dart';
import '../../core/vpn.dart';
import '../../addons/addon_manager.dart';
import '../../addons/ratings_service.dart';
import '../../state/app_state.dart';
import '../../state/backup.dart';
import '../../state/channel_numbers.dart';
import '../../state/content_filter.dart';
import '../../state/my_list.dart';
import '../../state/progress_sync.dart';
import '../../state/watch_history.dart';
import '../widgets/settings_kit.dart';
import '../widgets/tv_text_field.dart';

/// Move settings, lists, history, filters and addon keys between devices.
class SyncScreen extends StatefulWidget {
  const SyncScreen({super.key});

  @override
  State<SyncScreen> createState() => _SyncScreenState();
}

class _SyncScreenState extends State<SyncScreen> {
  bool _busy = false;
  String? _code;
  DateTime? _codeExpires;
  String? _error;
  final _codeInput = TextEditingController();

  CodeTransfer get _transfer =>
      CodeTransfer(context.read<AddonManager>().http, context.read<AppState>().settings.userAgent);

  Future<void> _run(Future<void> Function() task) async {
    if (_busy) return; // a second press while working (buttons keep the focus)
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // Pending history/list writes go to disk first.
      await context.read<WatchHistory>().save();
      await task();
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _send() => _run(() async {
    final prefs = context.read<AppState>().prefs;
    final transfer = _transfer;
    final code = await transfer.send(await Backup.create(prefs));
    setState(() {
      _code = code;
      _codeExpires = DateTime.now().add(CodeTransfer.validFor);
    });
  });

  Future<void> _receive() => _run(() async {
    final code = _codeInput.text;
    if (CodeTransfer.normalize(code).length != 10) throw const FormatException('El código tiene 10 caracteres');
    final backup = await _transfer.receive(code);
    await _confirmAndRestore(backup);
  });

  Future<void> _export() => _run(() async {
    final backup = await Backup.create(context.read<AppState>().prefs);
    final d = DateTime.now();
    final name = 'tripletv-${d.year}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}.tripletv';
    final uri = await FilePicker.saveFile(fileName: name, bytes: backup.toBytes(), dialogTitle: 'Guardar copia');
    if (uri != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Copia guardada')));
    }
  });

  Future<void> _import() => _run(() async {
    final files = await FilePicker.pickFiles(dialogTitle: 'Elige una copia de TripleTV');
    final f = files.firstOrNull;
    if (f == null) return;
    await _confirmAndRestore(Backup.fromBytes(await f.readAsBytes()));
  });

  Future<void> _confirmAndRestore(Backup b) async {
    if (!mounted) return;
    final d = b.createdAt;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('¿Cargar esta copia?'),
        content: Text(
          'Copia de ${b.device}, del ${d.day}/${d.month}/${d.year} a las '
          '${d.hour}:${d.minute.toString().padLeft(2, '0')}, con ${b.profiles} lista(s) Xtream.\n\n'
          'Sustituye los ajustes, listas, historial, favoritos, filtros y claves de addons de este aparato.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')),
          // Focus on the action the user came for: OK on the remote confirms.
          FilledButton(autofocus: true, onPressed: () => Navigator.pop(context, true), child: const Text('Cargar')),
        ],
      ),
    );
    if (ok != true || !mounted) {
      if (mounted) setState(() => _error = 'Carga cancelada: no se ha cambiado nada.');
      return;
    }
    final app = context.read<AppState>();
    final history = context.read<WatchHistory>();
    final myList = context.read<MyList>();
    final ratings = context.read<RatingsService>();
    final filter = context.read<ContentFilter>();
    final addons = context.read<AddonManager>();
    final numbers = context.read<ChannelNumbers>();
    final progressSync = context.read<ProgressSync>();
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final report = await b.restore(app.prefs);
    app.load();
    debugPrint('[backup] listas cargadas en la app: ${app.profiles.length}');
    await Future.wait([history.load(), myList.load(), ratings.load(), addons.load()]);
    filter.reload();
    numbers.reload();
    // The other device's sync key came with the settings: linked.
    progressSync.reload();
    Vpn.instance.reload(app.settings.vpnMode).ignore();
    app.dropConnection();
    nav.popUntil((r) => r.isFirst);
    // Open the list that was in use on the other device (or the only one).
    final target =
        app.profiles.where((p) => p.id == app.lastProfileId).firstOrNull ??
        (app.profiles.length == 1 ? app.profiles.first : null);
    messenger.showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 6),
        content: Text(
          'Copia cargada: ${app.profiles.length} lista(s), ${report.settings} ajustes, '
          '${report.files} archivos${target != null ? '. Conectando a "${target.name}"…' : ''}',
        ),
      ),
    );
    if (target != null) await app.connect(target);
  }

  @override
  Widget build(BuildContext context) {
    final code = _code;
    return Scaffold(
      appBar: AppBar(title: const Text('Copia y sincronización')),
      body: SettingsBody(
        children: [
          const SettingsNote(
            'Pasa tus listas Xtream, ajustes, VPN, historial, "Mi lista", filtros y claves de addons a otro '
            'aparato. Sin cuentas: con un código de un solo uso o con un archivo.',
          ),
          if (_busy) const Padding(padding: EdgeInsets.fromLTRB(16, 8, 16, 0), child: LinearProgressIndicator()),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
          const SettingsSection('Progreso compartido'),
          Builder(
            builder: (context) {
              final sync = context.watch<ProgressSync>();
              String hm(DateTime t) => '${t.hour}:${t.minute.toString().padLeft(2, '0')}';
              return SwitchListTile(
                secondary: const Icon(Icons.devices),
                title: const Text('Seguir en un aparato lo que dejaste a medias en otro'),
                subtitle: Text(
                  !sync.enabled
                      ? 'Al activarlo, pasa tus datos al otro aparato con el código de abajo: así quedan vinculados.'
                      : sync.error ??
                            (sync.lastReceived == null
                                ? 'Activado. Pasa tus datos con el código a los otros aparatos para vincularlos.'
                                : 'Activado · comprobado a las ${hm(sync.lastReceived!)}'
                                      '${sync.received > 0 ? ' · ${sync.received} recibidos' : ''}'),
                ),
                value: sync.enabled,
                onChanged: sync.setEnabled,
              );
            },
          ),
          const SettingsNote(
            'Cada avance viaja cifrado (AES-256) con una clave que solo tienen tus aparatos, por el mismo servidor '
            'público (ntfy.sh), que guarda los mensajes 12 horas. Los canales en directo no se comparten.',
          ),
          const SettingsSection('Con código'),
          const SettingsNote(
            'Va cifrado (AES-256) con una clave que sale del propio código: el servidor intermedio (ntfy.sh, público y '
            'gratuito) no puede leerlo. El código caduca a las 3 horas.',
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Wrap(
              spacing: 16,
              runSpacing: 16,
              children: [
                SizedBox(
                  width: 448,
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('1. En este aparato', style: TextStyle(fontWeight: FontWeight.w700)),
                          const SizedBox(height: 12),
                          FilledButton.icon(
                            autofocus: true,
                            onPressed: _send,
                            icon: const Icon(Icons.upload),
                            label: const Text('Enviar a otro aparato'),
                          ),
                          if (code != null) ...[
                            const SizedBox(height: 16),
                            SelectableText(
                              code,
                              style: const TextStyle(fontSize: 40, fontWeight: FontWeight.w800, letterSpacing: 4),
                            ),
                            Text(
                              'Válido hasta las ${_codeExpires!.hour}:${_codeExpires!.minute.toString().padLeft(2, '0')}',
                              style: const TextStyle(color: Colors.white60),
                            ),
                            TextButton.icon(
                              onPressed: () => Clipboard.setData(ClipboardData(text: code)),
                              icon: const Icon(Icons.copy, size: 18),
                              label: const Text('Copiar'),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  width: 448,
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('2. En el otro aparato', style: TextStyle(fontWeight: FontWeight.w700)),
                          const SizedBox(height: 12),
                          TvTextField(
                            controller: _codeInput,
                            textCapitalization: TextCapitalization.characters,
                            style: const TextStyle(fontSize: 24, letterSpacing: 3),
                            decoration: const InputDecoration(
                              labelText: 'Código',
                              hintText: 'XXXX-XXXX-XX',
                              border: OutlineInputBorder(),
                            ),
                            onSubmitted: (_) => _receive(),
                          ),
                          const SizedBox(height: 12),
                          FilledButton.icon(
                            onPressed: _receive,
                            icon: const Icon(Icons.download),
                            label: const Text('Recibir'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          // Android TV has no file picker to save or open one.
          if (!Device.isTv) ...[
            const SettingsSection('Con archivo'),
            const SettingsNote(
              'El archivo NO va cifrado (lleva tus contraseñas): guárdalo en un sitio tuyo. Si lo dejas en una carpeta '
              'de OneDrive o Google Drive, te sirve también de copia de seguridad.',
            ),
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  OutlinedButton.icon(
                    onPressed: _export,
                    icon: const Icon(Icons.save_alt),
                    label: const Text('Exportar a archivo'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _import,
                    icon: const Icon(Icons.file_open),
                    label: const Text('Importar archivo'),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
