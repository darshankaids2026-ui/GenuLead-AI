import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../analysis/models.dart';
import '../../state/providers.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/foot_heatmap.dart';
import '../widgets/knee_gauge.dart';

class LiveScreen extends ConsumerWidget {
  final VoidCallback onCalibrate;
  final VoidCallback onSettings;
  const LiveScreen({super.key, required this.onCalibrate, required this.onSettings});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final live = ref.watch(liveProvider);
    final c = context.oc;
    final s = live.snapshot;

    final alerts = <Widget>[
      if (!live.sourceAvailable)
        AlertStrip(
          text: 'Live sensor is not set up yet. Add your Supabase details in Settings, or try a demo.',
          color: c.watch,
          icon: Icons.sensors_off_outlined,
        ),
      if (live.error != null) AlertStrip(text: live.error!, color: c.alert),
      if (s.overloadZone != null)
        AlertStrip(
          text: switch (s.overloadZone!) {
            FootZone.toe => 'Too much load on your toes. Try rolling through the whole foot.',
            FootZone.ball => 'A lot of load on the ball of your foot. Try landing more on the heel.',
            FootZone.heel => 'Most of your weight is on your heel. Try shifting forward a little.',
          },
          color: c.watch,
          icon: Icons.warning_amber_rounded,
        ),
      if (s.kneeIsEstimate && !live.needsCalibration)
        AlertStrip(
          text: 'Thigh sensor is not responding, so the knee angle is an estimate.',
          color: c.inkMuted,
        ),
    ];

    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('OSTEOCARE', style: context.text.labelSmall),
                    const SizedBox(height: 2),
                    Text('Live', style: context.text.displaySmall),
                  ],
                ),
              ),
              QualityBadge(q: live.quality, connected: live.connected),
            ],
          ),
          const SizedBox(height: 4),
          InkWell(
            onTap: onSettings,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  Icon(live.isDemo ? Icons.play_circle_outline : Icons.sensors, size: 16, color: c.inkSoft),
                  const SizedBox(width: 6),
                  Text(live.sourceLabel, style: context.text.bodyMedium),
                  const SizedBox(width: 4),
                  Icon(Icons.chevron_right, size: 16, color: c.inkMuted),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          for (final a in alerts) ...[a, const SizedBox(height: 10)],
          if (live.needsCalibration)
            _CalibrateFirst(onCalibrate: onCalibrate)
          else ...[
            _HeroCard(live: live),
            const SizedBox(height: 12),
            _DominantCard(live: live),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: MetricTile(
                    label: 'Steps',
                    value: '${s.steps}',
                    caption: 'this session',
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: MetricTile(
                    label: 'Cadence',
                    value: s.cadence == null ? '—' : s.cadence!.round().toString(),
                    unit: 'steps/min',
                    caption: s.cadence == null ? 'start walking' : _cadenceNote(s.cadence!),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            OcCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SectionLabel('Knee bend · last 10 s'),
                  const SizedBox(height: 12),
                  KneeTrace(samples: live.recent),
                ],
              ),
            ),
          ],
          const SizedBox(height: 16),
          Text(
            'Screening aid only. It does not diagnose any condition.',
            style: context.text.bodySmall,
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  static String _cadenceNote(double c) =>
      c < 95 ? 'slower than usual' : (c > 125 ? 'brisk' : 'typical pace');
}

class _HeroCard extends StatelessWidget {
  final LiveState live;
  const _HeroCard({required this.live});

  @override
  Widget build(BuildContext context) {
    final s = live.snapshot;
    final recentPeak = live.recent.isEmpty
        ? null
        : live.recent.map((p) => p.knee).reduce(math.max);
    final total = s.pct.fold(0.0, (a, b) => a + b);
    return OcCard(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 118,
            child: Column(
              children: [
                FootHeatmap(pct: s.pct),
                const SizedBox(height: 8),
                Text(
                  s.inContact ? 'On foot · ${total.round()}% BW' : 'Foot in the air',
                  style: context.text.labelSmall,
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              children: [
                KneeGauge(angle: s.kneeAngle, estimate: s.kneeIsEstimate, peak: recentPeak),
                const SizedBox(height: 10),
                Text(
                  recentPeak == null ? '' : 'Highest bend in the last 10 s: ${recentPeak.round()}°',
                  style: context.text.bodySmall,
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DominantCard extends StatelessWidget {
  final LiveState live;
  const _DominantCard({required this.live});

  @override
  Widget build(BuildContext context) {
    final s = live.snapshot;
    final d = s.dominant;
    return OcCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionLabel('Where your weight goes · last 5 s'),
          const SizedBox(height: 8),
          Text(
            d == null ? 'Waiting for a step' : d.label,
            style: context.text.headlineMedium,
          ),
          const SizedBox(height: 14),
          LoadBar(shares: s.rollingShares),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Text(
                  s.foreRearRatio == null
                      ? 'Front : back —'
                      : 'Front : back ${s.foreRearRatio!.toStringAsFixed(2)}',
                  style: context.text.bodySmall!.copyWith(fontFeatures: tabular),
                ),
              ),
              if (s.lastStepDominant != null)
                Text('Last step: ${s.lastStepDominant!.label}', style: context.text.bodySmall),
            ],
          ),
        ],
      ),
    );
  }
}

class _CalibrateFirst extends StatelessWidget {
  final VoidCallback onCalibrate;
  const _CalibrateFirst({required this.onCalibrate});

  @override
  Widget build(BuildContext context) => OcCard(
    padding: const EdgeInsets.all(24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.tune, color: context.oc.inkSoft),
        const SizedBox(height: 12),
        Text('Calibrate first', style: context.text.headlineMedium),
        const SizedBox(height: 8),
        Text(
          'A one-minute setup teaches the app your body weight and how the sensors sit on your leg. '
          'Readings stay locked until it is done.',
          style: context.text.bodyMedium,
        ),
        const SizedBox(height: 20),
        SizedBox(
          width: double.infinity,
          child: FilledButton(onPressed: onCalibrate, child: const Text('Start calibration')),
        ),
      ],
    ),
  );
}
