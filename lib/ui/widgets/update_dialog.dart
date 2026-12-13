import 'dart:io';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/updater.dart';
import '../../state/app_state.dart' show kAppVersion;

/// Automatic check at start-up (at most daily); silent when there is nothing
/// new or GitHub cannot be reached.
Future<void> checkForUpdatesQuietly(BuildContext context) async {
  try {
    final u = await Updater.check(automatic: true);
    if (u != null && context.mounted) await showUpdateDialog(context, u, automatic: true);
  } catch (_) {}
}

/// Manual check (Settings): always says what it found.
Future<void> checkForUpdatesNow(BuildContext context) async {
  final messenger = ScaffoldMessenger.of(context);
  messenger.showSnackBar(const SnackBar(content: Text('Buscando actualizaciones…')));
  try {
    final u = await Updater.check();
    messenger.hideCurrentSnackBar();
    if (u == null) {
      messenger.showSnackBar(const SnackBar(content: Text('Tienes la última versión ($kAppVersion)')));
    } else if (context.mounted) {
      await showUpdateDialog(context, u);
    }
  } catch (e) {
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(content: Text('No se pudo comprobar: $e')));
  }
}

Future<void> showUpdateDialog(BuildContext context, UpdateInfo u, {bool automatic = false}) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _UpdateDialog(info: u, automatic: automatic),
);

class _UpdateDialog extends StatefulWidget {
  final UpdateInfo info;
  final bool automatic;
  const _UpdateDialog({required this.info, required this.automatic});

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  double? _progress;
  String? _status;
  bool _busy = false;

  Future<void> _update() async {
    final u = widget.info;
    if (u.assetUrl == null) {
      await launchUrl(Uri.parse(u.pageUrl), mode: LaunchMode.externalApplication);
      return;
    }
    setState(() {
      _busy = true;
      _progress = 0;
      _status = 'Descargando…';
    });
    try {
      final file = await Updater.download(u, (p) {
        if (mounted) setState(() => _progress = p);
      });
      if (!mounted) return;
      setState(() {
        _progress = null;
        _status = Platform.isAndroid ? 'Abriendo el instalador…' : 'Instalando y reiniciando…';
      });
      final r = await Updater.install(file);
      if (!mounted) return;
      if (r == 'permission') {
        setState(() {
          _busy = false;
          _status =
              'Permite a TripleTV "instalar aplicaciones desconocidas" en la pantalla que se ha abierto '
              'y vuelve a pulsar Actualizar.';
        });
      } else {
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _progress = null;
          _status = 'Error: $e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final u = widget.info;
    return AlertDialog(
      title: Text('Nueva versión ${u.version}'),
      content: SizedBox(
        width: 560,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Tienes la $kAppVersion.', style: const TextStyle(color: Colors.white70)),
            if (u.notes.isNotEmpty) ...[
              const SizedBox(height: 12),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 260),
                child: SingleChildScrollView(child: Text(u.notes)),
              ),
            ],
            if (_status != null) ...[const SizedBox(height: 16), Text(_status!)],
            if (_busy) ...[const SizedBox(height: 8), LinearProgressIndicator(value: _progress)],
          ],
        ),
      ),
      actions: [
        if (widget.automatic)
          TextButton(
            onPressed: _busy
                ? null
                : () {
                    Updater.skip(u.version);
                    Navigator.pop(context);
                  },
            child: const Text('Omitir esta versión'),
          ),
        TextButton(onPressed: () => _busy ? null : Navigator.pop(context), child: const Text('Más tarde')),
        FilledButton(
          autofocus: true,
          onPressed: () => _busy ? null : _update(),
          child: Text(u.assetUrl == null ? 'Ver en GitHub' : 'Actualizar'),
        ),
      ],
    );
  }
}
