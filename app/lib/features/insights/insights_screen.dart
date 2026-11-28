import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../analysis/gait.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../state/providers.dart';
import '../../widgets/common.dart';

Color flagColor(FlagLevel l) => l == FlagLevel.attention ? OcColors.attention : OcColors.watch;

(String, Color) statusLabel(OverallStatus s) => switch (s) {
      OverallStatus.good => ('Looking steady', OcColors.good),
      OverallStatus.watch => ('Worth watching', OcColors.watch),
      OverallStatus.attention => ('Needs attention', OcColors.attention),
      OverallStatus.noData => ('Not enough data', OcColors.cardDeep),
    };

(String, Color) riskLabel(RiskLevel r) => switch (r) {
      RiskLevel.low => ('Low', OcColors.good),
      RiskLevel.watch => ('Watch', OcColors.watch),
      RiskLevel.attention => ('Attention', OcColors.attention),
      RiskLevel.unknown => ('Not rated', OcColors.cardDeep),
    };

class InsightsScreen extends ConsumerWidget {
  const InsightsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final window = ref.watch(insightWindowProvider);
    final data = ref.watch(insightsProvider(window));

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          color: OcColors.ink,
          onRefresh: () async {
            ref.invalidate(insightsProvider(window));
            ref.invalidate(adviceProvider);
          },
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
            children: [
              Text('Insights', style: t.displayMedium),
              const SizedBox(height: 4),
              Text('Screening patterns from your sensors, plus tips.', style: t.bodySmall),
              const SizedBox(height: 14),
              PillChoice<InsightWindow>(
                values: InsightWindow.values,
                selected: window,
                label: (w) => w.label,
                onChanged: (w) => ref.read(insightWindowProvider.notifier).set(w),
              ),
              const SizedBox(height: 14),
              data.when(
                loading: () => const OcCard(child: LoadingBlock(height: 220)),
                error: (e, _) => OcCard(child: ErrorBlock(error: e, onRetry: () => ref.invalidate(insightsProvider(window)))),
                data: (d) => _InsightBody(d: d),
              ),
              const Disclaimer(),
            ],
          ),
        ),
      ),
    );
  }
}

class _InsightBody extends ConsumerWidget {
  final InsightData d;
  const _InsightBody({required this.d});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final m = d.metrics;
    if (!m.enoughData) {
      return OcCard(
        child: EmptyBlock(
          icon: Icons.hourglass_empty,
          title: 'Not enough data for the ${d.window.phrase}',
          message: m.samples == 0
              ? 'No readings came in. Wear the device and walk for a few minutes, or pick a longer window.'
              : 'Only ${m.samples} readings. Walk for a few minutes, then pull down to refresh.',
        ),
      );
    }
    final (label, color) = statusLabel(d.status);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      OcCard(
        color: OcColors.cardDeep,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text('Summary', style: t.titleLarge)),
            LevelChip(label, color),
          ]),
          const SizedBox(height: 4),
          Text(
            '${fmtInt(m.samples)} readings, ${m.walkingMin.toStringAsFixed(1)} min of walking'
            '${d.capped ? ' (newest hour only)' : ''}',
            style: t.bodySmall,
          ),
          const SizedBox(height: 14),
          Wrap(spacing: 18, runSpacing: 12, children: [
            _Metric('Steps (est.)', fmtInt(m.stepsEstimate), ''),
            _Metric(m.singleMpu ? 'Knee range (est.)' : 'Knee range', fmtNum(m.kneeRom), '°'),
            _Metric('Peak pressure', fmtNum(m.peakKpa), 'kPa'),
            _Metric('Cadence', fmtNum(m.cadence), '/min'),
          ]),
          if (!m.walked) ...[
            const SizedBox(height: 12),
            Text('Little walking in this window, so knee-motion checks were skipped.', style: t.bodySmall),
          ],
        ]),
      ),
      const SizedBox(height: 16),
      SectionTitle('Patterns', trailing: Text('${d.flags.length}', style: t.titleMedium)),
      if (d.flags.isEmpty)
        const OcCard(
          color: OcColors.surface,
          child: EmptyBlock(
            compact: true,
            icon: Icons.check_circle_outline,
            title: 'No patterns flagged',
            message: 'Pressure and knee motion stayed within the app’s screening ranges.',
          ),
        )
      else
        for (final f in d.flags)
          Padding(padding: const EdgeInsets.only(bottom: 10), child: _FlagCard(f: f)),
      const SizedBox(height: 10),
      _AdviceSection(d: d),
    ]);
  }
}

class _Metric extends StatelessWidget {
  final String label, value, unit;
  const _Metric(this.label, this.value, this.unit);
  @override
  Widget build(BuildContext context) => SizedBox(
        width: 130,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          BigValue(value, unit, size: 26),
          const SizedBox(height: 2),
          Text(label, style: Theme.of(context).textTheme.labelSmall),
        ]),
      );
}

class _FlagCard extends StatelessWidget {
  final ScreeningFlag f;
  const _FlagCard({required this.f});
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return OcCard(
      color: OcColors.card,
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: 6,
          height: 42,
          decoration: BoxDecoration(color: flagColor(f.level), borderRadius: BorderRadius.circular(3)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(f.title, style: t.titleMedium)),
              LevelChip(f.level == FlagLevel.attention ? 'Attention' : 'Watch', flagColor(f.level)),
            ]),
            const SizedBox(height: 6),
            Text(f.detail, style: t.bodyMedium),
            if (f.note != null) ...[
              const SizedBox(height: 6),
              Text(f.note!, style: t.bodySmall),
            ],
          ]),
        ),
      ]),
    );
  }
}

class _AdviceSection extends ConsumerWidget {
  final InsightData d;
  const _AdviceSection({required this.d});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final advice = ref.watch(adviceProvider);
    final busy = advice.isLoading;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionTitle('AI advice'),
      FilledButton.icon(
        onPressed: busy ? null : () => ref.read(adviceProvider.notifier).request(d),
        icon: busy
            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: OcColors.background))
            : const Icon(Icons.auto_awesome_outlined, size: 20),
        label: Text(busy ? 'Asking…' : (advice.value == null ? 'Get AI advice' : 'Ask again')),
      ),
      const SizedBox(height: 6),
      Text('Only summary numbers and flags are sent, never raw readings.', style: t.bodySmall, textAlign: TextAlign.center),
      const SizedBox(height: 12),
      if (advice.hasError && !busy)
        OcCard(
          color: OcColors.attention.withValues(alpha: 0.3),
          child: ErrorBlock(error: advice.error!, compact: true, onRetry: () => ref.read(adviceProvider.notifier).request(d)),
        )
      else if (advice.value case final a?)
        _AdviceView(a: a),
    ]);
  }
}

class _AdviceView extends StatelessWidget {
  final AiAdvice a;
  const _AdviceView({required this.a});
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final (risk, color) = riskLabel(a.risk);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      OcCard(
        color: OcColors.cardDeep,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(a.isOffline ? 'Sample advice (offline)' : 'What the AI noticed', style: t.titleLarge)),
            LevelChip('Risk: $risk', color),
          ]),
          const SizedBox(height: 10),
          Text(a.summary.isEmpty ? 'No summary returned.' : a.summary, style: t.bodyLarge),
        ]),
      ),
      const SizedBox(height: 10),
      for (final (i, r) in a.recommendations.indexed)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: OcCard(
            color: OcColors.card,
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                width: 30,
                height: 30,
                alignment: Alignment.center,
                decoration: const BoxDecoration(color: OcColors.ink, shape: BoxShape.circle),
                child: Text('${i + 1}', style: t.labelLarge?.copyWith(color: OcColors.background, fontSize: 13)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(r.title, style: t.titleMedium),
                  if (r.detail.isNotEmpty) ...[const SizedBox(height: 4), Text(r.detail, style: t.bodyMedium)],
                ]),
              ),
            ]),
          ),
        ),
      OcCard(
        color: OcColors.ink,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Icon(Icons.medical_services_outlined, color: OcColors.beigeIcon, size: 20),
            const SizedBox(width: 8),
            Text('When to see a professional', style: t.titleMedium?.copyWith(color: OcColors.background)),
          ]),
          const SizedBox(height: 8),
          Text(
            a.seeProfessional.isEmpty
                ? 'See a physiotherapist or doctor if you have pain, swelling, locking or the knee gives way.'
                : a.seeProfessional,
            style: t.bodyMedium?.copyWith(color: OcColors.beigeIcon),
          ),
        ]),
      ),
      const SizedBox(height: 6),
      Text('Generated ${hhmm(a.generatedAt)}. AI tips can be wrong; they are not medical advice.',
          style: t.bodySmall, textAlign: TextAlign.center),
    ]);
  }
}
