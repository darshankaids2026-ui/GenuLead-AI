import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/session_models.dart';
import '../../state/providers.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/score_ring.dart';
import 'session_detail_screen.dart';

class HistoryScreen extends ConsumerWidget {
  const HistoryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sessions = ref.watch(sessionsProvider).value ?? const <SessionRecord>[];
    final goal = ref.watch(goalProvider);
    final now = DateTime.now();
    bool sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;
    final today = sessions.where((s) => sameDay(s.startedAt, now)).toList();
    final todaySteps = today.fold(0, (a, s) => a + s.steps);
    final todayMin = today.fold(Duration.zero, (a, s) => a + s.duration).inMinutes;
    final scored = today.where((s) => s.score != null);
    final todayScore = scored.isEmpty ? null : scored.map((s) => s.score!).reduce((a, b) => a + b) / scored.length;

    final days = [for (var i = 6; i >= 0; i--) DateTime(now.year, now.month, now.day - i)];
    final perDay = [
      for (final d in days) sessions.where((s) => sameDay(s.startedAt, d)).toList(),
    ];

    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          Text('History', style: context.text.displaySmall),
          const SizedBox(height: 16),
          OcCard(
            child: Row(
              children: [
                _GoalRing(value: todaySteps, goal: goal),
                const SizedBox(width: 20),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SectionLabel('Today'),
                      const SizedBox(height: 6),
                      Text('$todaySteps steps', style: context.text.headlineMedium!.copyWith(fontFeatures: tabular)),
                      Text('of $goal goal · $todayMin min recorded', style: context.text.bodySmall),
                      const SizedBox(height: 8),
                      Row(children: [
                        Text('Score ', style: context.text.bodyMedium),
                        Text(todayScore == null ? '—' : todayScore.round().toString(),
                            style: context.text.titleMedium!.copyWith(fontFeatures: tabular)),
                        const SizedBox(width: 8),
                        if (todayScore != null) StatusPill(statusFor(todayScore)),
                      ]),
                      TextButton(
                        style: TextButton.styleFrom(padding: EdgeInsets.zero, foregroundColor: context.oc.inkSoft),
                        onPressed: () => _editGoal(context, ref, goal),
                        child: const Text('Change goal'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          OcCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SectionLabel('This week · steps and score'),
                const SizedBox(height: 14),
                SizedBox(height: 160, child: _WeekChart(days: days, perDay: perDay)),
              ],
            ),
          ),
          const SizedBox(height: 20),
          const SectionLabel('Sessions'),
          const SizedBox(height: 8),
          if (sessions.isEmpty)
            Text('No sessions yet. Start a walk on the Live tab.', style: context.text.bodyMedium),
          for (final s in sessions) ...[
            _SessionTile(s: s),
            const SizedBox(height: 8),
          ],
        ],
      ),
    );
  }

  Future<void> _editGoal(BuildContext context, WidgetRef ref, int goal) async {
    final ctl = TextEditingController(text: '$goal');
    final v = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ctx.oc.surface,
        title: const Text('Daily step goal'),
        content: TextField(controller: ctl, keyboardType: TextInputType.number),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, int.tryParse(ctl.text)), child: const Text('Save')),
        ],
      ),
    );
    if (v != null && v > 0) ref.read(goalProvider.notifier).set(v);
  }
}

class _GoalRing extends StatelessWidget {
  final int value, goal;
  const _GoalRing({required this.value, required this.goal});
  @override
  Widget build(BuildContext context) {
    final c = context.oc;
    final f = goal <= 0 ? 0.0 : math.min(1.0, value / goal);
    return SizedBox(
      width: 84,
      height: 84,
      child: Stack(alignment: Alignment.center, children: [
        SizedBox.expand(
          child: CircularProgressIndicator(
            value: f,
            strokeWidth: 7,
            color: f >= 1 ? c.good : c.ink,
            backgroundColor: c.surfaceHigh,
          ),
        ),
        Text('${(f * 100).round()}%', style: context.text.titleMedium!.copyWith(fontFeatures: tabular)),
      ]),
    );
  }
}

class _WeekChart extends StatelessWidget {
  final List<DateTime> days;
  final List<List<SessionRecord>> perDay;
  const _WeekChart({required this.days, required this.perDay});

  @override
  Widget build(BuildContext context) {
    final c = context.oc;
    final steps = [for (final d in perDay) d.fold(0, (a, s) => a + s.steps).toDouble()];
    final maxSteps = math.max(100.0, steps.reduce(math.max));
    const wk = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
    return BarChart(
      BarChartData(
        maxY: maxSteps * 1.15,
        alignment: BarChartAlignment.spaceAround,
        gridData: const FlGridData(show: false),
        borderData: FlBorderData(show: false),
        barTouchData: BarTouchData(enabled: false),
        titlesData: FlTitlesData(
          leftTitles: const AxisTitles(),
          rightTitles: const AxisTitles(),
          topTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 22,
              getTitlesWidget: (v, m) {
                final day = perDay[v.toInt()].where((s) => s.score != null);
                if (day.isEmpty) return const SizedBox.shrink();
                final sc = day.map((s) => s.score!).reduce((a, b) => a + b) / day.length;
                return Text('${sc.round()}',
                    style: context.text.labelSmall!.copyWith(color: scoreColor(c, statusFor(sc))));
              },
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 22,
              getTitlesWidget: (v, m) => Text(wk[days[v.toInt()].weekday - 1], style: context.text.bodySmall),
            ),
          ),
        ),
        barGroups: [
          for (var i = 0; i < 7; i++)
            BarChartGroupData(x: i, barRods: [
              BarChartRodData(
                toY: steps[i],
                width: 18,
                color: i == 6 ? c.ink : c.inkSoft.withValues(alpha: 0.6),
                borderRadius: BorderRadius.circular(6),
                backDrawRodData: BackgroundBarChartRodData(show: true, toY: maxSteps * 1.15, color: c.surfaceHigh),
              ),
            ]),
        ],
      ),
      duration: Duration.zero,
    );
  }
}

class _SessionTile extends StatelessWidget {
  final SessionRecord s;
  const _SessionTile({required this.s});
  @override
  Widget build(BuildContext context) {
    final t = s.startedAt;
    final when = '${t.day}/${t.month} · ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    final sub = s.test != null
        ? (s.test!['summary'] as String? ?? '')
        : '${s.steps} steps · ${s.cadence?.round() ?? '—'} steps/min';
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => SessionDetailScreen(sessionId: s.id),
        )),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(children: [
            ScoreRing(score: s.score, size: 52),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${s.type.title}${s.isDemo ? ' · demo' : ''}', style: context.text.titleSmall),
                const SizedBox(height: 2),
                Text(sub, style: context.text.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
              ]),
            ),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(when, style: context.text.bodySmall),
              if (s.flags.isNotEmpty)
                Text('${s.flags.length} note${s.flags.length == 1 ? '' : 's'}',
                    style: context.text.labelSmall!.copyWith(color: context.oc.watch)),
            ]),
          ]),
        ),
      ),
    );
  }
}
