import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

/// How subtitles look. Saved with the settings (AppSettings.subtitleStyle);
/// every value is a key of one of the option tables below, so an old or
/// unknown value falls back to the default.
class SubtitleStyle {
  final String font;
  final double size;
  final bool bold;
  final String color;

  /// Border around the letters: none, thin, medium, thick.
  final String outline;
  final String outlineColor;

  /// none, soft, strong.
  final String shadow;

  /// Box behind the text: none, line (one per line) or block (one for all).
  final String background;
  final String backgroundColor;
  final double backgroundOpacity;

  /// Space under the subtitles (see [kSubtitlePositions]).
  final String position;

  const SubtitleStyle({
    this.font = 'manrope',
    this.size = 1.0,
    this.bold = false,
    this.color = 'white',
    this.outline = 'none',
    this.outlineColor = 'black',
    this.shadow = 'soft',
    this.background = 'none',
    this.backgroundColor = 'black',
    this.backgroundOpacity = 0.6,
    this.position = 'normal',
  });

  SubtitleStyle copyWith({
    String? font,
    double? size,
    bool? bold,
    String? color,
    String? outline,
    String? outlineColor,
    String? shadow,
    String? background,
    String? backgroundColor,
    double? backgroundOpacity,
    String? position,
  }) => SubtitleStyle(
    font: font ?? this.font,
    size: size ?? this.size,
    bold: bold ?? this.bold,
    color: color ?? this.color,
    outline: outline ?? this.outline,
    outlineColor: outlineColor ?? this.outlineColor,
    shadow: shadow ?? this.shadow,
    background: background ?? this.background,
    backgroundColor: backgroundColor ?? this.backgroundColor,
    backgroundOpacity: backgroundOpacity ?? this.backgroundOpacity,
    position: position ?? this.position,
  );

  Map<String, dynamic> toJson() => {
    'font': font,
    'size': size,
    'bold': bold,
    'color': color,
    'outline': outline,
    'outlineColor': outlineColor,
    'shadow': shadow,
    'background': background,
    'backgroundColor': backgroundColor,
    'backgroundOpacity': backgroundOpacity,
    'position': position,
  };

  factory SubtitleStyle.fromJson(Object? j) {
    const d = SubtitleStyle();
    if (j is! Map) return d;
    String pick(String k, Iterable<String> keys, String def) => keys.contains(j[k]) ? j[k] as String : def;
    double num_(String k, Iterable<double> values, double def) {
      final v = (j[k] as num?)?.toDouble();
      return v != null && values.contains(v) ? v : def;
    }

    return SubtitleStyle(
      font: pick('font', kSubtitleFonts.keys, d.font),
      size: num_('size', kSubtitleSizes.keys, d.size),
      bold: j['bold'] as bool? ?? d.bold,
      color: pick('color', kSubtitleTextColors.keys, d.color),
      outline: pick('outline', kSubtitleOutlines.keys, d.outline),
      outlineColor: pick('outlineColor', kSubtitleEdgeColors.keys, d.outlineColor),
      shadow: pick('shadow', kSubtitleShadows.keys, d.shadow),
      background: pick('background', kSubtitleBackgrounds.keys, d.background),
      backgroundColor: pick('backgroundColor', kSubtitleBoxColors.keys, d.backgroundColor),
      backgroundOpacity: num_('backgroundOpacity', kSubtitleOpacities.keys, d.backgroundOpacity),
      position: pick('position', kSubtitlePositions.keys, d.position),
    );
  }

  /// Font size for a screen [height] logical pixels high: the normal size is
  /// about 1/18 of the height, what reads well on a TV from the sofa.
  double fontSize(double height) => (height * 0.055 * size).clamp(12.0, 180.0);

  /// Space under the subtitles for a screen [height] high.
  double bottom(double height) => height * (kSubtitlePositions[position]?.$1 ?? 0.075);

  @override
  bool operator ==(Object other) => other is SubtitleStyle && _props(other) == _props(this);

  static String _props(SubtitleStyle s) => s.toJson().toString();

  @override
  int get hashCode => _props(this).hashCode;
}

/// Typefaces that read well as subtitles (all bundled, SIL OFL): key →
/// (font family, regular weight, name).
const kSubtitleFonts = {
  'manrope': ('Manrope', FontWeight.w500, 'Manrope (la de la app)'),
  'roboto': ('SubRoboto', FontWeight.w500, 'Roboto'),
  'opensans': ('SubOpenSans', FontWeight.w500, 'Open Sans'),
  'atkinson': ('SubAtkinson', FontWeight.w400, 'Atkinson Hyperlegible'),
  'firacond': ('SubFiraCondensed', FontWeight.w500, 'Fira Sans estrecha'),
  'notoserif': ('SubNotoSerif', FontWeight.w500, 'Noto Serif (con remates)'),
};

final kSubtitleSizes = <double, String>{
  0.6: 'Muy pequeño',
  0.75: 'Pequeño',
  0.88: 'Algo pequeño',
  1.0: 'Normal',
  1.15: 'Algo grande',
  1.3: 'Grande',
  1.5: 'Muy grande',
};

const kSubtitleTextColors = {
  'white': (Color(0xFFFFFFFF), 'Blanco'),
  'grey': (Color(0xFFD9D9D9), 'Gris claro'),
  'yellow': (Color(0xFFFFE44D), 'Amarillo'),
  'cream': (Color(0xFFFFF1C9), 'Crema'),
  'cyan': (Color(0xFF7FE8FF), 'Celeste'),
  'green': (Color(0xFF9CFF8A), 'Verde'),
  'pink': (Color(0xFFFFB3D9), 'Rosa'),
};

/// For the border and the shadow.
const kSubtitleEdgeColors = {
  'black': (Color(0xFF000000), 'Negro'),
  'darkgrey': (Color(0xFF3A3A3A), 'Gris oscuro'),
  'navy': (Color(0xFF0B1E4A), 'Azul marino'),
  'white': (Color(0xFFFFFFFF), 'Blanco'),
  'yellow': (Color(0xFFFFE44D), 'Amarillo'),
};

const kSubtitleBoxColors = {
  'black': (Color(0xFF000000), 'Negro'),
  'darkgrey': (Color(0xFF2B2B2B), 'Gris oscuro'),
  'navy': (Color(0xFF0B1E4A), 'Azul marino'),
  'white': (Color(0xFFFFFFFF), 'Blanco'),
};

/// Border width as a share of the font size.
const kSubtitleOutlines = {
  'none': (0.0, 'Sin borde'),
  'thin': (0.07, 'Fino'),
  'medium': (0.11, 'Medio'),
  'thick': (0.16, 'Grueso'),
};

const kSubtitleShadows = {'none': 'Sin sombra', 'soft': 'Suave', 'strong': 'Marcada'};

const kSubtitleBackgrounds = {'none': 'Sin fondo', 'line': 'Una franja por línea', 'block': 'Un recuadro para todo'};

final kSubtitleOpacities = <double, String>{
  0.25: '25 %',
  0.45: '45 %',
  0.6: '60 %',
  0.75: '75 %',
  0.9: '90 %',
  1.0: 'Opaco',
};

/// Space under the subtitles as a share of the screen height.
const kSubtitlePositions = {
  'bottom': (0.03, 'Abajo del todo'),
  'low': (0.05, 'Baja'),
  'normal': (0.075, 'Normal'),
  'raised': (0.11, 'Algo alta'),
  'high': (0.16, 'Alta'),
};

/// One subtitle block drawn with [style], [height] being the screen's.
class SubtitleText extends StatelessWidget {
  final String text;
  final SubtitleStyle style;
  final double height;
  const SubtitleText(this.text, {super.key, required this.style, required this.height});

  @override
  Widget build(BuildContext context) {
    final st = style;
    final fs = st.fontSize(height);
    final (family, regular, _) = kSubtitleFonts[st.font] ?? kSubtitleFonts['manrope']!;
    final edge = kSubtitleEdgeColors[st.outlineColor]?.$1 ?? Colors.black;
    final boxColor = (kSubtitleBoxColors[st.backgroundColor]?.$1 ?? Colors.black).withValues(
      alpha: st.backgroundOpacity,
    );
    final stroke = (kSubtitleOutlines[st.outline]?.$1 ?? 0) * fs;
    // The shadow follows the border colour when there is a border, so a
    // white border does not get a black halo.
    final shadowColor = stroke > 0 ? edge : Colors.black;
    final shadows = switch (st.shadow) {
      'soft' => [Shadow(blurRadius: fs * 0.15, color: shadowColor), Shadow(blurRadius: fs * 0.05, color: shadowColor)],
      'strong' => [
        Shadow(offset: Offset(fs * 0.05, fs * 0.06), blurRadius: fs * 0.06, color: shadowColor),
        Shadow(blurRadius: fs * 0.22, color: shadowColor),
        Shadow(blurRadius: fs * 0.08, color: shadowColor),
      ],
      _ => const <Shadow>[],
    };
    final base = TextStyle(
      fontFamily: family,
      fontSize: fs,
      height: 1.25,
      fontWeight: st.bold ? FontWeight.w700 : regular,
      // Lines with a box each get some air at the sides.
      backgroundColor: st.background == 'line' ? boxColor : null,
    );
    Widget t = Text(
      st.background == 'line' ? _padLines(text) : text,
      textAlign: TextAlign.center,
      style: base.copyWith(
        color: kSubtitleTextColors[st.color]?.$1 ?? Colors.white,
        shadows: stroke > 0 ? null : shadows,
      ),
    );
    if (stroke > 0) {
      // The border is the same text drawn with a stroke underneath; the
      // shadow goes with it, so it does not darken the letters themselves.
      t = Stack(
        children: [
          Text(
            st.background == 'line' ? _padLines(text) : text,
            textAlign: TextAlign.center,
            style: base.copyWith(
              shadows: shadows,
              foreground: Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = stroke
                ..strokeJoin = StrokeJoin.round
                ..color = edge,
            ),
          ),
          t,
        ],
      );
    }
    if (st.background == 'block') {
      t = DecoratedBox(
        decoration: BoxDecoration(color: boxColor, borderRadius: BorderRadius.circular(fs * 0.18)),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: fs * 0.45, vertical: fs * 0.14),
          child: t,
        ),
      );
    }
    return t;
  }

  /// A no-break space at both ends of each line widens its band a little.
  static String _padLines(String s) => s.split('\n').map((l) => ' $l ').join('\n');
}

/// The player's subtitles (mpv's text output), drawn by Flutter on every
/// platform so they look the same everywhere and follow [style].
class SubtitleOverlay extends StatelessWidget {
  final Player player;
  final SubtitleStyle style;

  /// Extra bottom space while the player's controls are shown.
  final double lift;

  /// Space kept free on the right (a side panel over the picture).
  final double rightInset;

  /// Shown when no subtitle line is on screen (while adjusting the look).
  final String? sample;
  const SubtitleOverlay({
    super.key,
    required this.player,
    required this.style,
    this.lift = 0,
    this.rightInset = 0,
    this.sample,
  });

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: LayoutBuilder(
      builder: (context, c) => StreamBuilder<List<String>>(
        stream: player.stream.subtitle,
        initialData: player.state.subtitle,
        builder: (context, snap) {
          var text = (snap.data ?? const []).where((l) => l.trim().isNotEmpty).join('\n').trim();
          if (text.isEmpty) text = sample ?? '';
          if (text.isEmpty) return const SizedBox.shrink();
          final h = c.maxHeight;
          return Align(
            alignment: Alignment.bottomCenter,
            child: AnimatedPadding(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              padding: EdgeInsets.fromLTRB(
                c.maxWidth * 0.06,
                0,
                c.maxWidth * 0.06 + rightInset,
                style.bottom(h) + lift,
              ),
              child: SubtitleText(text, style: style, height: h),
            ),
          );
        },
      ),
    ),
  );
}
