import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/device.dart';
import '../../core/lan_receive.dart';
import '../../core/vpn.dart';
import '../../state/app_state.dart';
import '../../xtream/models.dart';
import '../widgets/settings_kit.dart';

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

  /// Runs one action at a time. Controls are not disabled meanwhile (a
  /// disabled control loses the remote's focus, which then jumped to the
  /// back arrow): a second press is simply ignored.
  Future<void> _run(Future<String?> Function() job) async {
    if (_busy) return;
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

  /// Which of the list's addresses answer through the tunnel that is up.
  Future<String?> _listCheck() async {
    final p = _list;
    if (p == null) return null;
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    final ok = <String>[];
    final refused = <String>[];
    try {
      for (final b in p.bases) {
        final host = Uri.tryParse(b)?.host ?? b;
        try {
          final uri = Uri.parse('$b/player_api.php')
              .replace(queryParameters: {'username': p.username, 'password': p.password});
          final res = await (await c.getUrl(uri)).close().timeout(const Duration(seconds: 15));
          final body = await res.transform(utf8.decoder).join();
          (res.statusCode == 200 && body.contains('user_info') ? ok : refused).add(host);
        } catch (_) {
          refused.add(host);
        }
      }
    } finally {
      c.close(force: true);
    }
    if (ok.isEmpty) return 'La lista ${p.name} no responde por esta VPN.';
    return 'La lista ${p.name} responde en ${ok.join(', ')}'
        '${refused.isEmpty ? '' : ' (no en ${refused.join(', ')})'}.';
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
    final files = await FilePicker.pickFiles(dialogTitle: 'Elige la configuración de WireGuard', type: FileType.any);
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

  /// A TV has no file picker: the .conf comes from a phone or PC browser on
  /// the same network (see LanReceive).
  Future<void> _fromLan() async {
    final LanReceive server;
    try {
      server = await LanReceive.start(
        title: 'VPN WireGuard',
        hint: 'Elige el archivo .conf (Proton VPN u otro proveedor) o pega su contenido.',
      );
    } catch (e) {
      setState(() => _message = 'No se pudo abrir la página: $e');
      return;
    }
    final ips = await LanReceive.localAddresses();
    if (!mounted) {
      await server.close();
      return;
    }
    final urls = [for (final ip in ips) 'http://$ip:${server.port}/${server.code}/'];
    var open = true;
    server.received.then((r) {
      if (open && mounted) Navigator.of(context).pop(r);
    });
    final r = await showDialog<({String name, String text})>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Desde el móvil o el PC'),
        content: SizedBox(
          width: 620,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Con el móvil o el PC en la misma red que la tele, abre en el navegador:'),
              const SizedBox(height: 16),
              if (urls.isEmpty) const Text('No se encuentra la red local de este aparato.'),
              for (final u in urls)
                SelectableText(
                  u,
                  style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w700,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
              const SizedBox(height: 16),
              const Text(
                'Allí eliges el archivo .conf o pegas su contenido y pulsas "Enviar a la tele". '
                'Esta ventana se cierra sola al recibirlo.',
                style: TextStyle(color: Colors.white70),
              ),
              const SizedBox(height: 16),
              const LinearProgressIndicator(),
            ],
          ),
        ),
        actions: [TextButton(autofocus: true, onPressed: () => Navigator.pop(context), child: const Text('Cancelar'))],
      ),
    );
    open = false;
    await server.close();
    if (r == null || !mounted) return;
    await _run(() => _save(r.text, r.name.isEmpty ? 'Recibida' : r.name));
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

  static const _modeChoices = [
    Choice('off', 'Desactivada', 'Solo se usa si la activas a mano'),
    Choice('auto', 'Automática', 'Se activa sola si la lista o un canal no cargan, y te avisa'),
    Choice('always', 'Siempre', 'Todo el tráfico de la app va por la VPN desde que se abre'),
  ];

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final s = app.settings;
    final desktop = Platform.isWindows || Platform.isLinux;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final cur = vpn.current;
    return Scaffold(
      appBar: AppBar(title: const Text('VPN (WireGuard)')),
      body: SettingsBody(
        children: [
          const SettingsNote(
            'Si tu operador bloquea el servidor de la lista, TripleTV puede ir por un túnel WireGuard. '
            'Solo pasa por la VPN el tráfico de la app; el resto del aparato sigue igual.',
          ),
          if (_supported == false)
            ListTile(
              leading: Icon(Icons.error_outline, color: scheme.error),
              title: const Text('Esta versión no incluye el túnel'),
              subtitle: const Text('Instala una versión publicada desde GitHub.'),
            ),
          const SettingsSection('Estado'),
          ListTile(
            leading: Icon(
              vpn.active ? Icons.vpn_lock : Icons.vpn_key_off_outlined,
              color: vpn.active ? scheme.primary : null,
            ),
            title: Text(
              vpn.active
                  ? 'Conectada por ${vpn.configName}'
                  : vpn.configured
                  ? 'Sin usar ahora'
                  : 'Sin configurar',
            ),
            subtitle: vpn.lastError != null && !vpn.active
                ? Text('Último error: ${vpn.lastError}', style: TextStyle(color: scheme.error))
                : null,
            trailing: vpn.configured
                ? FilledButton.tonalIcon(
                    onPressed: () => _run(() async {
                      if (vpn.active) {
                        await vpn.stop();
                        return 'VPN desactivada hasta que haga falta otra vez';
                      }
                      return await vpn.start()
                          ? 'Conectada por ${vpn.configName} hasta que cierres la app'
                          : 'No conecta: ${vpn.lastError}';
                    }),
                    icon: Icon(vpn.active ? Icons.link_off : Icons.power_settings_new),
                    label: Text(vpn.active ? 'Desactivar' : 'Activar ahora'),
                  )
                : null,
          ),
          if (_busy) const Padding(padding: EdgeInsets.fromLTRB(16, 4, 16, 8), child: LinearProgressIndicator()),
          if (_message != null) SettingsNote(_message!),
          if (vpn.configured) ...[
            const SettingsSection('Funcionamiento'),
            ListTile(
              leading: const Icon(Icons.tune),
              title: const Text('Cuándo usarla'),
              subtitle: Text(_modeChoices.firstWhere((c) => c.value == s.vpnMode).label),
              onTap: () async {
                final r = await showChoiceDialog(context, 'Cuándo usar la VPN', _modeChoices, s.vpnMode);
                if (r != null) app.updateSettings(s.copyWith(vpnMode: r));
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
          const SettingsSection('Tus VPN'),
          if (!vpn.configured)
            const SettingsNote('Ninguna todavía: añade una abajo.')
          else
            const SettingsNote('Pulsa una para usarla.'),
          for (final c in vpn.configs)
            ListTile(
              leading: Icon(
                c.id == cur?.id ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                color: c.id == cur?.id ? scheme.primary : null,
              ),
              title: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: c.id == cur?.id ? Text(vpn.active ? 'En uso, conectada' : 'La que se usará') : null,
              onTap: () => _run(() async {
                await vpn.select(c.id);
                return vpn.active ? 'Conectada por ${c.name}' : '${c.name} será la que se use';
              }),
              trailing: IconButton(
                tooltip: 'Borrar ${c.name}',
                icon: const Icon(Icons.delete_outline),
                onPressed: () => _remove(c),
              ),
            ),
          if (vpn.configured) ...[
            ListTile(
              leading: const Icon(Icons.network_check),
              title: const Text('Probar la seleccionada'),
              subtitle: const Text('Si conecta, por dónde sale y si la lista responde'),
              onTap: () => _run(_test),
            ),
            if (vpn.configs.length > 1)
              ListTile(
                leading: const Icon(Icons.checklist),
                title: const Text('Probar todas'),
                subtitle: const Text('Para saber cuál deja ver tu lista'),
                onTap: () => _run(_testAll),
              ),
          ],
          const SettingsSection('Añadir'),
          ListTile(
            leading: const Icon(Icons.cloud_outlined),
            title: const Text('Cloudflare WARP'),
            subtitle: const Text(
              'Gratis, sin cuenta y sin límite de datos. Sale por tu mismo país; algunas listas lo bloquean.',
            ),
            onTap: _warp,
          ),
          ListTile(
            leading: const Icon(Icons.phonelink),
            title: const Text('Desde el móvil o el PC'),
            subtitle: const Text('El .conf de Proton u otro proveedor, por la red de casa: la forma cómoda en la tele'),
            onTap: _fromLan,
          ),
          // Android TV has no file picker ("no app can do this").
          if (!Device.isTv)
            ListTile(
              leading: const Icon(Icons.file_open_outlined),
              title: const Text('Importar archivo .conf'),
              subtitle: const Text('De Proton VPN gratis o de cualquier proveedor WireGuard'),
              onTap: _importFile,
            ),
          if (desktop)
            ListTile(
              leading: const Icon(Icons.content_paste),
              title: const Text('Pegar configuración'),
              subtitle: const Text('El texto de un archivo .conf'),
              onTap: _paste,
            ),
          const SettingsSection('Proton VPN gratis'),
          const SettingsNote(
            '1. Entra en account.protonvpn.com con tu cuenta gratuita.\n'
            '2. Descargas → Configuraciones de WireGuard: plataforma "Router" o "GNU/Linux", '
            'elige un servidor gratuito y descarga el archivo .conf. Puedes bajar varios '
            '(países distintos) e importarlos todos.\n'
            '3. Impórtalos aquí. En la tele es más fácil hacerlo en el PC y pasarlos con '
            'Ajustes → Copia y sincronización: viajan con el código, cifrados.',
          ),
        ],
      ),
    );
  }
}
