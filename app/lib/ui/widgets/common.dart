import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';

import '../../analysis/live_analyzer.dart';
import '../../analysis/quality.dart';
import '../theme.dart';

class OcCard extends StatelessWidget {
  final Widget child;
  final EdgeInsets padding;
  const OcCard({super.key, required this.child, this.padding = const EdgeInsets.all(20)});

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(padding: padding, child: child),
  );
}

class SectionLabel extends StatelessWidget {
  final String text;
  const SectionLabel(this.text, {super.key});
  @override
  Widget build(BuildContext context) =>
      Text(text.toUpperCase(), style: context.text.labelSmall);
}

/// Large number + unit + caption.
class MetricTile extends StatelessWidget {
  final String label;
  final String value;
  final String? unit;
  final String? caption;
  const MetricTile({
    super.key,
    required this.label,
    required this.value,
    this.unit,
    this.caption,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SectionLabel(label),
            const SizedBox(height: 6),
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: value,
                    style: context.text.headlineMedium!.copyWith(fontFeatures: tabular),
                  ),
                  if (unit != null)
                    TextSpan(text: ' $unit', style: context.text.bodySmall),
                ],
              ),
              maxLines: 1,
            ),
            if (caption != null) ...[
              const SizedBox(height: 2),
              Text(caption!, style: context.text.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
            ],
          ],
        ),
      ),
    );
  }
}

Color qualityColor(OcColors c, QualityLevel l) => switch (l) {
  QualityLevel.good => c.good,
  QualityLevel.fair => c.watch,
  QualityLevel.poor => c.alert,
  QualityLevel.noData => c.inkMuted,
};

/// Dot + short label; tap for details.
class QualityBadge extends StatelessWidget {
  final DataQuality q;
  final bool connected;
  const QualityBadge({super.key, required this.q, required this.connected});

  @override
  Widget build(BuildContext context) {
    final c = context.oc;
    final level = connected ? q.level : QualityLevel.noData;
    final text = !connected
        ? 'No signal'
        : switch (q.level) {
            QualityLevel.good => 'Signal good',
            QualityLevel.fair => 'Signal fair',
            QualityLevel.poor => 'Signal poor',
            QualityLevel.noData => 'No signal',
          };
    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: () => showModalBottomSheet<void>(
        context: context,
        backgroundColor: c.surface,
        builder: (_) => _QualitySheet(q: q, connected: connected),
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: c.line),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: qualityColor(c, level), shape: BoxShape.circle),
            ),
            const SizedBox(width: 8),
            Text(text, style: context.text.labelMedium),
          ],
        ),
      ),
    );
  }
}

class _QualitySheet extends StatelessWidget {
  final DataQuality q;
  final bool connected;
  const _QualitySheet({required this.q, required this.connected});

  @override
  Widget build(BuildContext context) {
    Widget row(String k, String v) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(child: Text(k, style: context.text.bodyMedium)),
          Text(v, style: context.text.titleSmall!.copyWith(fontFeatures: tabular)),
        ],
      ),
    );
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Data quality', style: context.text.headlineSmall),
            const SizedBox(height: 12),
            row('Receiving data', connected ? 'Yes' : 'No'),
            row('Sample rate', '${q.sampleHz.toStringAsFixed(0)} Hz (target 50)'),
            row('Uploads lost', '${q.packetLossPct.toStringAsFixed(1)} %'),
            row('Samples dropped on device', '${q.droppedSamples}'),
            row('Pressure sensor maxed out', '${q.saturationPct.toStringAsFixed(1)} %'),
            row('Thigh sensor', q.thighOk ? 'OK' : 'Not responding'),
            row('Shank sensor', q.shankOk ? 'OK' : 'Not responding'),
            if (q.issues.isNotEmpty) ...[
              const SizedBox(height: 12),
              for (final i in q.issues)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text('• $i', style: context.text.bodyMedium),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Stacked heel / ball / toe share bar.
class LoadBar extends StatelessWidget {
  final List<double> shares; // % of load, sums to ~100
  const LoadBar({super.key, required this.shares});

  @override
  Widget build(BuildContext context) {
    final c = context.oc;
    final colors = [c.ink, c.inkSoft, c.alert];
    final names = ['Heel', 'Ball', 'Toe'];
    final total = shares.fold(0.0, (a, b) => a + b);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: SizedBox(
            height: 10,
            child: total <= 0
                ? ColoredBox(color: c.surfaceHigh)
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var k = 0; k < 3; k++)
                        if (shares[k] > 0)
                          Expanded(
                            flex: (shares[k] * 10).round().clamp(1, 1000),
                            child: ColoredBox(color: colors[k]),
                          ),
                    ],
                  ),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            for (var k = 0; k < 3; k++)
              Expanded(
                child: Row(
                  children: [
                    Container(width: 8, height: 8, decoration: BoxDecoration(color: colors[k], shape: BoxShape.circle)),
                    const SizedBox(width: 6),
                    Text(
                      '${names[k]} ${shares[k].round()}%',
                      style: context.text.labelMedium!.copyWith(fontFeatures: tabular),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// Plain-language alert strip.
class AlertStrip extends StatelessWidget {
  final String text;
  final Color color;
  final IconData icon;
  const AlertStrip({super.key, required this.text, required this.color, this.icon = Icons.info_outline});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: color.withValues(alpha: 0.5)),
    ),
    child: Row(
      children: [
        Icon(icon, color: color, size: 20),
        const SizedBox(width: 12),
        Expanded(child: Text(text, style: context.text.bodyLarge!.copyWith(fontSize: 15))),
      ],
    ),
  );
}

/// Last seconds of knee angle as a thin line.
class KneeTrace extends StatelessWidget {
  final List<ProcessedSample> samples;
  const KneeTrace({super.key, required this.samples});

  @override
  Widget build(BuildContext context) {
    final c = context.oc;
    if (samples.length < 2) {
      return SizedBox(
        height: 120,
        child: Center(child: Text('Waiting for movement…', style: context.text.bodySmall)),
      );
    }
    final t0 = samples.last.t - 10;
    final spots = <FlSpot>[
      for (var i = 0; i < samples.length; i += 2)
        if (samples[i].t >= t0) FlSpot(samples[i].t - t0, samples[i].knee.clamp(-10, 140)),
    ];
    return SizedBox(
      height: 120,
      child: LineChart(
        LineChartData(
          minX: 0,
          maxX: 10,
          minY: -5,
          maxY: 80,
          clipData: const FlClipData.all(),
          lineTouchData: const LineTouchData(enabled: false),
          titlesData: FlTitlesData(
            topTitles: const AxisTitles(),
            bottomTitles: const AxisTitles(),
            rightTitles: const AxisTitles(),
            leftTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 28,
                interval: 30,
                getTitlesWidget: (v, m) => Text('${v.round()}°', style: context.text.bodySmall),
              ),
            ),
          ),
          gridData: FlGridData(
            drawVerticalLine: false,
            horizontalInterval: 30,
            getDrawingHorizontalLine: (_) => FlLine(color: c.line, strokeWidth: 0.5),
          ),
          borderData: FlBorderData(show: false),
          lineBarsData: [
            LineChartBarData(
              spots: spots,
              isCurved: false,
              color: c.ink,
              barWidth: 2,
              dotData: const FlDotData(show: false),
            ),
          ],
        ),
        duration: Duration.zero,
      ),
    );
  }
}
