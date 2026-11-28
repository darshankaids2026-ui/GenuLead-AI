import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../analysis/calibration.dart';
import '../../analysis/constants.dart';
import '../../analysis/models.dart';
import '../../state/providers.dart';
import '../theme.dart';
import '../widgets/common.dart';

enum _Phase { ready, countdown, capturing, checked, done }

class CalibrationScreen extends ConsumerStatefulWidget {
  const CalibrationScreen({super.key});
  @override
  ConsumerState<CalibrationScreen> createState() => _CalibrationScreenState();
}

class _CalibrationScreenState extends ConsumerState<CalibrationScreen> {
  CalibrationBuilder? _builder;
  int _stepIndex = 0;
  _Phase _phase = _Phase.ready;
  int _count = 3;
  double _progress = 0;
  StepCheck? _check;
  String? _saveNote;
  Timer? _timer;
  StreamSubscription<SensorSample>? _sub;
  final List<SensorSample> _captured = [];

  CalibrationStep get _step => CalibrationStep.values[_stepIndex];

  @override
  void dispose() {
    _timer?.cancel();
    _sub?.cancel();
    super.dispose();
  }

  void _restart() {
    _timer?.cancel();
    _sub?.cancel();
    setState(() {
      _builder = CalibrationBuilder(ref.read(settingsProvider).activeDeviceId);
      _stepIndex = 0;
      _phase = _Phase.ready;
      _check = null;
      _saveNote = null;
    });
  }

  void _begin() {
    _builder ??= CalibrationBuilder(ref.read(settingsProvider).activeDeviceId);
    setState(() {
      _phase = _Phase.countdown;
      _count = 3;
      _check = null;
    });
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (_count > 1) {
        setState(() => _count--);
      } else {
        t.cancel();
        _capture();
      }
    });
  }

  void _capture() {
    _captured.clear();
    final need = (_step.seconds * kSampleHz).round();
    final started = DateTime.now();
    setState(() {
      _phase = _Phase.capturing;
      _progress = 0;
    });
    _sub = ref.read(liveProvider.notifier).rawSamples.listen((s) {
      _captured.add(s);
    });
    // Finish on time even if samples are missing (the builder then reports it).
    _timer = Timer.periodic(const Duration(milliseconds: 100), (t) {
      final el = DateTime.now().difference(started).inMilliseconds / 1000;
      setState(() => _progress = (el / _step.seconds).clamp(0, 1));
      if (_captured.length >= need || el >= _step.seconds + 1.5) {
        t.cancel();
        _sub?.cancel();
        _finishStep();
      }
    });
  }

  Future<void> _finishStep() async {
    final check = _builder!.submit(_step, List.of(_captured));
    setState(() {
      _check = check;
      _phase = _Phase.checked;
    });
    if (check.ok && _builder!.complete) {
      final cal = _builder!.build();
      final synced = await ref.read(calibrationProvider.notifier).save(cal);
      if (!mounted) return;
      setState(() {
        _phase = _Phase.done;
        _saveNote = synced
            ? 'Saved to your account and this phone.'
            : 'Saved on this phone. Sign in under Settings to keep it in the cloud.';
      });
    }
  }

  void _next() {
    setState(() {
      if (_check?.ok ?? false) _stepIndex++;
      _phase = _Phase.ready;
      _check = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final live = ref.watch(liveProvider);
    final cal = ref.watch(calibrationProvider).value;
    final c = context.oc;

    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          Row(
            children: [
              Expanded(child: Text('Calibrate', style: context.text.displaySmall)),
              QualityBadge(q: live.quality, connected: live.connected),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Four short steps, about a minute in total. Wear the sensors as you normally would.',
            style: context.text.bodyMedium,
          ),
          const SizedBox(height: 16),
          if (live.isDemo)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: AlertStrip(
                text: 'Demo mode uses a built-in calibration. Switch to the live sensor in Settings to calibrate your own device.',
                color: c.inkMuted,
              ),
            ),
          if (cal != null && _phase != _Phase.done && !live.isDemo)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: AlertStrip(
                text: 'Last calibrated ${_ago(cal.createdAt)}. Running it again replaces it.',
                color: c.good,
                icon: Icons.check_circle_outline,
              ),
            ),
          for (var i = 0; i < CalibrationStep.values.length; i++) ...[
            _StepRow(
              index: i,
              step: CalibrationStep.values[i],
              done: (_builder?.has(CalibrationStep.values[i]) ?? false),
              active: i == _stepIndex && _phase != _Phase.done,
            ),
            const SizedBox(height: 8),
          ],
          const SizedBox(height: 8),
          if (_phase == _Phase.done)
            _DoneCard(cal: cal, note: _saveNote, onAgain: _restart)
          else
            _ActiveCard(
              step: _step,
              phase: _phase,
              count: _count,
              progress: _progress,
              check: _check,
              enabled: live.connected && !live.isDemo,
              onStart: _begin,
              onNext: _next,
            ),
        ],
      ),
    );
  }

  static String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 2) return 'just now';
    if (d.inHours < 1) return '${d.inMinutes} min ago';
    if (d.inDays < 1) return '${d.inHours} h ago';
    return '${d.inDays} days ago';
  }
}

class _StepRow extends StatelessWidget {
  final int index;
  final CalibrationStep step;
  final bool done, active;
  const _StepRow({required this.index, required this.step, required this.done, required this.active});

  @override
  Widget build(BuildContext context) {
    final c = context.oc;
    return Row(
      children: [
        Container(
          width: 28,
          height: 28,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: done ? c.good : (active ? c.ink : Colors.transparent),
            border: Border.all(color: done ? c.good : (active ? c.ink : c.line)),
          ),
          child: done
              ? Icon(Icons.check, size: 16, color: c.bg)
              : Text('${index + 1}', style: context.text.labelMedium!.copyWith(color: active ? c.bg : c.inkMuted)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            step.title,
            style: context.text.titleSmall!.copyWith(color: active || done ? c.ink : c.inkMuted),
          ),
        ),
        Text('${step.seconds.round()} s', style: context.text.bodySmall),
      ],
    );
  }
}

class _ActiveCard extends StatelessWidget {
  final CalibrationStep step;
  final _Phase phase;
  final int count;
  final double progress;
  final StepCheck? check;
  final bool enabled;
  final VoidCallback onStart, onNext;
  const _ActiveCard({
    required this.step,
    required this.phase,
    required this.count,
    required this.progress,
    required this.check,
    required this.enabled,
    required this.onStart,
    required this.onNext,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.oc;
    Widget body;
    switch (phase) {
      case _Phase.ready:
        body = SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: enabled ? onStart : null,
            child: Text(enabled ? 'I\'m in position · start' : 'Waiting for the sensor…'),
          ),
        );
      case _Phase.countdown:
        body = Center(child: Text('$count', style: context.text.displayLarge));
      case _Phase.capturing:
        body = Column(
          children: [
            Text('Hold it…', style: context.text.titleMedium),
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 8,
                color: c.ink,
                backgroundColor: c.surfaceHigh,
              ),
            ),
          ],
        );
      case _Phase.checked:
        final ok = check!.ok;
        body = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AlertStrip(
              text: check!.message,
              color: ok ? c.good : c.alert,
              icon: ok ? Icons.check_circle_outline : Icons.error_outline,
            ),
            const SizedBox(height: 12),
            FilledButton(onPressed: onNext, child: Text(ok ? 'Next step' : 'Try again')),
          ],
        );
      case _Phase.done:
        body = const SizedBox.shrink();
    }
    return OcCard(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionLabel('Step ${step.index + 1} of 4'),
          const SizedBox(height: 6),
          Text(step.title, style: context.text.headlineMedium),
          const SizedBox(height: 8),
          Text(step.instruction, style: context.text.bodyLarge!.copyWith(color: c.inkSoft)),
          const SizedBox(height: 20),
          body,
        ],
      ),
    );
  }
}

class _DoneCard extends StatelessWidget {
  final Calibration? cal;
  final String? note;
  final VoidCallback onAgain;
  const _DoneCard({required this.cal, required this.note, required this.onAgain});

  @override
  Widget build(BuildContext context) {
    return OcCard(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.check_circle_outline, color: context.oc.good, size: 32),
          const SizedBox(height: 10),
          Text('All set', style: context.text.headlineMedium),
          const SizedBox(height: 6),
          Text(note ?? '', style: context.text.bodyMedium),
          if (cal != null) ...[
            const SizedBox(height: 14),
            Text(
              'Body-weight reference ${cal!.fsrBodyRef.toStringAsFixed(1)} · '
              'pressure zero ${cal!.fsrZero.map((v) => v.toStringAsFixed(1)).join(' / ')} · '
              'standing shank tilt ${cal!.shankPitch0.toStringAsFixed(1)}°',
              style: context.text.bodySmall,
            ),
          ],
          const SizedBox(height: 16),
          OutlinedButton(onPressed: onAgain, child: const Text('Calibrate again')),
        ],
      ),
    );
  }
}
