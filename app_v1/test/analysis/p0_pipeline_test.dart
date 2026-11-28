import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:osteocare_app/analysis/calibration.dart';
import 'package:osteocare_app/analysis/live_analyzer.dart';
import 'package:osteocare_app/analysis/models.dart';
import 'package:osteocare_app/analysis/quality.dart';
import 'package:osteocare_app/analysis/signal.dart';
import 'package:osteocare_app/analysis/synthetic.dart';

Calibration calibrate(GaitSimulator sim) {
  final w = sim.calibrationWindows();
  final b = CalibrationBuilder('test');
  expect(b.submit(CalibrationStep.footLifted, w.footLifted).ok, isTrue);
  expect(b.submit(CalibrationStep.standOnFoot, w.standOnFoot).ok, isTrue);
  expect(b.submit(CalibrationStep.stayStill, w.stayStill).ok, isTrue);
  expect(b.submit(CalibrationStep.standStraight, w.standStraight).ok, isTrue);
  return b.build();
}

({LiveAnalyzer a, SyntheticRecording rec}) run(
  GaitProfile g, {
  int seed = 7,
  int strides = 40,
  bool thighOk = true,
}) {
  final sim = GaitSimulator(seed: seed);
  final cal = calibrate(sim);
  final rec = sim.session(g, strides: strides);
  final a = LiveAnalyzer(cal);
  for (final b in toBatches(rec.samples, thighOk: thighOk)) {
    a.addBatch(b);
  }
  return (a: a, rec: rec);
}

void main() {
  group('calibration', () {
    test('recovers simulated hardware offsets', () {
      const hw = SimHardware();
      final cal = calibrate(GaitSimulator(hw: hw));
      for (var k = 0; k < 3; k++) {
        expect(cal.fsrZero[k], closeTo(hw.fsrZero[k], 0.2));
        expect(cal.thighGyroOffset[k], closeTo(hw.thighGyroBias[k], 0.3));
        expect(cal.shankGyroOffset[k], closeTo(hw.shankGyroBias[k], 0.3));
      }
      expect(cal.fsrBodyRef, closeTo(hw.bodyRefN, 1.5));
      expect(cal.thighPitch0, closeTo(hw.thighMount, 1));
      expect(cal.shankPitch0, closeTo(hw.shankMount, 1));
    });

    test('rejects movement during the still step', () {
      final sim = GaitSimulator();
      final b = CalibrationBuilder('test');
      final moving = sim.walk(GaitProfile.normal, 5);
      expect(b.submit(CalibrationStep.stayStill, moving).ok, isFalse);
      expect(b.has(CalibrationStep.stayStill), isFalse);
    });

    test('rejects an unloaded "stand on foot" window', () {
      final sim = GaitSimulator();
      final b = CalibrationBuilder('test');
      b.submit(CalibrationStep.footLifted, sim.footLifted(3));
      expect(
        b.submit(CalibrationStep.standOnFoot, sim.footLifted(3)).ok,
        isFalse,
      );
    });

    test('round-trips through JSON', () {
      final cal = calibrate(GaitSimulator());
      final back = Calibration.fromJson(cal.toJson());
      expect(back.fsrBodyRef, cal.fsrBodyRef);
      expect(back.shankGyroOffset, cal.shankGyroOffset);
      expect(back.shankPitch0, cal.shankPitch0);
    });
  });

  group('FSR processing', () {
    test('standing on the sensor foot reads ~100 % body weight', () {
      final sim = GaitSimulator();
      final cal = calibrate(sim);
      final fsr = FsrProcessor(cal);
      List<double> last = const [];
      for (final s in sim.standing(2, loadFraction: 1.0)) {
        last = fsr.process(s);
      }
      expect(last[0] + last[1] + last[2], closeTo(100, 4));
      expect(last[0], closeTo(55, 4)); // heel share of the simulated stance
    });

    test('centre of pressure is at the heel when only the heel is loaded', () {
      final c = centreOfPressure([50, 0, 0])!;
      expect(c.x, 0);
      expect(centreOfPressure([0, 0, 0]), isNull);
      expect(centreOfPressure([0, 0, 40])!.x, closeTo(0.95, 1e-9));
    });
  });

  group('normal walk (40 strides)', () {
    late LiveAnalyzer a;
    late SyntheticTruth truth;
    setUpAll(() {
      final r = run(GaitProfile.normal);
      a = r.a;
      truth = r.rec.truth;
    });

    test('counts strides and steps', () {
      expect(a.strideTimes.length, inInclusiveRange(39, 41));
      expect(a.snapshot.steps, a.strideTimes.length * 2);
    });

    test('cadence ~109 steps/min while walking', () {
      // replay the walk only, read cadence mid-walk
      final sim = GaitSimulator(seed: 3);
      final cal = calibrate(sim);
      final rec = sim.session(GaitProfile.normal, strides: 30, standAfter: 0);
      final live = LiveAnalyzer(cal);
      for (final s in rec.samples) {
        live.add(s);
      }
      expect(live.cadence, closeTo(2 * 60 / 1.1, 6));
    });

    test('knee angle tracks the true flexion', () {
      var se = 0.0;
      for (var i = 0; i < a.session.length; i++) {
        final e = a.session[i].knee - truth.knee[i];
        se += e * e;
      }
      final rms = math.sqrt(se / a.session.length);
      expect(rms, lessThan(6));
      final peak = a.session.map((p) => p.knee).reduce(math.max);
      expect(peak, closeTo(60, 8));
    });

    test('ends standing and heel-dominant with shares summing to 100', () {
      final s = a.snapshot;
      expect(s.inContact, isTrue);
      expect(s.dominant!.zone, FootZone.heel);
      expect(s.dominant!.label, startsWith('Heel-dominant'));
      expect(
        s.rollingShares.reduce((x, y) => x + y),
        closeTo(100, 0.01),
      );
      expect(s.overloadZone, isNull);
      expect(s.kneeIsEstimate, isFalse);
    });

    test('cadence disappears after walking stops', () {
      expect(a.snapshot.cadence, isNull);
    });
  });

  group('stiff-knee walk', () {
    late ({LiveAnalyzer a, SyntheticRecording rec}) r;
    setUpAll(() => r = run(GaitProfile.stiffKnee, seed: 11));

    test('swing flexion is clearly reduced', () {
      final peak = r.a.session.map((p) => p.knee).reduce(math.max);
      expect(peak, lessThan(42));
      expect(peak, greaterThan(22));
    });

    test('still counts strides', () {
      expect(r.a.strideTimes.length, inInclusiveRange(38, 41));
    });
  });

  test('single-MPU mode marks the knee angle as an estimate', () {
    final r = run(GaitProfile.normal, strides: 6, thighOk: false);
    expect(r.a.snapshot.kneeIsEstimate, isTrue);
  });

  test('sustained forefoot overload is flagged', () {
    final sim = GaitSimulator();
    final cal = calibrate(sim);
    final a = LiveAnalyzer(cal);
    // standing on tip-toes: all load on ball + toe, toe biggest
    for (var i = 0; i < 400; i++) {
      a.add(
        SensorSample(
          tMs: i * 20,
          heel: cal.fsrZero[0],
          ball: cal.fsrZero[1] + 0.15 * cal.fsrBodyRef,
          toe: cal.fsrZero[2] + 0.45 * cal.fsrBodyRef,
          thighAcc: const [1, 0, 0],
          thighGyro: const [0, 0, 0],
          shankAcc: const [1, 0, 0],
          shankGyro: const [0, 0, 0],
        ),
      );
    }
    expect(a.snapshot.dominant!.zone, FootZone.toe);
    expect(a.snapshot.overloadZone, FootZone.toe);
  });

  group('data quality', () {
    test('reports packet loss from sequence gaps', () {
      final batches = toBatches(GaitSimulator().standing(10));
      final q = QualityTracker();
      for (final b in batches) {
        if (b.seq == 4) continue; // lost
        q.add(b);
      }
      final d = q.current;
      expect(d.packetLossPct, closeTo(10, 0.01));
      expect(d.sampleHz, closeTo(50, 6)); // gap lowers the measured rate
      expect(d.level, isNot(QualityLevel.good));
    });

    test('clean stream is good', () {
      final q = QualityTracker();
      for (final b in toBatches(GaitSimulator().standing(5))) {
        q.add(b);
      }
      expect(q.current.level, QualityLevel.good);
      expect(q.current.sampleHz, closeTo(50, 0.5));
    });
  });

  test('parses a sensor_batches row', () {
    final b = SensorBatch.fromJson({
      'device_id': 'esp32-leg-01',
      'seq': 12,
      'recorded_at': '2026-11-27T02:00:00.000Z',
      'received_at': '2026-11-27T02:00:01.000Z',
      'sample_hz': 50,
      'n': 1,
      'thigh_ok': false,
      'shank_ok': true,
      'fsr_sat': [0, 2, 0],
      'dropped': 0,
      'samples': [
        [1000, 8.1, 0.5, 0.3, 0.99, 0.01, 0.05, 0.1, 0.2, 0.3, 1.0, 0, 0, 0, 1.5, 0],
      ],
    });
    expect(b.thighOk, isFalse);
    expect(b.fsrSat, [0, 2, 0]);
    expect(b.samples.single.shankGyro[1], 1.5);
    expect(b.samples.single.toRow().length, 16);
  });
}
