import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/session_models.dart';
import '../../state/providers.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// Requests advice for [record] (if it has none yet) and shows it as cards.
Future<AiAdvice> requestAdvice(WidgetRef ref, SessionRecord record) async {
  final n = ref.read(sessionsProvider.notifier);
  final a = await ref.read(aiServiceProvider).advise(
    metrics: record.metrics,
    flags: record.flags,
    persistentFlags: n.persistentFlags(),
    window: '${record.type.title}, ${record.duration.inMinutes} min',
  );
  await n.setAdvice(record, a);
  return a;
}

class AdviceView extends StatelessWidget {
  final AiAdvice advice;
  const AdviceView({super.key, required this.advice});

  @override
  Widget build(BuildContext context) {
    final c = context.oc;
    Widget card(String label, List<Widget> children, {IconData? icon}) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: OcCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              if (icon != null) ...[Icon(icon, size: 18, color: c.inkSoft), const SizedBox(width: 8)],
              SectionLabel(label),
            ]),
            const SizedBox(height: 10),
            ...children,
          ],
        ),
      ),
    );
    Widget bullet(String t) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.only(top: 8, right: 10),
          child: Container(width: 5, height: 5, decoration: BoxDecoration(color: c.inkSoft, shape: BoxShape.circle)),
        ),
        Expanded(child: Text(t, style: context.text.bodyLarge)),
      ]),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(children: [
          Icon(advice.fromAi ? Icons.auto_awesome_outlined : Icons.menu_book_outlined, size: 16, color: c.inkMuted),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              advice.fromAi ? 'AI advice from your session numbers' : 'Built-in tips (AI not connected)',
              style: context.text.bodySmall,
            ),
          ),
        ]),
        const SizedBox(height: 10),
        if (advice.seeDoctor)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: AlertStrip(
              text: 'Consider seeing a doctor or physiotherapist. ${advice.reason}',
              color: c.alert,
              icon: Icons.local_hospital_outlined,
            ),
          ),
        card('Summary', [Text(advice.summary, style: context.text.titleLarge)]),
        if (advice.concerns.isNotEmpty)
          card('What stood out', [for (final t in advice.concerns) bullet(t)], icon: Icons.visibility_outlined),
        if (advice.exercises.isNotEmpty)
          card('Exercises to try', [
            for (final e in advice.exercises)
              Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(child: Text(e.name, style: context.text.titleMedium)),
                    if (e.dose.isNotEmpty) Text(e.dose, style: context.text.labelMedium),
                  ]),
                  if (e.how.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(e.how, style: context.text.bodyMedium),
                  ],
                ]),
              ),
          ], icon: Icons.fitness_center_outlined),
        if (advice.lifestyleTips.isNotEmpty)
          card('Everyday habits', [for (final t in advice.lifestyleTips) bullet(t)], icon: Icons.wb_sunny_outlined),
        if (advice.footwearTips.isNotEmpty)
          card('Footwear', [for (final t in advice.footwearTips) bullet(t)], icon: Icons.hiking_outlined),
        if (!advice.seeDoctor && advice.reason.isNotEmpty)
          card('When to see a doctor', [Text(advice.reason, style: context.text.bodyLarge)], icon: Icons.local_hospital_outlined),
        const SizedBox(height: 4),
        Text(
          'This is general guidance from a screening prototype, not a diagnosis or treatment plan. '
          'Stop any exercise that causes pain, and see a doctor or physiotherapist about pain, swelling, locking or giving way.',
          style: context.text.bodySmall,
        ),
      ],
    );
  }
}

/// Tab: advice for the latest session.
class AdviceScreen extends ConsumerStatefulWidget {
  const AdviceScreen({super.key});
  @override
  ConsumerState<AdviceScreen> createState() => _AdviceScreenState();
}

class _AdviceScreenState extends ConsumerState<AdviceScreen> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final sessions = ref.watch(sessionsProvider).value ?? const [];
    final latest = sessions.where((s) => s.type == SessionType.walk || s.type == SessionType.free).firstOrNull ??
        sessions.firstOrNull;
    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          Text('AI advice', style: context.text.displaySmall),
          const SizedBox(height: 6),
          Text(
            latest == null
                ? 'Record a walk on the Live tab, then come back for advice.'
                : 'Based on your ${latest.type.title.toLowerCase()} on ${_d(latest.startedAt)}. Only summary numbers are sent, never raw sensor data.',
            style: context.text.bodyMedium,
          ),
          const SizedBox(height: 16),
          if (latest != null) ...[
            if (latest.advice != null) AdviceView(advice: latest.advice!),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _busy
                  ? null
                  : () async {
                      setState(() => _busy = true);
                      await requestAdvice(ref, latest);
                      if (mounted) setState(() => _busy = false);
                    },
              icon: _busy
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.auto_awesome_outlined),
              label: Text(latest.advice == null ? 'Get AI advice' : 'Refresh advice'),
            ),
          ],
        ],
      ),
    );
  }

  static String _d(DateTime t) =>
      '${t.day}/${t.month} at ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
}
