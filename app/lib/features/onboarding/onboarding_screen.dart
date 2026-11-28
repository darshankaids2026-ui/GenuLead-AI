import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/config.dart';
import '../../core/theme.dart';
import '../../state/providers.dart';
import '../../widgets/body_graphics.dart';
import '../../widgets/common.dart';

class OnboardingScreen extends StatelessWidget {
  const OnboardingScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      backgroundColor: OcColors.ink,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(34),
                child: Container(color: OcColors.cardDeep, child: const _StackedCards()),
              ),
            ),
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(24, 28, 24, 20),
              decoration: BoxDecoration(color: OcColors.background, borderRadius: BorderRadius.circular(34)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Supporting your journey to healthier knees', style: t.displayMedium),
                const SizedBox(height: 10),
                Text(
                  'See foot pressure and knee motion from your OsteoCare wearable, and get gentle, '
                  'practical tips. A screening aid, not a diagnosis.',
                  style: t.bodyMedium?.copyWith(color: OcColors.inkSoft),
                ),
                const SizedBox(height: 22),
                FilledButton(
                  onPressed: () => context.go('/welcome/setup'),
                  child: const Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Text('Get Started'),
                    SizedBox(width: 8),
                    Icon(Icons.chevron_right, size: 20),
                  ]),
                ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Illustration: tilted cards for pressure, knee angle and a trend chart.
class _StackedCards extends StatelessWidget {
  const _StackedCards();

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return LayoutBuilder(builder: (context, c) {
      final w = c.maxWidth, h = c.maxHeight;
      Widget tilt(double deg, Widget child) => Transform.rotate(angle: deg * math.pi / 180, child: child);
      return Stack(clipBehavior: Clip.hardEdge, children: [
        Positioned(
          right: -20,
          top: h * 0.06,
          width: w * 0.78,
          child: tilt(-7, OcCard(
            color: OcColors.card,
            padding: const EdgeInsets.all(20),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Foot pressure', style: t.labelMedium),
              const SizedBox(height: 6),
              Text('Heel · Ball · Toe', style: t.titleLarge),
              const SizedBox(height: 14),
              for (final (label, v) in [('Heel', 0.8), ('Ball', 0.62), ('Toe', 0.35)])
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(children: [
                    SizedBox(width: 38, child: Text(label, style: t.labelSmall)),
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: LinearProgressIndicator(
                          value: v,
                          minHeight: 8,
                          backgroundColor: OcColors.surface,
                          color: OcColors.ink,
                        ),
                      ),
                    ),
                  ]),
                ),
            ]),
          )),
        ),
        Positioned(
          left: -14,
          top: h * 0.30,
          width: w * 0.42,
          child: tilt(-5, OcCard(
            color: OcColors.surface,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const BigValue('58', '°', size: 34),
              const SizedBox(height: 6),
              Text('knee angle', style: t.labelSmall),
              const SizedBox(height: 6),
              const Align(alignment: Alignment.centerRight, child: KneeMark(size: 40)),
            ]),
          )),
        ),
        Positioned(
          left: w * 0.08,
          right: -30,
          bottom: -10,
          height: h * 0.40,
          child: tilt(-6, OcCard(
            color: OcColors.background,
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              const BigValue('62', '°', size: 30),
              Text('range of motion', style: t.labelSmall),
              const Expanded(child: CustomPaint(painter: _CurvePainter(), size: Size.infinite)),
            ]),
          )),
        ),
      ]);
    });
  }
}

class _CurvePainter extends CustomPainter {
  const _CurvePainter();
  @override
  void paint(Canvas canvas, Size s) {
    final p = Path()
      ..moveTo(0, s.height * 0.35)
      ..cubicTo(s.width * 0.25, s.height * 0.30, s.width * 0.30, s.height * 0.95, s.width * 0.55, s.height * 0.80)
      ..cubicTo(s.width * 0.75, s.height * 0.65, s.width * 0.80, s.height * 0.25, s.width * 0.92, s.height * 0.18);
    final fill = Path.from(p)
      ..lineTo(s.width * 0.92, s.height)
      ..lineTo(0, s.height)
      ..close();
    canvas.drawPath(
      fill,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [OcColors.ink.withValues(alpha: 0.10), OcColors.ink.withValues(alpha: 0)],
        ).createShader(Offset.zero & s),
    );
    canvas.drawPath(
      p,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = OcColors.ink,
    );
    canvas.drawCircle(Offset(s.width * 0.92, s.height * 0.18), 5, Paint()..color = OcColors.ink);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Name and device ID, saved on the phone.
class SetupScreen extends ConsumerStatefulWidget {
  const SetupScreen({super.key});
  @override
  ConsumerState<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends ConsumerState<SetupScreen> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _device;

  @override
  void initState() {
    super.initState();
    final s = ref.read(settingsProvider);
    _name = TextEditingController(text: s.name);
    _device = TextEditingController(text: s.deviceId);
  }

  @override
  void dispose() {
    _name.dispose();
    _device.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    await ref.read(settingsProvider.notifier).completeOnboarding(name: _name.text, deviceId: _device.text);
    if (mounted) context.go('/home');
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.go('/welcome'),
        ),
      ),
      body: SafeArea(
        child: Form(
          key: _form,
          child: ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 24), children: [
            Text('Let’s set you up', style: t.displayMedium),
            const SizedBox(height: 8),
            Text('This stays on your phone.', style: t.bodyMedium?.copyWith(color: OcColors.inkSoft)),
            const SizedBox(height: 28),
            TextFormField(
              controller: _name,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(labelText: 'Your name'),
              validator: (v) => (v == null || v.trim().isEmpty) ? 'Please enter your name' : null,
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _device,
              decoration: const InputDecoration(
                labelText: 'Device ID',
                helperText: 'Printed in the ESP32 sketch as DEVICE_ID (default ${AppConfig.defaultDeviceId})',
                helperMaxLines: 2,
              ),
              validator: (v) =>
                  (v != null && v.trim().contains(' ')) ? 'Device IDs have no spaces' : null,
              onFieldSubmitted: (_) => _save(),
            ),
            const SizedBox(height: 28),
            FilledButton(onPressed: _save, child: const Text('Continue')),
            const SizedBox(height: 8),
            const Disclaimer(),
          ]),
        ),
      ),
    );
  }
}
