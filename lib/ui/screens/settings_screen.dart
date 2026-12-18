import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/localizations.dart';

import '../../core/lang.dart';
import '../../core/vpn.dart';
import '../../player/subtitle_style.dart';
import '../../state/app_state.dart';
import '../../state/catalog_index.dart';
import '../../core/updater.dart' show kRepoUrl;
import '../widgets/app_language.dart';
import '../widgets/brand.dart';
import '../widgets/focusable.dart';
import '../widgets/settings_kit.dart';
import '../widgets/update_dialog.dart';
import 'addons_screen.dart';
import 'content_filter_screen.dart';
import 'subtitle_style_screen.dart';
import 'sync_screen.dart';
import 'vpn_screen.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  static final _audioChoices = [for (final (v, l, d) in kAudioOutputChoices) Choice(v, l, d)];
  static const _liveChoices = [
    Choice('ts', 'MPEG-TS (.ts)', 'El habitual; arranca antes'),
    Choice('m3u8', 'HLS (.m3u8)', 'Prueba este si los canales se cortan o no cargan'),
  ];

  static String _date(int unixSeconds) {
    final d = DateTime.fromMillisecondsSinceEpoch(unixSeconds * 1000).toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.day)}/${two(d.month)}/${d.year}';
  }

  static String _subtitleSummary(SubtitleStyle st) => [
    kSubtitleFonts[st.font]!.$3.split(' (').first,
    kSubtitleSizes[st.size]!.toLowerCase(),
    kSubtitleTextColors[st.color]!.$2.toLowerCase(),
    if (st.outline != 'none') 'borde ${kSubtitleOutlines[st.outline]!.$2.toLowerCase()}',
    if (st.background != 'none') 'con fondo',
    if (st.bold) 'negrita',
  ].join(' · ');

  static String _label<T>(List<Choice<T>> choices, T v) =>
      choices.where((c) => c.value == v).firstOrNull?.label ?? '$v';

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final vpn = context.watch<Vpn>();
    final s = app.settings;
    final l10n = context.l10n;
    final info = app.userInfo;
    final expDate = int.tryParse('${info?['exp_date']}');
    final account = [
      if (info?['username'] != null) 'Usuario: ${info!['username']}',
      if (expDate != null) 'Caduca el ${_date(expDate)}',
      if (info?['max_connections'] != null) 'Conexiones: ${info!['max_connections']}',
    ].join(' · ');
    return SettingsBody(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 40),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(l10n.settings, style: Theme.of(context).textTheme.headlineSmall),
        ),
        ListTile(
          leading: const Icon(Icons.language),
          title: Text(l10n.appLanguage),
          subtitle: Text(appLanguageName(s.uiLanguage)),
          onTap: () => pickAppLanguage(context),
        ),
        SettingsSection(l10n.audioAndSubtitles),
        ListTile(
          leading: const Icon(Icons.record_voice_over),
          title: Text(l10n.preferredAudio),
          subtitle: Text(s.audioLangs.map(langName).join(', ')),
          onTap: () async {
            final r = await pickLanguages(context, 'Audio', s.audioLangs);
            if (r != null) app.updateSettings(s.copyWith(audioLangs: r));
          },
        ),
        ListTile(
          leading: const Icon(Icons.subtitles),
          title: Text(l10n.preferredSubtitles),
          subtitle: Text(s.subtitleLangs.map(langName).join(', ')),
          onTap: () async {
            final r = await pickLanguages(context, l10n.subtitles, s.subtitleLangs);
            if (r != null) app.updateSettings(s.copyWith(subtitleLangs: r));
          },
        ),
        ListTile(
          leading: const Icon(Icons.closed_caption_outlined),
          title: Text(l10n.subtitleAppearance),
          subtitle: Text(_subtitleSummary(s.subtitleStyle)),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SubtitleStyleScreen())),
        ),
        ListTile(
          leading: const Icon(Icons.speaker),
          title: Text(l10n.audioOutput),
          subtitle: Text(_label(_audioChoices, s.audioOutput)),
          onTap: () async {
            final r = await showChoiceDialog(context, l10n.audioOutput, _audioChoices, s.audioOutput);
            if (r != null) app.updateSettings(s.copyWith(audioOutput: r));
          },
        ),
        SwitchListTile(
          secondary: const Icon(Icons.nightlight_round),
          title: Text(l10n.nightMode),
          subtitle: Text(l10n.nightModeDescription),
          value: s.nightMode,
          onChanged: (v) => app.updateSettings(s.copyWith(nightMode: v)),
        ),
        SettingsSection(l10n.playback),
        if (Platform.isAndroid)
          SwitchListTile(
            secondary: const Icon(Icons.slow_motion_video),
            title: Text(l10n.matchFrameRate),
            subtitle: const Text(
              'Cambia la tele a 23,976 / 25 / 50 Hz según el vídeo para que se vea fluido '
              '(la pantalla puede quedarse en negro un segundo al empezar)',
            ),
            value: s.matchFrameRate,
            onChanged: (v) => app.updateSettings(s.copyWith(matchFrameRate: v)),
          ),
        ListTile(
          leading: const Icon(Icons.stream),
          title: Text(l10n.liveFormat),
          subtitle: Text(_label(_liveChoices, s.liveFormat)),
          onTap: () async {
            final r = await showChoiceDialog(context, l10n.liveFormat, _liveChoices, s.liveFormat);
            if (r != null) app.updateSettings(s.copyWith(liveFormat: r));
          },
        ),
        SettingsSection(l10n.contentAndAppearance),
        ListTile(
          leading: const Icon(Icons.filter_alt),
          title: Text(l10n.contentFilters),
          subtitle: Text(l10n.contentFiltersDescription),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ContentFilterScreen())),
        ),
        ListTile(
          leading: const Icon(Icons.wallpaper),
          title: Text(l10n.background),
          subtitle: Text(s.background == 'none' ? l10n.plainBackground : spaceStyle(s.background).name),
          onTap: () async {
            final r = await _pickBackground(context, s.background);
            if (r != null) app.updateSettings(s.copyWith(background: r));
          },
        ),
        CycleTile<int>(
          icon: Icons.fit_screen_outlined,
          title: l10n.screenMargin,
          subtitle: l10n.screenMarginDescription,
          values: const [0, 1, 2, 3, 4, 5],
          value: s.screenMargin,
          label: (v) => v == 0 ? l10n.noMargin : '$v %',
          onChanged: (v) => app.updateSettings(s.copyWith(screenMargin: v)),
        ),
        ListTile(
          leading: const Icon(Icons.extension),
          title: Text(l10n.addons),
          subtitle: Text(l10n.addonsDescription),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const AddonsScreen())),
        ),
        SettingsSection(l10n.connectionAndData),
        ListTile(
          leading: Icon(vpn.active ? Icons.vpn_lock : Icons.vpn_key_outlined),
          title: const Text('VPN (WireGuard)'),
          subtitle: Text(
            !vpn.configured
                ? l10n.vpnDescription
                : vpn.active
                ? 'Conectada por ${vpn.configName}'
                : '${kVpnModes[s.vpnMode]} · ${vpn.configName ?? ''}',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const VpnScreen())),
        ),
        ListTile(
          leading: const Icon(Icons.sync),
          title: Text(l10n.backupAndSync),
          subtitle: Text(l10n.backupAndSyncDescription),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SyncScreen())),
        ),
        ListTile(
          leading: const Icon(Icons.refresh),
          title: Text(l10n.reloadPlaylists),
          subtitle: Text(l10n.reloadDescription),
          onTap: () async {
            final index = context.read<CatalogIndex>();
            final messenger = ScaffoldMessenger.of(context);
            await app.client?.clearCache();
            index.invalidate();
            messenger.showSnackBar(SnackBar(content: Text(l10n.playlistsCleared)));
          },
        ),
        SettingsSection('Lista: ${app.active?.name ?? '-'}'),
        if (account.isNotEmpty)
          ListTile(leading: const Icon(Icons.account_circle), title: Text(l10n.yourAccount), subtitle: Text(account)),
        ListTile(leading: const Icon(Icons.logout), title: Text(l10n.switchPlaylist), onTap: app.disconnect),
        SettingsSection(l10n.about),
        ListTile(
          leading: const Icon(Icons.system_update),
          title: const Text('$kAppName $kAppVersion'),
          subtitle: const Text('Buscar actualizaciones · código abierto (GPL-3.0) en $kRepoUrl'),
          onTap: () => checkForUpdatesNow(context),
        ),
      ],
    );
  }

  Future<String?> _pickBackground(BuildContext context, String current) => showDialog<String>(
    context: context,
    builder: (context) {
      final scheme = Theme.of(context).colorScheme;
      final l10n = context.l10n;
      final options = [...kSpaceStyles.map((e) => (e.id, e.name)), ('none', l10n.plainBackground)];
      return AlertDialog(
        title: Text(l10n.background),
        contentPadding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        content: SizedBox(
          width: 4 * 196 + 3 * 16,
          child: SingleChildScrollView(
            child: Wrap(
              spacing: 16,
              runSpacing: 16,
              children: [
                for (final (id, name) in options)
                  SizedBox(
                    width: 196,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AspectRatio(
                          aspectRatio: 16 / 9,
                          child: FocusableCard(
                            autofocus: id == current,
                            radius: 10,
                            onTap: () => Navigator.pop(context, id),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                SpaceBackground(styleId: id),
                                if (id == current)
                                  Align(
                                    alignment: Alignment.topRight,
                                    child: Padding(
                                      padding: const EdgeInsets.all(6),
                                      child: Icon(Icons.check_circle, color: scheme.primary),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: id == current ? scheme.primary : Colors.white70, fontSize: 15),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// Multi-select of languages; the order of selection is the priority.
Future<List<String>?> pickLanguages(BuildContext context, String title, List<String> current) {
  return showDialog<List<String>>(
    context: context,
    builder: (context) {
      final sel = [...current];
      return StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Text('$title · por orden de preferencia'),
          content: SizedBox(
            width: 420,
            height: 480,
            child: ListView(
              children: [
                for (final (i, l) in kLanguages.indexed)
                  CheckboxListTile(
                    // The remote starts on the top choice (nothing was focused,
                    // and the first ↓ landed on a random language).
                    autofocus: current.isEmpty ? i == 0 : l.code1 == current.first,
                    value: sel.contains(l.code1),
                    title: Text(l.name),
                    secondary: sel.contains(l.code1) ? Text('${sel.indexOf(l.code1) + 1}') : null,
                    onChanged: (v) => setState(() => v! ? sel.add(l.code1) : sel.remove(l.code1)),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
            FilledButton(
              onPressed: sel.isEmpty ? null : () => Navigator.pop(context, sel),
              child: const Text('Aceptar'),
            ),
          ],
        ),
      );
    },
  );
}
