import 'package:flutter_test/flutter_test.dart';
import 'package:osteocare_ai/analysis/gait.dart';
import 'package:osteocare_ai/data/ai_repository.dart';
import 'package:osteocare_ai/data/models.dart';
import 'package:osteocare_ai/data/sensor_repository.dart';
import 'package:osteocare_ai/data/synthetic.dart';
import 'package:osteocare_ai/features/insights/insights_screen.dart';

import 'helpers.dart';

class _FailingAi implements AiRepository {
  @override
  Future<AiAdvice> recommend({required String window, required GaitMetrics metrics, required List<ScreeningFlag> flags}) =>
      Future.error(const DataException('The ai-recommend function is not deployed on this Supabase project yet.'));
}

class _NoRowsRepo extends MockSensorRepository {
  _NoRowsRepo() : super(now: () => fixedNow);
  @override
  Future<List<SensorReading>> readings(String deviceId, {required DateTime from, DateTime? to, int limit = 6000}) async => [];
  @override
  Stream<List<SensorReading>> liveInserts(String deviceId) => const Stream.empty();
}

void main() {
  testWidgets('Insights: normal walk has no knee flags and AI advice renders', (tester) async {
    await pumpScreen(tester, const InsightsScreen());

    expect(find.text('Insights'), findsOneWidget);
    expect(find.text('Summary'), findsOneWidget);
    expect(find.text('Limited knee bend while walking'), findsNothing);

    await tester.scrollUntilVisible(find.text('Get AI advice'), 300);
    await tester.tap(find.text('Get AI advice'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    await tester.scrollUntilVisible(find.text('When to see a professional'), 300);
    expect(find.text('When to see a professional'), findsOneWidget);
    expect(find.textContaining('Risk:'), findsOneWidget);
    expect(find.text('Strengthen the thigh'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await unmount(tester);
  });

  testWidgets('Insights: stiff walk is flagged with attention status', (tester) async {
    await pumpScreen(
      tester,
      const InsightsScreen(),
      repo: MockSensorRepository(now: () => fixedNow, gait: const SyntheticGait(style: GaitStyle.stiff)),
    );
    expect(find.text('Needs attention'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Limited knee bend while walking'), 200);
    expect(find.text('Limited knee bend while walking'), findsOneWidget);
    expect(find.textContaining('estimate (one motion sensor)'), findsWidgets);
    // Never diagnosis wording.
    expect(find.textContaining('osteoarthritis'), findsNothing);
    expect(find.textContaining('diagnosed'), findsNothing);
    await unmount(tester);
  });

  testWidgets('Insights: AI error is shown with a retry button', (tester) async {
    await pumpScreen(tester, const InsightsScreen(), ai: _FailingAi());
    await tester.scrollUntilVisible(find.text('Get AI advice'), 300);
    await tester.tap(find.text('Get AI advice'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.scrollUntilVisible(find.text('Try again'), 200);
    expect(find.textContaining('not deployed'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('Insights: no-data state', (tester) async {
    await pumpScreen(tester, const InsightsScreen(), repo: _NoRowsRepo());
    expect(find.textContaining('Not enough data'), findsOneWidget);
    expect(find.text('Get AI advice'), findsNothing);
    await unmount(tester);
  });
}
