import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../analysis/constants.dart';
import '../../analysis/reference_ranges.dart';
import '../../analysis/session_analysis.dart';
import '../../data/export.dart';
import '../../data/session_models.dart';
import '../../state/providers.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/foot_heatmap.dart';
import '../widgets/score_ring.dart';
import 'advice_screen.dart';

class SessionDetailScreen extends ConsumerStatefulWidget {
  final String sessionId;
  const SessionDetailScreen({super.key, required this.sessionId});
  @override
  ConsumerState<SessionDetailScreen> createState() => _SessionDetailScreenState();
}

class _SessionDetailScreenState extends ConsumerState<SessionDetailScreen> {
  bool _busy = false;
  String? _baselineId;

  @override
  Widget build(BuildContext context) {
    final all = ref.watch(sessionsProvider).value ?? const <SessionRecord>[];
    final r = all.where((s) => s.id == widget.sessionId).firstOrNull;
    final doctor = ref.watch(settingsProvider).role == AppRole.doctor;
    if (r == null) return const Scaffold(body: Center(child: Text('Session not found')));
    final t = r.startedAt;
    return Scaffold(
      appBar: AppBar(
        title: Text(r.type.title),
        actions: [
          IconButton(
            tooltip: 'Delete session',
            icon: const Icon(Icons.delete_outline),
            onPressed: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  backgroundColor: ctx.oc.surface,
                  title: const Text('Delete this session?'),
                  content: const Text('It is removed from this phone. Cloud copies stay in Supabase.'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                    TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
                  ],
                ),
              );
              if (ok == true) {
                await ref.read(sessionsProvider.notifier).remove(r.id);
                if (context.mounted) Navigator.pop(context);
              }
            },
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        children: [
          Text(
            '${t.day}/${t.month}/${t.year} · ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}'
            ' · ${r.duration.inMinutes} min ${r.duration.inSeconds % 60} s${r.isDemo ? ' · demo data' : ''}'
            '${r.synced ? ' · synced' : ''}',
            style: context.text.bodySmall,
          ),
          const SizedBox(height: 12),
          _Header(r: r),
          const SizedBox(height: 12),
          if (r.test != null) ...[_TestCard(r: r), const SizedBox(height: 12)],
          if (doctor) ..._doctor(context, r, all) else ..._user(context, r),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _busy
                ? null
                : () async {
                    setState(() => _busy = true);
                    await requestAdvice(ref, r);
                    if (mounted) setState(() => _busy = false);
                  },
            icon: const Icon(Icons.auto_awesome_outlined),
            label: Text(_busy ? 'Asking…' : (r.advice == null ? 'Get AI advice' : 'Refresh AI advice')),
          ),
          if (r.advice != null) ...[const SizedBox(height: 16), AdviceView(advice: r.advice!)],
          const SizedBox(height: 16),
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () {
                  final p = ref.read(prefsProvider);
                  sharePdf(r,
                      patientName: p.getString('patient_name') ?? 'Not set',
                      patientInfo: p.getString('patient_info'));
                },
                icon: const Icon(Icons.picture_as_pdf_outlined),
                label: const Text('PDF report'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => shareCsv(r, ref.read(sessionRepoProvider)),
                icon: const Icon(Icons.table_chart_outlined),
                label: const Text('CSV data'),
              ),
            ),
          ]),
        ],
      ),
    );
  }

  List<Widget> _user(BuildContext context, SessionRecord r) {
    final m = r.metrics;
    final knee = m['knee'] as Map? ?? const {};
    String n(dynamic v, [int d = 0]) => v == null ? '—' : (v as num).toStringAsFixed(d);
    return [
      Row(children: [
        Expanded(child: MetricTile(label: 'Steps', value: '${r.steps}')),
        const SizedBox(width: 12),
        Expanded(child: MetricTile(label: 'Cadence', value: n(m['cadence_spm']), unit: 'steps/min')),
      ]),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(child: MetricTile(label: 'Knee bend', value: n(knee['peak_swing_flexion_deg']), unit: '°', caption: 'when swinging')),
        const SizedBox(width: 12),
        Expanded(child: MetricTile(label: 'Speed', value: n(m['speed_mps_est'], 1), unit: 'm/s', caption: 'estimate')),
      ]),
      const SizedBox(height: 12),
      if (r.flags.isNotEmpty)
        OcCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const SectionLabel('Things to notice'),
            const SizedBox(height: 10),
            for (final f in r.flags)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Icon(Icons.circle, size: 10, color: _sev(context, f.severity)),
                  const SizedBox(width: 10),
                  Expanded(child: Text(f.userText, style: context.text.bodyLarge)),
                ]),
              ),
          ]),
        )
      else
        AlertStrip(text: 'Nothing unusual stood out in this session.', color: context.oc.good, icon: Icons.check_circle_outline),
    ];
  }

  List<Widget> _doctor(BuildContext context, SessionRecord r, List<SessionRecord> all) {
    final c = context.oc;
    final curves = r.curves;
    final earlier = all.where((s) => s.id != r.id && s.startedAt.isBefore(r.startedAt) && s.type == r.type).toList();
    final baseline = earlier.where((s) => s.id == _baselineId).firstOrNull ??
        (earlier.isEmpty ? null : earlier.last); // oldest = baseline by default
    return [
      // Flags
      OcCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const SectionLabel('Clinical flags'),
          const SizedBox(height: 10),
          if (r.flags.isEmpty) Text('No flags.', style: context.text.bodyMedium),
          for (final f in r.flags)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Container(
                  margin: const EdgeInsets.only(top: 2, right: 10),
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: _sev(context, f.severity).withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(f.severity.name.toUpperCase(),
                      style: context.text.labelSmall!.copyWith(color: _sev(context, f.severity))),
                ),
                Expanded(child: Text(f.clinicalText, style: context.text.bodyMedium!.copyWith(color: c.ink))),
              ]),
            ),
        ]),
      ),
      const SizedBox(height: 12),
      if (curves != null) ...[
        OcCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SectionLabel('Knee flexion · gait cycle · mean ± SD (n=${curves.strides})'),
            const SizedBox(height: 12),
            SizedBox(height: 180, child: _CycleChart(mean: curves.kneeMean, sd: curves.kneeSd, unit: '°', normalBand: true)),
          ]),
        ),
        const SizedBox(height: 12),
        OcCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const SectionLabel('Pressure-time · gait cycle (% BW)'),
            const SizedBox(height: 12),
            SizedBox(height: 160, child: _ZoneChart(curves: curves)),
            const SizedBox(height: 8),
            _ZoneLegend(),
          ]),
        ),
        const SizedBox(height: 12),
        OcCard(
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(
              width: 110,
              child: FootHeatmap(
                pct: [
                  for (var k = 0; k < 3; k++) curves.zoneMean[k].reduce((a, b) => a > b ? a : b),
                ],
                showCop: false,
                showLabels: false,
                copPath: [
                  for (var i = 0; i < curves.kneeMean.length; i++)
                    if (curves.zoneMean[0][i] + curves.zoneMean[1][i] + curves.zoneMean[2][i] > kContactThresholdPct)
                      [curves.zoneMean[0][i], curves.zoneMean[1][i], curves.zoneMean[2][i]],
                ],
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const SectionLabel('Centre of pressure path'),
                const SizedBox(height: 8),
                Text('Average stance trajectory from heel strike (green) to toe-off (red), drawn over peak zone loads.',
                    style: context.text.bodySmall),
                const SizedBox(height: 10),
                Text('Strike: ${_strike((r.metrics['pressure'] as Map?)?['strike_pattern'] as String?)}',
                    style: context.text.bodyMedium),
                Text('Path / step: ${_n((r.metrics['pressure'] as Map?)?['cop_path_length_pct_fl'])} % FL',
                    style: context.text.bodyMedium),
                Text('Smoothness: ${_n((r.metrics['pressure'] as Map?)?['cop_smoothness_pct'])} %',
                    style: context.text.bodyMedium),
              ]),
            ),
          ]),
        ),
        const SizedBox(height: 12),
      ],
      for (final g in metricGroups.entries)
        if (g.value.any((d) => d.valueIn(r.metrics) != null)) ...[
          _MetricTable(title: g.key, defs: g.value, metrics: r.metrics),
          const SizedBox(height: 12),
        ],
      if (_fatigue(r) != null) ...[
        OcCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const SectionLabel('Fatigue · last vs first third'),
            const SizedBox(height: 8),
            Text(_fatigue(r)!, style: context.text.bodyMedium),
          ]),
        ),
        const SizedBox(height: 12),
      ],
      OcCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const SectionLabel('Baseline vs this session'),
          const SizedBox(height: 8),
          if (earlier.isEmpty)
            Text('No earlier ${r.type.title.toLowerCase()} to compare with yet.', style: context.text.bodyMedium)
          else ...[
            DropdownButton<String>(
              value: baseline!.id,
              isExpanded: true,
              dropdownColor: c.surface,
              items: [
                for (final s in earlier)
                  DropdownMenuItem(
                    value: s.id,
                    child: Text('Baseline: ${s.startedAt.day}/${s.startedAt.month}/${s.startedAt.year}'
                        '${s.isDemo ? ' (demo)' : ''}'),
                  ),
              ],
              onChanged: (v) => setState(() => _baselineId = v),
            ),
            const SizedBox(height: 8),
            _CompareTable(base: baseline.metrics, now: r.metrics),
          ],
        ]),
      ),
    ];
  }

  static String _n(dynamic v) => v == null ? '—' : (v as num).toStringAsFixed(0);
  static String _strike(String? s) => switch (s) {
    'rearfoot' => 'rearfoot (heel first)',
    'midfoot' => 'midfoot',
    'forefoot' => 'forefoot',
    _ => '—',
  };

  static String? _fatigue(SessionRecord r) {
    final f = r.metrics['fatigue'] as Map?;
    if (f == null) return null;
    String p(dynamic v) => v == null ? '—' : '${(v as num) >= 0 ? '+' : ''}${v.toStringAsFixed(1)} %';
    return 'Cadence ${p(f['cadence_change_pct'])} · knee ROM ${p(f['rom_change_pct'])} · impact ${p(f['impact_change_pct'])}';
  }

  static Color _sev(BuildContext context, FlagSeverity s) => switch (s) {
    FlagSeverity.alert => context.oc.alert,
    FlagSeverity.watch => context.oc.watch,
    FlagSeverity.info => context.oc.inkSoft,
  };
}

class _Header extends StatelessWidget {
  final SessionRecord r;
  const _Header({required this.r});
  @override
  Widget build(BuildContext context) {
    final sub = (r.metrics['score'] as Map?)?['sub'] as Map?;
    return OcCard(
      child: Row(children: [
        ScoreRing(score: r.score, size: 104),
        const SizedBox(width: 18),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            StatusPill(statusFor(r.score)),
            const SizedBox(height: 10),
            if (sub != null)
              for (final e in sub.entries)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(children: [
                    SizedBox(width: 92, child: Text(_cap(e.key as String), style: context.text.bodySmall)),
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: LinearProgressIndicator(
                          value: ((e.value as num) / 100).toDouble(),
                          minHeight: 5,
                          color: scoreColor(context.oc, statusFor((e.value as num).toDouble())),
                          backgroundColor: context.oc.surfaceHigh,
                        ),
                      ),
                    ),
                  ]),
                )
            else
              Text('Not enough walking for a score.', style: context.text.bodySmall),
          ]),
        ),
      ]),
    );
  }

  static String _cap(String s) => s[0].toUpperCase() + s.substring(1);
}

class _TestCard extends StatelessWidget {
  final SessionRecord r;
  const _TestCard({required this.r});
  @override
  Widget build(BuildContext context) {
    final t = r.test!;
    return OcCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const SectionLabel('Test result'),
        const SizedBox(height: 6),
        Text('${t['summary'] ?? ''}', style: context.text.headlineSmall),
        if (t['note'] != null) ...[
          const SizedBox(height: 6),
          Text('${t['note']}', style: context.text.bodySmall),
        ],
      ]),
    );
  }
}

class _MetricTable extends StatelessWidget {
  final String title;
  final List<MetricDef> defs;
  final Map<String, dynamic> metrics;
  const _MetricTable({required this.title, required this.defs, required this.metrics});

  @override
  Widget build(BuildContext context) {
    final c = context.oc;
    return OcCard(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SectionLabel(title),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(flex: 5, child: Text('Metric', style: context.text.labelSmall)),
          Expanded(flex: 3, child: Text('Value', style: context.text.labelSmall, textAlign: TextAlign.right)),
          Expanded(flex: 3, child: Text('Ref.', style: context.text.labelSmall, textAlign: TextAlign.right)),
        ]),
        const Divider(),
        for (final d in defs)
          if (d.valueIn(metrics) != null)
            Builder(builder: (context) {
              final v = d.valueIn(metrics);
              final out = d.inRange(v) == false;
              return Container(
                margin: const EdgeInsets.symmetric(vertical: 2),
                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 6),
                decoration: BoxDecoration(
                  color: out ? c.ink.withValues(alpha: 0.10) : null,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(children: [
                  Expanded(
                    flex: 5,
                    child: Text('${d.label}${d.estimate ? ' (est.)' : ''}',
                        style: context.text.bodyMedium!.copyWith(color: out ? c.ink : null)),
                  ),
                  Expanded(
                    flex: 3,
                    child: Text('${d.format(v)} ${d.unit}',
                        textAlign: TextAlign.right,
                        style: context.text.titleSmall!.copyWith(
                          fontFeatures: tabular,
                          color: out ? c.watch : c.ink,
                        )),
                  ),
                  Expanded(
                    flex: 3,
                    child: Text(d.rangeText, textAlign: TextAlign.right, style: context.text.bodySmall),
                  ),
                ]),
              );
            }),
      ]),
    );
  }
}

class _CompareTable extends StatelessWidget {
  final Map<String, dynamic> base, now;
  const _CompareTable({required this.base, required this.now});
  @override
  Widget build(BuildContext context) {
    final c = context.oc;
    return Column(children: [
      Row(children: [
        Expanded(flex: 4, child: Text('Metric', style: context.text.labelSmall)),
        Expanded(flex: 2, child: Text('Base', style: context.text.labelSmall, textAlign: TextAlign.right)),
        Expanded(flex: 2, child: Text('Now', style: context.text.labelSmall, textAlign: TextAlign.right)),
        Expanded(flex: 2, child: Text('Δ', style: context.text.labelSmall, textAlign: TextAlign.right)),
      ]),
      const Divider(),
      for (final d in comparisonMetrics)
        Builder(builder: (context) {
          final a = d.valueIn(base), b = d.valueIn(now);
          final delta = a == null || b == null ? null : b - a;
          // better = moved into range, worse = moved out of range
          Color? col;
          final ia = d.inRange(a), ib = d.inRange(b);
          if (ia == false && ib == true) col = c.good;
          if (ia == true && ib == false) col = c.alert;
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(children: [
              Expanded(flex: 4, child: Text(d.label, style: context.text.bodyMedium)),
              Expanded(flex: 2, child: Text(d.format(a), textAlign: TextAlign.right, style: context.text.bodyMedium!.copyWith(fontFeatures: tabular))),
              Expanded(flex: 2, child: Text(d.format(b), textAlign: TextAlign.right, style: context.text.titleSmall!.copyWith(fontFeatures: tabular))),
              Expanded(
                flex: 2,
                child: Text(
                  delta == null ? '—' : '${delta >= 0 ? '+' : ''}${delta.toStringAsFixed(d.decimals)}',
                  textAlign: TextAlign.right,
                  style: context.text.titleSmall!.copyWith(fontFeatures: tabular, color: col ?? c.inkSoft),
                ),
              ),
            ]),
          );
        }),
    ]);
  }
}

class _CycleChart extends StatelessWidget {
  final List<double> mean, sd;
  final String unit;
  final bool normalBand;
  const _CycleChart({required this.mean, required this.sd, required this.unit, this.normalBand = false});

  @override
  Widget build(BuildContext context) {
    final c = context.oc;
    List<FlSpot> pts(double Function(int) f) => [for (var i = 0; i < mean.length; i++) FlSpot(i.toDouble(), f(i))];
    final top = mean.asMap().entries.map((e) => e.value + sd[e.key]).reduce((a, b) => a > b ? a : b);
    return LineChart(
      LineChartData(
        minX: 0,
        maxX: 100,
        minY: -10,
        maxY: normalBand ? math.max(80.0, (top / 10).ceil() * 10 + 10) : (top / 10).ceil() * 10 + 10,
        clipData: const FlClipData.all(),
        lineTouchData: const LineTouchData(enabled: false),
        borderData: FlBorderData(show: false),
        gridData: FlGridData(
          drawVerticalLine: true,
          verticalInterval: 20,
          horizontalInterval: 20,
          getDrawingHorizontalLine: (_) => FlLine(color: c.line, strokeWidth: 0.5),
          getDrawingVerticalLine: (_) => FlLine(color: c.line, strokeWidth: 0.5),
        ),
        rangeAnnotations: normalBand
            ? RangeAnnotations(horizontalRangeAnnotations: [
                HorizontalRangeAnnotation(
                  y1: kSwingFlexionNormalLow,
                  y2: kSwingFlexionNormalHigh,
                  color: c.good.withValues(alpha: 0.12),
                ),
              ])
            : null,
        titlesData: _titles(context, unit),
        lineBarsData: [
          LineChartBarData(spots: pts((i) => mean[i] + sd[i]), color: Colors.transparent, dotData: const FlDotData(show: false)),
          LineChartBarData(spots: pts((i) => mean[i] - sd[i]), color: Colors.transparent, dotData: const FlDotData(show: false)),
          LineChartBarData(spots: pts((i) => mean[i]), color: c.ink, barWidth: 2, dotData: const FlDotData(show: false)),
        ],
        betweenBarsData: [BetweenBarsData(fromIndex: 0, toIndex: 1, color: c.inkSoft.withValues(alpha: 0.25))],
      ),
      duration: Duration.zero,
    );
  }
}

FlTitlesData _titles(BuildContext context, String unit) => FlTitlesData(
  topTitles: const AxisTitles(),
  rightTitles: const AxisTitles(),
  leftTitles: AxisTitles(
    sideTitles: SideTitles(
      showTitles: true,
      reservedSize: 32,
      interval: 20,
      getTitlesWidget: (v, m) => Text('${v.round()}$unit', style: context.text.bodySmall),
    ),
  ),
  bottomTitles: AxisTitles(
    sideTitles: SideTitles(
      showTitles: true,
      reservedSize: 20,
      interval: 20,
      getTitlesWidget: (v, m) => Text('${v.round()}%', style: context.text.bodySmall),
    ),
  ),
);

class _ZoneChart extends StatelessWidget {
  final GaitCycleCurves curves;
  const _ZoneChart({required this.curves});
  @override
  Widget build(BuildContext context) {
    final c = context.oc;
    final cols = [c.ink, c.inkSoft, c.alert];
    final top = curves.zoneMean.expand((z) => z).reduce((a, b) => a > b ? a : b);
    return LineChart(
      LineChartData(
        minX: 0,
        maxX: 100,
        minY: 0,
        maxY: (top / 20).ceil() * 20 + 10,
        lineTouchData: const LineTouchData(enabled: false),
        borderData: FlBorderData(show: false),
        gridData: FlGridData(
          verticalInterval: 20,
          horizontalInterval: 20,
          getDrawingHorizontalLine: (_) => FlLine(color: c.line, strokeWidth: 0.5),
          getDrawingVerticalLine: (_) => FlLine(color: c.line, strokeWidth: 0.5),
        ),
        titlesData: _titles(context, ''),
        lineBarsData: [
          for (var k = 0; k < 3; k++)
            LineChartBarData(
              spots: [for (var i = 0; i < curves.zoneMean[k].length; i++) FlSpot(i.toDouble(), curves.zoneMean[k][i])],
              color: cols[k],
              barWidth: 2,
              dotData: const FlDotData(show: false),
            ),
        ],
      ),
      duration: Duration.zero,
    );
  }
}

class _ZoneLegend extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final c = context.oc;
    final items = [('Heel', c.ink), ('Ball', c.inkSoft), ('Toe', c.alert)];
    return Row(children: [
      for (final (n, col) in items) ...[
        Container(width: 14, height: 3, color: col),
        const SizedBox(width: 6),
        Text(n, style: context.text.labelMedium),
        const SizedBox(width: 16),
      ],
    ]);
  }
}
