import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../data/models.dart';
import '../../state/providers.dart';
import '../../widgets/charts.dart';
import '../../widgets/common.dart';

class HistoryScreen extends ConsumerStatefulWidget {
  const HistoryScreen({super.key});
  @override
  ConsumerState<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends ConsumerState<HistoryScreen> {
  DateTime? _day;
  HistoryRange _range = HistoryRange.day;

  DateTime _today() {
    final n = ref.read(clockProvider)();
    return DateTime(n.year, n.month, n.day);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final today = _today();
    final day = _day ?? today;
    final q = HistoryQuery(day, _range);
    final result = ref.watch(historyProvider(q));

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          color: OcColors.ink,
          onRefresh: () async {
            ref.invalidate(historyProvider(q));
            await ref.read(historyProvider(q).future).catchError((_) => HistoryResult(day, day, const [], ''));
          },
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
            children: [
              _WeekHeader(
                selected: day,
                today: today,
                onSelect: (d) => setState(() => _day = d),
              ),
              const SizedBox(height: 14),
              PillChoice<HistoryRange>(
                values: HistoryRange.values,
                selected: _range,
                label: (r) => r.label,
                onChanged: (r) => setState(() => _range = r),
              ),
              const SizedBox(height: 14),
              result.when(
                loading: () => const OcCard(child: LoadingBlock(height: 260)),
                error: (e, _) => OcCard(child: ErrorBlock(error: e, onRetry: () => ref.invalidate(historyProvider(q)))),
                data: (res) => res.isEmpty
                    ? OcCard(
                        child: EmptyBlock(
                          icon: Icons.event_busy_outlined,
                          title: 'No readings for this period',
                          message: '${res.caption}. Pick another day or a longer range.',
                        ),
                      )
                    : _HistoryBody(res: res, range: _range),
              ),
              if (result.hasValue && !result.value!.isEmpty) const Disclaimer(),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('Charts use the readings_buckets summary, so short spikes may be smoothed.',
                    style: t.bodySmall, textAlign: TextAlign.center),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WeekHeader extends StatelessWidget {
  final DateTime selected;
  final DateTime today;
  final ValueChanged<DateTime> onSelect;
  const _WeekHeader({required this.selected, required this.today, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    // Week starts on Sunday, like the reference.
    final sunday = DateTime(selected.year, selected.month, selected.day - (selected.weekday % 7));
    final days = [for (var i = 0; i < 7; i++) DateTime(sunday.year, sunday.month, sunday.day + i)];
    final isToday = selected == today;
    final canNext = days.last.isBefore(today);

    void shiftWeek(int dir) {
      final d = DateTime(selected.year, selected.month, selected.day + 7 * dir);
      onSelect(d.isAfter(today) ? today : d);
    }

    return GestureDetector(
      onHorizontalDragEnd: (d) {
        final v = d.primaryVelocity ?? 0;
        if (v > 250) shiftWeek(-1);
        if (v < -250 && canNext) shiftWeek(1);
      },
      child: OcCard(
        color: OcColors.cardDeep,
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
        child: Column(children: [
          Row(children: [
            Expanded(child: Text('${monthName(selected.month)} ${selected.day}', style: t.headlineMedium)),
            TextButton(
              onPressed: isToday ? null : () => onSelect(today),
              child: Text('Today', style: t.labelLarge?.copyWith(color: isToday ? OcColors.inkSoft : OcColors.ink)),
            ),
          ]),
          const SizedBox(height: 10),
          Row(children: [
            _Arrow(icon: Icons.chevron_left, tooltip: 'Previous week', onTap: () => shiftWeek(-1)),
            for (final d in days)
              Expanded(child: _DayCell(day: d, selected: d == selected, isToday: d == today, enabled: !d.isAfter(today), onTap: () => onSelect(d))),
            _Arrow(icon: Icons.chevron_right, tooltip: 'Next week', onTap: canNext ? () => shiftWeek(1) : null),
          ]),
        ]),
      ),
    );
  }
}

class _Arrow extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  const _Arrow({required this.icon, required this.tooltip, this.onTap});
  @override
  Widget build(BuildContext context) => SizedBox(
        width: 26,
        child: IconButton(
          padding: EdgeInsets.zero,
          visualDensity: VisualDensity.compact,
          tooltip: tooltip,
          onPressed: onTap,
          icon: Icon(icon, size: 20),
          color: OcColors.ink,
          disabledColor: OcColors.line,
        ),
      );
}

class _DayCell extends StatelessWidget {
  final DateTime day;
  final bool selected, isToday, enabled;
  final VoidCallback onTap;
  const _DayCell({required this.day, required this.selected, required this.isToday, required this.enabled, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final fg = selected ? OcColors.background : (enabled ? OcColors.ink : OcColors.line);
    return Semantics(
      button: true,
      selected: selected,
      label: '${weekdayShort(day)} ${day.day}',
      child: GestureDetector(
        onTap: enabled ? onTap : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          margin: const EdgeInsets.symmetric(horizontal: 1.5),
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: selected ? OcColors.ink : Colors.transparent,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(children: [
            Text(weekdayShort(day).substring(0, 2), style: t.labelSmall?.copyWith(color: selected ? OcColors.beigeIcon : OcColors.inkSoft)),
            const SizedBox(height: 4),
            Text('${day.day}', style: t.titleSmall?.copyWith(color: fg)),
            const SizedBox(height: 4),
            Container(
              width: 4,
              height: 4,
              decoration: BoxDecoration(
                color: isToday ? (selected ? OcColors.beigeIcon : OcColors.ink) : Colors.transparent,
                shape: BoxShape.circle,
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

class _HistoryBody extends StatelessWidget {
  final HistoryResult res;
  final HistoryRange range;
  const _HistoryBody({required this.res, required this.range});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final b = res.buckets.where((x) => x.n > 0).toList();
    final hoursMode = range != HistoryRange.hour;
    double x(ReadingBucket k) {
      final mins = k.bucket.difference(res.from).inSeconds / 60.0;
      return hoursMode ? mins / 60.0 : mins;
    }

    final span = res.to.difference(res.from).inSeconds / (hoursMode ? 3600.0 : 60.0);
    String xl(double v) {
      final d = res.from.add(Duration(seconds: (v * (hoursMode ? 3600 : 60)).round()));
      return switch (range) {
        HistoryRange.hour => hhmm(d),
        HistoryRange.day => '${d.hour.toString().padLeft(2, '0')}h',
        HistoryRange.week => weekdayShort(d),
      };
    }

    final avgP = [for (final k in b) FlSpot(x(k), k.avgTotal / 3)];
    final peakP = [for (final k in b) if (k.peak != null) FlSpot(x(k), k.peak!)];
    final kneeAvg = [for (final k in b) if (k.kneeAvg != null) FlSpot(x(k), k.kneeAvg!)];
    final kneeMin = [for (final k in b) if (k.kneeMin != null) FlSpot(x(k), k.kneeMin!)];
    final kneeMax = [for (final k in b) if (k.kneeMax != null) FlSpot(x(k), k.kneeMax!)];

    // Summary stats.
    final readings = res.readings;
    final activeMin = b.length * range.bucketSeconds / 60.0;
    final weighted = b.fold<double>(0, (a, k) => a + (k.avgTotal / 3) * k.n);
    final avgPressure = readings == 0 ? null : weighted / readings;
    final peak = b.map((k) => k.peak).whereType<double>().fold<double?>(null, (a, v) => a == null ? v : math.max(a, v));
    final kMin = b.map((k) => k.kneeMin).whereType<double>().fold<double?>(null, (a, v) => a == null ? v : math.min(a, v));
    final kMax = b.map((k) => k.kneeMax).whereType<double>().fold<double?>(null, (a, v) => a == null ? v : math.max(a, v));
    final gyro = b.map((k) => k.gyroPeak).whereType<double>().fold<double?>(null, (a, v) => a == null ? v : math.max(a, v));
    final interval = switch (range) {
      HistoryRange.hour => 15.0,
      HistoryRange.day => span > 12 ? 6.0 : 2.0,
      HistoryRange.week => 24.0,
    };

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
        child: Text('${res.caption} · ${_span(res, range)}', style: t.bodySmall),
      ),
      OcCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Foot pressure', style: t.titleLarge),
          const SizedBox(height: 4),
          Text('Average of the three sensors and the highest single value', style: t.bodySmall),
          const SizedBox(height: 12),
          SizedBox(
            height: 170,
            child: TimeChart(
              series: [
                Series('Average', avgP, OcColors.ink, fill: true),
                Series('Peak', peakP, OcColors.ball, dashed: true),
              ],
              xLabel: xl,
              minX: 0,
              maxX: span,
              xInterval: interval,
              minY: 0,
              unit: ' kPa',
            ),
          ),
          const SizedBox(height: 8),
          const Legend([('Average kPa', OcColors.ink), ('Peak kPa', OcColors.ball)]),
        ]),
      ),
      const SizedBox(height: 10),
      OcCard(
        color: OcColors.cardDeep,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Knee angle', style: t.titleLarge),
          const SizedBox(height: 4),
          Text(res.anySingle ? 'Average with min–max band · estimate (one motion sensor)' : 'Average with min–max band',
              style: t.bodySmall),
          const SizedBox(height: 12),
          SizedBox(
            height: 170,
            child: kneeAvg.length < 2
                ? Center(child: Text('No knee data in this range', style: t.bodySmall))
                : TimeChart(
                    series: [
                      Series('Avg', kneeAvg, OcColors.ink),
                      Series('Min', kneeMin, Colors.transparent),
                      Series('Max', kneeMax, Colors.transparent),
                    ],
                    bands: [BetweenBarsData(fromIndex: 1, toIndex: 2, color: OcColors.ink.withValues(alpha: 0.10))],
                    xLabel: xl,
                    minX: 0,
                    maxX: span,
                    xInterval: interval,
                    unit: '°',
                  ),
          ),
        ]),
      ),
      const SizedBox(height: 10),
      GridView.count(
        crossAxisCount: 2,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        childAspectRatio: 1.55,
        children: [
          _Stat('Readings', fmtInt(readings), ''),
          _Stat('Time with data', activeMin >= 90 ? (activeMin / 60).toStringAsFixed(1) : activeMin.round().toString(), activeMin >= 90 ? 'h' : 'min'),
          _Stat('Average pressure', fmtNum(avgPressure), 'kPa'),
          _Stat('Peak pressure', fmtNum(peak), 'kPa'),
          _Stat(res.anySingle ? 'Knee range (est.)' : 'Knee range', fmtNum(kMin == null || kMax == null ? null : kMax - kMin), '°'),
          _Stat('Fastest shank turn', fmtNum(gyro), '°/s'),
        ],
      ),
    ]);
  }
}

String _date(DateTime d) => '${weekdayShort(d)} ${d.day} ${monthName(d.month).substring(0, 3)}';

String _span(HistoryResult r, HistoryRange range) => switch (range) {
      HistoryRange.hour => '${_date(r.from)}, ${hhmm(r.from)}–${hhmm(r.to)}',
      HistoryRange.day => _date(r.from),
      HistoryRange.week => '${_date(r.from)} – ${_date(r.to.subtract(const Duration(seconds: 1)))}',
    };

class _Stat extends StatelessWidget {
  final String label, value, unit;
  const _Stat(this.label, this.value, this.unit);
  @override
  Widget build(BuildContext context) => OcCard(
        color: OcColors.surface,
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text(label, style: Theme.of(context).textTheme.labelMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
          FittedBox(alignment: Alignment.centerLeft, child: BigValue(value, unit, size: 26)),
        ]),
      );
}
