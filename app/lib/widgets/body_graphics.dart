import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';

/// Footprint with heel / ball / toe intensity (0..1 each).
class Footprint extends StatelessWidget {
  final double heel, ball, toe;
  const Footprint({super.key, required this.heel, required this.ball, required this.toe});
  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Footprint pressure map',
        child: CustomPaint(painter: _FootPainter(heel, ball, toe), size: const Size(110, 220)),
      );
}

class _FootPainter extends CustomPainter {
  final double heel, ball, toe;
  _FootPainter(this.heel, this.ball, this.toe);

  @override
  void paint(Canvas canvas, Size s) {
    final w = s.width, h = s.height;
    // Sole outline (right foot, toes up).
    final sole = Path()
      ..moveTo(w * 0.50, h * 0.10)
      ..cubicTo(w * 0.82, h * 0.10, w * 0.95, h * 0.28, w * 0.90, h * 0.45)
      ..cubicTo(w * 0.86, h * 0.58, w * 0.74, h * 0.66, w * 0.76, h * 0.80)
      ..cubicTo(w * 0.78, h * 0.95, w * 0.62, h * 1.0, w * 0.48, h * 0.99)
      ..cubicTo(w * 0.30, h * 0.98, w * 0.22, h * 0.90, w * 0.25, h * 0.76)
      ..cubicTo(w * 0.28, h * 0.62, w * 0.18, h * 0.52, w * 0.15, h * 0.40)
      ..cubicTo(w * 0.12, h * 0.22, w * 0.28, h * 0.10, w * 0.50, h * 0.10)
      ..close();
    canvas.drawPath(sole, Paint()..color = OcColors.surface);
    canvas.drawPath(
      sole,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = OcColors.line,
    );
    // Toes.
    final toes = [
      (0.30, 0.055, 0.055),
      (0.44, 0.035, 0.050),
      (0.57, 0.035, 0.045),
      (0.69, 0.045, 0.040),
      (0.79, 0.065, 0.034),
    ];
    for (final (x, y, r) in toes) {
      canvas.drawCircle(Offset(w * x, h * y + h * 0.02), w * r * 1.6, Paint()..color = OcColors.surface);
    }

    void zone(Offset c, double r, double v) {
      final a = v.clamp(0.0, 1.0);
      final paint = Paint()
        ..shader = RadialGradient(colors: [
          Color.lerp(OcColors.cardDeep, OcColors.ink, a)!.withValues(alpha: 0.25 + 0.75 * a),
          OcColors.cardDeep.withValues(alpha: 0),
        ]).createShader(Rect.fromCircle(center: c, radius: r));
      canvas.drawCircle(c, r, paint);
    }

    zone(Offset(w * 0.45, h * 0.12), w * 0.30, toe);
    zone(Offset(w * 0.55, h * 0.33), w * 0.40, ball);
    zone(Offset(w * 0.50, h * 0.86), w * 0.36, heel);
  }

  @override
  bool shouldRepaint(covariant _FootPainter o) => o.heel != heel || o.ball != ball || o.toe != toe;
}

/// Side view of the leg: thigh fixed, shank rotates by the knee angle.
class LegDiagram extends StatelessWidget {
  final double kneeAngle;
  const LegDiagram({super.key, required this.kneeAngle});
  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Leg diagram, knee bent ${kneeAngle.round()} degrees',
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: kneeAngle),
          duration: const Duration(milliseconds: 180),
          builder: (context, v, _) => CustomPaint(painter: _LegPainter(v), size: const Size(130, 210)),
        ),
      );
}

class _LegPainter extends CustomPainter {
  final double angle;
  _LegPainter(this.angle);

  @override
  void paint(Canvas canvas, Size s) {
    final hip = Offset(s.width * 0.42, s.height * 0.06);
    final segLen = s.height * 0.42;
    final knee = hip + Offset(0, segLen);
    final a = angle.clamp(-5, 140) * math.pi / 180;
    // Knee flexion moves the shank backwards (to the left in this view).
    final ankle = knee + Offset(-math.sin(a) * segLen, math.cos(a) * segLen);

    final bone = Paint()
      ..color = OcColors.ink
      ..strokeWidth = 14
      ..strokeCap = StrokeCap.round;
    final soft = Paint()
      ..color = OcColors.cardDeep
      ..strokeWidth = 30
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(hip, knee, soft);
    canvas.drawLine(knee, ankle, soft);
    canvas.drawLine(hip, knee, bone);
    canvas.drawLine(knee, ankle, bone..color = OcColors.ink.withValues(alpha: 0.85));

    // Foot.
    final footDir = Offset(math.cos(a), math.sin(a));
    canvas.drawLine(ankle, ankle + footDir * 30, Paint()
      ..color = OcColors.ink
      ..strokeWidth = 10
      ..strokeCap = StrokeCap.round);

    // Angle arc at the knee.
    final arc = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = OcColors.watch;
    canvas.drawArc(Rect.fromCircle(center: knee, radius: 30), math.pi / 2, a, false, arc);
    canvas.drawCircle(knee, 9, Paint()..color = OcColors.background);
    canvas.drawCircle(knee, 5, Paint()..color = OcColors.ink);
  }

  @override
  bool shouldRepaint(covariant _LegPainter o) => o.angle != angle;
}

/// The app's knee mark (also used for the launcher icon design).
class KneeMark extends StatelessWidget {
  final double size;
  final Color color;
  const KneeMark({super.key, this.size = 40, this.color = OcColors.ink});
  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _KneeMarkPainter(color));
}

class _KneeMarkPainter extends CustomPainter {
  final Color color;
  _KneeMarkPainter(this.color);
  @override
  void paint(Canvas canvas, Size s) {
    // A bent leg in profile: thigh, knee joint, shank and foot.
    final p = Paint()
      ..color = color
      ..strokeWidth = s.width * 0.14
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    final hip = Offset(s.width * 0.26, s.height * 0.12);
    final knee = Offset(s.width * 0.64, s.height * 0.44);
    final ankle = Offset(s.width * 0.40, s.height * 0.80);
    final toe = Offset(s.width * 0.76, s.height * 0.86);
    canvas.drawPath(
      Path()
        ..moveTo(hip.dx, hip.dy)
        ..lineTo(knee.dx, knee.dy)
        ..lineTo(ankle.dx, ankle.dy)
        ..lineTo(toe.dx, toe.dy),
      p,
    );
    canvas.drawCircle(knee, s.width * 0.13, Paint()..color = color);
    canvas.drawCircle(knee, s.width * 0.055, Paint()..color = OcColors.background);
  }

  @override
  bool shouldRepaint(covariant _KneeMarkPainter o) => o.color != color;
}
