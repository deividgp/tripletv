import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Illustrated backgrounds on top of the space sky (see SpaceStyle).
///
/// Each scene paints in two passes: [paintSky] right after the base gradient
/// (behind nebulae and stars) and [paintFront] after the stars (silhouettes,
/// objects). They are drawn once into an image by SpaceBackground, so they
/// can afford blur and many shapes. Strong motifs stay low or at the edges and
/// dark enough for white text on top: the vignette is added afterwards.
enum Scene { none, synthwave, aurora, planet, meteors, cinema, abyss, fireflies, city, blackhole, bokeh }

void paintSky(Scene scene, Canvas canvas, Size size, Random rnd) {
  switch (scene) {
    case Scene.synthwave:
      _verticalSky(
        canvas,
        size,
        const [Color(0xFF0D0420), Color(0xFF240A3D), Color(0xFF4A0E4E)],
        const [0, 0.45, 0.62],
      );
    case Scene.aurora:
      _verticalSky(canvas, size, const [Color(0xFF020814), Color(0xFF041420), Color(0xFF06202A)], const [0, 0.6, 1]);
    case Scene.abyss:
      _verticalSky(canvas, size, const [Color(0xFF06354F), Color(0xFF031D33), Color(0xFF010A14)], const [0, 0.45, 1]);
    case Scene.fireflies:
      _verticalSky(canvas, size, const [Color(0xFF050B16), Color(0xFF081A1C), Color(0xFF0B231A)], const [0, 0.6, 1]);
    case Scene.city:
      _verticalSky(canvas, size, const [Color(0xFF07061A), Color(0xFF1A0F33), Color(0xFF4A1D3A)], const [0, 0.55, 1]);
    case Scene.cinema:
      _verticalSky(canvas, size, const [Color(0xFF1A0508), Color(0xFF0E0306), Color(0xFF080204)], const [0, 0.5, 1]);
    case Scene.bokeh:
      _verticalSky(canvas, size, const [Color(0xFF140C10), Color(0xFF0E0A12), Color(0xFF07060A)], const [0, 0.5, 1]);
    case Scene.none || Scene.planet || Scene.meteors || Scene.blackhole:
      break;
  }
  if (scene == Scene.aurora) _auroraCurtains(canvas, size, rnd);
  if (scene == Scene.abyss) _lightRays(canvas, size, rnd);
  if (scene == Scene.bokeh) _bokeh(canvas, size, rnd);
}

void paintFront(Scene scene, Canvas canvas, Size size, Random rnd) {
  switch (scene) {
    case Scene.synthwave:
      _synthwave(canvas, size);
    case Scene.aurora:
      _mountains(canvas, size, rnd);
    case Scene.planet:
      _ringedPlanet(canvas, size);
    case Scene.meteors:
      _meteors(canvas, size, rnd);
    case Scene.cinema:
      _cinema(canvas, size);
    case Scene.abyss:
      _marineSnow(canvas, size, rnd);
    case Scene.fireflies:
      _forest(canvas, size, rnd);
      _fireflies(canvas, size, rnd);
    case Scene.city:
      _skyline(canvas, size, rnd);
    case Scene.blackhole:
      _blackHole(canvas, size);
    case Scene.bokeh || Scene.none:
      break;
  }
}

/// How many stars each scene wants (1 = the plain sky's amount).
double sceneStars(Scene scene) => switch (scene) {
  Scene.cinema || Scene.abyss || Scene.bokeh => 0,
  Scene.city || Scene.synthwave => 0.5,
  Scene.fireflies => 0.6,
  _ => 1,
};

void _verticalSky(Canvas canvas, Size size, List<Color> colors, List<double> stops) {
  final rect = Offset.zero & size;
  canvas.drawRect(rect, Paint()..shader = ui.Gradient.linear(rect.topCenter, rect.bottomCenter, colors, stops));
}

Paint _glow(Color color, double blur) => Paint()
  ..color = color
  ..blendMode = BlendMode.plus
  ..maskFilter = MaskFilter.blur(BlurStyle.normal, blur);

// --- synthwave ---------------------------------------------------------------

void _synthwave(Canvas canvas, Size size) {
  final w = size.width, h = size.height;
  final horizon = h * 0.68;

  // Striped sun sitting on the horizon, to the right of the content.
  final c = Offset(w * 0.82, horizon - h * 0.02);
  final r = h * 0.17;
  canvas.drawCircle(c, r * 1.5, _glow(const Color(0xFFF72585).withValues(alpha: 0.22), r * 0.5));
  canvas.save();
  canvas.clipRect(Rect.fromLTRB(0, 0, w, horizon));
  final sun = Path()..addOval(Rect.fromCircle(center: c, radius: r));
  for (var i = 0; i < 6; i++) {
    final y = c.dy + r * (0.12 + i * 0.15);
    sun.addRect(Rect.fromLTRB(c.dx - r, y, c.dx + r, y + r * (0.03 + i * 0.016)));
  }
  sun.fillType = PathFillType.evenOdd;
  canvas.drawPath(
    sun,
    Paint()
      ..shader = ui.Gradient.linear(Offset(c.dx, c.dy - r), Offset(c.dx, c.dy + r), [
        const Color(0xFFFFD166).withValues(alpha: 0.6),
        const Color(0xFFF72585).withValues(alpha: 0.55),
      ]),
  );
  canvas.restore();

  // Ground with a perspective grid.
  canvas.drawRect(Rect.fromLTRB(0, horizon, w, h), Paint()..color = const Color(0xFF0B0316));
  final grid = Paint()
    ..color = const Color(0xFFE040FB).withValues(alpha: 0.2)
    ..strokeWidth = max(1, h / 700);
  for (var i = 1; i <= 14; i++) {
    final t = i / 14;
    final y = horizon + (h - horizon) * t * t;
    canvas.drawLine(Offset(0, y), Offset(w, y), grid);
  }
  final vp = Offset(w * 0.5, horizon);
  for (var i = -16; i <= 16; i++) {
    canvas.drawLine(vp, Offset(w * 0.5 + i * w * 0.09, h * 1.05), grid);
  }
  canvas.drawLine(
    Offset(0, horizon),
    Offset(w, horizon),
    _glow(const Color(0xFFFF4FD8).withValues(alpha: 0.7), h * 0.006)..strokeWidth = h * 0.004,
  );
}

// --- aurora borealis ---------------------------------------------------------

void _auroraCurtains(Canvas canvas, Size size, Random rnd) {
  final w = size.width, h = size.height;
  const bands = [(0.20, Color(0xFF34D399), 1.0), (0.30, Color(0xFF22D3EE), 0.7), (0.14, Color(0xFFA78BFA), 0.55)];
  final step = max(2.0, w / 480);
  for (final (top, color, strength) in bands) {
    final phase = rnd.nextDouble() * pi * 2;
    final k = 1.2 + rnd.nextDouble() * 1.5;
    for (var x = 0.0; x < w; x += step) {
      final t = x / w;
      final y = h * (top + 0.07 * sin(t * pi * 2 * k + phase) + 0.03 * sin(t * pi * 7 + phase * 2));
      final len = h * (0.18 + 0.14 * (0.5 + 0.5 * sin(t * pi * 3 + phase)));
      final a = strength * (0.05 + 0.05 * (0.5 + 0.5 * sin(t * pi * 11 + phase)));
      canvas.drawRect(
        Rect.fromLTWH(x, y - len, step * 1.6, len),
        Paint()
          ..blendMode = BlendMode.plus
          ..shader = ui.Gradient.linear(Offset(x, y), Offset(x, y - len), [
            color.withValues(alpha: a),
            color.withValues(alpha: 0),
          ]),
      );
    }
  }
}

void _mountains(Canvas canvas, Size size, Random rnd) {
  final w = size.width, h = size.height;
  for (final (base, rough, color) in [(0.80, 0.10, const Color(0xFF081620)), (0.88, 0.07, const Color(0xFF03080C))]) {
    final path = Path()..moveTo(0, h);
    var y = h * base;
    for (var x = 0.0; x <= w; x += w / 40) {
      y = (y + (rnd.nextDouble() - 0.5) * h * rough * 0.6).clamp(h * (base - rough), h * (base + rough * 0.4));
      path.lineTo(x, y);
    }
    path
      ..lineTo(w, h)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }
}

// --- ringed planet -----------------------------------------------------------

void _ringedPlanet(Canvas canvas, Size size) {
  final w = size.width, h = size.height;
  final c = Offset(w * 0.86, h * 0.82);
  final r = h * 0.34;
  final ring = Rect.fromCenter(center: Offset.zero, width: r * 4.2, height: r * 0.9);
  void rings(double from, double sweep) {
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.rotate(-0.32);
    for (var i = 0; i < 7; i++) {
      final s = 1 - i * 0.055;
      canvas.drawArc(
        Rect.fromCenter(center: Offset.zero, width: ring.width * s, height: ring.height * s),
        from,
        sweep,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = r * 0.035
          ..color = Color.lerp(
            const Color(0xFFE9D5A1),
            const Color(0xFFB08968),
            i / 6,
          )!.withValues(alpha: i == 3 ? 0.08 : 0.32),
      );
    }
    canvas.restore();
  }

  rings(pi, pi); // the far half, behind the planet
  canvas.drawCircle(c, r * 1.15, _glow(const Color(0xFFF4A261).withValues(alpha: 0.12), r * 0.25));
  canvas.save();
  canvas.clipPath(Path()..addOval(Rect.fromCircle(center: c, radius: r)));
  canvas.drawCircle(
    c,
    r,
    Paint()
      ..shader = ui.Gradient.linear(
        Offset(c.dx, c.dy - r),
        Offset(c.dx, c.dy + r),
        const [Color(0xFFD9A066), Color(0xFFB5743F), Color(0xFFC98E55), Color(0xFF8C5A33)],
        const [0, 0.4, 0.6, 1],
      ),
  );
  for (var i = 0; i < 9; i++) {
    final y = c.dy - r + r * 2 * (i + 0.5) / 9;
    canvas.drawRect(
      Rect.fromLTRB(c.dx - r, y - r * 0.04, c.dx + r, y + r * 0.04),
      Paint()..color = (i.isEven ? Colors.white : Colors.black).withValues(alpha: 0.07),
    );
  }
  // Night side: lit from the upper left.
  canvas.drawCircle(
    c,
    r,
    Paint()
      ..shader = ui.Gradient.radial(
        c + Offset(-r * 0.55, -r * 0.55),
        r * 2.1,
        [Colors.transparent, Colors.black.withValues(alpha: 0.85)],
        const [0.35, 0.85],
      ),
  );
  // A backdrop, not the show: a shade dimmer than it would be on its own.
  canvas.drawRect(Rect.fromCircle(center: c, radius: r), Paint()..color = Colors.black.withValues(alpha: 0.22));
  canvas.restore();
  rings(0, pi); // the near half, in front
}

// --- meteor shower -----------------------------------------------------------

void _meteors(Canvas canvas, Size size, Random rnd) {
  final w = size.width, h = size.height;
  final dir = Offset.fromDirection(pi * 0.78); // down and to the left
  for (var i = 0; i < 26; i++) {
    final head = Offset(w * (0.15 + rnd.nextDouble() * 0.95), h * (rnd.nextDouble() * 0.85));
    final len = h * (0.08 + pow(rnd.nextDouble(), 2) * 0.32);
    final tail = head - dir * len;
    final width = max(1.0, h / 900) * (0.8 + rnd.nextDouble() * 1.6);
    final tint = rnd.nextDouble() < 0.3 ? const Color(0xFFBFE3FF) : Colors.white;
    canvas.drawLine(
      tail,
      head,
      Paint()
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round
        ..shader = ui.Gradient.linear(tail, head, [tint.withValues(alpha: 0), tint.withValues(alpha: 0.75)]),
    );
    if (len > h * 0.2) canvas.drawCircle(head, width * 2.5, _glow(tint.withValues(alpha: 0.6), width * 2));
  }
}

// --- cinema ------------------------------------------------------------------

void _cinema(Canvas canvas, Size size) {
  final w = size.width, h = size.height;
  // Warm light falling on the screen area.
  canvas.drawCircle(
    Offset(w * 0.5, -h * 0.1),
    h * 0.9,
    Paint()
      ..shader = ui.Gradient.radial(Offset(w * 0.5, -h * 0.1), h * 0.9, [
        const Color(0xFFFFB86B).withValues(alpha: 0.10),
        Colors.transparent,
      ]),
  );
  // Velvet curtains: folds are cylinders, shaded across their width.
  void curtain(double x0, double x1) {
    const folds = 6;
    final fw = (x1 - x0) / folds;
    for (var i = 0; i < folds; i++) {
      final l = x0 + i * fw;
      canvas.drawRect(
        Rect.fromLTWH(l, 0, fw + 1, h),
        Paint()
          ..shader = ui.Gradient.linear(
            Offset(l, 0),
            Offset(l + fw, 0),
            const [Color(0xFF2A0509), Color(0xFF7A1020), Color(0xFF9E1A2C), Color(0xFF5A0A16), Color(0xFF22040A)],
            const [0, 0.3, 0.45, 0.7, 1],
          ),
      );
    }
  }

  curtain(0, w * 0.13);
  curtain(w * 0.87, w);
  // Pelmet with a scalloped edge.
  final pelmet = Path()..moveTo(0, 0);
  pelmet.lineTo(w, 0);
  pelmet.lineTo(w, h * 0.07);
  const scallops = 12;
  for (var i = scallops; i > 0; i--) {
    final x = w * i / scallops, mid = w * (i - 0.5) / scallops;
    pelmet.quadraticBezierTo(mid, h * 0.12, x - w / scallops, h * 0.07);
  }
  pelmet.close();
  canvas.drawPath(
    pelmet,
    Paint()
      ..shader = ui.Gradient.linear(Offset.zero, Offset(0, h * 0.12), const [Color(0xFF3A060E), Color(0xFF8A1426)]),
  );
  canvas.drawRect(Rect.fromLTWH(0, 0, w, h * 0.012), Paint()..color = const Color(0xFFC9A24A).withValues(alpha: 0.5));
}

// --- deep sea ----------------------------------------------------------------

void _lightRays(Canvas canvas, Size size, Random rnd) {
  final w = size.width, h = size.height;
  for (var i = 0; i < 7; i++) {
    final x = w * (0.1 + rnd.nextDouble() * 0.9);
    final top = w * (0.02 + rnd.nextDouble() * 0.05);
    final skew = w * (0.12 + rnd.nextDouble() * 0.1);
    final ray = Path()
      ..moveTo(x - top, 0)
      ..lineTo(x + top, 0)
      ..lineTo(x + top * 3 - skew, h * 0.85)
      ..lineTo(x - top * 3 - skew, h * 0.85)
      ..close();
    canvas.drawPath(
      ray,
      Paint()
        ..blendMode = BlendMode.plus
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, w * 0.01)
        ..shader = ui.Gradient.linear(Offset(x, 0), Offset(x, h * 0.85), [
          const Color(0xFF9BE7FF).withValues(alpha: 0.07 + rnd.nextDouble() * 0.05),
          const Color(0xFF9BE7FF).withValues(alpha: 0),
        ]),
    );
  }
}

void _marineSnow(Canvas canvas, Size size, Random rnd) {
  final w = size.width, h = size.height;
  final unit = h / 1000;
  for (var i = 0; i < 260; i++) {
    final o = Offset(rnd.nextDouble() * w, rnd.nextDouble() * h);
    canvas.drawCircle(
      o,
      unit * (0.6 + rnd.nextDouble() * 1.4),
      Paint()..color = Colors.white.withValues(alpha: 0.08 + rnd.nextDouble() * 0.12),
    );
  }
  // Rising bubbles, in a few columns.
  for (var col = 0; col < 4; col++) {
    var x = w * (0.2 + rnd.nextDouble() * 0.75);
    for (var y = h; y > h * 0.25; y -= h * (0.03 + rnd.nextDouble() * 0.05)) {
      x += (rnd.nextDouble() - 0.5) * w * 0.006;
      final r = unit * (3 + rnd.nextDouble() * 7) * (y / h);
      canvas.drawCircle(
        Offset(x, y),
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = max(1, unit * 1.2)
          ..color = const Color(0xFFBDEFFF).withValues(alpha: 0.22),
      );
    }
  }
  // Bioluminescent specks near the bottom.
  for (var i = 0; i < 40; i++) {
    final o = Offset(rnd.nextDouble() * w, h * (0.7 + rnd.nextDouble() * 0.3));
    canvas.drawCircle(o, unit * 4, _glow(const Color(0xFF2EE6D6).withValues(alpha: 0.35), unit * 5));
  }
}

// --- forest with fireflies ---------------------------------------------------

void _forest(Canvas canvas, Size size, Random rnd) {
  final w = size.width, h = size.height;
  for (final (base, scale, color) in [(0.86, 0.75, const Color(0xFF0B1A16)), (0.95, 1.0, const Color(0xFF040B08))]) {
    final paint = Paint()..color = color;
    canvas.drawRect(Rect.fromLTRB(0, h * base, w, h), paint);
    var x = -w * 0.02;
    while (x < w * 1.02) {
      final th = h * (0.12 + rnd.nextDouble() * 0.16) * scale;
      final tw = th * (0.32 + rnd.nextDouble() * 0.1);
      final y = h * base + h * 0.01;
      final tree = Path()..moveTo(x, y - th);
      for (var tier = 1; tier <= 4; tier++) {
        final ty = y - th + th * tier / 4;
        final half = tw / 2 * tier / 4;
        tree
          ..lineTo(x + half, ty)
          ..lineTo(x + half * 0.45, ty);
      }
      for (var tier = 4; tier >= 1; tier--) {
        final ty = y - th + th * tier / 4;
        final half = tw / 2 * tier / 4;
        tree
          ..lineTo(x - half * 0.45, ty)
          ..lineTo(x - half, ty);
      }
      tree.close();
      canvas.drawPath(tree, paint);
      x += tw * (0.45 + rnd.nextDouble() * 0.5);
    }
  }
}

void _fireflies(Canvas canvas, Size size, Random rnd) {
  final w = size.width, h = size.height;
  final unit = h / 1000;
  for (var i = 0; i < 70; i++) {
    final o = Offset(rnd.nextDouble() * w, h * (0.45 + pow(rnd.nextDouble(), 0.7) * 0.5));
    final m = rnd.nextDouble();
    canvas.drawCircle(
      o,
      unit * (8 + m * 14),
      _glow(const Color(0xFFD9F99D).withValues(alpha: 0.18 + m * 0.2), unit * 10),
    );
    canvas.drawCircle(
      o,
      unit * (1.5 + m * 1.5),
      Paint()..color = const Color(0xFFF7FEE7).withValues(alpha: 0.6 + m * 0.4),
    );
  }
}

// --- city at night -----------------------------------------------------------

void _skyline(Canvas canvas, Size size, Random rnd) {
  final w = size.width, h = size.height;
  // Haze of the city lights on the horizon.
  canvas.drawRect(
    Rect.fromLTRB(0, h * 0.55, w, h),
    Paint()
      ..shader = ui.Gradient.linear(Offset(0, h * 0.55), Offset(0, h * 0.8), [
        Colors.transparent,
        const Color(0xFFFF7A59).withValues(alpha: 0.10),
      ]),
  );
  // A crescent moon, up and to the right.
  final mc = Offset(w * 0.82, h * 0.16), mr = h * 0.05;
  canvas.drawCircle(mc, mr * 2.2, _glow(const Color(0xFFFFF1C1).withValues(alpha: 0.10), mr));
  canvas.drawPath(
    Path.combine(
      PathOperation.difference,
      Path()..addOval(Rect.fromCircle(center: mc, radius: mr)),
      Path()..addOval(Rect.fromCircle(center: mc + Offset(mr * 0.45, -mr * 0.2), radius: mr * 0.9)),
    ),
    Paint()..color = const Color(0xFFFFF1C1).withValues(alpha: 0.85),
  );
  final unit = h / 1000;
  for (final (top, color, lit) in [(0.62, const Color(0xFF15122A), 0.06), (0.72, const Color(0xFF0A0916), 0.16)]) {
    var x = -w * 0.01;
    while (x < w) {
      final bw = w * (0.03 + rnd.nextDouble() * 0.05);
      final bh = h * (1 - top) * (0.45 + rnd.nextDouble() * 0.55);
      final r = Rect.fromLTWH(x, h - bh, bw, bh);
      canvas.drawRect(r, Paint()..color = color);
      if (rnd.nextDouble() < 0.25) {
        canvas.drawRect(
          Rect.fromLTWH(r.center.dx - unit, r.top - bh * 0.12, unit * 2, bh * 0.12),
          Paint()..color = color,
        );
        canvas.drawCircle(
          Offset(r.center.dx, r.top - bh * 0.12),
          unit * 3,
          _glow(const Color(0xFFFF4D4D).withValues(alpha: 0.7), unit * 3),
        );
      }
      final cw = unit * 5, ch = unit * 7, gx = unit * 6, gy = unit * 9;
      for (var wy = r.top + gy; wy < h - gy; wy += ch + gy) {
        for (var wx = r.left + gx; wx < r.right - cw - gx * 0.5; wx += cw + gx) {
          if (rnd.nextDouble() > lit) continue;
          final warm = rnd.nextDouble() < 0.8;
          canvas.drawRect(
            Rect.fromLTWH(wx, wy, cw, ch),
            Paint()
              ..color = (warm ? const Color(0xFFFFD27A) : const Color(0xFF9AD7FF)).withValues(
                alpha: 0.25 + rnd.nextDouble() * 0.3,
              ),
          );
        }
      }
      x += bw + w * 0.002;
    }
  }
}

// --- black hole --------------------------------------------------------------

void _blackHole(Canvas canvas, Size size) {
  final w = size.width, h = size.height;
  final c = Offset(w * 0.82, h * 0.3);
  final r = h * 0.1;
  canvas.drawCircle(c, r * 4, _glow(const Color(0xFFFF8A3D).withValues(alpha: 0.08), r * 2));
  // Accretion disk seen almost edge-on: hot near the hole, fading outwards.
  canvas.save();
  canvas.translate(c.dx, c.dy);
  canvas.rotate(-0.12);
  for (var i = 0; i < 12; i++) {
    final t = i / 11;
    canvas.drawOval(
      Rect.fromCenter(center: Offset.zero, width: r * (2.4 + t * 4.2), height: r * (0.32 + t * 0.55)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.12
        ..blendMode = BlendMode.plus
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.08)
        ..color = Color.lerp(
          const Color(0xFFFFF4D6),
          const Color(0xFFB4231A),
          t,
        )!.withValues(alpha: 0.42 * (1 - t) + 0.05),
    );
  }
  canvas.restore();
  // Light bent over the top and under the bottom of the shadow.
  for (final (rect, from) in [
    (Rect.fromCircle(center: c, radius: r * 1.28), pi * 1.05),
    (Rect.fromCircle(center: c, radius: r * 1.18), pi * 0.05),
  ]) {
    canvas.drawArc(
      rect,
      from,
      pi * 0.9,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.16
        ..blendMode = BlendMode.plus
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.1)
        ..color = const Color(0xFFFFC27A).withValues(alpha: 0.45),
    );
  }
  canvas.drawCircle(
    c,
    r * 1.04,
    _glow(const Color(0xFFFFE0A8).withValues(alpha: 0.6), r * 0.06)
      ..style = PaintingStyle.stroke
      ..strokeWidth = r * 0.05,
  );
  canvas.drawCircle(c, r, Paint()..color = Colors.black);
}

// --- bokeh -------------------------------------------------------------------

void _bokeh(Canvas canvas, Size size, Random rnd) {
  final w = size.width, h = size.height;
  const palette = [Color(0xFFFFB347), Color(0xFFFF6F91), Color(0xFF7FDBDA), Color(0xFFFFE0A3), Color(0xFFB39DDB)];
  final long = max(w, h);
  for (var i = 0; i < 46; i++) {
    final color = palette[rnd.nextInt(palette.length)];
    final r = long * (0.015 + pow(rnd.nextDouble(), 2) * 0.07);
    // Mostly along the edges: the middle stays calm for the content.
    final edge = rnd.nextDouble() < 0.9;
    final o = Offset(
      edge ? (rnd.nextBool() ? rnd.nextDouble() * w * 0.3 : w * (0.7 + rnd.nextDouble() * 0.3)) : rnd.nextDouble() * w,
      rnd.nextDouble() * h,
    );
    final a = 0.04 + rnd.nextDouble() * 0.08;
    canvas.drawCircle(o, r, _glow(color.withValues(alpha: a), r * 0.08));
    canvas.drawCircle(
      o,
      r * 0.96,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.06
        ..blendMode = BlendMode.plus
        ..color = color.withValues(alpha: a * 0.8),
    );
  }
}
