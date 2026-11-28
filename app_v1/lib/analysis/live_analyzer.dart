/// Streaming analysis of 50 Hz samples: pressure, knee angle, steps, cadence,
/// dominant zone. Pure Dart, no UI code. Feed samples in time order.
library;

import 'dart:collection';
import 'dart:math' as math;

import 'constants.dart';
import 'models.dart';
import 'signal.dart';

/// One processed sample kept for charts and later per-stride analysis.
class ProcessedSample {
  final double t; // s since first sample
  final List<double> pct; // heel, ball, toe (% BW)
  final double knee; // deg flexion
  final double shankRate; // sagittal deg/s
  final double shankFrontalRate; // deg/s
  final double shankAccMag; // g
  final double thighPitch, shankPitch; // deg, relative to standing
  final bool contact;
  const ProcessedSample({
    required this.t,
    required this.pct,
    required this.knee,
    required this.shankRate,
    required this.shankFrontalRate,
    required this.shankAccMag,
    required this.thighPitch,
    required this.shankPitch,
    required this.contact,
  });
  double get total => pct[0] + pct[1] + pct[2];
}

class ZoneShare {
  final FootZone zone;
  final double sharePct;
  const ZoneShare(this.zone, this.sharePct);

  /// e.g. "Heel-dominant 52%".
  String get label => '${zone.label}-dominant ${sharePct.round()}%';
}

/// Everything the live screens need, immutable.
class LiveSnapshot {
  final double t;
  final List<double> pct; // instantaneous heel, ball, toe % BW
  final bool inContact;
  final ({double x, double y})? cop;
  final double kneeAngle;
  final bool kneeIsEstimate;
  final double thighPitch, shankPitch;
  final int steps;
  final int strides;
  final double? cadence; // steps/min
  final ZoneShare? dominant; // rolling window
  final List<double> rollingShares; // heel, ball, toe % of load, rolling window
  final double? foreRearRatio; // (ball + toe) / heel, rolling window
  final ZoneShare? lastStepDominant;
  final FootZone? overloadZone; // sustained overload, null if none

  const LiveSnapshot({
    required this.t,
    required this.pct,
    required this.inContact,
    required this.cop,
    required this.kneeAngle,
    required this.kneeIsEstimate,
    required this.thighPitch,
    required this.shankPitch,
    required this.steps,
    required this.strides,
    required this.cadence,
    required this.dominant,
    required this.rollingShares,
    required this.foreRearRatio,
    required this.lastStepDominant,
    required this.overloadZone,
  });

  static const empty = LiveSnapshot(
    t: 0,
    pct: [0, 0, 0],
    inContact: false,
    cop: null,
    kneeAngle: 0,
    kneeIsEstimate: false,
    thighPitch: 0,
    shankPitch: 0,
    steps: 0,
    strides: 0,
    cadence: null,
    dominant: null,
    rollingShares: [0, 0, 0],
    foreRearRatio: null,
    lastStepDominant: null,
    overloadZone: null,
  );
}

class LiveAnalyzer {
  final Calibration cal;
  final FsrProcessor _fsr;
  final SegmentOrientation _thigh;
  final SegmentOrientation _shank;

  /// Whole-session buffer of processed samples (for per-stride / session analysis).
  final List<ProcessedSample> session = [];

  /// Times (s) of confirmed strides (heel strikes) of the instrumented leg.
  final List<double> strideTimes = [];

  /// Strides since this analyzer started (not reduced by [trimHistory]).
  int totalStrides = 0;

  int? _t0Ms;
  int? _lastMs;
  double _tOffset = 0;
  /// False when the firmware reports the thigh MPU as not responding; the knee
  /// angle then falls back to a shank-only estimate.
  bool thighOk = true;

  // contact
  bool _contact = false;

  // swing-peak detection on shank sagittal rate
  bool _inSwingBurst = false;
  double _burstMax = 0;
  double _burstMaxT = 0;
  double? _pendingSwingT;
  double _lastStrideT = -1e9;

  // rolling dominant zone (contact samples only, last kDominantWindowSeconds)
  final Queue<(double, List<double>)> _window = Queue();
  final List<double> _winSum = [0, 0, 0];

  // per-stance accumulation
  final List<double> _stanceSum = [0, 0, 0];
  ZoneShare? _lastStepDominant;

  // overload tracking
  FootZone? _overZone;
  double? _overSince;

  LiveSnapshot _snap = LiveSnapshot.empty;

  LiveAnalyzer(this.cal)
    : _fsr = FsrProcessor(cal),
      _thigh = SegmentOrientation(kThighAxes, gyroOffset: cal.thighGyroOffset),
      _shank = SegmentOrientation(kShankAxes, gyroOffset: cal.shankGyroOffset);

  LiveSnapshot get snapshot => _snap;


  void addBatch(SensorBatch b) {
    thighOk = b.thighOk;
    for (final s in b.samples) {
      add(s);
    }
  }

  ProcessedSample add(SensorSample s) {
    // --- time base (seconds since first sample; tolerate device restarts)
    _t0Ms ??= s.tMs;
    double dt = kDt;
    if (_lastMs != null) {
      final d = s.tMs - _lastMs!;
      if (d <= 0 || d > 2000) {
        // device reset or long gap: continue the timeline, re-seed filters
        _tOffset = (session.isEmpty ? 0 : session.last.t) + kDt;
        _t0Ms = s.tMs;
      } else {
        dt = d / 1000;
      }
    }
    _lastMs = s.tMs;
    final t = _tOffset + (s.tMs - _t0Ms!) / 1000;

    // --- pressure
    final pct = _fsr.process(s);
    final total = pct[0] + pct[1] + pct[2];
    final wasContact = _contact;
    if (!_contact && total >= kContactThresholdPct) _contact = true;
    if (_contact && total < kContactReleasePct) _contact = false;

    // --- orientation and knee angle
    _thigh.update(s.thighAcc, s.thighGyro, dt);
    _shank.update(s.shankAcc, s.shankGyro, dt);
    final thighRel = _thigh.pitch - cal.thighPitch0;
    final shankRel = _shank.pitch - cal.shankPitch0;
    final knee = thighOk
        ? kKneeSign * (thighRel - shankRel)
        : shankRel.abs(); // single-MPU estimate, same rule as the firmware
    final shankRate = _shank.sagittalRate(s.shankGyro);
    final a = s.shankAcc;
    final accMag = math.sqrt(a[0] * a[0] + a[1] * a[1] + a[2] * a[2]);

    final p = ProcessedSample(
      t: t,
      pct: pct,
      knee: knee,
      shankRate: shankRate,
      shankFrontalRate: _shank.frontalRate(s.shankGyro),
      shankAccMag: accMag,
      thighPitch: thighRel,
      shankPitch: shankRel,
      contact: _contact,
    );
    session.add(p);

    _detectSwing(t, shankRate);
    if (_contact && !wasContact) _onHeelStrike(t);
    if (!_contact && wasContact) _onToeOff();
    if (_contact) {
      for (var k = 0; k < 3; k++) {
        _stanceSum[k] += pct[k];
      }
    }
    // gyro-only stride if no heel strike confirmed the swing in time
    if (_pendingSwingT != null && t - _pendingSwingT! > kSwingToStrikeMaxSeconds) {
      _addStride(_pendingSwingT! + 0.25); // ~typical swing-peak -> contact delay
      _pendingSwingT = null;
    }

    _updateWindow(t, pct);
    _updateOverload(t);
    _snap = _buildSnapshot(p);
    return p;
  }

  void _detectSwing(double t, double rate) {
    if (!_inSwingBurst && rate > kSwingGyroPeakDps) {
      _inSwingBurst = true;
      _burstMax = rate;
      _burstMaxT = t;
    } else if (_inSwingBurst) {
      if (rate > _burstMax) {
        _burstMax = rate;
        _burstMaxT = t;
      }
      if (rate < kSwingGyroPeakDps * 0.5) {
        _inSwingBurst = false;
        _pendingSwingT = _burstMaxT;
      }
    }
  }

  void _onHeelStrike(double t) {
    for (var k = 0; k < 3; k++) {
      _stanceSum[k] = 0;
    }
    final swing = _pendingSwingT;
    if (swing != null && t - swing <= kSwingToStrikeMaxSeconds) {
      _addStride(t);
      _pendingSwingT = null;
    } else if (swing == null && session.length > 1 && _noGyroData()) {
      _addStride(t); // FSR-only fallback when the shank sensor is silent
    }
  }

  bool _noGyroData() {
    // True when the shank gyro has been flat for the last second.
    final n = math.min(session.length, kSampleHz.round());
    var maxAbs = 0.0;
    for (var i = session.length - n; i < session.length; i++) {
      maxAbs = math.max(maxAbs, session[i].shankRate.abs());
    }
    return maxAbs < 1;
  }

  void _onToeOff() {
    final tot = _stanceSum[0] + _stanceSum[1] + _stanceSum[2];
    if (tot <= 0) return;
    var best = 0;
    for (var k = 1; k < 3; k++) {
      if (_stanceSum[k] > _stanceSum[best]) best = k;
    }
    _lastStepDominant = ZoneShare(
      FootZone.values[best],
      _stanceSum[best] / tot * 100,
    );
  }

  void _addStride(double t) {
    if (t - _lastStrideT < kMinStrideSeconds) return;
    _lastStrideT = t;
    strideTimes.add(t);
    totalStrides++;
  }

  void _updateWindow(double t, List<double> pct) {
    if (_contact) {
      _window.add((t, pct));
      for (var k = 0; k < 3; k++) {
        _winSum[k] += pct[k];
      }
    }
    while (_window.isNotEmpty && t - _window.first.$1 > kDominantWindowSeconds) {
      final old = _window.removeFirst();
      for (var k = 0; k < 3; k++) {
        _winSum[k] -= old.$2[k];
      }
    }
  }

  List<double> get _shares {
    final tot = _winSum[0] + _winSum[1] + _winSum[2];
    if (tot <= 1e-9 || _window.isEmpty) return const [0, 0, 0];
    return [for (final v in _winSum) v / tot * 100];
  }

  ZoneShare? get _dominant {
    final s = _shares;
    if (s[0] + s[1] + s[2] == 0) return null;
    var best = 0;
    for (var k = 1; k < 3; k++) {
      if (s[k] > s[best]) best = k;
    }
    return ZoneShare(FootZone.values[best], s[best]);
  }

  void _updateOverload(double t) {
    final d = _dominant;
    if (d != null && d.sharePct > kOverloadSharePct) {
      if (_overZone != d.zone) {
        _overZone = d.zone;
        _overSince = t;
      }
    } else {
      _overZone = null;
      _overSince = null;
    }
  }

  double? get cadence {
    if (strideTimes.length < 2) return null;
    final now = session.isEmpty ? 0 : session.last.t;
    final recent = strideTimes
        .where((x) => now - x <= kCadenceWindowSeconds)
        .toList();
    if (recent.length < 2) return null;
    // stop showing a cadence once walking has stopped
    if (now - recent.last > 2.5 * _meanInterval(recent)) return null;
    return 60 / _meanInterval(recent) * kStepsPerStride;
  }

  static double _meanInterval(List<double> t) =>
      (t.last - t.first) / (t.length - 1);

  LiveSnapshot _buildSnapshot(ProcessedSample p) {
    final s = _shares;
    return LiveSnapshot(
      t: p.t,
      pct: p.pct,
      inContact: p.contact,
      cop: p.contact ? centreOfPressure(p.pct) : null,
      kneeAngle: p.knee,
      kneeIsEstimate: !thighOk,
      thighPitch: p.thighPitch,
      shankPitch: p.shankPitch,
      steps: totalStrides * kStepsPerStride,
      strides: totalStrides,
      cadence: cadence,
      dominant: _dominant,
      rollingShares: s,
      foreRearRatio: s[0] > 0 ? (s[1] + s[2]) / s[0] : null,
      lastStepDominant: _lastStepDominant,
      overloadZone:
          (_overZone != null && p.t - _overSince! >= kOverloadSeconds)
          ? _overZone
          : null,
    );
  }

  /// Drops buffered samples older than [keepSeconds] (for always-on live use).
  void trimHistory(double keepSeconds) {
    if (session.isEmpty) return;
    final cut = session.last.t - keepSeconds;
    var i = 0;
    while (i < session.length && session[i].t < cut) {
      i++;
    }
    if (i > 0) session.removeRange(0, i);
    strideTimes.removeWhere((x) => x < cut);
  }

  /// Samples from the last [seconds] for live charts.
  List<ProcessedSample> recent([double seconds = kLiveHistorySeconds]) {
    if (session.isEmpty) return const [];
    final cut = session.last.t - seconds;
    var i = session.length - 1;
    while (i > 0 && session[i - 1].t >= cut) {
      i--;
    }
    return session.sublist(i);
  }
}
