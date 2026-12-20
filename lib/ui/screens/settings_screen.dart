import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/crash_report.dart';
import '../../core/device.dart';
import '../../core/lang.dart';
import '../../core/vpn.dart';
import '../../player/subtitle_style.dart';
import '../../state/app_state.dart';
import '../../state/catalog_index.dart';
import '../../core/updater.dart' show kRepoUrl;
import '../widgets/brand.dart';
import '../widgets/focusable.dart';
import '../widgets/settings_kit.dart';
import '../widgets/update_dialog.dart';
import 'addons_screen.dart';
import 'content_filter_screen.dart';
import 'report_screen.dart';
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
          child: Text('Ajustes', style: Theme.of(context).textTheme.headlineSmall),
        ),
        const SettingsSection('Audio y subtítulos'),
        ListTile(
          leading: const Icon(Icons.record_voice_over),
          title: const Text('Idiomas de audio preferidos'),
          subtitle: Text(s.audioLangs.map(langName).join(', ')),
          onTap: () async {
            final r = await pickLanguages(context, 'Audio', s.audioLangs);
            if (r != null) app.updateSettings(s.copyWith(audioLangs: r));
          },
        ),
        ListTile(
          leading: const Icon(Icons.subtitles),
          title: const Text('Idiomas de subtítulos preferidos'),
          subtitle: Text(s.subtitleLangs.map(langName).join(', ')),
          onTap: () async {
            final r = await pickLanguages(context, 'Subtítulos', s.subtitleLangs);
            if (r != null) app.updateSettings(s.copyWith(subtitleLangs: r));
          },
        ),
        ListTile(
          leading: const Icon(Icons.closed_caption_outlined),
          title: const Text('Aspecto de los subtítulos'),
          subtitle: Text(_subtitleSummary(s.subtitleStyle)),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SubtitleStyleScreen())),
        ),
        ListTile(
          leading: const Icon(Icons.speaker),
          title: const Text('Salida de audio'),
          subtitle: Text(_label(_audioChoices, s.audioOutput)),
          onTap: () async {
            final r = await showChoiceDialog(context, 'Salida de audio', _audioChoices, s.audioOutput);
            if (r != null) app.updateSettings(s.copyWith(audioOutput: r));
          },
        ),
        SwitchListTile(
          secondary: const Icon(Icons.nightlight_round),
          title: const Text('Modo noche'),
          subtitle: const Text('Comprime el volumen en pistas Dolby (AC3/E-AC3): menos explosiones, voz más clara'),
          value: s.nightMode,
          onChanged: (v) => app.updateSettings(s.copyWith(nightMode: v)),
        ),
        const SettingsSection('Reproducción'),
        if (Device.isTv)
          SwitchListTile(
            secondary: const Icon(Icons.slow_motion_video),
            title: const Text('Ajustar la frecuencia de la pantalla al vídeo'),
            subtitle: const Text(
              'Cambia la tele a 23,976 / 25 / 50 Hz según el vídeo para que se vea fluido '
              '(la pantalla puede quedarse en negro un segundo al empezar)',
            ),
            value: s.matchFrameRate,
            onChanged: (v) => app.updateSettings(s.copyWith(matchFrameRate: v)),
          ),
        ListTile(
          leading: const Icon(Icons.stream),
          title: const Text('Formato de los canales en directo'),
          subtitle: Text(_label(_liveChoices, s.liveFormat)),
          onTap: () async {
            final r = await showChoiceDialog(context, 'Formato de los canales en directo', _liveChoices, s.liveFormat);
            if (r != null) app.updateSettings(s.copyWith(liveFormat: r));
          },
        ),
        const SettingsSection('Contenido y aspecto'),
        ListTile(
          leading: const Icon(Icons.filter_alt),
          title: const Text('Filtros de contenido'),
          subtitle: const Text('Ocultar países, alfabetos, categorías o lo que coincida con un patrón'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ContentFilterScreen())),
        ),
        ListTile(
          leading: const Icon(Icons.wallpaper),
          title: const Text('Fondo'),
          subtitle: Text(s.background == 'none' ? 'Liso' : spaceStyle(s.background).name),
          onTap: () async {
            final r = await _pickBackground(context, s.background);
            if (r != null) app.updateSettings(s.copyWith(background: r));
          },
        ),
        if (!Device.touch)
          CycleTile<int>(
            icon: Icons.fit_screen_outlined,
            title: 'Margen de pantalla',
            subtitle: 'Si la tele corta los bordes, súbelo con → hasta ver la interfaz entera',
            values: const [0, 1, 2, 3, 4, 5],
            value: s.screenMargin,
            label: (v) => v == 0 ? 'Sin margen' : '$v %',
            onChanged: (v) => app.updateSettings(s.copyWith(screenMargin: v)),
          ),
        ListTile(
          leading: const Icon(Icons.extension),
          title: const Text('Addons'),
          subtitle: const Text('Subtítulos (OpenSubtitles, SubDL…), notas de IMDb y fichas de TMDB'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const AddonsScreen())),
        ),
        const SettingsSection('Conexión y datos'),
        ListTile(
          leading: Icon(vpn.active ? Icons.vpn_lock : Icons.vpn_key_outlined),
          title: const Text('VPN (WireGuard)'),
          subtitle: Text(
            !vpn.configured
                ? 'Para cuando el operador bloquea la lista: Cloudflare WARP, Proton VPN…'
                : vpn.active
                ? 'Conectada por ${vpn.configName}'
                : '${kVpnModes[s.vpnMode]} · ${vpn.configName ?? ''}',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const VpnScreen())),
        ),
        ListTile(
          leading: const Icon(Icons.sync),
          title: const Text('Copia y sincronización'),
          subtitle: const Text('Pasa listas, ajustes, historial y favoritos a otro aparato con un código'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SyncScreen())),
        ),
        ListTile(
          leading: const Icon(Icons.refresh),
          title: const Text('Recargar listas'),
          subtitle: const Text('Se guardan 12 h en el aparato; esto las vuelve a descargar ya'),
          onTap: () async {
            final index = context.read<CatalogIndex>();
            final messenger = ScaffoldMessenger.of(context);
            await app.client?.clearCache();
            index.invalidate();
            messenger.showSnackBar(const SnackBar(content: Text('Listas borradas: se descargarán de nuevo')));
          },
        ),
        SettingsSection('Lista: ${app.active?.name ?? '-'}'),
        if (account.isNotEmpty)
          ListTile(leading: const Icon(Icons.account_circle), title: const Text('Tu cuenta'), subtitle: Text(account)),
        ListTile(leading: const Icon(Icons.logout), title: const Text('Cambiar de lista'), onTap: app.disconnect),
        const SettingsSection('Acerca de'),
        ListTile(
          leading: const Icon(Icons.system_update),
          title: const Text('$kAppName $kAppVersion'),
          subtitle: const Text('Buscar actualizaciones · código abierto (GPL-3.0) en $kRepoUrl'),
          onTap: () => checkForUpdatesNow(context),
        ),
        ListTile(
          leading: const Icon(Icons.bug_report_outlined),
          title: const Text('Informar de un problema'),
          subtitle: const Text('Un código para abrir el informe en GitHub desde el móvil, ya rellenado'),
          onTap: () async {
            final navigator = Navigator.of(context);
            final report = await CrashReport.manual();
            navigator.push(MaterialPageRoute(builder: (_) => ReportScreen(report: report)));
          },
        ),
      ],
    );
  }

  Future<String?> _pickBackground(BuildContext context, String current) => showDialog<String>(
    context: context,
    builder: (context) {
      final scheme = Theme.of(context).colorScheme;
      final options = [...kSpaceStyles.map((e) => (e.id, e.name)), ('none', 'Liso')];
      return AlertDialog(
        title: const Text('Fondo'),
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
