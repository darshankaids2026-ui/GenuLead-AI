import '../analysis/session_analysis.dart';
import 'app_config.dart';
import 'session_models.dart';

/// Calls the `ai-recommend` Edge Function with summary metrics + flags only
/// (never raw samples). Falls back to built-in tips when AI is unreachable.
class AiService {
  Future<AiAdvice> advise({
    required Map<String, dynamic> metrics,
    required List<GaitFlag> flags,
    required Map<String, int> persistentFlags,
    String window = 'last session',
  }) async {
    final c = AppConfig.client;
    if (c != null) {
      try {
        final m = Map<String, dynamic>.of(metrics)..remove('curves');
        final res = await c.functions.invoke(
          'ai-recommend',
          body: {
            'schema': 'v2',
            'window': window,
            'metrics': m,
            'flags': [
              for (final f in flags)
                {'code': f.code, 'severity': f.severity.name, 'message': f.clinicalText},
            ],
            'persistent_flags': persistentFlags,
          },
        );
        final data = res.data;
        if (data is Map && data['error'] == null && data['summary'] != null) {
          return AiAdvice.fromJson(data.cast<String, dynamic>(), fromAi: true);
        }
      } catch (_) {
        // fall through to offline tips
      }
    }
    return offlineAdvice(flags, persistentFlags);
  }

  /// Rule-based tips so the screen is never empty (demo, offline, no key).
  static AiAdvice offlineAdvice(List<GaitFlag> flags, Map<String, int> persistent) {
    final codes = flags.map((f) => f.code).toSet();
    final ex = <({String name, String how, String dose})>[
      if (codes.contains('stiff_knee'))
        (name: 'Heel slides', how: 'Lying on your back, slowly slide your heel towards you to bend the knee, then straighten.', dose: '2 x 10, daily'),
      (name: 'Straight-leg raise', how: 'Lying down, tighten the thigh and lift the straight leg to the height of the other bent knee.', dose: '2 x 10, daily'),
      (name: 'Sit-to-stand', how: 'Stand up from a chair without using your hands, then sit down slowly.', dose: '2 x 8, daily'),
      if (codes.contains('knee_wobble') || codes.contains('poor_balance'))
        (name: 'Supported single-leg stand', how: 'Hold a counter and stand on one leg, keeping the knee soft and over the toes.', dose: '3 x 20 s each leg'),
    ];
    final persistentRed = persistent.values.any((v) => v >= 3);
    final alerts = flags.where((f) => f.severity == FlagSeverity.alert).length;
    final see = persistentRed || alerts >= 2;
    return AiAdvice(
      summary: flags.isEmpty
          ? 'Your walking pattern looked steady in this session. Keep moving regularly.'
          : 'A few things stood out in this session. The tips below are general, low-risk ideas.',
      concerns: [for (final f in flags.take(4)) f.userText],
      exercises: ex.take(4).toList(),
      lifestyleTips: const [
        'Break up long sitting with a short walk every 30-45 minutes.',
        'Warm up with 5 minutes of easy walking before longer walks.',
      ],
      footwearTips: [
        if (codes.contains('high_impact') || codes.contains('high_loading_rate'))
          'Choose shoes with a cushioned heel.',
        if (codes.contains('forefoot_overload'))
          'Avoid high heels; a slightly cushioned forefoot can help.',
      ],
      seeDoctor: see,
      reason: see
          ? 'Some flags keep coming back, so a check with a doctor or physiotherapist is a good idea.'
          : 'Nothing here needs a doctor right now, but see one if you have pain, swelling, locking or giving way.',
      generatedAt: DateTime.now(),
      fromAi: false,
    );
  }
}
