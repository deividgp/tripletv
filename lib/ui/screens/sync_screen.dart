import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/vpn.dart';
import '../../addons/addon_manager.dart';
import '../../addons/ratings_service.dart';
import '../../l10n/localizations.dart';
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

  String _time(DateTime time) =>
      MaterialLocalizations.of(context).formatTimeOfDay(
        TimeOfDay.fromDateTime(time),
        alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
      );
  final _codeInput = TextEditingController();

  @override
  void dispose() {
    _codeInput.dispose();
    super.dispose();
  }

  CodeTransfer get _transfer => CodeTransfer(
    context.read<AddonManager>().http,
    context.read<AppState>().settings.userAgent,
  );

  Future<void> _run(String failureMessage, Future<void> Function() task) async {
    if (_busy) return; // a second press while working (buttons keep the focus)
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // Pending history/list writes go to disk first.
      await context.read<WatchHistory>().save();
      if (mounted) await task();
    } catch (e) {
      debugPrint('[backup] $e');
      if (mounted) setState(() => _error = failureMessage);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _send() => _run(context.l10n.backupSendFailed, () async {
    final prefs = context.read<AppState>().prefs;
    final transfer = _transfer;
    final code = await transfer.send(await Backup.create(prefs));
    if (!mounted) return;
    setState(() {
      _code = code;
      _codeExpires = DateTime.now().add(CodeTransfer.validFor);
    });
  });

  Future<void> _receive() async {
    if (_busy) return;
    final code = _codeInput.text;
    final l10n = context.l10n;
    if (CodeTransfer.normalize(code).length != 10) {
      setState(() => _error = l10n.backupCodeLength);
      return;
    }
    await _run(l10n.backupReceiveFailed, () async {
      final backup = await _transfer.receive(code);
      await _confirmAndRestore(backup);
    });
  }

  Future<void> _export() => _run(context.l10n.backupExportFailed, () async {
    final backup = await Backup.create(context.read<AppState>().prefs);
    final d = DateTime.now();
    final name =
        'tripletv-${d.year}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}.tripletv';
    if (!mounted) return;
    final uri = await FilePicker.saveFile(
      fileName: name,
      bytes: backup.toBytes(),
      dialogTitle: context.l10n.backupSave,
    );
    if (uri != null && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.backupSaved)));
    }
  });

  Future<void> _import() => _run(context.l10n.backupImportFailed, () async {
    final files = await FilePicker.pickFiles(
      dialogTitle: context.l10n.backupPick,
    );
    final f = files.firstOrNull;
    if (f == null) return;
    await _confirmAndRestore(Backup.fromBytes(await f.readAsBytes()));
  });

  Future<void> _confirmAndRestore(Backup b) async {
    if (!mounted) return;
    final l10n = context.l10n;
    final d = b.createdAt;
    final date = MaterialLocalizations.of(context).formatShortDate(d);
    final time = _time(d);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.backupRestoreQuestion),
        content: Text(
          l10n.backupRestoreDescription(b.device, date, time, b.profiles),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.cancel),
          ),
          // Focus on the action the user came for: OK on the remote confirms.
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.backupRestore),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) {
      if (mounted) setState(() => _error = l10n.backupRestoreCanceled);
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
    await Future.wait([
      history.load(),
      myList.load(),
      ratings.load(),
      addons.load(),
    ]);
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
          l10n.backupRestoreSummary(
                app.profiles.length,
                report.settings,
                report.files,
              ) +
              (target == null ? '' : ' ${l10n.backupConnecting(target.name)}'),
        ),
      ),
    );
    if (target != null) await app.connect(target);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final code = _code;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.backupAndSync)),
      body: SettingsBody(
        children: [
          SettingsNote(l10n.backupIntro),
          if (_busy)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: LinearProgressIndicator(),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          SettingsSection(l10n.backupSharedProgress),
          Builder(
            builder: (context) {
              final sync = context.watch<ProgressSync>();
              return SwitchListTile(
                secondary: const Icon(Icons.devices),
                title: Text(l10n.backupResume),
                subtitle: Text(
                  !sync.enabled
                      ? l10n.backupSyncDisabled
                      : sync.error != null
                      ? l10n.backupSyncError
                      : sync.lastReceived == null
                      ? l10n.backupSyncEnabled
                      : l10n.backupSyncStatus(
                          _time(sync.lastReceived!),
                          sync.received,
                        ),
                ),
                value: sync.enabled,
                onChanged: sync.setEnabled,
              );
            },
          ),
          SettingsNote(l10n.backupProgressNote),
          SettingsSection(l10n.backupWithCode),
          SettingsNote(l10n.backupCodeNote),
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
                          Text(
                            l10n.backupThisDevice,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 12),
                          FilledButton.icon(
                            autofocus: true,
                            onPressed: _send,
                            icon: const Icon(Icons.upload),
                            label: Text(l10n.backupSend),
                          ),
                          if (code != null) ...[
                            const SizedBox(height: 16),
                            SelectableText(
                              code,
                              style: const TextStyle(
                                fontSize: 40,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 4,
                              ),
                            ),
                            Text(
                              l10n.backupValidUntil(_time(_codeExpires!)),
                              style: const TextStyle(color: Colors.white60),
                            ),
                            TextButton.icon(
                              onPressed: () =>
                                  Clipboard.setData(ClipboardData(text: code)),
                              icon: const Icon(Icons.copy, size: 18),
                              label: Text(l10n.backupCopy),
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
                          Text(
                            l10n.backupOtherDevice,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 12),
                          TvTextField(
                            controller: _codeInput,
                            textCapitalization: TextCapitalization.characters,
                            style: const TextStyle(
                              fontSize: 24,
                              letterSpacing: 3,
                            ),
                            decoration: InputDecoration(
                              labelText: l10n.backupCode,
                              hintText: 'XXXX-XXXX-XX',
                              border: const OutlineInputBorder(),
                            ),
                            onSubmitted: (_) => _receive(),
                          ),
                          const SizedBox(height: 12),
                          FilledButton.icon(
                            onPressed: _receive,
                            icon: const Icon(Icons.download),
                            label: Text(l10n.backupReceive),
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
          if (!Platform.isAndroid) ...[
            SettingsSection(l10n.backupWithFile),
            SettingsNote(l10n.backupFileNote),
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
                    label: Text(l10n.backupExport),
                  ),
                  OutlinedButton.icon(
                    onPressed: _import,
                    icon: const Icon(Icons.file_open),
                    label: Text(l10n.backupImport),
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
