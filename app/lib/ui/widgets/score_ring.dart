import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../analysis/session_analysis.dart';
import '../theme.dart';

Color scoreColor(OcColors c, ScoreStatus? s) => switch (s) {
  ScoreStatus.green => c.good,
  ScoreStatus.amber => c.watch,
  ScoreStatus.red => c.alert,
  null => c.inkMuted,
};

String scoreWord(ScoreStatus? s) => switch (s) {
  ScoreStatus.green => 'Looking good',
  ScoreStatus.amber => 'Worth watching',
  ScoreStatus.red => 'Needs attention',
  null => 'Walk a few steps',
};

ScoreStatus? statusFor(double? score) => score == null
    ? null
    : (score >= 75 ? ScoreStatus.green : (score >= 50 ? ScoreStatus.amber : ScoreStatus.red));

/// Large ring with the 0-100 gait score in the middle.
class ScoreRing extends StatelessWidget {
  final double? score;
  final double size;
  const ScoreRing({super.key, required this.score, this.size = 132});

  @override
  Widget build(BuildContext context) {
    final c = context.oc;
    final st = statusFor(score);
    return Semantics(
      label: score == null ? 'Gait score not ready' : 'Gait score ${score!.round()} of 100',
      child: SizedBox(
        width: size,
        height: size,
        child: CustomPaint(
          painter: _RingPainter((score ?? 0) / 100, scoreColor(c, st), c.surfaceHigh),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  score == null ? '—' : '${score!.round()}',
                  style: (size > 100 ? context.text.displayMedium : context.text.headlineMedium)!
                      .copyWith(fontFeatures: tabular),
                ),
                if (size > 100) Text('GAIT SCORE', style: context.text.labelSmall),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final double v;
  final Color color, track;
  _RingPainter(this.v, this.color, this.track);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width * 0.07;
    final r = Rect.fromLTWH(w / 2, w / 2, size.width - w, size.height - w);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(r, 0, 2 * math.pi, false, p..color = track);
    if (v > 0) {
      canvas.drawArc(r, -math.pi / 2, 2 * math.pi * v.clamp(0, 1), false, p..color = color);
    }
  }

  @override
  bool shouldRepaint(_RingPainter o) => o.v != v || o.color != color;
}

/// Small coloured dot + word.
class StatusPill extends StatelessWidget {
  final ScoreStatus? status;
  const StatusPill(this.status, {super.key});
  @override
  Widget build(BuildContext context) {
    final col = scoreColor(context.oc, status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: col.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(color: col, shape: BoxShape.circle)),
          const SizedBox(width: 6),
          Text(scoreWord(status), style: context.text.labelMedium!.copyWith(color: col)),
        ],
      ),
    );
  }
}
