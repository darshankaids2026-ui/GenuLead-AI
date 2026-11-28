import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';

/// Tiny line for live values (no axes).
class Sparkline extends StatelessWidget {
  final List<double> values;
  final Color color;
  final double? minY, maxY;
  const Sparkline(this.values, {super.key, this.color = OcColors.ink, this.minY, this.maxY});

  @override
  Widget build(BuildContext context) {
    if (values.length < 2) {
      return const Center(child: Text('–', style: TextStyle(color: OcColors.inkSoft)));
    }
    final lo = minY ?? values.reduce(math.min);
    final hi = maxY ?? values.reduce(math.max);
    return LineChart(
      LineChartData(
        minY: lo,
        maxY: hi <= lo ? lo + 1 : hi,
        lineTouchData: const LineTouchData(enabled: false),
        titlesData: const FlTitlesData(show: false),
        gridData: const FlGridData(show: false),
        borderData: FlBorderData(show: false),
        lineBarsData: [
          LineChartBarData(
            spots: [for (var i = 0; i < values.length; i++) FlSpot(i.toDouble(), values[i])],
            isCurved: true,
            curveSmoothness: 0.2,
            color: color,
            barWidth: 1.6,
            dotData: const FlDotData(show: false),
            belowBarData: BarAreaData(
              show: true,
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [color.withValues(alpha: 0.12), color.withValues(alpha: 0)],
              ),
            ),
          ),
        ],
      ),
      duration: Duration.zero,
    );
  }
}

/// Mon–Sun bars, hatched light bars with today's bar solid dark (reference style).
class WeekBars extends StatelessWidget {
  final List<String> labels;
  final List<double?> values;
  final int highlight;
  const WeekBars({super.key, required this.labels, required this.values, required this.highlight});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final maxV = values.whereType<double>().fold<double>(0, math.max);
    return Column(children: [
      Expanded(
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          for (var i = 0; i < values.length; i++)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: LayoutBuilder(builder: (context, c) {
                  final v = values[i];
                  final frac = v == null || maxV <= 0 ? 0.06 : math.max(0.06, v / maxV);
                  return Align(
                    alignment: Alignment.bottomCenter,
                    child: Semantics(
                      label: '${labels[i]}: ${v == null ? 'no data' : v.round()}',
                      child: SizedBox(
                        height: c.maxHeight * frac,
                        width: double.infinity,
                        child: CustomPaint(
                          painter: _HatchBar(
                            solid: i == highlight,
                            empty: v == null,
                          ),
                        ),
                      ),
                    ),
                  );
                }),
              ),
            ),
        ]),
      ),
      const SizedBox(height: 8),
      Row(children: [
        for (var i = 0; i < labels.length; i++)
          Expanded(
            child: Text(
              labels[i],
              textAlign: TextAlign.center,
              style: t.labelSmall?.copyWith(
                color: i == highlight ? OcColors.ink : OcColors.inkSoft,
                fontWeight: i == highlight ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
      ]),
    ]);
  }
}

class _HatchBar extends CustomPainter {
  final bool solid;
  final bool empty;
  _HatchBar({required this.solid, required this.empty});

  @override
  void paint(Canvas canvas, Size size) {
    final r = RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(10));
    if (solid) {
      canvas.drawRRect(r, Paint()..color = OcColors.ink);
      return;
    }
    canvas.drawRRect(r, Paint()..color = empty ? OcColors.cardDeep.withValues(alpha: 0.6) : OcColors.surface);
    if (empty) return;
    canvas.save();
    canvas.clipRRect(r);
    final p = Paint()
      ..color = OcColors.line
      ..strokeWidth = 1.4;
    for (var x = -size.height; x < size.width + size.height; x += 6) {
      canvas.drawLine(Offset(x, size.height), Offset(x + size.height, 0), p);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _HatchBar old) => old.solid != solid || old.empty != empty;
}

/// Smooth trend curve with a soft fill and a dot on the last value.
class TrendCurve extends StatelessWidget {
  final List<double?> values;
  final List<String> labels;
  final String unit;
  const TrendCurve({super.key, required this.values, required this.labels, this.unit = ''});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final pts = <FlSpot>[
      for (var i = 0; i < values.length; i++)
        if (values[i] != null) FlSpot(i.toDouble(), values[i]!),
    ];
    if (pts.length < 2) {
      return Center(child: Text('Not enough days with data yet', style: t.bodySmall));
    }
    final ys = pts.map((p) => p.y);
    final lo = ys.reduce(math.min), hi = ys.reduce(math.max);
    final pad = math.max(4.0, (hi - lo) * 0.25);
    return LineChart(
      LineChartData(
        minX: 0,
        maxX: (values.length - 1).toDouble(),
        minY: math.max(0, lo - pad),
        maxY: hi + pad,
        gridData: const FlGridData(show: false),
        borderData: FlBorderData(show: false),
        lineTouchData: LineTouchData(
          touchTooltipData: LineTouchTooltipData(
            getTooltipColor: (_) => OcColors.ink,
            getTooltipItems: (spots) => [
              for (final s in spots)
                LineTooltipItem('${s.y.round()}$unit',
                    const TextStyle(color: OcColors.background, fontFamily: sans, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
        titlesData: FlTitlesData(
          leftTitles: const AxisTitles(),
          rightTitles: const AxisTitles(),
          topTitles: const AxisTitles(),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 22,
              interval: 1,
              getTitlesWidget: (v, meta) {
                final i = v.round();
                if (i < 0 || i >= labels.length || (v - i).abs() > 0.01) return const SizedBox.shrink();
                return SideTitleWidget(meta: meta, child: Text(labels[i], style: t.labelSmall));
              },
            ),
          ),
        ),
        lineBarsData: [
          LineChartBarData(
            spots: pts,
            isCurved: true,
            preventCurveOverShooting: true,
            color: OcColors.ink,
            barWidth: 2,
            dotData: FlDotData(
              show: true,
              checkToShowDot: (s, _) => s == pts.last,
              getDotPainter: (_, _, _, _) => FlDotCirclePainter(radius: 5, color: OcColors.ink, strokeWidth: 0),
            ),
            belowBarData: BarAreaData(
              show: true,
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [OcColors.ink.withValues(alpha: 0.10), OcColors.ink.withValues(alpha: 0)],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A labelled line series for [TimeChart].
class Series {
  final String name;
  final List<FlSpot> spots;
  final Color color;
  final bool dashed;
  final bool fill;
  const Series(this.name, this.spots, this.color, {this.dashed = false, this.fill = false});
}

/// Time-based line chart (x = minutes or seconds), subtle fills, light grid.
class TimeChart extends StatelessWidget {
  final List<Series> series;
  final String Function(double x) xLabel;
  final double? minY, maxY, minX, maxX;
  final double? xInterval;
  final String unit;
  final List<BetweenBarsData> bands;
  final List<LineChartBarData> extraBars;
  const TimeChart({
    super.key,
    required this.series,
    required this.xLabel,
    this.minY,
    this.maxY,
    this.minX,
    this.maxX,
    this.xInterval,
    this.unit = '',
    this.bands = const [],
    this.extraBars = const [],
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final all = series.expand((s) => s.spots).toList();
    if (all.length < 2) {
      return Center(child: Text('No readings in this range', style: t.bodySmall));
    }
    final x0 = minX ?? all.map((s) => s.x).reduce(math.min);
    final x1 = maxX ?? all.map((s) => s.x).reduce(math.max);
    final span = (x1 - x0).abs() < 1e-9 ? 1.0 : x1 - x0;
    return LineChart(
      LineChartData(
        minX: x0,
        maxX: x0 + span,
        minY: minY,
        maxY: maxY,
        clipData: const FlClipData.all(),
        gridData: FlGridData(
          show: true,
          drawVerticalLine: false,
          getDrawingHorizontalLine: (_) => const FlLine(color: OcColors.line, strokeWidth: 0.6, dashArray: [3, 4]),
        ),
        borderData: FlBorderData(show: false),
        lineTouchData: LineTouchData(
          touchTooltipData: LineTouchTooltipData(
            getTooltipColor: (_) => OcColors.ink,
            fitInsideHorizontally: true,
            fitInsideVertically: true,
            getTooltipItems: (spots) => [
              for (final s in spots)
                s.barIndex < series.length
                    ? LineTooltipItem(
                        '${series[s.barIndex].name} ${s.y.toStringAsFixed(0)}$unit',
                        const TextStyle(color: OcColors.background, fontFamily: sans, fontSize: 12),
                      )
                    : null,
            ],
          ),
        ),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(),
          rightTitles: const AxisTitles(),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 36,
              getTitlesWidget: (v, meta) {
                // Skip the odd min/max values fl_chart adds at the edges.
                final step = meta.appliedInterval;
                final r = (v / step) - (v / step).roundToDouble();
                if (r.abs() > 1e-6) return const SizedBox.shrink();
                return SideTitleWidget(meta: meta, child: Text(meta.formattedValue, style: t.labelSmall));
              },
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 22,
              interval: xInterval ?? span / 4,
              getTitlesWidget: (v, meta) {
                if (v == meta.min || v == meta.max) {
                  // keep edge labels but avoid overflow on the right
                  if (v == meta.max) return const SizedBox.shrink();
                }
                return SideTitleWidget(meta: meta, child: Text(xLabel(v), style: t.labelSmall));
              },
            ),
          ),
        ),
        betweenBarsData: bands,
        lineBarsData: [
          for (final s in series)
            LineChartBarData(
              spots: s.spots,
              isCurved: true,
              preventCurveOverShooting: true,
              curveSmoothness: 0.15,
              color: s.color,
              barWidth: s.dashed ? 1.4 : 2,
              dashArray: s.dashed ? [5, 4] : null,
              dotData: const FlDotData(show: false),
              belowBarData: BarAreaData(
                show: s.fill,
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [s.color.withValues(alpha: 0.14), s.color.withValues(alpha: 0)],
                ),
              ),
            ),
          ...extraBars,
        ],
      ),
      duration: Duration.zero,
    );
  }
}

class Legend extends StatelessWidget {
  final List<(String, Color)> items;
  const Legend(this.items, {super.key});
  @override
  Widget build(BuildContext context) => Wrap(spacing: 14, runSpacing: 6, children: [
        for (final (name, color) in items)
          Row(mainAxisSize: MainAxisSize.min, children: [
            Container(width: 10, height: 10, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3))),
            const SizedBox(width: 6),
            Text(name, style: Theme.of(context).textTheme.labelMedium),
          ]),
      ]);
}
