import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// Semi-circular knee flexion gauge, 0-140 deg, with the normal swing band.
class KneeGauge extends StatelessWidget {
  final double angle;
  final bool estimate;
  final double? peak; // optional recent peak marker
  const KneeGauge({super.key, required this.angle, this.estimate = false, this.peak});

  static const maxDeg = 140.0;

  @override
  Widget build(BuildContext context) {
    final c = context.oc;
    final a = angle.clamp(0.0, maxDeg);
    return Semantics(
      label: 'Knee bend ${a.round()} degrees${estimate ? ', estimate' : ''}',
      child: AspectRatio(
        aspectRatio: 1.25,
        child: Stack(
          alignment: Alignment.bottomCenter,
          children: [
            Positioned.fill(
              child: CustomPaint(painter: _GaugePainter(a, peak, c)),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${a.round()}°',
                    style: context.text.displayMedium!.copyWith(fontFeatures: tabular),
                  ),
                  Text(
                    estimate ? 'KNEE BEND · ESTIMATE' : 'KNEE BEND',
                    style: context.text.labelSmall,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GaugePainter extends CustomPainter {
  final double angle;
  final double? peak;
  final OcColors c;
  _GaugePainter(this.angle, this.peak, this.c);

  @override
  void paint(Canvas canvas, Size size) {
    final r = math.min(size.width / 2, size.height * 0.8) - 8;
    final center = Offset(size.width / 2, r + 8);
    final rect = Rect.fromCircle(center: center, radius: r);
    double sweep(double deg) => math.pi * (deg / KneeGauge.maxDeg);

    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 10
      ..strokeCap = StrokeCap.round
      ..color = c.surfaceHigh;
    canvas.drawArc(rect, math.pi, math.pi, false, track);

    // normal peak swing flexion band 60-70 deg
    canvas.drawArc(
      rect.deflate(-9),
      math.pi + sweep(60),
      sweep(10),
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = c.good,
    );

    canvas.drawArc(
      rect,
      math.pi,
      sweep(angle),
      false,
      track..color = c.ink,
    );

    if (peak != null && peak! > 0) {
      final t = math.pi + sweep(peak!.clamp(0, KneeGauge.maxDeg));
      final p1 = center + Offset(math.cos(t), math.sin(t)) * (r - 9);
      final p2 = center + Offset(math.cos(t), math.sin(t)) * (r + 9);
      canvas.drawLine(
        p1,
        p2,
        Paint()
          ..strokeWidth = 2
          ..color = c.inkSoft,
      );
    }
  }

  @override
  bool shouldRepaint(_GaugePainter o) =>
      o.angle != angle || o.peak != peak || o.c != c;
}
