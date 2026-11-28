/// Synthetic one-leg gait generator, used by unit tests and to build the demo
/// replay CSVs. It produces samples in the same units as the ESP32 firmware
/// (untared FSR newtons, accel g, gyro deg/s) with sensor offsets and noise,
/// so the full pipeline including calibration is exercised.
library;

import 'dart:math' as math;

import 'models.dart';

class GaitProfile {
  final String name;
  final double strideSeconds;
  final double strideCv; // stride-time coefficient of variation (0.03 = 3 %)
  final double swingPeakFlexion; // deg
  final double loadingFlexion; // deg
  final double stanceFraction;
  final double hipAmplitude; // deg (thigh swing about its mean)
  final double heelImpactG; // extra shank accel at heel strike
  final double wobbleDps; // frontal-plane shank rotation in stance
  final List<double> zoneGains; // heel, ball, toe relative loading

  const GaitProfile({
    required this.name,
    this.strideSeconds = 1.1,
    this.strideCv = 0.025,
    this.swingPeakFlexion = 60,
    this.loadingFlexion = 15,
    this.stanceFraction = 0.6,
    this.hipAmplitude = 17,
    this.heelImpactG = 1.2,
    this.wobbleDps = 6,
    this.zoneGains = const [1, 1, 1],
  });

  static const normal = GaitProfile(name: 'normal');

  /// Stiff-knee gait: little swing flexion, flat loading response, slower,
  /// more variable, forefoot-biased, wobblier.
  static const stiffKnee = GaitProfile(
    name: 'stiff_knee',
    strideSeconds: 1.3,
    strideCv: 0.07,
    swingPeakFlexion: 32,
    loadingFlexion: 5,
    stanceFraction: 0.65,
    hipAmplitude: 13,
    heelImpactG: 0.7,
    wobbleDps: 18,
    zoneGains: [0.7, 1.15, 1.3],
  );
}

/// Ground truth that tests compare against.
class SyntheticTruth {
  final List<double> knee = []; // per sample
  final List<double> heelStrikeTimes = []; // s
  final List<double> swingPeaks = []; // max knee flexion per stride
}

class SyntheticRecording {
  final List<SensorSample> samples;
  final SyntheticTruth truth;
  SyntheticRecording(this.samples, this.truth);
}

/// Simulated sensor hardware (offsets that calibration has to remove).
class SimHardware {
  final List<double> fsrZero; // untared reading with the foot lifted (N)
  final double bodyRefN; // zeroed FSR sum standing on one foot
  final List<double> thighGyroBias, shankGyroBias;
  final double thighMount, shankMount; // standing pitch of each sensor (deg)
  const SimHardware({
    this.fsrZero = const [8.0, 0.5, 0.3], // heel preload, like the real board
    this.bodyRefN = 60,
    this.thighGyroBias = const [0.6, -0.4, 0.3],
    this.shankGyroBias = const [-0.5, 0.8, 0.2],
    this.thighMount = 4,
    this.shankMount = -3,
  });
}

class GaitSimulator {
  final SimHardware hw;
  final math.Random _rng;
  final double hz;
  int _ms = 0;

  // last segment angles, for gyro = derivative
  double _prevThigh = 0, _prevShank = 0, _prevRoll = 0;
  double _prevTGyro = 0, _prevSGyro = 0;
  bool _hasPrev = false;

  GaitSimulator({this.hw = const SimHardware(), int seed = 1, this.hz = 50})
    : _rng = math.Random(seed);

  double _noise(double sd) {
    // Box-Muller
    final u1 = _rng.nextDouble().clamp(1e-9, 1.0);
    final u2 = _rng.nextDouble();
    return sd * math.sqrt(-2 * math.log(u1)) * math.cos(2 * math.pi * u2);
  }

  static double _g(double x, double mu, double sd) =>
      math.exp(-(x - mu) * (x - mu) / (2 * sd * sd));

  /// Knee flexion over the gait cycle (p 0..1, 0 = heel strike).
  static double kneeCurve(GaitProfile g, double p) =>
      4 +
      g.loadingFlexion * _g(p, 0.13, 0.06) +
      (g.swingPeakFlexion - 4) * _g(p, 0.72, 0.1);

  static double thighCurve(GaitProfile g, double p) =>
      7 + g.hipAmplitude * math.cos(2 * math.pi * (p - 0.9));

  /// Zone loads (fraction of body weight) during stance (q 0..1).
  static List<double> stanceLoads(GaitProfile g, double q) {
    if (q < 0 || q > 1) return const [0, 0, 0];
    final heel = q < 0.6 ? 1.0 * _g(q, 0.18, 0.12) : 1.0 * _g(q, 0.18, 0.12) * (1 - (q - 0.6) / 0.4);
    final ball = 0.9 * _g(q, 0.62, 0.17);
    final toe = 0.45 * _g(q, 0.85, 0.07);
    return [heel * g.zoneGains[0], ball * g.zoneGains[1], toe * g.zoneGains[2]];
  }

  SensorSample _sample({
    required double thighDeg,
    required double shankDeg,
    required double rollDeg,
    required List<double> loads, // fraction of body weight per zone
    double impactG = 0,
  }) {
    final dt = 1 / hz;
    final tGyro = _hasPrev ? (thighDeg - _prevThigh) / dt : 0.0;
    final sGyro = _hasPrev ? (shankDeg - _prevShank) / dt : 0.0;
    final rGyro = _hasPrev ? (rollDeg - _prevRoll) / dt : 0.0;
    // Tangential (dynamic) acceleration from segment angular acceleration,
    // sensor ~0.15 m (thigh) / 0.2 m (shank) from the rotation centre. This is
    // what the complementary filter has to reject.
    double tangential(double gyroNow, double gyroPrev, double radiusM) =>
        ((gyroNow - gyroPrev) / dt) * math.pi / 180 * radiusM / 9.81;
    final tDyn = _hasPrev ? tangential(tGyro, _prevTGyro, 0.15) : 0.0;
    final sDyn = _hasPrev ? tangential(sGyro, _prevSGyro, 0.2) : 0.0;
    _prevThigh = thighDeg;
    _prevShank = shankDeg;
    _prevRoll = rollDeg;
    _prevTGyro = tGyro;
    _prevSGyro = sGyro;
    _hasPrev = true;

    List<double> acc(double pitchDeg, double roll, double extra, double dyn) {
      final p = pitchDeg * math.pi / 180;
      final r = roll * math.pi / 180;
      // x = longitudinal, y = lateral, z = anterior (firmware convention)
      return [
        math.cos(p) * math.cos(r) + extra + _noise(0.02),
        math.sin(r) + _noise(0.02),
        math.sin(p) + dyn + _noise(0.02),
      ];
    }

    final s = SensorSample(
      tMs: _ms,
      heel: hw.fsrZero[0] + loads[0] * hw.bodyRefN + _noise(0.25),
      ball: hw.fsrZero[1] + loads[1] * hw.bodyRefN + _noise(0.25),
      toe: hw.fsrZero[2] + loads[2] * hw.bodyRefN + _noise(0.25),
      thighAcc: acc(thighDeg + hw.thighMount, 0, 0, tDyn),
      thighGyro: [
        hw.thighGyroBias[0] + _noise(0.4),
        hw.thighGyroBias[1] + tGyro + _noise(0.4),
        hw.thighGyroBias[2] + _noise(0.4),
      ],
      shankAcc: acc(shankDeg + hw.shankMount, rollDeg, impactG, sDyn),
      shankGyro: [
        hw.shankGyroBias[0] + _noise(0.4),
        hw.shankGyroBias[1] + sGyro + _noise(0.4),
        hw.shankGyroBias[2] + rGyro + _noise(0.4),
      ],
    );
    _ms += (1000 / hz).round();
    return s;
  }

  /// Quiet standing on both feet (about half body weight on the sensor foot).
  List<SensorSample> standing(
    double seconds, {
    double loadFraction = 0.5,
    double swayDeg = 0.3,
    SyntheticTruth? truth,
  }) {
    final n = (seconds * hz).round();
    return List.generate(n, (i) {
      final t = i / hz;
      final sway = swayDeg * math.sin(2 * math.pi * 0.3 * t);
      truth?.knee.add(0);
      final f = loadFraction;
      return _sample(
        thighDeg: sway,
        shankDeg: sway,
        rollDeg: 0,
        loads: [0.55 * f, 0.35 * f, 0.10 * f],
      );
    });
  }

  /// Foot lifted (seated): knee flexed ~90 deg, no load.
  List<SensorSample> footLifted(double seconds) {
    final n = (seconds * hz).round();
    return List.generate(
      n,
      (_) => _sample(
        thighDeg: 90,
        shankDeg: 0,
        rollDeg: 0,
        loads: const [0, 0, 0],
      ),
    );
  }

  /// Walking for [strides] strides with smooth start/stop ramps.
  List<SensorSample> walk(
    GaitProfile g,
    int strides, {
    SyntheticTruth? truth,
  }) {
    final out = <SensorSample>[];
    final dt = 1 / hz;
    final strideLens = List.generate(
      strides,
      (_) => g.strideSeconds * (1 + _noise(g.strideCv)).clamp(0.7, 1.3),
    );
    final totalT = strideLens.fold(0.0, (a, b) => a + b);
    const ramp = 0.6;
    var strideStart = 0.0;
    var k = 0;
    var maxKnee = 0.0;
    for (var t = 0.0; t < totalT; t += dt) {
      while (k < strides - 1 && t >= strideStart + strideLens[k]) {
        strideStart += strideLens[k];
        k++;
        truth?.swingPeaks.add(maxKnee);
        maxKnee = 0;
      }
      final p = ((t - strideStart) / strideLens[k]).clamp(0.0, 0.9999);
      final env = math.min(1.0, math.min(t / ramp, (totalT - t) / ramp));
      final knee = env * kneeCurve(g, p);
      final thigh = env * thighCurve(g, p);
      final shank = thigh - knee;
      if (knee > maxKnee) maxKnee = knee;
      final q = p / g.stanceFraction;
      final loads = stanceLoads(g, q);
      final impactPhase = (t - strideStart) * hz; // samples since heel strike
      final impact = impactPhase < 4 ? g.heelImpactG * math.exp(-impactPhase) : 0.0;
      if (impactPhase < 1) {
        truth?.heelStrikeTimes.add(_ms / 1000);
      }
      final wobble = q <= 1
          ? (g.wobbleDps / (2 * math.pi * 3)) * math.sin(2 * math.pi * 3 * t)
          : 0.0;
      truth?.knee.add(knee);
      out.add(
        _sample(
          thighDeg: thigh,
          shankDeg: shank,
          rollDeg: wobble,
          loads: loads,
          impactG: impact,
        ),
      );
    }
    truth?.swingPeaks.add(maxKnee);
    return out;
  }

  /// Captured windows for the four calibration steps, in order.
  ({
    List<SensorSample> footLifted,
    List<SensorSample> standOnFoot,
    List<SensorSample> stayStill,
    List<SensorSample> standStraight,
  })
  calibrationWindows() => (
    footLifted: footLifted(3),
    standOnFoot: standing(3, loadFraction: 1.0, swayDeg: 0.5),
    stayStill: standing(5, swayDeg: 0),
    standStraight: standing(3, swayDeg: 0.1),
  );

  /// A demo/test session: stand, walk, stand.
  SyntheticRecording session(
    GaitProfile g, {
    int strides = 40,
    double standBefore = 4,
    double standAfter = 4,
  }) {
    final truth = SyntheticTruth();
    final s = <SensorSample>[
      ...standing(standBefore, truth: truth),
      ...walk(g, strides, truth: truth),
      ...standing(standAfter, truth: truth),
    ];
    return SyntheticRecording(s, truth);
  }
}

/// Splits samples into 1 s batches like the firmware does.
List<SensorBatch> toBatches(
  List<SensorSample> samples, {
  String deviceId = 'demo',
  bool thighOk = true,
  int perBatch = 50,
}) {
  final out = <SensorBatch>[];
  for (var i = 0, seq = 0; i < samples.length; i += perBatch, seq++) {
    out.add(
      SensorBatch(
        deviceId: deviceId,
        seq: seq,
        receivedAt: DateTime.now().toUtc(),
        thighOk: thighOk,
        samples: samples.sublist(i, math.min(i + perBatch, samples.length)),
      ),
    );
  }
  return out;
}
