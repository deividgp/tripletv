import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/device.dart';
import '../../core/vpn.dart';
import '../../state/app_state.dart';
import '../../xtream/models.dart';
import '../widgets/brand.dart';
import 'sync_screen.dart';
import 'vpn_screen.dart';
import '../widgets/focusable.dart';
import '../widgets/tv_actions.dart';
import '../widgets/tv_text_field.dart';

/// List of Xtream accounts; pick one to connect, or add/edit/delete.
class ProfilesScreen extends StatefulWidget {
  const ProfilesScreen({super.key});

  @override
  State<ProfilesScreen> createState() => _ProfilesScreenState();
}

class _ProfilesScreenState extends State<ProfilesScreen> {
  bool _triedAuto = false;

  /// The list last tried, to retry it through the VPN.
  XtreamProfile? _tried;
  bool _vpnStarting = false;

  void _connect(XtreamProfile p) {
    // Ignored while connecting; the card is not disabled so it keeps the focus.
    if (context.read<AppState>().status == ConnectionStatus.connecting || _vpnStarting) return;
    _tried = p;
    context.read<AppState>().connect(p);
  }

  /// Blocked list (a regional block, the operator...): bring the tunnel up
  /// now, whatever the VPN mode, and try again.
  Future<void> _connectViaVpn() async {
    final p = _tried;
    setState(() => _vpnStarting = true);
    final ok = await Vpn.instance.start();
    if (!mounted) return;
    setState(() => _vpnStarting = false);
    if (!ok) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('La VPN no conecta: ${Vpn.instance.lastError}')));
      return;
    }
    if (p != null) _connect(p);
  }

  Future<void> _delete(XtreamProfile p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('¿Borrar la lista ${p.name}?'),
        content: const Text('Se olvidan su servidor y sus datos de acceso en este aparato.'),
        actions: [
          TextButton(autofocus: true, onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Borrar')),
        ],
      ),
    );
    if (ok == true && mounted) await context.read<AppState>().deleteProfile(p);
  }

  void _openVpn() => Navigator.push(context, MaterialPageRoute(builder: (_) => const VpnScreen()));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_triedAuto) return;
    _triedAuto = true;
    final app = context.read<AppState>();
    final last = app.profiles.where((p) => p.id == app.lastProfileId).firstOrNull;
    if (last != null) WidgetsBinding.instance.addPostFrameCallback((_) => _connect(last));
  }

  Future<void> _edit([XtreamProfile? p]) async {
    final r = await showDialog<XtreamProfile>(
      context: context,
      builder: (_) => _ProfileDialog(profile: p),
    );
    if (r != null && mounted) await context.read<AppState>().saveProfile(r);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final vpn = context.watch<Vpn>();
    final connecting = app.status == ConnectionStatus.connecting || _vpnStarting;
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: EdgeInsets.all(Device.compact(context) ? 20 : 40),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wordmark(height: Device.compact(context) ? 48 : 64),
              const SizedBox(height: 8),
              // Wraps on a phone, where the buttons do not fit beside the text.
              Wrap(
                spacing: 12,
                runSpacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('Elige una lista Xtream'),
                      if (app.profiles.isNotEmpty)
                        const Text(
                          'Mantén OK sobre una para editarla o borrarla',
                          style: TextStyle(color: Colors.white54, fontSize: 14),
                        ),
                    ],
                  ),
                  const SizedBox(width: 12),
                  OutlinedButton.icon(
                    autofocus: app.profiles.isEmpty,
                    onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SyncScreen())),
                    icon: const Icon(Icons.sync),
                    label: const Text('Recibir de otro aparato'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _openVpn,
                    icon: Icon(vpn.active ? Icons.vpn_lock : Icons.vpn_key_outlined),
                    label: Text(vpn.active ? 'VPN activa' : 'VPN'),
                  ),
                ],
              ),
              const SizedBox(height: 24),
              if (connecting) const LinearProgressIndicator(),
              if (app.status == ConnectionStatus.error && !_vpnStarting)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Wrap(
                    spacing: 16,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(app.error ?? 'Error', style: TextStyle(color: Theme.of(context).colorScheme.error)),
                      // A list blocked where you are may still work through the VPN.
                      // With the VPN allowed (auto/always) every saved VPN was
                      // already tried: then the useful step is adding another.
                      if (!vpn.active && vpn.configured && vpn.mode == 'off' && _tried != null)
                        FilledButton.icon(
                          autofocus: true,
                          onPressed: _connectViaVpn,
                          icon: const Icon(Icons.vpn_lock),
                          label: const Text('Conectar por VPN'),
                        )
                      else if (vpn.configured)
                        OutlinedButton.icon(
                          autofocus: true,
                          onPressed: _openVpn,
                          icon: const Icon(Icons.vpn_lock),
                          label: const Text('Añadir o elegir otra VPN'),
                        )
                      else if (!vpn.configured)
                        OutlinedButton.icon(
                          onPressed: _openVpn,
                          icon: const Icon(Icons.vpn_key_outlined),
                          label: const Text('Configurar VPN'),
                        ),
                    ],
                  ),
                ),
              Expanded(
                child: Wrap(
                  spacing: 20,
                  runSpacing: 20,
                  children: [
                    for (final (i, p) in app.profiles.indexed)
                      SizedBox(
                        width: 260,
                        height: 140,
                        child: FocusableCard(
                          autofocus: i == 0,
                          onTap: () => _connect(p),
                          // Edit / delete from the remote: long press (the icons
                          // below are for the mouse; as remote stops, ← from
                          // "Añadir lista" landed on Borrar).
                          onLongPress: () => showActionsMenu(context, p.name, [
                            MenuAction(Icons.play_arrow, 'Conectar', () => _connect(p)),
                            MenuAction(Icons.edit, 'Editar', () => _edit(p)),
                            MenuAction(Icons.delete_outline, 'Borrar', () => _delete(p)),
                          ]),
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const Icon(Icons.live_tv),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        p.name,
                                        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  p.altServers.isEmpty
                                      ? p.base
                                      : '${p.base} · +${p.bases.length - 1} alternativa${p.bases.length > 2 ? 's' : ''}',
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: Colors.white60),
                                ),
                                const Spacer(),
                                ExcludeFocus(
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    children: [
                                      IconButton(
                                        tooltip: 'Editar',
                                        icon: const Icon(Icons.edit),
                                        onPressed: () => _edit(p),
                                      ),
                                      IconButton(
                                        tooltip: 'Borrar',
                                        icon: const Icon(Icons.delete_outline),
                                        onPressed: () => _delete(p),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    SizedBox(
                      width: 260,
                      height: 140,
                      child: FocusableCard(
                        onTap: () => _edit(),
                        child: const Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [Icon(Icons.add, size: 40), Text('Añadir lista')],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProfileDialog extends StatefulWidget {
  final XtreamProfile? profile;
  const _ProfileDialog({this.profile});

  @override
  State<_ProfileDialog> createState() => _ProfileDialogState();
}

class _ProfileDialogState extends State<_ProfileDialog> {
  late final _name = TextEditingController(text: widget.profile?.name);
  late final _server = TextEditingController(text: widget.profile?.server);
  late final _user = TextEditingController(text: widget.profile?.username);
  late final _pass = TextEditingController(text: widget.profile?.password);
  late final _alt = TextEditingController(text: widget.profile?.altServers.join(' ') ?? '');
  String? _error;

  void _save() {
    if (_server.text.trim().isEmpty || _user.text.trim().isEmpty) {
      setState(() => _error = 'Servidor y usuario son obligatorios');
      return;
    }
    Navigator.pop(
      context,
      XtreamProfile(
        id: widget.profile?.id ?? DateTime.now().microsecondsSinceEpoch.toString(),
        name: _name.text.trim().isEmpty ? Uri.tryParse(_server.text)?.host ?? 'Lista' : _name.text.trim(),
        server: _server.text.trim(),
        username: _user.text.trim(),
        password: _pass.text,
        altServers: _alt.text.split(RegExp(r'[\s,;|]+')).where((s) => s.contains('.')).toList(),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    // canPop below depends on the text: rebuild as it changes.
    for (final c in [_name, _server, _user, _pass, _alt]) {
      c.addListener(() => setState(() {}));
    }
  }

  bool get _dirty {
    final p = widget.profile;
    return _name.text != (p?.name ?? '') ||
        _server.text != (p?.server ?? '') ||
        _user.text != (p?.username ?? '') ||
        _pass.text != (p?.password ?? '') ||
        _alt.text != (p?.altServers.join(' ') ?? '');
  }

  /// Back with the remote also closes the keyboard: one press too many used to
  /// close the form and lose everything typed. Now it asks first.
  Future<void> _confirmDiscard() async {
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('¿Descartar los cambios?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Descartar')),
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Seguir editando'),
          ),
        ],
      ),
    );
    if (discard == true && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_dirty,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _confirmDiscard();
    },
    child: _dialog(context),
  );

  Widget _dialog(BuildContext context) => AlertDialog(
    // Scrolls when the phone's keyboard leaves too little room.
    scrollable: true,
    title: Text(widget.profile == null ? 'Nueva lista Xtream' : 'Editar lista'),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TvTextField(
            controller: _name,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Nombre'),
          ),
          TvTextField(
            controller: _server,
            decoration: const InputDecoration(labelText: 'Servidor', hintText: 'http://servidor.com:8080'),
            keyboardType: TextInputType.url,
          ),
          TvTextField(
            controller: _user,
            decoration: const InputDecoration(labelText: 'Usuario'),
          ),
          TvTextField(
            controller: _pass,
            decoration: const InputDecoration(labelText: 'Contraseña'),
            obscureText: true,
          ),
          TvTextField(
            controller: _alt,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: 'Direcciones alternativas (opcional)',
              hintText: 'http://alt1.com http://vpn.alt2.com',
              helperText: 'Separadas por espacios. Si la principal falla, se prueban estas, con y sin VPN',
              helperMaxLines: 2,
            ),
            onSubmitted: (_) => _save(),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
      FilledButton(onPressed: _save, child: const Text('Guardar')),
    ],
  );
}
