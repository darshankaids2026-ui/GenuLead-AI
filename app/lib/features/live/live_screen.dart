import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../data/models.dart';
import '../../state/providers.dart';
import '../../widgets/body_graphics.dart';
import '../../widgets/charts.dart';
import '../../widgets/common.dart';

class LiveScreen extends ConsumerWidget {
  const LiveScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final live = ref.watch(liveProvider);
    final device = ref.watch(activeDeviceProvider);
    final demo = ref.watch(sensorRepositoryProvider).isDemo;
    final r = live.current;

    final (label, online) = switch (live.status) {
      LiveStatus.connecting => ('Connecting…', false),
      LiveStatus.streaming => ('Streaming', true),
      LiveStatus.waiting => ('Waiting for device', false),
      LiveStatus.error => ('Connection problem', false),
    };

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
          children: [
            Row(children: [
              Expanded(child: Text('Live', style: t.displayMedium)),
              StatusPill(online: online, label: label),
            ]),
            const SizedBox(height: 4),
            Text(
              [
                demo ? 'Demo stream' : device,
                if (live.lastPacketAt != null) 'last batch ${ago(live.lastPacketAt!, live.checkedAt)}',
                if (live.queued > 0) '${live.queued} queued',
              ].join(' · '),
              style: t.bodySmall,
            ),
            if (live.status == LiveStatus.error && live.error != null) ...[
              const SizedBox(height: 10),
              OcCard(
                color: OcColors.attention.withValues(alpha: 0.35),
                padding: const EdgeInsets.all(14),
                child: Row(children: [
                  Expanded(child: Text(live.error!, style: t.bodySmall?.copyWith(color: OcColors.ink))),
                  TextButton(onPressed: () => ref.invalidate(liveProvider), child: const Text('Retry')),
                ]),
              ),
            ],
            const SizedBox(height: 16),
            if (r == null)
              OcCard(
                child: live.status == LiveStatus.connecting
                    ? const LoadingBlock(height: 200)
                    : EmptyBlock(
                        title: 'No live data yet',
                        message: 'Switch on the ESP32 ($device) and make sure it is on Wi-Fi. '
                            'New rows appear here within a few seconds. You can also turn on demo data in Profile.',
                        action: OutlinedButton(onPressed: () => ref.invalidate(liveProvider), child: const Text('Reconnect')),
                      ),
              )
            else ...[
              SizedBox(
                height: 270,
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Expanded(child: _FootCard(r: r)),
                  const SizedBox(width: 10),
                  Expanded(child: _LegCard(r: r)),
                ]),
              ),
              const SizedBox(height: 10),
              _MotionTable(r: r),
              const SizedBox(height: 10),
              _LiveCharts(rows: live.history),
            ],
          ],
        ),
      ),
    );
  }
}

class _FootCard extends StatelessWidget {
  final SensorReading r;
  const _FootCard({required this.r});
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    double norm(double? v) => ((v ?? 0) / 300).clamp(0, 1);
    return OcCard(
      padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Foot pressure', style: t.labelMedium),
        Expanded(
          child: Center(
            child: FittedBox(
              child: Footprint(heel: norm(r.heelKpa), ball: norm(r.ballKpa), toe: norm(r.toeKpa)),
            ),
          ),
        ),
        for (final (l, v) in [('Toe', r.toeKpa), ('Ball', r.ballKpa), ('Heel', r.heelKpa)])
          Row(children: [
            Text(l, style: t.labelSmall),
            const Spacer(),
            BigValue(fmtNum(v), 'kPa', size: 15),
          ]),
      ]),
    );
  }
}

class _LegCard extends StatelessWidget {
  final SensorReading r;
  const _LegCard({required this.r});
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return OcCard(
      color: OcColors.cardDeep,
      padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Knee angle', style: t.labelMedium),
        const SizedBox(height: 2),
        BigValue(fmtNum(r.kneeAngle), '°', size: 34),
        if (r.singleMpu) Text('estimate (one motion sensor)', style: t.labelSmall),
        Expanded(child: Center(child: FittedBox(child: LegDiagram(kneeAngle: r.kneeAngle ?? 0)))),
      ]),
    );
  }
}

class _MotionTable extends StatelessWidget {
  final SensorReading r;
  const _MotionTable({required this.r});
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    TableRow row(String axis, String unit, double? thigh, double? shank, {bool header = false}) => TableRow(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text.rich(TextSpan(children: [
                TextSpan(text: axis, style: t.titleSmall),
                TextSpan(text: ' $unit', style: t.labelSmall),
              ])),
            ),
            for (final v in [thigh, shank])
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(
                  fmtNum(v, digits: unit == 'g' ? 2 : 0),
                  textAlign: TextAlign.right,
                  style: t.bodyMedium?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                ),
              ),
          ],
        );
    return OcCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Motion sensors', style: t.titleLarge),
        if (r.singleMpu)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('Only the shank sensor is working, so the thigh column mirrors the shank.', style: t.bodySmall),
          ),
        const SizedBox(height: 8),
        Table(
          columnWidths: const {0: FlexColumnWidth(1.1), 1: FlexColumnWidth(1), 2: FlexColumnWidth(1)},
          children: [
            TableRow(children: [
              const SizedBox(),
              Text(r.singleMpu ? 'Thigh*' : 'Thigh', textAlign: TextAlign.right, style: t.labelMedium),
              Text('Shank', textAlign: TextAlign.right, style: t.labelMedium),
            ]),
            row('X', 'g', r.thighAx, r.shankAx),
            row('Y', 'g', r.thighAy, r.shankAy),
            row('Z', 'g', r.thighAz, r.shankAz),
            row('X', '°/s', r.thighGx, r.shankGx),
            row('Y', '°/s', r.thighGy, r.shankGy),
            row('Z', '°/s', r.thighGz, r.shankGz),
          ],
        ),
      ]),
    );
  }
}

class _LiveCharts extends StatelessWidget {
  final List<SensorReading> rows;
  const _LiveCharts({required this.rows});
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    if (rows.length < 2) {
      return const OcCard(child: EmptyBlock(compact: true, title: 'Chart fills in as data arrives', message: 'Shows the last 60 seconds.'));
    }
    final end = rows.last.recordedAt;
    double x(SensorReading r) => -end.difference(r.recordedAt).inMilliseconds / 1000.0;
    List<FlSpot> spots(double? Function(SensorReading) f) => [
          for (final r in rows)
            if (f(r) != null) FlSpot(x(r), f(r)!),
        ];
    final knee = spots((r) => r.kneeAngle);
    final kneeMax = knee.isEmpty ? 70.0 : math.max(70.0, knee.map((s) => s.y).reduce(math.max) + 5);
    String xl(double v) => v == 0 ? 'now' : '${v.round()}s';
    return OcCard(
      color: OcColors.card,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Last 60 seconds', style: t.titleLarge),
        const SizedBox(height: 12),
        Text('Knee angle (°)', style: t.labelMedium),
        const SizedBox(height: 6),
        SizedBox(
          height: 140,
          child: TimeChart(
            series: [Series('Knee', knee, OcColors.ink, fill: true)],
            xLabel: xl,
            minX: -60,
            maxX: 0,
            xInterval: 20,
            minY: math.min(0, knee.isEmpty ? 0 : knee.map((s) => s.y).reduce(math.min)),
            maxY: kneeMax,
            unit: '°',
          ),
        ),
        const SizedBox(height: 16),
        Text('Pressure (kPa)', style: t.labelMedium),
        const SizedBox(height: 6),
        SizedBox(
          height: 140,
          child: TimeChart(
            series: [
              Series('Heel', spots((r) => r.heelKpa), OcColors.heel),
              Series('Ball', spots((r) => r.ballKpa), OcColors.ball),
              Series('Toe', spots((r) => r.toeKpa), OcColors.toe),
            ],
            xLabel: xl,
            minX: -60,
            maxX: 0,
            xInterval: 20,
            minY: 0,
            unit: ' kPa',
          ),
        ),
        const SizedBox(height: 8),
        const Legend([('Heel', OcColors.heel), ('Ball', OcColors.ball), ('Toe', OcColors.toe)]),
      ]),
    );
  }
}
