import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// Right-foot sole outline with heel / ball / toe glowing by load (% BW)
/// and the centre of pressure as a dot.
class FootHeatmap extends StatelessWidget {
  final List<double> pct; // heel, ball, toe
  final bool showCop;
  final bool showLabels;

  /// Optional CoP trajectory as [heel, ball, toe] load triples (drawn as a line).
  final List<List<double>>? copPath;
  const FootHeatmap({
    super.key,
    required this.pct,
    this.showCop = true,
    this.showLabels = true,
    this.copPath,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.oc;
    return Semantics(
      label:
          'Foot pressure. Heel ${pct[0].round()} percent, ball ${pct[1].round()} percent, toe ${pct[2].round()} percent of body weight.',
      child: AspectRatio(
        aspectRatio: (showLabels ? 140 : 100) / 240,
        child: CustomPaint(
          painter: _FootPainter(pct, c, showCop, showLabels, context.text.labelSmall!, copPath),
        ),
      ),
    );
  }
}

class _FootPainter extends CustomPainter {
  final List<double> pct;
  final OcColors c;
  final bool showCop, showLabels;
  final TextStyle labelStyle;
  final List<List<double>>? copPath;
  _FootPainter(this.pct, this.c, this.showCop, this.showLabels, this.labelStyle, this.copPath);

  static Offset? _cop(List<double> p) {
    final total = p[0] + p[1] + p[2];
    if (total <= 0) return null;
    var o = Offset.zero;
    for (var k = 0; k < 3; k++) {
      o += zones[k] * (p[k] / total);
    }
    return o;
  }

  // Zone centres in the 100 x 240 design box.
  static const zones = [Offset(50, 206), Offset(31, 70), Offset(34, 24)];
  static const radii = [30.0, 30.0, 18.0];

  Path _outline() => Path()
    ..moveTo(50, 236)
    ..cubicTo(34, 236, 24, 226, 23, 206)
    ..cubicTo(22, 186, 28, 168, 30, 150)
    ..cubicTo(32, 132, 26, 114, 20, 96)
    ..cubicTo(15, 82, 13, 66, 14, 50)
    ..cubicTo(15, 30, 20, 12, 32, 8)
    ..cubicTo(42, 5, 50, 10, 52, 22)
    ..cubicTo(55, 15, 61, 13, 66, 17)
    ..cubicTo(70, 19, 73, 23, 74, 28)
    ..cubicTo(79, 28, 84, 34, 85, 42)
    ..cubicTo(87, 60, 85, 90, 81, 120)
    ..cubicTo(78, 150, 80, 180, 78, 206)
    ..cubicTo(76, 226, 66, 236, 50, 236)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    final sy = size.height / 240, sx = sy;
    canvas.save();
    canvas.scale(sx, sy);
    final foot = _outline();
    canvas.drawPath(foot, Paint()..color = c.surfaceHigh);
    canvas.save();
    canvas.clipPath(foot);
    for (var k = 0; k < 3; k++) {
      final col = c.heat(pct[k]);
      final strength = (pct[k] / 50).clamp(0.15, 1.0);
      canvas.drawCircle(
        zones[k],
        radii[k] * (0.8 + 0.5 * strength),
        Paint()
          ..shader = ui.Gradient.radial(
            zones[k],
            radii[k] * (0.8 + 0.5 * strength),
            [col.withValues(alpha: 0.95), col.withValues(alpha: 0.0)],
          ),
      );
    }
    canvas.restore();
    canvas.drawPath(
      foot,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = c.inkSoft.withValues(alpha: 0.6),
    );

    final path = copPath;
    if (path != null && path.length > 1) {
      final pts = path.map(_cop).whereType<Offset>().toList();
      final line = Path()..moveTo(pts.first.dx, pts.first.dy);
      for (final p in pts.skip(1)) {
        line.lineTo(p.dx, p.dy);
      }
      canvas.drawPath(
        line,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeCap = StrokeCap.round
          ..color = c.ink,
      );
      canvas.drawCircle(pts.first, 3, Paint()..color = c.good);
      canvas.drawCircle(pts.last, 3, Paint()..color = c.alert);
    }
    final total = pct[0] + pct[1] + pct[2];
    if (showCop && total > 5) {
      var p = Offset.zero;
      for (var k = 0; k < 3; k++) {
        p += zones[k] * (pct[k] / total);
      }
      canvas.drawCircle(p, 5.5, Paint()..color = c.bg);
      canvas.drawCircle(p, 3.5, Paint()..color = c.ink);
    }
    canvas.restore();

    if (showLabels) {
      for (var k = 0; k < 3; k++) {
        final tp = TextPainter(
          text: TextSpan(
            text: '${pct[k].round()}%',
            style: labelStyle.copyWith(
              color: c.ink,
              fontFeatures: tabular,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        final y = zones[k].dy * sy - tp.height / 2;
        tp.paint(canvas, Offset(90 * sx, y));
      }
    }
  }

  @override
  bool shouldRepaint(_FootPainter o) => o.pct != pct || o.c != c;
}
