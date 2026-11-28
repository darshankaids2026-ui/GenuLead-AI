import 'package:flutter_test/flutter_test.dart';
import 'package:osteocare_ai/analysis/gait.dart';
import 'package:osteocare_ai/data/models.dart';
import 'package:osteocare_ai/data/synthetic.dart';

void main() {
  final start = DateTime(2026, 11, 28, 9);
  final end = start.add(const Duration(minutes: 5));

  test('normal synthetic walk: steps counted, no knee flags', () {
    final rows = const SyntheticGait(style: GaitStyle.normal).range(start, end);
    final m = computeMetrics(rows);
    final codes = computeFlags(m).map((f) => f.code).toSet();
    // ~5 min, walking 40 of every 52 s, 1.1 s stride, 2 steps per stride.
    expect(m.stepsEstimate, inInclusiveRange(380, 460));
    expect(m.kneeRom, greaterThan(45));
    expect(m.loadingFlexion, greaterThan(Thresholds.stiffLoadingDeg));
    expect(codes, isNot(contains('low_knee_rom_walking')));
    expect(codes, isNot(contains('stiff_landing')));
    expect(codes, isNot(contains('hard_impacts')));
    expect(m.singleMpu, isTrue);
  });

  test('stiff synthetic walk: limited bend, stiff landing and impacts flagged', () {
    final rows = const SyntheticGait(style: GaitStyle.stiff).range(start, end);
    final m = computeMetrics(rows);
    final codes = computeFlags(m).map((f) => f.code).toSet();
    expect(codes, containsAll(['low_knee_rom_walking', 'stiff_landing', 'hard_impacts']));
    expect(overallStatus(m, computeFlags(m)), OverallStatus.attention);
  });

  test('constant heel preload is not counted as steps', () {
    final rows = [
      for (var i = 0; i < 300; i++)
        SensorReading(
          recordedAt: start.add(Duration(milliseconds: 200 * i)),
          deviceId: 'x',
          heelKpa: 180 + (i % 3).toDouble(),
          ballKpa: 40,
          toeKpa: 10,
        ),
    ];
    expect(estimateSteps(rows), 0);
  });

  test('too few rows gives no flags', () {
    final rows = const SyntheticGait().range(start, start.add(const Duration(seconds: 5)));
    final m = computeMetrics(rows);
    expect(m.enoughData, isFalse);
    expect(computeFlags(m), isEmpty);
    expect(overallStatus(m, const []), OverallStatus.noData);
  });

  test('parses a realtime payload row', () {
    final r = SensorReading.fromJson({
      'recorded_at': '2026-11-28T03:00:00Z',
      'device_id': 'esp32-leg-01',
      'heel_kpa': 92,
      'ball_kpa': 40.5,
      'toe_kpa': null,
      'knee_angle': '58.2',
      'single_mpu': true,
      'shank_ax': 1, 'shank_ay': 0, 'shank_az': 0,
    });
    expect(r.heelKpa, 92.0);
    expect(r.toeKpa, isNull);
    expect(r.kneeAngle, closeTo(58.2, 1e-9));
    expect(r.singleMpu, isTrue);
    expect(r.shankAccelG, closeTo(1, 1e-9));
  });

  test('AI reply parsing', () {
    final a = AiAdvice.fromJson({
      'summary': 's',
      'risk_level': 'watch',
      'recommendations': [
        {'title': 'A', 'detail': 'B'},
        'plain',
      ],
      'see_professional': 'p',
    });
    expect(a.risk, RiskLevel.watch);
    expect(a.recommendations.length, 2);
    expect(a.recommendations.last.title, 'plain');
  });
}
