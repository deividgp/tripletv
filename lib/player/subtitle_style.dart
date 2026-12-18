import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

/// How subtitles look: size, colour, what keeps them readable over the
/// picture and how high they sit. Saved with the settings (AppSettings.subtitleStyle).
class SubtitleStyle {
  /// Size multiplier over the normal size (see [kSubtitleSizes]).
  final double size;

  /// Text colour key (see [kSubtitleColors]).
  final String color;

  /// shadow, outline or box (see [kSubtitleBackgrounds]).
  final String background;

  /// low, normal or high (see [kSubtitlePositions]).
  final String position;

  final bool bold;

  const SubtitleStyle({
    this.size = 1.0,
    this.color = 'white',
    this.background = 'shadow',
    this.position = 'normal',
    this.bold = false,
  });

  SubtitleStyle copyWith({double? size, String? color, String? background, String? position, bool? bold}) =>
      SubtitleStyle(
        size: size ?? this.size,
        color: color ?? this.color,
        background: background ?? this.background,
        position: position ?? this.position,
        bold: bold ?? this.bold,
      );

  Map<String, dynamic> toJson() => {
    'size': size,
    'color': color,
    'background': background,
    'position': position,
    'bold': bold,
  };

  factory SubtitleStyle.fromJson(Object? j) {
    const d = SubtitleStyle();
    if (j is! Map) return d;
    final size = (j['size'] as num?)?.toDouble();
    String pick(Object? v, Iterable<String> keys, String def) => keys.contains(v) ? v as String : def;
    return SubtitleStyle(
      size: size != null && kSubtitleSizes.any((s) => s.$1 == size) ? size : d.size,
      color: pick(j['color'], kSubtitleColors.keys, d.color),
      background: pick(j['background'], kSubtitleBackgrounds.keys, d.background),
      position: pick(j['position'], kSubtitlePositions.keys, d.position),
      bold: j['bold'] as bool? ?? d.bold,
    );
  }

  Color get textColor => kSubtitleColors[color]?.$1 ?? Colors.white;

  /// Font size for a screen [height] logical pixels high: the normal size is
  /// what reads well on a TV from the sofa, about 1/18 of the height.
  double fontSize(double height) => (height * 0.055 * size).clamp(14.0, 160.0);

  /// Space under the subtitles, as a share of the screen height.
  double bottom(double height) => height * (kSubtitlePositions[position]?.$1 ?? 0.075);

  @override
  bool operator ==(Object other) =>
      other is SubtitleStyle &&
      other.size == size &&
      other.color == color &&
      other.background == background &&
      other.position == position &&
      other.bold == bold;

  @override
  int get hashCode => Object.hash(size, color, background, position, bold);
}

const kSubtitleSizes = [
  (0.7, 'Pequeño'),
  (0.85, 'Algo pequeño'),
  (1.0, 'Normal'),
  (1.2, 'Grande'),
  (1.45, 'Muy grande'),
];

const kSubtitleColors = {
  'white': (Color(0xFFFFFFFF), 'Blanco'),
  'yellow': (Color(0xFFFFE44D), 'Amarillo'),
  'cyan': (Color(0xFF7FE8FF), 'Celeste'),
  'green': (Color(0xFF9CFF8A), 'Verde'),
  'grey': (Color(0xFFD6D6D6), 'Gris claro'),
};

const kSubtitleBackgrounds = {'shadow': 'Sombra', 'outline': 'Contorno negro', 'box': 'Caja oscura', 'none': 'Nada'};

/// Space under the subtitles as a share of the screen height.
const kSubtitlePositions = {
  'low': (0.035, 'Abajo del todo'),
  'normal': (0.075, 'Normal'),
  'high': (0.15, 'Más arriba'),
};

String subtitleSizeName(double size) => kSubtitleSizes.where((s) => s.$1 == size).firstOrNull?.$2 ?? 'Normal';

/// One subtitle block drawn with [style], [height] being the screen's.
class SubtitleText extends StatelessWidget {
  final String text;
  final SubtitleStyle style;
  final double height;
  const SubtitleText(this.text, {super.key, required this.style, required this.height});

  @override
  Widget build(BuildContext context) {
    final fs = style.fontSize(height);
    final base = TextStyle(
      fontSize: fs,
      height: 1.25,
      fontWeight: style.bold ? FontWeight.w700 : FontWeight.w500,
      color: style.textColor,
      shadows: switch (style.background) {
        'shadow' => const [Shadow(blurRadius: 6, color: Colors.black), Shadow(blurRadius: 2, color: Colors.black)],
        // A soft halo under the outline smooths its corners.
        'outline' => const [Shadow(blurRadius: 3, color: Colors.black)],
        _ => null,
      },
    );
    Widget t = Text(text, textAlign: TextAlign.center, style: base);
    if (style.background == 'outline') {
      t = Stack(
        children: [
          Text(
            text,
            textAlign: TextAlign.center,
            style: base.copyWith(
              color: null,
              shadows: const [],
              foreground: Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = (fs / 7).clamp(2.0, 8.0)
                ..strokeJoin = StrokeJoin.round
                ..color = Colors.black,
            ),
          ),
          t,
        ],
      );
    }
    if (style.background == 'box') {
      t = DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.72),
          borderRadius: BorderRadius.circular(fs * 0.18),
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: fs * 0.4, vertical: fs * 0.12),
          child: t,
        ),
      );
    }
    return t;
  }
}

/// The player's subtitles (mpv's text output), drawn by Flutter on every
/// platform so they look the same everywhere and follow [style].
class SubtitleOverlay extends StatelessWidget {
  final Player player;
  final SubtitleStyle style;

  /// Extra bottom space while the player's controls are shown.
  final double lift;
  const SubtitleOverlay({super.key, required this.player, required this.style, this.lift = 0});

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: LayoutBuilder(
      builder: (context, c) => StreamBuilder<List<String>>(
        stream: player.stream.subtitle,
        initialData: player.state.subtitle,
        builder: (context, snap) {
          final text = (snap.data ?? const []).where((l) => l.trim().isNotEmpty).join('\n').trim();
          if (text.isEmpty) return const SizedBox.shrink();
          final h = c.maxHeight;
          return Align(
            alignment: Alignment.bottomCenter,
            child: AnimatedPadding(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              padding: EdgeInsets.fromLTRB(c.maxWidth * 0.06, 0, c.maxWidth * 0.06, style.bottom(h) + lift),
              child: SubtitleText(text, style: style, height: h),
            ),
          );
        },
      ),
    ),
  );
}
