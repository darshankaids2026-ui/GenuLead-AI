import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../data/models.dart';
import '../../state/providers.dart';
import '../../widgets/charts.dart';
import '../../widgets/common.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  Future<void> _refresh(WidgetRef ref) async {
    ref.invalidate(deviceStatusProvider);
    ref.invalidate(weekStepsProvider);
    ref.invalidate(romTrendProvider);
    ref.invalidate(latestReadingProvider);
    await ref.read(weekStepsProvider.future).catchError((_) => <DaySteps>[]);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final settings = ref.watch(settingsProvider);
    final online = ref.watch(deviceOnlineProvider);
    final demo = ref.watch(sensorRepositoryProvider).isDemo;

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          color: OcColors.ink,
          onRefresh: () => _refresh(ref),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 110),
            children: [
              Row(children: [
                _Avatar(name: settings.name, onTap: () => context.push('/profile')),
                const SizedBox(width: 10),
                Expanded(
                  child: Text('Hi, ${settings.firstName}!',
                      style: t.titleMedium, overflow: TextOverflow.ellipsis),
                ),
                StatusPill(online: online, label: online ? 'Online' : 'Offline'),
              ]),
              const SizedBox(height: 22),
              Text('A quick look\nat your knee health', style: t.displayMedium),
              if (demo) ...[
                const SizedBox(height: 10),
                const Align(alignment: Alignment.centerLeft, child: DemoBadge()),
              ],
              const SizedBox(height: 20),
              const SizedBox(
                height: 220,
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Expanded(child: _PressureCard()),
                  SizedBox(width: 10),
                  Expanded(child: _KneeCard()),
                ]),
              ),
              const SizedBox(height: 10),
              const _StepsCard(),
              const SizedBox(height: 10),
              const _RomCard(),
              const Disclaimer(),
            ],
          ),
        ),
      ),
    );
  }
}

class _Avatar extends StatelessWidget {
  final String name;
  final VoidCallback onTap;
  const _Avatar({required this.name, required this.onTap});
  @override
  Widget build(BuildContext context) {
    final initial = name.trim().isEmpty ? '?' : name.trim()[0].toUpperCase();
    return Semantics(
      button: true,
      label: 'Profile and settings',
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Container(
          width: 46,
          height: 46,
          alignment: Alignment.center,
          decoration: const BoxDecoration(color: OcColors.cardDeep, shape: BoxShape.circle),
          child: Text(initial, style: const TextStyle(fontFamily: serif, fontSize: 22, color: OcColors.ink)),
        ),
      ),
    );
  }
}

/// Live row if streaming, else the newest stored row.
SensorReading? _currentReading(WidgetRef ref) {
  final live = ref.watch(liveProvider);
  return live.current ?? ref.watch(latestReadingProvider).value;
}

class _PressureCard extends ConsumerWidget {
  const _PressureCard();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final r = _currentReading(ref);
    final latest = ref.watch(latestReadingProvider);
    final values = [
      ('Heel', r?.heelKpa),
      ('Ball', r?.ballKpa),
      ('Toe', r?.toeKpa),
    ];
    final scale = math.max(300.0, values.map((v) => v.$2 ?? 0).fold<double>(0, math.max));
    return OcCard(
      color: OcColors.card,
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const IconBadge(Icons.directions_walk, size: 34),
          const SizedBox(width: 8),
          Expanded(child: Text('Foot pressure', style: t.labelMedium, maxLines: 2)),
        ]),
        const SizedBox(height: 12),
        if (r == null && latest.isLoading)
          const LoadingBlock(height: 90)
        else if (r == null && latest.hasError)
          ErrorBlock(error: latest.error!, compact: true, onRetry: () => ref.invalidate(latestReadingProvider))
        else if (r == null)
          const EmptyBlock(compact: true, title: 'No readings yet', message: 'Wear the insole and switch it on.')
        else
          for (final (label, v) in values)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Text(label, style: t.labelSmall),
                  const Spacer(),
                  BigValue(fmtNum(v), 'kPa', size: 17),
                ]),
                const SizedBox(height: 4),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: LinearProgressIndicator(
                    value: ((v ?? 0) / scale).clamp(0, 1),
                    minHeight: 7,
                    backgroundColor: OcColors.surface,
                    color: OcColors.ink,
                  ),
                ),
              ]),
            ),
      ]),
    );
  }
}

class _KneeCard extends ConsumerWidget {
  const _KneeCard();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final live = ref.watch(liveProvider);
    final r = _currentReading(ref);
    final hist = live.history.map((e) => e.kneeAngle).whereType<double>().toList();
    final spark = hist.length > 60 ? hist.sublist(hist.length - 60) : hist;
    return OcCard(
      color: OcColors.cardDeep,
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const IconBadge(Icons.accessibility_new, size: 34),
          const Spacer(),
          Flexible(child: FittedBox(child: BigValue(fmtNum(r?.kneeAngle), '°', size: 34))),
        ]),
        const SizedBox(height: 4),
        Text('Knee angle', style: t.labelMedium),
        if (r?.singleMpu ?? false)
          Text('estimate (one motion sensor)', style: t.labelSmall),
        const SizedBox(height: 8),
        Expanded(
          child: spark.length < 2
              ? Center(child: Text('Live line appears when the device streams', style: t.labelSmall, textAlign: TextAlign.center))
              : Sparkline(spark, minY: 0, maxY: math.max(70, spark.reduce(math.max))),
        ),
      ]),
    );
  }
}

class _StepsCard extends ConsumerWidget {
  const _StepsCard();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final steps = ref.watch(weekStepsProvider);
    final now = ref.watch(clockProvider)();
    final todayIdx = now.weekday - 1;
    return OcCard(
      color: OcColors.card,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const IconBadge(Icons.do_not_step_outlined),
          const SizedBox(width: 10),
          Expanded(child: Text('Steps today (est.)', style: t.labelMedium)),
          steps.maybeWhen(
            data: (d) => BigValue(fmtInt(d.length > todayIdx ? d[todayIdx].steps : null), 'st', size: 32),
            orElse: () => const BigValue('–', 'st', size: 32),
          ),
        ]),
        const SizedBox(height: 14),
        SizedBox(
          height: 130,
          child: steps.when(
            loading: () => const LoadingBlock(),
            error: (e, _) => ErrorBlock(error: e, compact: true, onRetry: () => ref.invalidate(weekStepsProvider)),
            data: (d) => d.every((x) => (x.steps ?? 0) == 0)
                ? const EmptyBlock(compact: true, icon: Icons.do_not_step_outlined, title: 'No steps this week yet', message: 'Steps are counted from heel strikes.')
                : WeekBars(
                    labels: [for (final x in d) weekdayShort(x.day)],
                    values: [for (final x in d) x.steps?.toDouble()],
                    highlight: todayIdx,
                  ),
          ),
        ),
      ]),
    );
  }
}

class _RomCard extends ConsumerWidget {
  const _RomCard();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final rom = ref.watch(romTrendProvider);
    final latest = rom.value?.lastWhere((d) => d.rom != null, orElse: () => DayRom(DateTime.now(), null)).rom;
    return OcCard(
      color: OcColors.cardDeep,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const IconBadge(Icons.show_chart),
          const SizedBox(width: 10),
          Expanded(child: Text('Knee range of motion\n7-day trend', style: t.labelMedium)),
          BigValue(fmtNum(latest), '°', size: 32),
        ]),
        const SizedBox(height: 12),
        SizedBox(
          height: 130,
          child: rom.when(
            loading: () => const LoadingBlock(),
            error: (e, _) => ErrorBlock(error: e, compact: true, onRetry: () => ref.invalidate(romTrendProvider)),
            data: (d) => d.where((x) => x.rom != null).length < 2
                ? const EmptyBlock(compact: true, icon: Icons.show_chart, title: 'Trend needs two days of data', message: 'Wear the device on a couple of days.')
                : TrendCurve(
                    values: [for (final x in d) x.rom],
                    labels: [for (final x in d) weekdayShort(x.day)],
                    unit: '°',
                  ),
          ),
        ),
      ]),
    );
  }
}
