import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'scenes.dart';

/// Brand colours: cyan -> violet -> magenta.
const kBrandCyan = Color(0xFF22D3EE);
const kBrandViolet = Color(0xFF8B5CF6);
const kBrandMagenta = Color(0xFFEC4899);
const kBrandGradient = [kBrandCyan, kBrandViolet, kBrandMagenta];

/// Rounded polygon through [pts] with corner radius [r].
Path roundedPolygon(List<Offset> pts, double r) {
  final path = Path();
  for (var i = 0; i < pts.length; i++) {
    final prev = pts[(i - 1 + pts.length) % pts.length];
    final cur = pts[i];
    final next = pts[(i + 1) % pts.length];
    final a = cur + (prev - cur) / (prev - cur).distance * r;
    final b = cur + (next - cur) / (next - cur).distance * r;
    if (i == 0) {
      path.moveTo(a.dx, a.dy);
    } else {
      path.lineTo(a.dx, a.dy);
    }
    path.quadraticBezierTo(cur.dx, cur.dy, b.dx, b.dy);
  }
  return path..close();
}

/// The TripleTV mark: three play triangles stepping back in depth, on an
/// optional deep-space tile with an orbit and a few stars.
class LogoPainter extends CustomPainter {
  final bool background;
  const LogoPainter({this.background = true});

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    canvas.save();
    canvas.translate((size.width - s) / 2, (size.height - s) / 2);
    final rect = Offset.zero & Size(s, s);

    if (background) {
      final tile = RRect.fromRectAndRadius(rect, Radius.circular(s * 0.23));
      canvas.drawRRect(
        tile,
        Paint()
          ..shader = ui.Gradient.radial(
            Offset(s * 0.3, s * 0.25),
            s * 1.1,
            [const Color(0xFF2A2463), const Color(0xFF12123A), const Color(0xFF070816)],
            [0, 0.55, 1],
          ),
      );
      canvas.save();
      canvas.clipRRect(tile);
      // Soft nebula glow behind the mark.
      canvas.drawCircle(
        Offset(s * 0.62, s * 0.58),
        s * 0.42,
        Paint()
          ..shader = ui.Gradient.radial(Offset(s * 0.62, s * 0.58), s * 0.42, [
            kBrandViolet.withValues(alpha: 0.35),
            kBrandViolet.withValues(alpha: 0),
          ]),
      );
      // Orbit and stars only where they can be seen.
      if (s >= 64) {
        canvas.save();
        canvas.translate(s * 0.5, s * 0.52);
        canvas.rotate(-0.42);
        canvas.drawOval(
          Rect.fromCenter(center: Offset.zero, width: s * 0.98, height: s * 0.36),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = s * 0.012
            ..shader = ui.Gradient.linear(
              Offset(-s * 0.5, 0),
              Offset(s * 0.5, 0),
              [
                kBrandCyan.withValues(alpha: 0.0),
                kBrandCyan.withValues(alpha: 0.55),
                kBrandMagenta.withValues(alpha: 0.0),
              ],
              [0, 0.5, 1],
            ),
        );
        canvas.restore();
        // Stars.
        final star = Paint()..color = Colors.white;
        for (final (x, y, r, a) in const [
          (0.18, 0.20, 0.010, 0.9),
          (0.82, 0.16, 0.007, 0.7),
          (0.88, 0.80, 0.009, 0.8),
          (0.14, 0.78, 0.006, 0.6),
          (0.30, 0.88, 0.005, 0.5),
          (0.70, 0.30, 0.005, 0.5),
        ]) {
          canvas.drawCircle(Offset(s * x, s * y), s * r, star..color = Colors.white.withValues(alpha: a));
        }
        _sparkle(canvas, Offset(s * 0.80, s * 0.24), s * 0.035);
      }
      canvas.restore();
    }

    // Three play triangles, back to front.
    final pad = background ? s * 0.2 : 0.0;
    final area = Rect.fromLTWH(pad, pad, s - pad * 2, s - pad * 2);
    final h = area.height * 0.78;
    final w = h * 0.88;
    final top = area.top + (area.height - h) / 2;
    const steps = 3;
    for (var i = 0; i < steps; i++) {
      // Shifted right a little: the faded back triangles make the group look left-heavy.
      final dx = area.left + area.width * 0.06 + i * area.width * 0.14;
      final scale = 0.78 + i * 0.11;
      final hh = h * scale;
      final ww = w * scale;
      final y0 = top + (h - hh) / 2;
      final pts = [Offset(dx, y0), Offset(dx + ww, y0 + hh / 2), Offset(dx, y0 + hh)];
      final path = roundedPolygon(pts, hh * 0.14);
      final alpha = [0.38, 0.62, 1.0][i];
      if (i == steps - 1) {
        canvas.drawPath(
          path.shift(Offset(0, s * 0.015)),
          Paint()
            ..color = kBrandViolet.withValues(alpha: 0.55)
            ..maskFilter = MaskFilter.blur(BlurStyle.normal, s * 0.04),
        );
      }
      canvas.drawPath(
        path,
        Paint()
          ..shader = ui.Gradient.linear(
            Offset(dx, y0),
            Offset(dx + ww, y0 + hh),
            kBrandGradient.map((c) => c.withValues(alpha: alpha)).toList(),
            [0, 0.55, 1],
          ),
      );
      if (i == steps - 1) {
        // Glossy highlight on the front triangle.
        canvas.save();
        canvas.clipPath(path);
        canvas.drawRect(
          Rect.fromLTWH(dx, y0, ww, hh * 0.5),
          Paint()
            ..shader = ui.Gradient.linear(Offset(dx, y0), Offset(dx, y0 + hh * 0.5), [
              Colors.white.withValues(alpha: 0.28),
              Colors.white.withValues(alpha: 0),
            ]),
        );
        canvas.restore();
      }
    }
    canvas.restore();
  }

  static void _sparkle(Canvas canvas, Offset c, double r) {
    final p = Paint()..color = Colors.white.withValues(alpha: 0.9);
    final path = Path()
      ..moveTo(c.dx, c.dy - r)
      ..quadraticBezierTo(c.dx, c.dy, c.dx + r, c.dy)
      ..quadraticBezierTo(c.dx, c.dy, c.dx, c.dy + r)
      ..quadraticBezierTo(c.dx, c.dy, c.dx - r, c.dy)
      ..quadraticBezierTo(c.dx, c.dy, c.dx, c.dy - r);
    canvas.drawPath(path, p);
  }

  @override
  bool shouldRepaint(LogoPainter old) => old.background != background;
}

class TripleLogo extends StatelessWidget {
  final double size;
  final bool background;
  const TripleLogo({super.key, this.size = 48, this.background = true});

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: CustomPaint(painter: LogoPainter(background: background)),
  );
}

/// Logo + "TripleTV" with "TV" in the brand gradient.
class Wordmark extends StatelessWidget {
  final double height;
  final bool showLogo;
  const Wordmark({super.key, this.height = 40, this.showLogo = true});

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontFamily: 'Manrope',
      fontSize: height * 0.72,
      fontWeight: FontWeight.w800,
      letterSpacing: -height * 0.02,
      height: 1,
      color: Colors.white,
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showLogo) ...[TripleLogo(size: height), SizedBox(width: height * 0.28)],
        Text('Triple', style: style),
        ShaderMask(
          shaderCallback: (r) => const LinearGradient(colors: kBrandGradient).createShader(r),
          child: Text('TV', style: style),
        ),
      ],
    );
  }
}

// --- space backgrounds -------------------------------------------------------

class Nebula {
  final double x, y, r; // fractions of width/height; r of the longest side
  final Color color;
  final double alpha;
  const Nebula(this.x, this.y, this.r, this.color, this.alpha);
}

class SpaceStyle {
  final String id;
  final String name;
  final List<Color> base; // top-left -> bottom-right
  final List<Nebula> nebulae;
  final int seed;

  /// Illustration on top of the sky (scenes.dart); none for a plain sky.
  final Scene scene;
  const SpaceStyle._(this.id, this.name, this.base, this.nebulae, this.seed, {this.scene = Scene.none});
}

const kSpaceStyles = [
  SpaceStyle._(
    'nebula',
    'Nebulosa violeta',
    [Color(0xFF0B0B1E), Color(0xFF110D2B), Color(0xFF07070F)],
    [
      Nebula(0.78, 0.18, 0.55, Color(0xFF7C3AED), 0.20),
      Nebula(0.12, 0.85, 0.45, Color(0xFFDB2777), 0.10),
      Nebula(0.55, 0.60, 0.35, Color(0xFF2563EB), 0.08),
    ],
    7,
  ),
  SpaceStyle._(
    'aurora',
    'Aurora cian',
    [Color(0xFF06121A), Color(0xFF081A24), Color(0xFF050A10)],
    [
      Nebula(0.20, 0.15, 0.55, Color(0xFF0891B2), 0.18),
      Nebula(0.85, 0.75, 0.50, Color(0xFF10B981), 0.08),
      Nebula(0.60, 0.35, 0.30, Color(0xFF6366F1), 0.08),
    ],
    21,
  ),
  SpaceStyle._(
    'andromeda',
    'Andrómeda',
    [Color(0xFF120A14), Color(0xFF1A0E1E), Color(0xFF09060B)],
    [
      Nebula(0.70, 0.70, 0.55, Color(0xFFBE185D), 0.14),
      Nebula(0.25, 0.25, 0.45, Color(0xFFF59E0B), 0.06),
      Nebula(0.90, 0.20, 0.30, Color(0xFF8B5CF6), 0.10),
    ],
    42,
  ),
  SpaceStyle._(
    'deep',
    'Espacio profundo',
    [Color(0xFF05060C), Color(0xFF080A14), Color(0xFF030308)],
    [Nebula(0.50, 0.10, 0.60, Color(0xFF1E3A8A), 0.14), Nebula(0.10, 0.90, 0.40, Color(0xFF4C1D95), 0.08)],
    99,
  ),
  SpaceStyle._(
    'synthwave',
    'Synthwave',
    [Color(0xFF0D0420), Color(0xFF240A3D), Color(0xFF0B0316)],
    [Nebula(0.25, 0.20, 0.45, Color(0xFF7C3AED), 0.10)],
    11,
    scene: Scene.synthwave,
  ),
  SpaceStyle._(
    'northern',
    'Aurora boreal',
    [Color(0xFF020814), Color(0xFF041420), Color(0xFF06202A)],
    [],
    5,
    scene: Scene.aurora,
  ),
  SpaceStyle._(
    'planet',
    'Planeta anillado',
    [Color(0xFF07070F), Color(0xFF0C0B18), Color(0xFF06060C)],
    [Nebula(0.20, 0.25, 0.50, Color(0xFF1E40AF), 0.10), Nebula(0.70, 0.20, 0.35, Color(0xFF9333EA), 0.06)],
    31,
    scene: Scene.planet,
  ),
  SpaceStyle._(
    'meteors',
    'Lluvia de estrellas',
    [Color(0xFF040611), Color(0xFF0A0F24), Color(0xFF04050C)],
    [Nebula(0.60, 0.30, 0.55, Color(0xFF1D4ED8), 0.10)],
    13,
    scene: Scene.meteors,
  ),
  SpaceStyle._(
    'cinema',
    'Sala de cine',
    [Color(0xFF1A0508), Color(0xFF0E0306), Color(0xFF080204)],
    [],
    3,
    scene: Scene.cinema,
  ),
  SpaceStyle._(
    'abyss',
    'Fondo marino',
    [Color(0xFF06354F), Color(0xFF031D33), Color(0xFF010A14)],
    [],
    17,
    scene: Scene.abyss,
  ),
  SpaceStyle._(
    'fireflies',
    'Bosque de luciérnagas',
    [Color(0xFF050B16), Color(0xFF081A1C), Color(0xFF0B231A)],
    [Nebula(0.70, 0.15, 0.45, Color(0xFF0F766E), 0.08)],
    23,
    scene: Scene.fireflies,
  ),
  SpaceStyle._(
    'city',
    'Ciudad de noche',
    [Color(0xFF07061A), Color(0xFF1A0F33), Color(0xFF4A1D3A)],
    [],
    29,
    scene: Scene.city,
  ),
  SpaceStyle._(
    'blackhole',
    'Agujero negro',
    [Color(0xFF050407), Color(0xFF0A0710), Color(0xFF030205)],
    [Nebula(0.75, 0.40, 0.40, Color(0xFFEA580C), 0.06), Nebula(0.15, 0.80, 0.40, Color(0xFF4C1D95), 0.08)],
    37,
    scene: Scene.blackhole,
  ),
  SpaceStyle._(
    'bokeh',
    'Luces bokeh',
    [Color(0xFF140C10), Color(0xFF0E0A12), Color(0xFF07060A)],
    [],
    41,
    scene: Scene.bokeh,
  ),
];

SpaceStyle spaceStyle(String id) => kSpaceStyles.firstWhere((s) => s.id == id, orElse: () => kSpaceStyles.first);

class SpacePainter extends CustomPainter {
  final SpaceStyle style;
  const SpacePainter(this.style);

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final long = size.longestSide;
    canvas.drawRect(
      rect,
      Paint()..shader = ui.Gradient.linear(rect.topLeft, rect.bottomRight, style.base, [0, 0.5, 1]),
    );
    paintSky(style.scene, canvas, size, Random(style.seed + 1));
    final starAmount = sceneStars(style.scene);

    // Nebulae: several soft, slightly offset radial blobs per cloud so the
    // edges look organic instead of perfect circles.
    final rnd = Random(style.seed);
    for (final n in style.nebulae) {
      final c = Offset(size.width * n.x, size.height * n.y);
      for (var k = 0; k < 5; k++) {
        final off = Offset((rnd.nextDouble() - 0.5) * long * n.r * 0.5, (rnd.nextDouble() - 0.5) * long * n.r * 0.35);
        final r = long * n.r * (0.45 + rnd.nextDouble() * 0.45);
        canvas.drawCircle(
          c + off,
          r,
          Paint()
            ..blendMode = BlendMode.plus
            ..shader = ui.Gradient.radial(
              c + off,
              r,
              [
                n.color.withValues(alpha: n.alpha * 0.55),
                n.color.withValues(alpha: n.alpha * 0.18),
                n.color.withValues(alpha: 0),
              ],
              [0, 0.45, 1],
            ),
        );
      }
    }

    // Faint dust band across the sky.
    if (starAmount > 0) {
      canvas.save();
      canvas.translate(size.width / 2, size.height / 2);
      canvas.rotate(-0.35);
      canvas.drawOval(
        Rect.fromCenter(center: Offset.zero, width: long * 1.4, height: long * 0.16),
        Paint()
          ..blendMode = BlendMode.plus
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, long * 0.05)
          ..color = Colors.white.withValues(alpha: 0.025),
      );
      canvas.restore();
    }

    // Stars: many dim ones, a few bright ones with a glow.
    final count = ((size.width * size.height / 2600).clamp(150, 900) * starAmount).toInt();
    final p = Paint();
    for (var i = 0; i < count; i++) {
      final o = Offset(rnd.nextDouble() * size.width, rnd.nextDouble() * size.height);
      final m = pow(rnd.nextDouble(), 3).toDouble(); // most stars are small
      final r = 0.35 + m * 1.3;
      final tint = rnd.nextDouble();
      final color = tint < 0.12
          ? const Color(0xFFBFD7FF)
          : tint > 0.94
          ? const Color(0xFFFFE2C2)
          : Colors.white;
      canvas.drawCircle(o, r, p..color = color.withValues(alpha: 0.25 + m * 0.6));
      if (m > 0.55) {
        canvas.drawCircle(
          o,
          r * 4,
          Paint()..shader = ui.Gradient.radial(o, r * 4, [color.withValues(alpha: 0.18), color.withValues(alpha: 0)]),
        );
      }
    }

    paintFront(style.scene, canvas, size, Random(style.seed + 2));

    // Vignette keeps the content readable.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.radial(
          rect.center,
          long * 0.75,
          [Colors.transparent, Colors.black.withValues(alpha: 0.45)],
          [0.55, 1],
        ),
    );
  }

  @override
  bool shouldRepaint(SpacePainter old) => old.style.id != style.id;
}

/// Full-screen space background. The scene (hundreds of stars, blurred
/// nebulae, blend modes) is rasterised ONCE into an image for the current
/// size; afterwards only that image is drawn, so focus animations on top do
/// not redraw the sky every frame (Impeller has no raster cache, and on TV
/// GPUs that made navigation stutter).
class SpaceBackground extends StatefulWidget {
  final String styleId;
  final Widget? child;
  const SpaceBackground({super.key, required this.styleId, this.child});

  @override
  State<SpaceBackground> createState() => _SpaceBackgroundState();
}

class _SpaceBackgroundState extends State<SpaceBackground> {
  ui.Image? _image;
  String? _key; // style + physical size the image was made for

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  Future<void> _render(Size logical, double dpr) async {
    final key = '${widget.styleId}|${logical.width.round()}x${logical.height.round()}@$dpr';
    if (key == _key) return;
    _key = key;
    // Rasterise at most at 1920 px wide: it is a blurry sky, more is wasted memory.
    final scale = min(dpr, 1920 / max(1, logical.width));
    final size = Size((logical.width * scale).ceilToDouble(), (logical.height * scale).ceilToDouble());
    final recorder = ui.PictureRecorder();
    SpacePainter(spaceStyle(widget.styleId)).paint(Canvas(recorder), size);
    final picture = recorder.endRecording();
    final image = await picture.toImage(size.width.toInt(), size.height.toInt());
    picture.dispose();
    if (!mounted || _key != key) {
      image.dispose();
      return;
    }
    final old = _image;
    setState(() => _image = image);
    old?.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final none = widget.styleId == 'none';
    final base = none ? const Color(0xFF0E0F12) : spaceStyle(widget.styleId).base[1];
    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(color: base),
        if (!none)
          LayoutBuilder(
            builder: (context, c) {
              if (c.biggest.isFinite && !c.biggest.isEmpty) {
                final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1;
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) _render(c.biggest, dpr);
                });
              }
              final img = _image;
              return img == null ? const SizedBox.shrink() : RawImage(image: img, fit: BoxFit.fill);
            },
          ),
        ?widget.child,
      ],
    );
  }
}
