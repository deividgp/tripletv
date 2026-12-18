import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/localizations.dart';

import '../../core/vpn.dart';
import '../../state/app_state.dart';
import '../../xtream/models.dart';
import '../widgets/app_language.dart';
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
          .showSnackBar(SnackBar(content: Text(context.l10n.vpnConnectionError('${Vpn.instance.lastError}'))));
      return;
    }
    if (p != null) _connect(p);
  }

  Future<void> _delete(XtreamProfile p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.deletePlaylistQuestion(p.name)),
        content: Text(context.l10n.deletePlaylistDescription),
        actions: [
          TextButton(autofocus: true, onPressed: () => Navigator.pop(context, false), child: Text(context.l10n.cancel)),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(context.l10n.delete)),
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
    final l10n = context.l10n;
    final app = context.watch<AppState>();
    final vpn = context.watch<Vpn>();
    final connecting = app.status == ConnectionStatus.connecting || _vpnStarting;
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(40),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Wordmark(height: 64),
              const SizedBox(height: 8),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(l10n.choosePlaylist),
                      if (app.profiles.isNotEmpty)
                        Text(
                          l10n.holdToEditPlaylist,
                          style: const TextStyle(color: Colors.white54, fontSize: 14),
                        ),
                    ],
                  ),
                  OutlinedButton.icon(
                    autofocus: app.profiles.isEmpty,
                    onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SyncScreen())),
                    icon: const Icon(Icons.sync),
                    label: Text(l10n.receiveFromDevice),
                  ),
                  OutlinedButton.icon(
                    onPressed: _openVpn,
                    icon: Icon(vpn.active ? Icons.vpn_lock : Icons.vpn_key_outlined),
                    label: Text(vpn.active ? l10n.vpnActive : 'VPN'),
                  ),
                  Tooltip(
                    message: l10n.appLanguage,
                    child: OutlinedButton.icon(
                      onPressed: () => pickAppLanguage(context),
                      icon: const Icon(Icons.language),
                      label: Text(appLanguageName(app.settings.uiLanguage)),
                    ),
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
                      Text(app.error ?? l10n.error, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                      // A list blocked where you are may still work through the VPN.
                      // With the VPN allowed (auto/always) every saved VPN was
                      // already tried: then the useful step is adding another.
                      if (!vpn.active && vpn.configured && vpn.mode == 'off' && _tried != null)
                        FilledButton.icon(
                          autofocus: true,
                          onPressed: _connectViaVpn,
                          icon: const Icon(Icons.vpn_lock),
                          label: Text(l10n.connectViaVpn),
                        )
                      else if (vpn.configured)
                        OutlinedButton.icon(
                          autofocus: true,
                          onPressed: _openVpn,
                          icon: const Icon(Icons.vpn_lock),
                          label: Text(l10n.chooseVpn),
                        )
                      else if (!vpn.configured)
                        OutlinedButton.icon(
                          onPressed: _openVpn,
                          icon: const Icon(Icons.vpn_key_outlined),
                          label: Text(l10n.configureVpn),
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
                            MenuAction(Icons.play_arrow, l10n.connect, () => _connect(p)),
                            MenuAction(Icons.edit, l10n.edit, () => _edit(p)),
                            MenuAction(Icons.delete_outline, context.l10n.delete, () => _delete(p)),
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
                                      : l10n.playlistAlternatives(p.base, p.bases.length - 1),
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: Colors.white60),
                                ),
                                const Spacer(),
                                ExcludeFocus(
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    children: [
                                      IconButton(
                                        tooltip: l10n.edit,
                                        icon: const Icon(Icons.edit),
                                        onPressed: () => _edit(p),
                                      ),
                                      IconButton(
                                        tooltip: context.l10n.delete,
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
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [const Icon(Icons.add, size: 40), Text(l10n.addPlaylist)],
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
      setState(() => _error = context.l10n.serverAndUsernameRequired);
      return;
    }
    Navigator.pop(
      context,
      XtreamProfile(
        id: widget.profile?.id ?? DateTime.now().microsecondsSinceEpoch.toString(),
        name: _name.text.trim().isEmpty ? Uri.tryParse(_server.text)?.host ?? context.l10n.playlist : _name.text.trim(),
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
        title: Text(context.l10n.discardChanges),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, true), child: Text(context.l10n.discard)),
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.keepEditing),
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
    title: Text(widget.profile == null ? context.l10n.newPlaylist : context.l10n.editPlaylist),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TvTextField(
            controller: _name,
            autofocus: true,
            decoration: InputDecoration(labelText: context.l10n.playlistName),
          ),
          TvTextField(
            controller: _server,
            decoration: InputDecoration(labelText: context.l10n.server, hintText: 'http://servidor.com:8080'),
            keyboardType: TextInputType.url,
          ),
          TvTextField(
            controller: _user,
            decoration: InputDecoration(labelText: context.l10n.username),
          ),
          TvTextField(
            controller: _pass,
            decoration: InputDecoration(labelText: context.l10n.password),
            obscureText: true,
          ),
          TvTextField(
            controller: _alt,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(
              labelText: context.l10n.alternativeAddresses,
              hintText: 'http://alt1.com http://vpn.alt2.com',
              helperText: context.l10n.alternativeAddressesHelp,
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
      TextButton(onPressed: () => Navigator.pop(context), child: Text(context.l10n.cancel)),
      FilledButton(onPressed: _save, child: Text(context.l10n.save)),
    ],
  );
}
