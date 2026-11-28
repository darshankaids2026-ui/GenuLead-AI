import 'package:flutter_test/flutter_test.dart';
import 'package:osteocare_app/analysis/constants.dart';
import 'package:osteocare_app/analysis/live_analyzer.dart';
import 'package:osteocare_app/analysis/session_analysis.dart';
import 'package:osteocare_app/analysis/synthetic.dart';

import 'p0_pipeline_test.dart' show calibrate;

SessionAnalysis analyse(GaitProfile g, {int seed = 5, int strides = 30}) {
  final sim = GaitSimulator(seed: seed);
  final cal = calibrate(sim);
  final rec = sim.session(g, strides: strides);
  final a = LiveAnalyzer(cal);
  for (final s in rec.samples) {
    a.add(s);
  }
  return analyzeSession(a.session);
}

void main() {
  late SessionAnalysis normal, stiff;
  setUpAll(() {
    normal = analyse(GaitProfile.normal);
    stiff = analyse(GaitProfile.stiffKnee, seed: 9);
  });

  group('normal walk', () {
    test('gait events and stance/swing split', () {
      expect(normal.strideCount, inInclusiveRange(27, 29));
      expect(normal.stancePct, closeTo(60, 4));
      expect(normal.swingPct, closeTo(40, 4));
      for (final s in normal.strides) {
        expect(s.ev.heelStrike, lessThanOrEqualTo(s.ev.footFlat));
        expect(s.ev.footFlat, lessThanOrEqualTo(s.ev.heelOff));
        expect(s.ev.heelOff, lessThanOrEqualTo(s.ev.toeOff));
        expect(s.ev.toeOff, lessThan(s.ev.nextHeelStrike));
      }
    });

    test('knee metrics in normal ranges', () {
      expect(normal.peakSwingFlexion, closeTo(60, 8));
      expect(normal.kneeAtHeelStrike!, lessThan(12));
      expect(normal.kneeRom, greaterThan(50));
      expect(normal.peakFlexVel, greaterThan(150));
    });

    test('cadence, variability, stride length estimate', () {
      expect(normal.cadence, closeTo(109, 6));
      expect(normal.strideCvPct, lessThan(kStrideCvHighPct));
      expect(normal.strideLength, inInclusiveRange(1.0, 1.7));
      expect(normal.speed, inInclusiveRange(0.9, 1.6));
    });

    test('pressure features', () {
      expect(normal.strikePattern, StrikePattern.rearfoot);
      expect(normal.heelLoadingRate, isNotNull);
      expect(normal.copSmoothness, greaterThan(80));
      expect(normal.loadShare.reduce((a, b) => a + b), closeTo(100, 0.01));
      expect(normal.zonePtiMean()!.every((v) => v > 0), isTrue);
      expect(normal.weightBearingTime, greaterThan(10));
      expect(normal.impactG, inInclusiveRange(1.5, kHighImpactG));
    });

    test('gait-cycle curves peak in swing', () {
      final c = normal.curves!;
      expect(c.kneeMean.length, kCyclePoints);
      var iMax = 0;
      for (var i = 1; i < kCyclePoints; i++) {
        if (c.kneeMean[i] > c.kneeMean[iMax]) iMax = i;
      }
      expect(iMax, inInclusiveRange(65, 80)); // ~72 % of the cycle
      expect(c.zoneMean[0][10], greaterThan(c.zoneMean[0][50])); // heel early
    });

    test('score is green and nothing serious is flagged', () {
      expect(normal.score!.total, greaterThan(kScoreGreen));
      expect(normal.score!.status, ScoreStatus.green);
      final codes = normal.flags.map((f) => f.code).toSet();
      expect(codes.contains('stiff_knee'), isFalse);
      expect(codes.contains('high_variability'), isFalse);
    });

    test('activity breakdown is mostly walking', () {
      final w = normal.activitySeconds[Activity.walking] ?? 0;
      expect(w, greaterThan(normal.duration * 0.6));
      expect(normal.activitySeconds[Activity.standing], isNotNull);
    });

    test('summary JSON has the key metrics', () {
      final j = normal.toJson();
      expect(j['knee']['peak_swing_flexion_deg'], isNotNull);
      expect(j['score']['total'], isNotNull);
      expect((j['curves']['knee_mean'] as List).length, kCyclePoints);
    });
  });

  group('stiff-knee walk', () {
    test('is flagged and scores lower', () {
      final codes = stiff.flags.map((f) => f.code).toSet();
      expect(codes, contains('stiff_knee'));
      expect(codes, contains('high_variability'));
      expect(codes, contains('knee_wobble'));
      expect(stiff.peakSwingFlexion!, lessThan(kStiffKneeSwingDeg));
      expect(stiff.score!.total, lessThan(normal.score!.total - 25));
      expect(stiff.score!.status, isNot(ScoreStatus.green));
    });
  });

  test('balance: steady standing has small sway', () {
    final sim = GaitSimulator();
    final cal = calibrate(sim);
    final a = LiveAnalyzer(cal);
    for (final s in sim.standing(10, loadFraction: 1)) {
      a.add(s);
    }
    final b = balanceMetrics(a.session)!;
    expect(b.duration, closeTo(10, 0.5));
    expect(b.swayArea, lessThan(kSwayAreaHigh));
  });

  test('fatigue needs enough strides', () {
    expect(fatigueAnalysis(normal.strides.take(5).toList()), isNull);
    expect(fatigueAnalysis(normal.strides), isNotNull);
  });
}
