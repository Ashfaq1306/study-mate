import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';

/// Mimi, Study Mate's study buddy: a round, glossy little friend with big sparkly eyes, rosy
/// cheeks and a star on its antenna. It bobs gently, blinks, and moves its mouth while [talking].
/// Drawn in code (no image files), in the theme's accent colour.
class MimiAvatar extends StatefulWidget {
  const MimiAvatar({super.key, this.size = 96, this.talking = false, this.thinking = false});

  final double size;

  /// Mimi is speaking: the mouth moves.
  final bool talking;

  /// Mimi is waiting for an answer: the eyes look up and the antenna star glows.
  final bool thinking;

  @override
  State<MimiAvatar> createState() => _MimiAvatarState();
}

class _MimiAvatarState extends State<MimiAvatar> with SingleTickerProviderStateMixin {
  late final AnimationController _clock = AnimationController(vsync: this, duration: const Duration(seconds: 4));
  bool _still = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.disableAnimationsOf(context);
    if (_still) {
      _clock.stop();
    } else if (!_clock.isAnimating) {
      _clock.repeat();
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: widget.talking ? 'Mimi is talking' : 'Mimi, your study buddy',
      image: true,
      child: SizedBox.square(
        dimension: widget.size,
        child: AnimatedBuilder(
          animation: _clock,
          builder: (context, _) => CustomPaint(
            painter: MimiPainter(
              t: _still ? 0 : _clock.value,
              talking: widget.talking && !_still,
              thinking: widget.thinking,
              color: AppColors.violet,
              dark: AppColors.isDark,
            ),
          ),
        ),
      ),
    );
  }
}

/// Paints Mimi at animation time [t] (0–1, repeating every 4 seconds).
class MimiPainter extends CustomPainter {
  const MimiPainter({
    required this.t,
    required this.talking,
    required this.thinking,
    required this.color,
    required this.dark,
  });

  final double t;
  final bool talking;
  final bool thinking;
  final Color color;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final bob = math.sin(t * 2 * math.pi) * s * 0.025;
    canvas.save();
    canvas.translate(0, bob);

    final center = Offset(s / 2, s * 0.56);
    final r = s * 0.36;
    final hsl = HSLColor.fromColor(color);
    final light = hsl.withLightness((hsl.lightness + 0.16).clamp(0.0, 0.86)).toColor();
    final deep = hsl.withLightness((hsl.lightness - 0.12).clamp(0.12, 1.0)).toColor();

    // Soft shadow on the ground.
    canvas.drawOval(
      Rect.fromCenter(center: Offset(s / 2, s * 0.95 - bob), width: s * 0.52, height: s * 0.07),
      Paint()..color = color.withValues(alpha: dark ? 0.35 : 0.22),
    );

    // Antenna with a star that twinkles (glows while thinking).
    final antennaTop = Offset(s / 2 + s * 0.04, center.dy - r - s * 0.13);
    canvas.drawLine(
      Offset(s / 2, center.dy - r * 0.92),
      antennaTop,
      Paint()
        ..color = deep
        ..strokeWidth = s * 0.025
        ..strokeCap = StrokeCap.round,
    );
    final twinkle = 0.85 + 0.15 * math.sin(t * 4 * math.pi);
    if (thinking) {
      canvas.drawCircle(antennaTop, s * 0.09, Paint()..color = const Color(0xFFFFD25E).withValues(alpha: 0.35));
    }
    _star(canvas, antennaTop, s * 0.06 * twinkle, const Color(0xFFFFC93C));

    // Body: a round, slightly squashed bean with a glossy gradient.
    final body = Rect.fromCenter(center: center, width: r * 2.1, height: r * 1.95);
    canvas.drawOval(
      body,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.35, -0.45),
          radius: 0.95,
          colors: [light, color, deep],
          stops: const [0, 0.55, 1],
        ).createShader(body),
    );
    // Shine across the top.
    canvas.drawOval(
      Rect.fromCenter(center: center.translate(-r * 0.35, -r * 0.55), width: r * 0.7, height: r * 0.32),
      Paint()..color = Colors.white.withValues(alpha: 0.35),
    );

    // Face plate: a lighter oval where the face sits.
    final face = Rect.fromCenter(center: center.translate(0, r * 0.12), width: r * 1.55, height: r * 1.15);
    canvas.drawOval(face, Paint()..color = Colors.white.withValues(alpha: dark ? 0.16 : 0.3));

    // Eyes: big and sparkly; they blink once every 4 seconds and look up while thinking.
    final blink = (t > 0.9 && t < 0.96) ? 0.12 : 1.0;
    final look = thinking ? Offset(r * 0.05, -r * 0.1) : Offset.zero;
    for (final side in const [-1.0, 1.0]) {
      final eye = center.translate(side * r * 0.38, -r * 0.02) + look;
      final eyeRect = Rect.fromCenter(center: eye, width: r * 0.34, height: r * 0.42 * blink);
      canvas.drawOval(eyeRect, Paint()..color = const Color(0xFF2D2A4A));
      if (blink == 1.0) {
        canvas.drawCircle(eye.translate(-r * 0.06, -r * 0.08), r * 0.075, Paint()..color = Colors.white);
        canvas.drawCircle(
          eye.translate(r * 0.07, r * 0.06),
          r * 0.035,
          Paint()..color = Colors.white.withValues(alpha: 0.8),
        );
      }
    }

    // Rosy cheeks.
    for (final side in const [-1.0, 1.0]) {
      canvas.drawOval(
        Rect.fromCenter(center: center.translate(side * r * 0.66, r * 0.28), width: r * 0.3, height: r * 0.17),
        Paint()..color = const Color(0xFFFF8FA3).withValues(alpha: 0.75),
      );
    }

    // Mouth: a small smile; open and moving while talking.
    final mouth = center.translate(0, r * 0.36);
    if (talking) {
      final open = 0.35 + 0.65 * (0.5 + 0.5 * math.sin(t * 2 * math.pi * 14)).abs();
      final rect = Rect.fromCenter(center: mouth, width: r * 0.32, height: r * 0.26 * open);
      canvas.drawOval(rect, Paint()..color = const Color(0xFF5B2A44));
      canvas.drawOval(
        Rect.fromCenter(
          center: rect.bottomCenter.translate(0, -rect.height * 0.25),
          width: r * 0.18,
          height: rect.height * 0.4,
        ),
        Paint()..color = const Color(0xFFFF7A8A),
      );
    } else {
      canvas.drawArc(
        Rect.fromCenter(center: mouth.translate(0, -r * 0.08), width: r * 0.36, height: r * 0.28),
        0.25 * math.pi,
        0.5 * math.pi,
        false,
        Paint()
          ..color = const Color(0xFF2D2A4A)
          ..style = PaintingStyle.stroke
          ..strokeWidth = s * 0.022
          ..strokeCap = StrokeCap.round,
      );
    }

    // Little arms that wave a bit.
    final wave = math.sin(t * 2 * math.pi * 2) * 0.12;
    for (final side in const [-1.0, 1.0]) {
      final shoulder = center.translate(side * r * 1.0, r * 0.25);
      canvas.save();
      canvas.translate(shoulder.dx, shoulder.dy);
      canvas.rotate(side * (0.5 + (side > 0 ? wave : 0)));
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(-r * 0.09, -r * 0.05, r * 0.18, r * 0.38), Radius.circular(r * 0.09)),
        Paint()..color = deep,
      );
      canvas.restore();
    }
    canvas.restore();
  }

  void _star(Canvas canvas, Offset c, double radius, Color color) {
    final path = Path();
    for (var i = 0; i < 10; i++) {
      final a = -math.pi / 2 + i * math.pi / 5;
      final rr = i.isEven ? radius : radius * 0.45;
      final p = c + Offset(math.cos(a) * rr, math.sin(a) * rr);
      i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
    }
    canvas.drawPath(path..close(), Paint()..color = color);
  }

  @override
  bool shouldRepaint(MimiPainter old) =>
      old.t != t || old.talking != talking || old.thinking != thinking || old.color != color || old.dark != dark;
}
