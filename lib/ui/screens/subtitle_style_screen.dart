import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../player/subtitle_style.dart';
import '../../state/app_state.dart';
import '../widgets/settings_kit.dart';

/// Ajustes > Aspecto de los subtítulos: each row changes with ←/→ (or OK /
/// a click, which moves to the next value) and the sample beside it shows
/// the result at once, as it will look on the screen.
class SubtitleStyleScreen extends StatelessWidget {
  const SubtitleStyleScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final st = app.settings.subtitleStyle;
    void set(SubtitleStyle v) => app.updateSettings(app.settings.copyWith(subtitleStyle: v));

    final rows = <Widget>[
      CycleTile<double>(
        autofocus: true,
        icon: Icons.format_size,
        title: 'Tamaño',
        values: [for (final s in kSubtitleSizes) s.$1],
        value: st.size,
        label: subtitleSizeName,
        onChanged: (v) => set(st.copyWith(size: v)),
      ),
      CycleTile<String>(
        icon: Icons.palette_outlined,
        title: 'Color',
        values: kSubtitleColors.keys.toList(),
        value: st.color,
        label: (v) => kSubtitleColors[v]!.$2,
        swatch: (v) => kSubtitleColors[v]!.$1,
        onChanged: (v) => set(st.copyWith(color: v)),
      ),
      CycleTile<String>(
        icon: Icons.contrast,
        title: 'Para que se lea sobre la imagen',
        values: kSubtitleBackgrounds.keys.toList(),
        value: st.background,
        label: (v) => kSubtitleBackgrounds[v]!,
        onChanged: (v) => set(st.copyWith(background: v)),
      ),
      CycleTile<String>(
        icon: Icons.vertical_align_bottom,
        title: 'Posición',
        values: kSubtitlePositions.keys.toList(),
        value: st.position,
        label: (v) => kSubtitlePositions[v]!.$2,
        onChanged: (v) => set(st.copyWith(position: v)),
      ),
      SwitchListTile(
        secondary: const Icon(Icons.format_bold),
        title: const Text('Negrita'),
        value: st.bold,
        onChanged: (v) => set(st.copyWith(bold: v)),
      ),
      ListTile(
        leading: const Icon(Icons.restart_alt),
        title: const Text('Volver al aspecto de siempre'),
        enabled: st != const SubtitleStyle(),
        onTap: () => set(const SubtitleStyle()),
      ),
      const SettingsNote('Con ← y → cambias cada opción. Se aplica también a lo que ya se esté reproduciendo.'),
    ];

    return Scaffold(
      appBar: AppBar(title: const Text('Aspecto de los subtítulos')),
      body: LayoutBuilder(
        builder: (context, c) {
          final wide = c.maxWidth >= 900;
          final preview = _Preview(style: st);
          if (!wide) {
            return ListView(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
              children: [
                Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), child: preview),
                ...rows,
              ],
            );
          }
          return Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 40, 24),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: ListView(children: rows)),
                const SizedBox(width: 32),
                Expanded(
                  child: Padding(padding: const EdgeInsets.only(top: 8), child: preview),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// A 16:9 "screen" with a sample line: light at the bottom on purpose, where
/// a shadow alone is not always enough.
class _Preview extends StatelessWidget {
  final SubtitleStyle style;
  const _Preview({required this.style});

  @override
  Widget build(BuildContext context) => AspectRatio(
    aspectRatio: 16 / 9,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: LayoutBuilder(
        builder: (context, c) => Stack(
          fit: StackFit.expand,
          children: [
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xFF14202E), Color(0xFF3E4A55), Color(0xFFB9AE98), Color(0xFFE8E0CF)],
                  stops: [0, 0.45, 0.8, 1],
                ),
              ),
            ),
            Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: EdgeInsets.fromLTRB(c.maxWidth * 0.06, 0, c.maxWidth * 0.06, style.bottom(c.maxHeight)),
                child: SubtitleText('—¿Seguro que es por aquí?\n—Eso dice el mapa.', style: style, height: c.maxHeight),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
