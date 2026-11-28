import 'dart:math' as math;

import 'models.dart';

/// Gait styles for demo data and tests.
enum GaitStyle { normal, stiff }

/// Generates plausible 5 Hz sensor_readings rows for demo mode and tests.
/// Pure and deterministic: the same time always gives the same row.
class SyntheticGait {
  final String deviceId;
  final GaitStyle style;
  final bool singleMpu;
  const SyntheticGait({
    this.deviceId = 'demo',
    this.style = GaitStyle.normal,
    this.singleMpu = true,
  });

  static const strideS = 1.1;

  /// Demo walks for 40 s then stands for 12 s, on repeat.
  static bool isWalking(DateTime t) {
    final s = (t.millisecondsSinceEpoch ~/ 1000) % 52;
    return s < 40;
  }

  static double _bump(double x, double c, double w) {
    // Wrapped gaussian on the unit circle (phase 0..1).
    var d = (x - c).abs();
    if (d > 0.5) d = 1 - d;
    return math.exp(-(d * d) / (2 * w * w));
  }

  /// Small deterministic noise in [-1, 1] from a time stamp and channel.
  static double _noise(int ms, int ch) {
    var h = (ms ~/ 50) * 374761393 + ch * 668265263;
    h = (h ^ (h >> 13)) * 1274126177;
    h ^= h >> 16;
    return ((h & 0xFFFF) / 0xFFFF) * 2 - 1;
  }

  SensorReading at(DateTime t, {bool? walking}) {
    final ms = t.millisecondsSinceEpoch;
    final walk = walking ?? isWalking(t);
    double n(int ch, double a) => _noise(ms, ch) * a;
    final stiff = style == GaitStyle.stiff;

    double heel, ball, toe, knee, gy, gx, gz, ax, ay, az;
    if (walk) {
      final p = ((ms / 1000.0) / strideS) % 1.0;
      heel = 10 + (stiff ? 330 : 260) * _bump(p, 0.10, 0.07) + n(1, 6);
      ball = 6 + 250 * _bump(p, 0.38, 0.09) + n(2, 6);
      toe = 3 + 150 * _bump(p, 0.52, 0.05) + n(3, 5);
      final swingPeak = stiff ? 24.0 : 60.0;
      final loading = stiff ? 2.0 : 15.0;
      knee = 4 + loading * _bump(p, 0.18, 0.09) + swingPeak * _bump(p, 0.73, 0.09) + n(4, 1.5);
      gy = 260 * math.sin(2 * math.pi * (p - 0.6)) * (stiff ? 0.5 : 1) + n(5, 10);
      gx = 14 * math.sin(2 * math.pi * p * 2) + n(6, 6) * (stiff ? 3 : 1);
      gz = 10 * math.cos(2 * math.pi * p) + n(7, 6) * (stiff ? 3 : 1);
      final tilt = (knee - 10) * math.pi / 180;
      final impact = (stiff ? 2.6 : 1.1) * _bump(p, 0.04, 0.06);
      ax = math.cos(tilt) + impact + n(8, 0.05);
      ay = n(9, 0.06);
      az = math.sin(tilt) + n(10, 0.05);
    } else {
      heel = 70 + n(1, 4);
      ball = 55 + n(2, 4);
      toe = 18 + n(3, 3);
      knee = 3 + n(4, 0.8);
      gy = n(5, 1.5);
      gx = n(6, 1.2);
      gz = n(7, 1.2);
      ax = 1 + n(8, 0.01);
      ay = n(9, 0.01);
      az = 0.05 + n(10, 0.01);
    }
    heel = math.max(0, heel);
    ball = math.max(0, ball);
    toe = math.max(0, toe);
    const area = 1.70e-4; // m², FSR402 active area used by the firmware
    double newton(double kpa) => kpa * 1000 * area;
    final tx = singleMpu ? ax : ax * 0.9;
    final tgy = singleMpu ? gy : gy * 0.6;
    return SensorReading(
      recordedAt: t,
      deviceId: deviceId,
      heelKpa: heel,
      ballKpa: ball,
      toeKpa: toe,
      heelN: newton(heel),
      ballN: newton(ball),
      toeN: newton(toe),
      thighAx: tx,
      thighAy: ay,
      thighAz: singleMpu ? az : az * 0.5,
      thighGx: gx,
      thighGy: tgy,
      thighGz: gz,
      shankAx: ax,
      shankAy: ay,
      shankAz: az,
      shankGx: gx,
      shankGy: gy,
      shankGz: gz,
      kneeAngle: knee,
      singleMpu: singleMpu,
    );
  }

  /// Rows every 200 ms in [from, to).
  List<SensorReading> range(DateTime from, DateTime to, {bool? walking}) {
    final out = <SensorReading>[];
    var t = DateTime.fromMillisecondsSinceEpoch(
      (from.millisecondsSinceEpoch ~/ 200) * 200,
    );
    while (t.isBefore(to)) {
      if (!t.isBefore(from)) out.add(at(t, walking: walking));
      t = t.add(const Duration(milliseconds: 200));
    }
    return out;
  }

  // ---- Coarse history for demo mode (no raw rows needed) ----

  /// 0..1 activity level for a local hour of day: awake 7–22 h, busier
  /// around commutes. Deterministic per day.
  static double activity(DateTime t) {
    final h = t.hour + t.minute / 60.0;
    if (h < 7 || h >= 22) return 0;
    final day = t.year * 400 + t.month * 32 + t.day;
    final daily = 0.6 + 0.4 * ((math.sin(day * 1.7) + 1) / 2);
    final base = 0.25 + 0.55 * math.exp(-math.pow(h - 9, 2) / 2) + 0.6 * math.exp(-math.pow(h - 18, 2) / 3);
    return (base * daily).clamp(0, 1).toDouble();
  }

  ReadingBucket bucketAt(DateTime start, int seconds) {
    final mid = start.add(Duration(seconds: seconds ~/ 2));
    final a = activity(mid);
    final ms = start.millisecondsSinceEpoch;
    double n(int ch, double amp) => _noise(ms, ch) * amp;
    final stiff = style == GaitStyle.stiff;
    final walkFrac = a * 0.7;
    return ReadingBucket(
      bucket: start,
      n: (seconds * 5 * (0.3 + 0.7 * a)).round(),
      heel: 40 + 55 * walkFrac + n(1, 6),
      ball: 35 + 50 * walkFrac + n(2, 6),
      toe: 12 + 25 * walkFrac + n(3, 4),
      heelPeak: 70 + (stiff ? 300 : 240) * walkFrac + n(4, 20),
      ballPeak: 60 + 230 * walkFrac + n(5, 18),
      toePeak: 20 + 140 * walkFrac + n(6, 12),
      kneeAvg: 6 + 14 * walkFrac + n(7, 2),
      kneeMin: 2 + n(8, 1).abs(),
      kneeMax: 6 + (stiff ? 22 : 56) * math.min(1, walkFrac * 2.2) + n(9, 3),
      gyroPeak: 20 + 260 * walkFrac + n(10, 15),
      anySingle: singleMpu,
    );
  }

  List<ReadingBucket> buckets(DateTime from, DateTime to, int seconds) {
    final out = <ReadingBucket>[];
    final step = Duration(seconds: seconds);
    final origin = DateTime.utc(2000);
    final k = from.toUtc().difference(origin).inSeconds ~/ seconds;
    var t = origin.add(Duration(seconds: k * seconds)).toLocal();
    while (t.isBefore(to)) {
      final end = t.add(step);
      if (activity(t) > 0 || activity(end.subtract(const Duration(seconds: 1))) > 0) {
        if (!end.isBefore(from) || t.isAfter(from)) out.add(bucketAt(t, seconds));
      }
      t = end;
    }
    return out;
  }

  /// Plausible steps for a day; partial for today up to [now].
  int stepsFor(DateTime day, DateTime now) {
    final start = DateTime(day.year, day.month, day.day);
    if (start.isAfter(now)) return 0;
    var steps = 0.0;
    for (var m = 0; m < 24 * 60; m += 10) {
      final t = start.add(Duration(minutes: m));
      if (t.isAfter(now)) break;
      steps += activity(t) * 10 * 22; // ~22 steps per active minute on average
    }
    return steps.round();
  }
}
