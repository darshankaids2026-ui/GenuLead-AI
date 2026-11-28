/// Small, stateful signal-processing building blocks (pure Dart).
library;

import 'dart:math' as math;

import 'constants.dart';
import 'models.dart';

/// Fixed-length moving average.
class MovingAverage {
  final int length;
  final List<double> _buf;
  int _i = 0;
  int _n = 0;
  double _sum = 0;

  MovingAverage(this.length) : _buf = List.filled(length, 0);

  double add(double v) {
    if (_n == length) {
      _sum -= _buf[_i];
    } else {
      _n++;
    }
    _buf[_i] = v;
    _sum += v;
    _i = (_i + 1) % length;
    return _sum / _n;
  }

  void reset() {
    _i = 0;
    _n = 0;
    _sum = 0;
  }
}

/// FSR conditioning: subtract the foot-lifted zero, low-pass, express as % of
/// the body-weight reference. Output is relative (%), never newtons.
class FsrProcessor {
  final Calibration cal;
  final List<MovingAverage> _ma = List.generate(
    3,
    (_) => MovingAverage(kFsrMovingAverage),
  );

  FsrProcessor(this.cal);

  /// Returns [heel, ball, toe] in % body weight (>= 0).
  List<double> process(SensorSample s) {
    final raw = [s.heel, s.ball, s.toe];
    final ref = cal.fsrBodyRef <= 0 ? 1.0 : cal.fsrBodyRef;
    return List.generate(3, (k) {
      final zeroed = raw[k] - cal.fsrZero[k];
      final f = _ma[k].add(zeroed < 0 ? 0 : zeroed);
      return f / ref * 100;
    });
  }
}

/// Segment tilt (deg) in the sagittal plane from the accelerometer alone.
double accelPitch(List<double> acc, AxisMapping m) => math.atan2(
      acc[m.anterior.index],
      acc[m.longitudinal.index],
    ) *
    180 /
    math.pi;

/// Segment tilt (deg) in the frontal plane from the accelerometer alone.
double accelRoll(List<double> acc, AxisMapping m) => math.atan2(
      acc[m.lateral.index],
      acc[m.longitudinal.index],
    ) *
    180 /
    math.pi;

/// Complementary filter for one body segment (pitch + roll).
class SegmentOrientation {
  final AxisMapping axes;
  final double alpha;
  final List<double> gyroOffset;
  double pitch = 0, roll = 0;
  bool _primed = false;

  SegmentOrientation(
    this.axes, {
    this.alpha = kComplementaryAlpha,
    this.gyroOffset = const [0, 0, 0],
  });

  /// Sagittal angular velocity (deg/s), offset-corrected and sign-mapped.
  double sagittalRate(List<double> gyro) =>
      (gyro[axes.sagittalGyro.index] - gyroOffset[axes.sagittalGyro.index]) *
      axes.sagittalGyroSign;

  /// Frontal angular velocity (deg/s), offset-corrected and sign-mapped.
  double frontalRate(List<double> gyro) =>
      (gyro[axes.frontalGyro.index] - gyroOffset[axes.frontalGyro.index]) *
      axes.frontalGyroSign;

  void update(List<double> acc, List<double> gyro, double dt) {
    final ap = accelPitch(acc, axes);
    final ar = accelRoll(acc, axes);
    if (!_primed) {
      pitch = ap;
      roll = ar;
      _primed = true;
      return;
    }
    pitch = alpha * (pitch + sagittalRate(gyro) * dt) + (1 - alpha) * ap;
    roll = alpha * (roll + frontalRate(gyro) * dt) + (1 - alpha) * ar;
  }
}

/// Weighted centre of pressure from the three zone loads. Null when unloaded.
({double x, double y})? centreOfPressure(List<double> pct) {
  final total = pct[0] + pct[1] + pct[2];
  if (total <= 0) return null;
  final pts = [kCopHeel, kCopBall, kCopToe];
  var x = 0.0, y = 0.0;
  for (var k = 0; k < 3; k++) {
    x += pts[k].x * pct[k];
    y += pts[k].y * pct[k];
  }
  return (x: x / total, y: y / total);
}

double mean(Iterable<double> v) {
  var s = 0.0;
  var n = 0;
  for (final x in v) {
    s += x;
    n++;
  }
  return n == 0 ? 0 : s / n;
}

double stdDev(Iterable<double> v) {
  final m = mean(v);
  var s = 0.0;
  var n = 0;
  for (final x in v) {
    s += (x - m) * (x - m);
    n++;
  }
  return n < 2 ? 0 : math.sqrt(s / (n - 1));
}
