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
    final st = context.watch<AppState>().settings.subtitleStyle;
    final rows = subtitleStyleRows(context);

    return Scaffold(
      appBar: AppBar(title: const Text('Aspecto de los subtítulos')),
      body: LayoutBuilder(
        builder: (context, c) {
          final preview = _Preview(style: st);
          if (c.maxWidth < 900) {
            return ListView(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
              children: [
                Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), child: preview),
                ...rows,
              ],
            );
          }
          // The sample stays put on the right while the options scroll.
          return Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 40, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 11,
                  child: ListView(padding: const EdgeInsets.only(bottom: 32), children: rows),
                ),
                const SizedBox(width: 32),
                Expanded(
                  flex: 10,
                  child: Padding(padding: const EdgeInsets.only(top: 16), child: preview),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// The options of the subtitle look, for Ajustes and for the player's panel
/// ([inPlayer]: narrower values, no note; the real subtitles are the sample).
List<Widget> subtitleStyleRows(BuildContext context, {bool inPlayer = false, bool autofocus = true}) {
  final valueWidth = inPlayer ? 150.0 : 190.0;
  final app = context.watch<AppState>();
  final st = app.settings.subtitleStyle;
  void set(SubtitleStyle v) => app.updateSettings(app.settings.copyWith(subtitleStyle: v));

  CycleTile<String> colors(
    IconData icon,
    String title,
    Map<String, (Color, String)> table,
    String value,
    ValueChanged<String> onChanged,
  ) => CycleTile<String>(
    icon: icon,
    title: title,
    valueWidth: valueWidth,
    values: table.keys.toList(),
    value: value,
    label: (v) => table[v]!.$2,
    swatch: (v) => table[v]!.$1,
    onChanged: onChanged,
  );

  return <Widget>[
    const SettingsSection('Texto', first: true),
    CycleTile<String>(
      autofocus: autofocus,
      valueWidth: valueWidth,
      icon: Icons.font_download_outlined,
      title: 'Tipografía',
      values: kSubtitleFonts.keys.toList(),
      value: st.font,
      label: (v) => kSubtitleFonts[v]!.$3,
      labelStyle: (v) => TextStyle(fontFamily: kSubtitleFonts[v]!.$1),
      onChanged: (v) => set(st.copyWith(font: v)),
    ),
    CycleTile<double>(
      valueWidth: valueWidth,
      icon: Icons.format_size,
      title: 'Tamaño',
      values: kSubtitleSizes.keys.toList(),
      value: st.size,
      label: (v) => kSubtitleSizes[v]!,
      onChanged: (v) => set(st.copyWith(size: v)),
    ),
    SwitchListTile(
      secondary: const Icon(Icons.format_bold),
      title: const Text('Negrita'),
      value: st.bold,
      onChanged: (v) => set(st.copyWith(bold: v)),
    ),
    colors(Icons.palette_outlined, 'Color', kSubtitleTextColors, st.color, (v) => set(st.copyWith(color: v))),
    const SettingsSection('Borde y sombra'),
    CycleTile<String>(
      valueWidth: valueWidth,
      icon: Icons.border_style,
      title: 'Borde',
      values: kSubtitleOutlines.keys.toList(),
      value: st.outline,
      label: (v) => kSubtitleOutlines[v]!.$2,
      onChanged: (v) => set(st.copyWith(outline: v)),
    ),
    if (st.outline != 'none')
      colors(
        Icons.border_color_outlined,
        'Color del borde',
        kSubtitleEdgeColors,
        st.outlineColor,
        (v) => set(st.copyWith(outlineColor: v)),
      ),
    CycleTile<String>(
      valueWidth: valueWidth,
      icon: Icons.blur_on,
      title: 'Sombra',
      values: kSubtitleShadows.keys.toList(),
      value: st.shadow,
      label: (v) => kSubtitleShadows[v]!,
      onChanged: (v) => set(st.copyWith(shadow: v)),
    ),
    const SettingsSection('Fondo'),
    CycleTile<String>(
      valueWidth: valueWidth,
      icon: Icons.rectangle_outlined,
      title: 'Fondo',
      values: kSubtitleBackgrounds.keys.toList(),
      value: st.background,
      label: (v) => kSubtitleBackgrounds[v]!,
      onChanged: (v) => set(st.copyWith(background: v)),
    ),
    if (st.background != 'none') ...[
      colors(
        Icons.format_color_fill,
        'Color del fondo',
        kSubtitleBoxColors,
        st.backgroundColor,
        (v) => set(st.copyWith(backgroundColor: v)),
      ),
      CycleTile<double>(
        valueWidth: valueWidth,
        icon: Icons.opacity,
        title: 'Opacidad del fondo',
        values: kSubtitleOpacities.keys.toList(),
        value: st.backgroundOpacity,
        label: (v) => kSubtitleOpacities[v]!,
        onChanged: (v) => set(st.copyWith(backgroundOpacity: v)),
      ),
    ],
    const SettingsSection('Posición'),
    CycleTile<String>(
      valueWidth: valueWidth,
      icon: Icons.vertical_align_bottom,
      title: 'Altura en la pantalla',
      values: kSubtitlePositions.keys.toList(),
      value: st.position,
      label: (v) => kSubtitlePositions[v]!.$2,
      onChanged: (v) => set(st.copyWith(position: v)),
    ),
    const SizedBox(height: 12),
    ListTile(
      leading: const Icon(Icons.restart_alt),
      title: const Text('Volver al aspecto de siempre'),
      // Never disabled: a disabled row drops the remote's focus right after the reset.
      subtitle: st == const SubtitleStyle() ? const Text('Ya lo tienes así') : null,
      onTap: () => set(const SubtitleStyle()),
    ),
    if (!inPlayer)
      const SettingsNote(
        'Con ← y → cambias cada opción. Se aplica también a lo que ya se esté reproduciendo. '
        'Las letras de otros alfabetos (griego, cirílico, árabe…) usan la tipografía del sistema.',
      ),
  ];
}

/// A 16:9 "screen" with a sample: dark at the top and light at the bottom on
/// purpose, so the border, shadow and background can be judged on both.
class _Preview extends StatelessWidget {
  final SubtitleStyle style;
  const _Preview({required this.style});

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      AspectRatio(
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
                      colors: [Color(0xFF14202E), Color(0xFF3E4A55), Color(0xFFB9AE98), Color(0xFFEDE6D6)],
                      stops: [0, 0.45, 0.8, 1],
                    ),
                  ),
                ),
                Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(c.maxWidth * 0.06, 0, c.maxWidth * 0.06, style.bottom(c.maxHeight)),
                    child: SubtitleText(
                      '—¿Seguro que es por aquí?\n—Eso dice el mapa, ñandú incluido.',
                      style: style,
                      height: c.maxHeight,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      const SizedBox(height: 10),
      Text(
        'Muestra a escala: así se verá respecto a la pantalla',
        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Colors.white60),
      ),
    ],
  );
}
