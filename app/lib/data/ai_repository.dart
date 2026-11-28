import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../analysis/gait.dart';
import 'models.dart';
import 'sensor_repository.dart';

/// Calls the ai-recommend Edge Function (default schema):
/// POST {window, metrics, flags} -> {summary, risk_level, recommendations, see_professional}
/// Only summary numbers and flags are sent, never raw readings.
abstract class AiRepository {
  Future<AiAdvice> recommend({
    required String window,
    required GaitMetrics metrics,
    required List<ScreeningFlag> flags,
  });
}

class SupabaseAiRepository implements AiRepository {
  final SupabaseClient client;
  SupabaseAiRepository(this.client);

  @override
  Future<AiAdvice> recommend({
    required String window,
    required GaitMetrics metrics,
    required List<ScreeningFlag> flags,
  }) async {
    try {
      final res = await client.functions.invoke('ai-recommend', body: {
        'window': window,
        'metrics': metrics.toJson(),
        'flags': [for (final f in flags) f.toJson()],
      }).timeout(const Duration(seconds: 45));
      final data = res.data;
      if (data is Map && data['error'] != null) {
        throw DataException('AI advice failed: ${data['error']}');
      }
      if (data is! Map || data['summary'] == null) {
        throw const DataException('AI advice came back in an unexpected format.');
      }
      return AiAdvice.fromJson(data.cast<String, dynamic>());
    } on FunctionException catch (e) {
      final d = e.details;
      final msg = d is Map && d['error'] != null ? '${d['error']}' : (e.reasonPhrase ?? 'HTTP ${e.status}');
      if (e.status == 404) {
        throw const DataException('The ai-recommend function is not deployed on this Supabase project yet.');
      }
      if (e.status == 401) {
        throw const DataException('ai-recommend refused the request. Turn off "Verify JWT" for the function.');
      }
      throw DataException('AI advice failed: $msg');
    } on TimeoutException {
      throw const DataException('The AI took too long to answer. Try again.');
    } on DataException {
      rethrow;
    } catch (e) {
      throw DataException('Could not reach the AI service ($e).');
    }
  }
}

/// Offline advice for demo builds without Supabase, and for tests.
class OfflineAiRepository implements AiRepository {
  final Duration delay;
  const OfflineAiRepository({this.delay = const Duration(milliseconds: 600)});

  @override
  Future<AiAdvice> recommend({
    required String window,
    required GaitMetrics metrics,
    required List<ScreeningFlag> flags,
  }) async {
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    final codes = flags.map((f) => f.code).toSet();
    final attention = flags.any((f) => f.level == FlagLevel.attention);
    final recs = <Recommendation>[
      if (codes.contains('low_knee_rom_walking') || codes.contains('stiff_landing'))
        const Recommendation('Gentle knee bends daily',
            'Heel slides and sit-to-stands keep the knee moving through its full range. Stop if they hurt.'),
      if (codes.contains('heel_dominant_load') || codes.contains('high_peak_pressure') || codes.contains('hard_impacts'))
        const Recommendation('Soften each landing',
            'Take slightly shorter steps and let the knee bend a little as the heel lands. Cushioned shoes help.'),
      if (codes.contains('toe_dominant_load'))
        const Recommendation('Roll heel to toe',
            'Let the heel touch first, then roll through the foot. Check that shoes are not too tight at the toes.'),
      if (codes.contains('side_to_side_wobble'))
        const Recommendation('Balance practice',
            'Stand on one leg near a wall for 20–30 seconds, three times a side, and add side-lying leg raises.'),
      const Recommendation('Strengthen the thigh',
          'Straight-leg raises (2 × 10) support the knee. Build up slowly over a few weeks.'),
      const Recommendation('Break up long sitting',
          'Stand and walk for a few minutes every 30–45 minutes to keep the joint moving.'),
    ];
    return AiAdvice(
      summary: flags.isEmpty
          ? 'Your readings over the $window look steady, with no screening flags. Keep up regular, comfortable walking.'
          : 'Over the $window the sensors showed ${flags.length} pattern${flags.length == 1 ? '' : 's'} worth watching. '
              'These are screening signals, not a diagnosis.',
      risk: flags.isEmpty ? RiskLevel.low : (attention ? RiskLevel.attention : RiskLevel.watch),
      recommendations: recs.take(4).toList(),
      seeProfessional: attention
          ? 'Book a check with a physiotherapist or doctor if these patterns keep showing up, or sooner with pain, swelling, locking or the knee giving way.'
          : 'See a physiotherapist or doctor if you notice pain, swelling, locking or the knee giving way.',
      generatedAt: DateTime.now(),
      isOffline: true,
    );
  }
}
