import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:osteocare_app/analysis/constants.dart';
import 'package:osteocare_app/analysis/guided_tests.dart';
import 'package:osteocare_app/analysis/live_analyzer.dart';

ProcessedSample ps(double t, {double thigh = 0, double knee = 0, double load = 50, double rate = 0, List<double>? pct}) =>
    ProcessedSample(
      t: t,
      pct: pct ?? [load * 0.55, load * 0.35, load * 0.10],
      knee: knee,
      shankRate: rate,
      shankFrontalRate: 0,
      shankAccMag: 1,
      thighPitch: thigh,
      shankPitch: 0,
      contact: load > kContactThresholdPct,
    );

void main() {
  test('chair stand counts sit-to-stand cycles (thigh and load fallback)', () {
    // 13 stands in 30 s: thigh 90 deg seated <-> 0 deg standing
    final s = <ProcessedSample>[];
    for (var i = 0; i < 1500; i++) {
      final t = i / 50;
      final ph = (t / (30 / 13)) % 1; // one cycle per ~2.3 s
      final standing = ph > 0.3 && ph < 0.7;
      s.add(ps(t, thigh: standing ? 0 : 90, load: standing ? 50 : 20));
    }
    expect(countChairStands(s), 13);
    expect(countChairStands(s, thighOk: false), 13);
  });

  test('TUG times rise to sit', () {
    final s = <ProcessedSample>[];
    for (var i = 0; i < 700; i++) {
      final t = i / 50;
      // seated 0-1 s, rise at 1 s, walk 2-9 s, sit at 10 s
      final seated = t < 1 || t >= 10;
      s.add(ps(t, thigh: seated ? 90 : 10, rate: (t > 2 && t < 9) ? 200 * math.sin(t * 6) : 0));
    }
    final r = tugTiming(s, strideTimes: [3, 4.1, 5.2, 6.3, 7.4, 8.5]);
    expect(r.seconds, closeTo(9, 0.05));
  });

  test('ROM test reads max flexion and extension, ignoring a spike', () {
    final s = [
      for (var i = 0; i < 500; i++)
        ps(i / 50, knee: 65 + 65 * math.sin(i / 50 * 1.2) - 3),
    ];
    s[200] = ps(4, knee: 170); // single glitch
    final r = romTest(s)!;
    expect(r.maxFlexion, closeTo(127, 1));
    expect(r.maxExtension, closeTo(-3, 1));
    expect(r.extensionDeficit, 0);
  });

  test('single-leg balance stops when the other foot touches down', () {
    final rnd = math.Random(1);
    final s = <ProcessedSample>[];
    for (var i = 0; i < 1500; i++) {
      final t = i / 50;
      final onOne = t >= 2 && t < 20;
      final load = onOne ? 100.0 : 50.0;
      final w = 0.5 + 0.05 * (rnd.nextDouble() - 0.5);
      s.add(ps(t, pct: [load * w, load * (0.9 - w), load * 0.1]));
    }
    final r = balanceTest(s);
    expect(r.heldSeconds, closeTo(18, 0.4));
    expect(r.metrics, isNotNull);
    expect(r.metrics!.swayArea, greaterThan(0));
  });
}
