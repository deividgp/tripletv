import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/vpn.dart';
import '../../state/app_state.dart';

/// Ajustes → VPN: the WireGuard tunnel for when the connection fails.
class VpnScreen extends StatefulWidget {
  const VpnScreen({super.key});

  @override
  State<VpnScreen> createState() => _VpnScreenState();
}

class _VpnScreenState extends State<VpnScreen> {
  final vpn = Vpn.instance;
  bool _busy = false;
  String? _message;
  bool? _supported;

  @override
  void initState() {
    super.initState();
    vpn.addListener(_changed);
    Vpn.supported.then((v) {
      if (mounted) setState(() => _supported = v);
    });
  }

  @override
  void dispose() {
    vpn.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _run(Future<String?> Function() job) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    String? msg;
    try {
      msg = await job();
    } catch (e) {
      msg = e is FormatException ? e.message : '$e';
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _message = msg;
      });
    }
  }

  Future<String?> _save(String text, String name) async {
    final app = context.read<AppState>();
    await vpn.saveConfig(text, name);
    // A first config turns the automatic mode on.
    if (app.settings.vpnMode == 'off') await app.updateSettings(app.settings.copyWith(vpnMode: 'auto'));
    return 'Configuración guardada: $name. ${await _test()}';
  }

  Future<String> _test() async {
    final wasActive = vpn.active;
    if (!await vpn.start()) return 'No conecta: ${vpn.lastError}';
    final where = await _exitInfo();
    // Outside "always", a test does not leave the tunnel on.
    if (!wasActive && vpn.mode != 'always') await vpn.stop();
    return 'La VPN funciona${where != null ? ' (salida: $where)' : ''}.';
  }

  /// Country and network of the tunnel's exit, from Cloudflare's trace page.
  Future<String?> _exitInfo() async {
    final c = HttpClient();
    try {
      final req = await c.getUrl(Uri.parse('https://www.cloudflare.com/cdn-cgi/trace'));
      final res = await req.close().timeout(const Duration(seconds: 8));
      final body = await res.transform(const SystemEncoding().decoder).join();
      final f = {
        for (final l in body.split('\n'))
          if (l.contains('=')) l.substring(0, l.indexOf('=')): l.substring(l.indexOf('=') + 1),
      };
      return [f['loc'], if (f['warp'] == 'on') 'WARP'].whereType<String>().join(', ');
    } catch (_) {
      return null;
    } finally {
      c.close(force: true);
    }
  }

  Future<void> _importFile() => _run(() async {
    final files = await FilePicker.pickFiles(
      dialogTitle: 'Elige la configuración de WireGuard',
      type: FileType.any,
    );
    final path = files.firstOrNull?.path;
    if (path == null) return null;
    final name = path.split(RegExp(r'[\\/]')).last.replaceFirst(RegExp(r'\.conf$', caseSensitive: false), '');
    return _save(await File(path).readAsString(), name);
  });

  Future<void> _paste() async {
    final ctrl = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Pega la configuración'),
        content: SizedBox(
          width: 560,
          child: TextField(
            controller: ctrl,
            autofocus: true,
            maxLines: 14,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 14),
            decoration: const InputDecoration(hintText: '[Interface]\nPrivateKey = …', border: OutlineInputBorder()),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(context, ctrl.text), child: const Text('Guardar')),
        ],
      ),
    );
    if (text == null || text.trim().isEmpty) return;
    await _run(() => _save(text, 'Pegada a mano'));
  }

  Future<void> _warp() => _run(() async => _save(await Vpn.registerWarp(), 'Cloudflare WARP'));

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final s = app.settings;
    final desktop = Platform.isWindows || Platform.isLinux;
    final dim = Theme.of(context).textTheme.bodyMedium?.copyWith(color: Colors.white70);
    return Scaffold(
      appBar: AppBar(title: const Text('VPN (WireGuard)')),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text(
            'Si tu operador bloquea o corta el servidor de la lista, TripleTV puede ir por un túnel WireGuard. '
            'Solo pasa por la VPN el tráfico de la app; el resto del aparato sigue igual.',
            style: dim,
          ),
          const SizedBox(height: 16),
          if (_supported == false)
            const ListTile(
              leading: Icon(Icons.error_outline),
              title: Text('Esta versión no incluye el túnel'),
              subtitle: Text('Instala una versión publicada desde GitHub.'),
            ),
          ListTile(
            leading: Icon(vpn.active ? Icons.vpn_lock : Icons.vpn_key_off_outlined),
            title: Text(vpn.active ? 'Conectada: la app va por la VPN' : 'Sin usar ahora'),
            subtitle: vpn.lastError != null && !vpn.active ? Text('Último error: ${vpn.lastError}') : null,
          ),
          ListTile(
            leading: const Icon(Icons.tune),
            title: const Text('Cuándo usarla'),
            subtitle: Text(kVpnModes[s.vpnMode] ?? s.vpnMode),
            enabled: vpn.configured,
            onTap: () {
              final keys = kVpnModes.keys.toList();
              app.updateSettings(s.copyWith(vpnMode: keys[(keys.indexOf(s.vpnMode) + 1) % keys.length]));
            },
          ),
          ListTile(
            leading: const Icon(Icons.description_outlined),
            title: Text(vpn.configured ? 'Configuración: ${vpn.configName ?? '-'}' : 'Sin configuración'),
            subtitle: vpn.configured ? null : const Text('Elige una de las opciones de abajo'),
          ),
          const Divider(height: 32),
          ListTile(
            leading: const Icon(Icons.cloud_outlined),
            title: const Text('Usar Cloudflare WARP'),
            subtitle: const Text('Gratis, sin cuenta y sin límite de datos. Sale por tu mismo país.'),
            enabled: !_busy,
            onTap: _warp,
          ),
          ListTile(
            leading: const Icon(Icons.file_open_outlined),
            title: const Text('Importar archivo .conf'),
            subtitle: const Text('De Proton VPN gratis o de cualquier proveedor WireGuard'),
            enabled: !_busy,
            onTap: _importFile,
          ),
          if (desktop)
            ListTile(
              leading: const Icon(Icons.content_paste),
              title: const Text('Pegar configuración'),
              enabled: !_busy,
              onTap: _paste,
            ),
          if (vpn.configured) ...[
            ListTile(
              leading: Icon(vpn.active ? Icons.link_off : Icons.power_settings_new),
              title: Text(vpn.active ? 'Desactivar ahora' : 'Activar ahora'),
              subtitle: Text(
                vpn.active
                    ? 'Vuelve a la conexión normal hasta que haga falta otra vez'
                    : 'Hasta que cierres la app, aunque el modo sea otro',
              ),
              enabled: !_busy,
              onTap: () => _run(() async {
                if (vpn.active) {
                  await vpn.stop();
                  return 'VPN desactivada';
                }
                return await vpn.start() ? 'VPN activada' : 'No conecta: ${vpn.lastError}';
              }),
            ),
            ListTile(
              leading: const Icon(Icons.network_check),
              title: const Text('Probar conexión'),
              enabled: !_busy,
              onTap: () => _run(_test),
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: const Text('Borrar configuración'),
              enabled: !_busy,
              onTap: () => _run(() async {
                await vpn.clearConfig();
                await app.updateSettings(s.copyWith(vpnMode: 'off'));
                return 'Configuración borrada';
              }),
            ),
          ],
          if (_busy) const Padding(padding: EdgeInsets.all(16), child: LinearProgressIndicator()),
          if (_message != null) Padding(padding: const EdgeInsets.all(16), child: Text(_message!)),
          const Divider(height: 32),
          Text('Proton VPN gratis', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Text(
            '1. Entra en account.protonvpn.com con tu cuenta gratuita.\n'
            '2. Descargas → Configuraciones de WireGuard: plataforma "Router" o "GNU/Linux", '
            'elige un servidor gratuito y descarga el archivo .conf.\n'
            '3. Impórtalo aquí. En la tele es más fácil hacerlo en el PC y pasarlo con '
            'Ajustes → Copia y sincronización: la configuración viaja con el código, cifrada.',
            style: dim,
          ),
        ],
      ),
    );
  }
}
