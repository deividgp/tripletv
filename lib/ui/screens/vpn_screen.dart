import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/vpn.dart';
import '../../state/app_state.dart';
import '../../xtream/models.dart';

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
    await vpn.addConfig(text, name);
    // A first config turns the automatic mode on.
    if (app.settings.vpnMode == 'off') await app.updateSettings(app.settings.copyWith(vpnMode: 'auto'));
    return 'Guardada: $name. ${await _test()}';
  }

  /// The Xtream list in use (or the last one), to check it through the VPN.
  XtreamProfile? get _list {
    final app = context.read<AppState>();
    return app.active ?? app.profiles.where((p) => p.id == app.lastProfileId).firstOrNull;
  }

  /// Brings the config in use up, says where it comes out and whether the
  /// list answers through it.
  Future<String> _test() async {
    final wasActive = vpn.active;
    final rotate = vpn.rotate;
    final name = vpn.configName;
    // A test is about this config: no rotation to another.
    if (rotate) await vpn.setRotate(false);
    try {
      if (!await vpn.start()) return '$name no conecta: ${vpn.lastError}';
      final where = await _exitInfo();
      final list = await _listCheck();
      if (!wasActive && vpn.mode != 'always') await vpn.stop();
      return '$name funciona${where != null ? ' (salida: $where)' : ''}.${list != null ? ' $list' : ''}';
    } finally {
      if (rotate) await vpn.setRotate(true);
    }
  }

  Future<String> _testAll() async {
    final out = <String>[];
    final keep = vpn.current?.id;
    final wasActive = vpn.active;
    final rotate = vpn.rotate;
    if (rotate) await vpn.setRotate(false);
    for (final c in vpn.configs) {
      await vpn.stop();
      await vpn.select(c.id);
      out.add(await _test());
      if (mounted) setState(() => _message = out.join('\n'));
    }
    await vpn.stop();
    if (rotate) await vpn.setRotate(true);
    if (keep != null) await vpn.select(keep);
    if (wasActive || vpn.mode == 'always') await vpn.start();
    return out.join('\n');
  }

  /// Whether the Xtream list answers through the tunnel that is up.
  Future<String?> _listCheck() async {
    final p = _list;
    if (p == null) return null;
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final uri = Uri.parse('${p.base}/player_api.php')
          .replace(queryParameters: {'username': p.username, 'password': p.password});
      final res = await (await c.getUrl(uri)).close().timeout(const Duration(seconds: 15));
      await res.drain<void>();
      return res.statusCode == 200
          ? 'La lista ${p.name} responde.'
          : 'La lista ${p.name} rechaza esta VPN (HTTP ${res.statusCode}).';
    } catch (_) {
      return 'La lista ${p.name} no responde por esta VPN.';
    } finally {
      c.close(force: true);
    }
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

  Future<void> _remove(VpnConfig c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('¿Borrar ${c.name}?'),
        actions: [
          TextButton(autofocus: true, onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Borrar')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final app = context.read<AppState>();
    await _run(() async {
      await vpn.removeConfig(c.id);
      if (!vpn.configured) await app.updateSettings(app.settings.copyWith(vpnMode: 'off'));
      return '${c.name} borrada';
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final s = app.settings;
    final desktop = Platform.isWindows || Platform.isLinux;
    final theme = Theme.of(context);
    final dim = theme.textTheme.bodyMedium?.copyWith(color: Colors.white70);
    final cur = vpn.current;
    return Scaffold(
      appBar: AppBar(title: const Text('VPN (WireGuard)')),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text(
            'Si tu operador bloquea el servidor de la lista, TripleTV puede ir por un túnel WireGuard. '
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
            title: Text(vpn.active ? 'Conectada por ${vpn.configName}' : 'Sin usar ahora'),
            subtitle: vpn.lastError != null && !vpn.active ? Text('Último error: ${vpn.lastError}') : null,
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
                return await vpn.start() ? 'Conectada por ${vpn.configName}' : 'No conecta: ${vpn.lastError}';
              }),
            ),
            ListTile(
              leading: const Icon(Icons.tune),
              title: const Text('Cuándo usarla'),
              subtitle: Text(kVpnModes[s.vpnMode] ?? s.vpnMode),
              onTap: () {
                final keys = kVpnModes.keys.toList();
                app.updateSettings(s.copyWith(vpnMode: keys[(keys.indexOf(s.vpnMode) + 1) % keys.length]));
              },
            ),
            SwitchListTile(
              secondary: const Icon(Icons.sync_alt),
              title: const Text('Si una VPN falla, probar la siguiente'),
              subtitle: const Text('También si la lista rechaza su dirección'),
              value: vpn.rotate,
              onChanged: (v) => vpn.setRotate(v),
            ),
          ],
          if (_busy) const Padding(padding: EdgeInsets.all(16), child: LinearProgressIndicator()),
          if (_message != null) Padding(padding: const EdgeInsets.all(16), child: Text(_message!)),
          const Divider(height: 32),
          Text('Tus VPN', style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text('Pulsa una para usarla.', style: dim),
          const SizedBox(height: 8),
          if (!vpn.configured) ListTile(title: Text('Ninguna todavía: añade una abajo.', style: dim)),
          for (final c in vpn.configs)
            ListTile(
              leading: Icon(
                c.id == cur?.id ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                color: c.id == cur?.id ? theme.colorScheme.primary : null,
              ),
              title: Text(c.name),
              subtitle: c.id == cur?.id ? Text(vpn.active ? 'En uso, conectada' : 'La que se usará') : null,
              enabled: !_busy,
              onTap: () => _run(() async {
                await vpn.select(c.id);
                return vpn.active ? 'Conectada por ${c.name}' : '${c.name} será la que se use';
              }),
              trailing: IconButton(
                tooltip: 'Borrar',
                icon: const Icon(Icons.delete_outline),
                onPressed: _busy ? null : () => _remove(c),
              ),
            ),
          if (vpn.configured) ...[
            ListTile(
              leading: const Icon(Icons.network_check),
              title: const Text('Probar la seleccionada'),
              subtitle: const Text('Si conecta, por dónde sale y si la lista responde'),
              enabled: !_busy,
              onTap: () => _run(_test),
            ),
            if (vpn.configs.length > 1)
              ListTile(
                leading: const Icon(Icons.checklist),
                title: const Text('Probar todas'),
                subtitle: const Text('Para saber cuál deja ver tu lista'),
                enabled: !_busy,
                onTap: () => _run(_testAll),
              ),
          ],
          const Divider(height: 32),
          Text('Añadir', style: theme.textTheme.titleMedium),
          ListTile(
            leading: const Icon(Icons.cloud_outlined),
            title: const Text('Cloudflare WARP'),
            subtitle: const Text(
              'Gratis, sin cuenta y sin límite de datos. Sale por tu mismo país; algunas listas lo bloquean.',
            ),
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
          const Divider(height: 32),
          Text('Proton VPN gratis', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          Text(
            '1. Entra en account.protonvpn.com con tu cuenta gratuita.\n'
            '2. Descargas → Configuraciones de WireGuard: plataforma "Router" o "GNU/Linux", '
            'elige un servidor gratuito y descarga el archivo .conf. Puedes bajar varios '
            '(países distintos) e importarlos todos.\n'
            '3. Impórtalos aquí. En la tele es más fácil hacerlo en el PC y pasarlos con '
            'Ajustes → Copia y sincronización: viajan con el código, cifrados.',
            style: dim,
          ),
        ],
      ),
    );
  }
}
