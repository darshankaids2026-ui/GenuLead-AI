import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../analysis/constants.dart';
import '../../analysis/guided_tests.dart';
import '../../analysis/session_analysis.dart';
import '../../data/session_models.dart';
import '../../state/providers.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/foot_heatmap.dart';
import 'session_detail_screen.dart';

const guidedTests = [SessionType.chairStand, SessionType.tug, SessionType.romTest, SessionType.balance];

extension GuidedInfo on SessionType {
  IconData get icon => switch (this) {
    SessionType.chairStand => Icons.event_seat_outlined,
    SessionType.tug => Icons.timer_outlined,
    SessionType.romTest => Icons.accessibility_new_outlined,
    SessionType.balance => Icons.self_improvement_outlined,
    _ => Icons.directions_walk,
  };

  String get blurb => switch (this) {
    SessionType.chairStand => 'Count how many times you can stand up from a chair in 30 seconds.',
    SessionType.tug => 'Stand up, walk 3 metres, turn, walk back and sit down. Timed automatically.',
    SessionType.romTest => 'Bend your knee as far as you can, then straighten it fully.',
    SessionType.balance => 'Stand on the sensor leg for up to 30 seconds.',
    _ => '',
  };

  List<String> get steps => switch (this) {
    SessionType.chairStand => [
      'Sit in the middle of a firm chair without arms, back straight, feet flat.',
      'Cross your arms over your chest.',
      'On "Go", stand up fully and sit back down, as many times as you can in 30 seconds.',
    ],
    SessionType.tug => [
      'Put a marker 3 metres in front of a chair with arms. Sit with your back against the chair.',
      'On "Go", stand up, walk at your normal pace to the marker, turn, walk back and sit down.',
      'The timer stops by itself once you are seated again.',
    ],
    SessionType.romTest => [
      'Stand holding a counter (or lie on your back).',
      'Slowly bend the sensor knee as far as is comfortable, hold for a second.',
      'Then straighten the knee as fully as you can. Repeat twice within 15 seconds.',
    ],
    SessionType.balance => [
      'Stand next to a wall or counter you can touch if needed.',
      'On "Go", lift the other foot and balance on the sensor leg.',
      'The test ends when your other foot touches down, or after 30 seconds.',
    ],
    _ => const [],
  };

  /// Fixed duration (s) or null for TUG (ends automatically).
  double? get seconds => switch (this) {
    SessionType.chairStand => 30,
    SessionType.romTest => 15,
    SessionType.balance => kBalanceTestSeconds,
    _ => null,
  };
}

class TestsScreen extends ConsumerWidget {
  const TestsScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sessions = ref.watch(sessionsProvider).value ?? const <SessionRecord>[];
    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          Text('Tests', style: context.text.displaySmall),
          const SizedBox(height: 6),
          Text('Short guided checks, measured by the sensors. Have a chair and a wall nearby.',
              style: context.text.bodyMedium),
          const SizedBox(height: 16),
          for (final t in guidedTests) ...[
            Card(
              child: InkWell(
                borderRadius: BorderRadius.circular(20),
                onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => GuidedTestScreen(type: t))),
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Row(children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(color: context.oc.surfaceHigh, borderRadius: BorderRadius.circular(14)),
                      child: Icon(t.icon, color: context.oc.ink),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(t.title, style: context.text.titleMedium),
                        const SizedBox(height: 2),
                        Text(t.blurb, style: context.text.bodySmall),
                        Builder(builder: (_) {
                          final last = sessions.where((s) => s.type == t && s.test != null).firstOrNull;
                          if (last == null) return const SizedBox.shrink();
                          return Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text('Last: ${last.test!['summary']} · ${last.startedAt.day}/${last.startedAt.month}',
                                style: context.text.labelMedium),
                          );
                        }),
                      ]),
                    ),
                    Icon(Icons.chevron_right, color: context.oc.inkMuted),
                  ]),
                ),
              ),
            ),
            const SizedBox(height: 10),
          ],
          const SizedBox(height: 10),
          const SectionLabel('Test history'),
          const SizedBox(height: 8),
          for (final s in sessions.where((s) => s.test != null))
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(s.type.icon, color: context.oc.inkSoft),
              title: Text('${s.type.title} · ${s.test!['summary']}', style: context.text.titleSmall),
              subtitle: Text('${s.startedAt.day}/${s.startedAt.month}/${s.startedAt.year}${s.isDemo ? ' · demo' : ''}',
                  style: context.text.bodySmall),
              trailing: s.flags.isEmpty ? null : Icon(Icons.flag_outlined, color: context.oc.watch, size: 18),
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => SessionDetailScreen(sessionId: s.id))),
            ),
          if (!sessions.any((s) => s.test != null)) Text('No tests yet.', style: context.text.bodyMedium),
        ],
      ),
    );
  }
}

enum _Stage { intro, countdown, running, saving, done }

class GuidedTestScreen extends ConsumerStatefulWidget {
  final SessionType type;
  const GuidedTestScreen({super.key, required this.type});
  @override
  ConsumerState<GuidedTestScreen> createState() => _GuidedTestScreenState();
}

class _GuidedTestScreenState extends ConsumerState<GuidedTestScreen> {
  _Stage _stage = _Stage.intro;
  int _count = 3;
  Timer? _timer;
  DateTime? _start;
  double _elapsed = 0;
  String _live = '';
  SessionRecord? _result;

  SessionType get t => widget.type;

  @override
  void dispose() {
    _timer?.cancel();
    if (_stage == _Stage.running) ref.read(liveProvider.notifier).cancelRecording();
    super.dispose();
  }

  void _go() {
    setState(() {
      _stage = _Stage.countdown;
      _count = 3;
    });
    _timer = Timer.periodic(const Duration(seconds: 1), (tm) {
      if (_count > 1) {
        setState(() => _count--);
        return;
      }
      tm.cancel();
      if (!ref.read(liveProvider.notifier).startRecording(t)) return;
      _start = DateTime.now();
      setState(() => _stage = _Stage.running);
      _timer = Timer.periodic(const Duration(milliseconds: 200), (_) => _tick());
    });
  }

  void _tick() {
    final rec = ref.read(liveProvider.notifier).recorder;
    if (rec == null) return;
    _elapsed = DateTime.now().difference(_start!).inMilliseconds / 1000;
    final s = rec.session;
    var finished = t.seconds != null && _elapsed >= t.seconds!;
    switch (t) {
      case SessionType.chairStand:
        _live = '${countChairStands(s, thighOk: rec.thighOk)} stands';
      case SessionType.tug:
        final r = tugTiming(s, thighOk: rec.thighOk, strideTimes: rec.strideTimes);
        _live = r.seconds != null ? '${r.seconds!.toStringAsFixed(1)} s' : '${_elapsed.toStringAsFixed(1)} s';
        if (r.seconds != null || _elapsed > 60) finished = true;
      case SessionType.romTest:
        final r = romTest(s);
        _live = r == null ? '—' : 'Now ${rec.snapshot.kneeAngle.round()}° · max ${r.maxFlexion.round()}°';
      case SessionType.balance:
        final r = balanceTest(s);
        _live = '${r.heldSeconds.toStringAsFixed(1)} s';
        final touched = r.heldSeconds > 1 && s.isNotEmpty && s.last.t - (s.first.t + r.heldSeconds) > 1.5 &&
            s.last.total < kBalanceTouchdownPct;
        if (touched) finished = true;
      default:
        break;
    }
    setState(() {});
    if (finished) _finish();
  }

  Future<void> _finish() async {
    if (_stage != _Stage.running) return;
    _timer?.cancel();
    setState(() => _stage = _Stage.saving);
    final ctl = ref.read(liveProvider.notifier);
    final rec = ctl.recorder;
    if (rec == null) return;
    final s = rec.session;
    Map<String, dynamic> test;
    final flags = <GaitFlag>[];
    switch (t) {
      case SessionType.chairStand:
        final n = countChairStands(s, thighOk: rec.thighOk);
        test = {'reps': n, 'summary': '$n stands in 30 s', 'method': rec.thighOk ? 'thigh angle' : 'foot load'};
        if (n < kChairStandLowReps) {
          test['note'] = 'Below the $kChairStandLowReps-stand screening cut-off (age norms vary).';
          flags.add(GaitFlag('low_chair_stand', FlagSeverity.watch,
              'Fewer chair stands than typical. Leg-strength exercises may help.',
              '30-s chair stand: $n reps (< $kChairStandLowReps).'));
        }
      case SessionType.tug:
        final r = tugTiming(s, thighOk: rec.thighOk, strideTimes: rec.strideTimes);
        final sec = r.seconds;
        test = {'seconds': sec, 'summary': sec == null ? 'Not completed' : '${sec.toStringAsFixed(1)} s'};
        if (sec != null && sec >= kTugSlowSeconds) {
          test['note'] = 'At or above the $kTugSlowSeconds s screening cut-off.';
          flags.add(GaitFlag('slow_tug', FlagSeverity.watch,
              'The up-and-go took longer than typical. Walk with care and keep active.',
              'TUG ${sec.toStringAsFixed(1)} s (≥ $kTugSlowSeconds s).'));
        }
      case SessionType.romTest:
        final r = romTest(s);
        test = {
          'max_flexion_deg': r?.maxFlexion,
          'max_extension_deg': r?.maxExtension,
          'summary': r == null ? 'No data' : 'Bend ${r.maxFlexion.round()}°, straighten ${r.maxExtension.round()}°',
        };
        if (r != null && r.maxFlexion < kRomFlexionLowDeg) {
          flags.add(GaitFlag('low_flexion_rom', FlagSeverity.watch,
              'Your knee does not bend as far as typical. Gentle bending exercises may help.',
              'Active knee flexion ${r.maxFlexion.round()}° (< $kRomFlexionLowDeg°).'));
        }
        if (r != null && r.extensionDeficit > kRomExtensionDeficitDeg) {
          flags.add(GaitFlag('extension_deficit', FlagSeverity.watch,
              'Your knee does not fully straighten.',
              'Extension deficit ${r.extensionDeficit.round()}° (> $kRomExtensionDeficitDeg°).'));
        }
      case SessionType.balance:
        final r = balanceTest(s);
        test = {
          'held_s': r.heldSeconds,
          'summary': 'Held ${r.heldSeconds.toStringAsFixed(1)} s',
          if (r.metrics != null) 'sway_area': r.metrics!.swayArea,
        };
      default:
        test = {'summary': ''};
    }
    if (rec.thighOk == false) test['knee_estimate'] = true;
    final saved = await ctl.stopRecording(test: test, extraFlags: flags);
    if (!mounted) return;
    setState(() {
      _result = saved;
      _stage = _Stage.done;
    });
  }

  @override
  Widget build(BuildContext context) {
    final live = ref.watch(liveProvider);
    final c = context.oc;
    Widget body;
    switch (_stage) {
      case _Stage.intro:
        final ready = live.connected && !live.needsCalibration;
        body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(t.blurb, style: context.text.bodyLarge),
          const SizedBox(height: 16),
          for (var i = 0; i < t.steps.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Container(
                  width: 26,
                  height: 26,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: c.line)),
                  child: Text('${i + 1}', style: context.text.labelMedium),
                ),
                const SizedBox(width: 12),
                Expanded(child: Text(t.steps[i], style: context.text.bodyLarge)),
              ]),
            ),
          const SizedBox(height: 8),
          AlertStrip(text: 'Stop if you feel pain or unsteady. Keep support within reach.', color: c.watch, icon: Icons.shield_outlined),
          if (live.isDemo) ...[
            const SizedBox(height: 10),
            AlertStrip(
              text: 'Demo mode replays a walking recording, so test results will not be meaningful.',
              color: c.inkMuted,
            ),
          ],
          const SizedBox(height: 20),
          FilledButton(
            onPressed: ready ? _go : null,
            child: Text(ready ? 'Start' : (live.needsCalibration ? 'Calibrate first' : 'Waiting for the sensor…')),
          ),
        ]);
      case _Stage.countdown:
        body = SizedBox(height: 260, child: Center(child: Text('$_count', style: context.text.displayLarge!.copyWith(fontSize: 96))));
      case _Stage.running:
      case _Stage.saving:
        final snap = live.recordingSnapshot;
        body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          OcCard(
            padding: const EdgeInsets.all(24),
            child: Column(children: [
              Text(_live, style: context.text.displayMedium!.copyWith(fontFeatures: tabular), textAlign: TextAlign.center),
              const SizedBox(height: 8),
              if (t.seconds != null)
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: LinearProgressIndicator(
                    value: (_elapsed / t.seconds!).clamp(0, 1),
                    minHeight: 8,
                    color: c.ink,
                    backgroundColor: c.surfaceHigh,
                  ),
                ),
              const SizedBox(height: 8),
              Text('${_elapsed.toStringAsFixed(0)} s', style: context.text.bodySmall),
            ]),
          ),
          const SizedBox(height: 12),
          if (snap != null)
            OcCard(
              child: Row(children: [
                SizedBox(width: 90, child: FootHeatmap(pct: snap.pct, showLabels: false)),
                const SizedBox(width: 20),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const SectionLabel('Knee bend'),
                    Text('${snap.kneeAngle.round()}°', style: context.text.displaySmall!.copyWith(fontFeatures: tabular)),
                    const SizedBox(height: 8),
                    const SectionLabel('Foot load'),
                    Text('${snap.pct.fold(0.0, (a, b) => a + b).round()}% BW', style: context.text.titleLarge),
                  ]),
                ),
              ]),
            ),
          const SizedBox(height: 16),
          OutlinedButton(
            onPressed: _stage == _Stage.saving ? null : _finish,
            child: Text(_stage == _Stage.saving ? 'Saving…' : 'Finish now'),
          ),
        ]);
      case _Stage.done:
        final r = _result;
        body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          OcCard(
            padding: const EdgeInsets.all(24),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const SectionLabel('Result'),
              const SizedBox(height: 6),
              Text('${r?.test?['summary'] ?? '—'}', style: context.text.displaySmall),
              if (r?.test?['note'] != null) ...[
                const SizedBox(height: 8),
                Text('${r!.test!['note']}', style: context.text.bodyMedium),
              ],
              for (final f in r?.flags ?? const <GaitFlag>[]) ...[
                const SizedBox(height: 10),
                AlertStrip(text: f.userText, color: c.watch, icon: Icons.lightbulb_outline),
              ],
            ]),
          ),
          const SizedBox(height: 16),
          if (r != null)
            FilledButton(
              onPressed: () => Navigator.of(context).pushReplacement(
                MaterialPageRoute<void>(builder: (_) => SessionDetailScreen(sessionId: r.id)),
              ),
              child: const Text('See details'),
            ),
          const SizedBox(height: 8),
          OutlinedButton(onPressed: () => setState(() => _stage = _Stage.intro), child: const Text('Do it again')),
        ]);
    }
    return Scaffold(
      appBar: AppBar(title: Text(t.title)),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 32), children: [body]),
    );
  }
}
