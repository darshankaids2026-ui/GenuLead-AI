/// Offline (whole-window) gait analysis: gait events, per-stride metrics,
/// averaged gait-cycle curves, session summary, flags and the Gait Quality
/// Score. Pure functions over [ProcessedSample] lists. No UI code.
library;

import 'dart:math' as math;

import 'constants.dart';
import 'live_analyzer.dart';
import 'models.dart';
import 'signal.dart';

// ===========================================================================
// Types
// ===========================================================================

enum StrikePattern { rearfoot, midfoot, forefoot }

extension StrikePatternLabel on StrikePattern {
  String get label => switch (this) {
    StrikePattern.rearfoot => 'Heel first',
    StrikePattern.midfoot => 'Flat foot',
    StrikePattern.forefoot => 'Toes first',
  };
}

enum Activity { sitting, standing, walking, stairs, unknown }

extension ActivityLabel on Activity {
  String get label => switch (this) {
    Activity.sitting => 'Sitting',
    Activity.standing => 'Standing',
    Activity.walking => 'Walking',
    Activity.stairs => 'Stairs',
    Activity.unknown => '—',
  };
}

/// Sample indices of the gait events of one stride (HS -> next HS).
class GaitEvents {
  final int heelStrike, footFlat, heelOff, toeOff, nextHeelStrike;
  const GaitEvents(
    this.heelStrike,
    this.footFlat,
    this.heelOff,
    this.toeOff,
    this.nextHeelStrike,
  );
}

class StrideMetrics {
  final GaitEvents ev;
  final double tStart;
  final double duration, stanceTime, swingTime;
  final double stancePct, swingPct;
  final double kneeAtHeelStrike, kneeAtFootFlat, kneeAtHeelOff, kneeAtToeOff;
  final double peakSwingFlexion, minStanceAngle, rom;
  final double peakFlexVel, peakExtVel; // deg/s (ext is reported positive)
  final List<double> peakPct; // heel, ball, toe (% BW)
  final List<double> pti; // pressure-time integral (% BW * s)
  final ZoneShare dominant;
  final List<({double x, double y})> copPath;
  final double copPathLength; // % foot length
  final double copSmoothness; // % of steps moving heel->toe
  final double? heelLoadingRate; // % BW / s
  final StrikePattern strike;
  final double rollOffTime; // s, heel contact -> toe off
  final double impactG;
  final double wobbleRms; // deg/s
  final double strideLengthEst; // m (estimate)
  final double speedEst; // m/s (estimate)

  const StrideMetrics({
    required this.ev,
    required this.tStart,
    required this.duration,
    required this.stanceTime,
    required this.swingTime,
    required this.stancePct,
    required this.swingPct,
    required this.kneeAtHeelStrike,
    required this.kneeAtFootFlat,
    required this.kneeAtHeelOff,
    required this.kneeAtToeOff,
    required this.peakSwingFlexion,
    required this.minStanceAngle,
    required this.rom,
    required this.peakFlexVel,
    required this.peakExtVel,
    required this.peakPct,
    required this.pti,
    required this.dominant,
    required this.copPath,
    required this.copPathLength,
    required this.copSmoothness,
    required this.heelLoadingRate,
    required this.strike,
    required this.rollOffTime,
    required this.impactG,
    required this.wobbleRms,
    required this.strideLengthEst,
    required this.speedEst,
  });
}

/// Mean +- SD curves over the normalised gait cycle (kCyclePoints points).
class GaitCycleCurves {
  final List<double> kneeMean, kneeSd;
  final List<List<double>> zoneMean, zoneSd; // [heel, ball, toe][point]
  final int strides;
  const GaitCycleCurves({
    required this.kneeMean,
    required this.kneeSd,
    required this.zoneMean,
    required this.zoneSd,
    required this.strides,
  });

  Map<String, dynamic> toJson() => {
    'strides': strides,
    'knee_mean': _r(kneeMean),
    'knee_sd': _r(kneeSd),
    'zone_mean': [for (final z in zoneMean) _r(z)],
    'zone_sd': [for (final z in zoneSd) _r(z)],
  };

  factory GaitCycleCurves.fromJson(Map<String, dynamic> j) {
    List<double> l(dynamic v) =>
        (v as List).map((e) => (e as num).toDouble()).toList();
    return GaitCycleCurves(
      strides: (j['strides'] as num).toInt(),
      kneeMean: l(j['knee_mean']),
      kneeSd: l(j['knee_sd']),
      zoneMean: [for (final z in j['zone_mean'] as List) l(z)],
      zoneSd: [for (final z in j['zone_sd'] as List) l(z)],
    );
  }
}

class BalanceMetrics {
  final double duration; // s with the foot loaded
  final double copSdX, copSdY; // % foot length
  final double swayArea; // 95 % ellipse, (% foot length)^2
  final double pathLength; // % foot length
  const BalanceMetrics({
    required this.duration,
    required this.copSdX,
    required this.copSdY,
    required this.swayArea,
    required this.pathLength,
  });
  Map<String, dynamic> toJson() => {
    'duration_s': _r1(duration),
    'cop_sd_x': _r1(copSdX),
    'cop_sd_y': _r1(copSdY),
    'sway_area': _r1(swayArea),
    'path_length': _r1(pathLength),
  };
}

enum FlagSeverity { info, watch, alert }

class GaitFlag {
  final String code;
  final FlagSeverity severity;
  final String userText; // plain language
  final String clinicalText; // for doctor mode
  const GaitFlag(this.code, this.severity, this.userText, this.clinicalText);

  Map<String, dynamic> toJson() => {
    'code': code,
    'severity': severity.name,
    'message': userText,
    'clinical': clinicalText,
  };

  factory GaitFlag.fromJson(Map<String, dynamic> j) => GaitFlag(
    j['code'] as String,
    FlagSeverity.values.firstWhere(
      (s) => s.name == j['severity'],
      orElse: () => FlagSeverity.info,
    ),
    j['message'] as String? ?? '',
    j['clinical'] as String? ?? '',
  );
}

enum ScoreStatus { green, amber, red }

class GaitScore {
  final double total;
  final Map<String, double> sub; // rom, loading, consistency, stability, impact
  const GaitScore(this.total, this.sub);
  ScoreStatus get status => total >= kScoreGreen
      ? ScoreStatus.green
      : (total >= kScoreAmber ? ScoreStatus.amber : ScoreStatus.red);
  Map<String, dynamic> toJson() => {
    'total': _r1(total),
    'sub': {for (final e in sub.entries) e.key: _r1(e.value)},
  };
}

class FatigueResult {
  final double cadenceChangePct, romChangePct, impactChangePct;
  const FatigueResult(this.cadenceChangePct, this.romChangePct, this.impactChangePct);
  bool get fatigued =>
      romChangePct <= -kFatigueRomDropPct ||
      cadenceChangePct <= -kFatigueCadenceDropPct ||
      impactChangePct >= kFatigueImpactRisePct;
  Map<String, dynamic> toJson() => {
    'cadence_change_pct': _r1(cadenceChangePct),
    'rom_change_pct': _r1(romChangePct),
    'impact_change_pct': _r1(impactChangePct),
  };
}

/// Everything computed for one window / session.
class SessionAnalysis {
  final double duration;
  final List<StrideMetrics> strides;
  final GaitCycleCurves? curves;
  final double weightBearingTime;
  final List<double> loadShare; // heel, ball, toe % of load over all contact
  final double? foreRearRatio;
  final Map<Activity, double> activitySeconds;
  final FatigueResult? fatigue;
  final BalanceMetrics? balance;
  final List<GaitFlag> flags;
  final GaitScore? score;
  final bool kneeIsEstimate;

  const SessionAnalysis({
    required this.duration,
    required this.strides,
    required this.curves,
    required this.weightBearingTime,
    required this.loadShare,
    required this.foreRearRatio,
    required this.activitySeconds,
    required this.fatigue,
    required this.balance,
    required this.flags,
    required this.score,
    required this.kneeIsEstimate,
  });

  int get strideCount => strides.length;
  int get steps => strides.length * kStepsPerStride;

  double? _m(double Function(StrideMetrics) f) =>
      strides.isEmpty ? null : mean(strides.map(f));
  double? _max(double Function(StrideMetrics) f) =>
      strides.isEmpty ? null : strides.map(f).reduce(math.max);

  double? get meanStrideTime => _m((s) => s.duration);
  double? get cadence =>
      meanStrideTime == null ? null : 60 / meanStrideTime! * kStepsPerStride;
  double? get strideCvPct => strides.length < 3
      ? null
      : stdDev(strides.map((s) => s.duration)) / meanStrideTime! * 100;
  double? get stancePct => _m((s) => s.stancePct);
  double? get swingPct => _m((s) => s.swingPct);
  double? get peakSwingFlexion => _m((s) => s.peakSwingFlexion);
  double? get kneeAtHeelStrike => _m((s) => s.kneeAtHeelStrike);
  double? get minStanceAngle => _m((s) => s.minStanceAngle);
  double? get kneeRom => _m((s) => s.rom);
  double? get peakFlexVel => _m((s) => s.peakFlexVel);
  double? get peakExtVel => _m((s) => s.peakExtVel);
  double? get impactG => _m((s) => s.impactG);
  double? get impactMaxG => _max((s) => s.impactG);
  double? get wobbleRms => _m((s) => s.wobbleRms);
  double? get strideLength => _m((s) => s.strideLengthEst);
  double? get speed => _m((s) => s.speedEst);
  double? get rollOffTime => _m((s) => s.rollOffTime);
  double? get copPathLength => _m((s) => s.copPathLength);
  double? get copSmoothness => _m((s) => s.copSmoothness);
  double? get heelLoadingRate {
    final v = strides.map((s) => s.heelLoadingRate).whereType<double>();
    return v.isEmpty ? null : mean(v);
  }

  List<double>? zonePeakMean() => strides.isEmpty
      ? null
      : [for (var k = 0; k < 3; k++) mean(strides.map((s) => s.peakPct[k]))];
  List<double>? zonePeakMax() => strides.isEmpty
      ? null
      : [
          for (var k = 0; k < 3; k++)
            strides.map((s) => s.peakPct[k]).reduce(math.max),
        ];
  List<double>? zonePtiMean() => strides.isEmpty
      ? null
      : [for (var k = 0; k < 3; k++) mean(strides.map((s) => s.pti[k]))];
  List<double>? zonePtiTotal() => strides.isEmpty
      ? null
      : [
          for (var k = 0; k < 3; k++)
            strides.fold(0.0, (a, s) => a + s.pti[k]),
        ];

  StrikePattern? get strikePattern {
    if (strides.isEmpty) return null;
    final c = <StrikePattern, int>{};
    for (final s in strides) {
      c[s.strike] = (c[s.strike] ?? 0) + 1;
    }
    return c.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
  }

  /// Compact summary stored in `session_metrics.metrics` and sent to the AI.
  Map<String, dynamic> toJson({bool includeCurves = true}) => {
    'duration_s': _r1(duration),
    'strides': strideCount,
    'steps': steps,
    'cadence_spm': _r1(cadence),
    'stride_time_s': _r2(meanStrideTime),
    'stride_cv_pct': _r1(strideCvPct),
    'stance_pct': _r1(stancePct),
    'swing_pct': _r1(swingPct),
    'knee': {
      'peak_swing_flexion_deg': _r1(peakSwingFlexion),
      'at_heel_strike_deg': _r1(kneeAtHeelStrike),
      'min_stance_deg': _r1(minStanceAngle),
      'rom_deg': _r1(kneeRom),
      'peak_flex_vel_dps': _r1(peakFlexVel),
      'peak_ext_vel_dps': _r1(peakExtVel),
      'is_estimate': kneeIsEstimate,
    },
    'pressure': {
      'load_share_pct': loadShare.map(_r1).toList(),
      'fore_rear_ratio': _r2(foreRearRatio),
      'peak_mean_pct_bw': zonePeakMean()?.map(_r1).toList(),
      'peak_max_pct_bw': zonePeakMax()?.map(_r1).toList(),
      'pti_mean_pct_bw_s': zonePtiMean()?.map(_r1).toList(),
      'pti_total_pct_bw_s': zonePtiTotal()?.map(_r1).toList(),
      'heel_loading_rate_pct_bw_s': _r1(heelLoadingRate),
      'strike_pattern': strikePattern?.name,
      'roll_off_s': _r2(rollOffTime),
      'cop_path_length_pct_fl': _r1(copPathLength),
      'cop_smoothness_pct': _r1(copSmoothness),
      'weight_bearing_s': _r1(weightBearingTime),
    },
    'impact_g': _r2(impactG),
    'impact_max_g': _r2(impactMaxG),
    'wobble_rms_dps': _r1(wobbleRms),
    'stride_length_m_est': _r2(strideLength),
    'speed_mps_est': _r2(speed),
    'activity_s': {
      for (final e in activitySeconds.entries) e.key.name: _r1(e.value),
    },
    if (fatigue != null) 'fatigue': fatigue!.toJson(),
    if (balance != null) 'balance': balance!.toJson(),
    if (score != null) 'score': score!.toJson(),
    if (includeCurves && curves != null) 'curves': curves!.toJson(),
  };
}

double? _r1(double? v) => v == null ? null : (v * 10).roundToDouble() / 10;
double? _r2(double? v) => v == null ? null : (v * 100).roundToDouble() / 100;
List<double> _r(List<double> v) => [for (final x in v) _r1(x)!];

// ===========================================================================
// Gait events
// ===========================================================================

/// Finds strides (heel strike to next heel strike) and their gait events
/// from the FSR contact signal.
List<GaitEvents> detectGaitEvents(List<ProcessedSample> s) {
  final strikes = <int>[];
  final offs = <int>[];
  for (var i = 1; i < s.length; i++) {
    if (s[i].contact && !s[i - 1].contact) strikes.add(i);
    if (!s[i].contact && s[i - 1].contact) offs.add(i);
  }
  final out = <GaitEvents>[];
  for (var k = 0; k + 1 < strikes.length; k++) {
    final hs = strikes[k], next = strikes[k + 1];
    final dur = s[next].t - s[hs].t;
    if (dur < kStrideMinSeconds || dur > kStrideMaxSeconds) continue;
    final to = offs.firstWhere((o) => o > hs && o < next, orElse: () => -1);
    if (to < 0) continue;
    var ff = hs;
    for (var i = hs; i < to; i++) {
      if (s[i].pct[1] >= kZoneOnPct || s[i].pct[2] >= kZoneOnPct) {
        ff = i;
        break;
      }
    }
    var ho = to;
    for (var i = ff; i < to; i++) {
      if (s[i].pct[0] < kZoneOffPct) {
        ho = i;
        break;
      }
    }
    out.add(GaitEvents(hs, ff, ho, to, next));
  }
  return out;
}

// ===========================================================================
// Per-stride metrics
// ===========================================================================

StrideMetrics strideMetrics(List<ProcessedSample> s, GaitEvents e) {
  final hs = e.heelStrike, to = e.toeOff, nx = e.nextHeelStrike;
  final duration = s[nx].t - s[hs].t;
  final stance = s[to].t - s[hs].t;

  var peakSwing = -1e9, minStance = 1e9, kMax = -1e9, kMin = 1e9;
  var flexVel = 0.0, extVel = 0.0;
  var shankMax = -1e9, shankMin = 1e9;
  for (var i = hs; i < nx; i++) {
    final k = s[i].knee;
    kMax = math.max(kMax, k);
    kMin = math.min(kMin, k);
    if (i >= to) peakSwing = math.max(peakSwing, k);
    if (i < to) minStance = math.min(minStance, k);
    if (i > hs) {
      final v = (k - s[i - 1].knee) / math.max(1e-3, s[i].t - s[i - 1].t);
      flexVel = math.max(flexVel, v);
      extVel = math.max(extVel, -v);
    }
    shankMax = math.max(shankMax, s[i].shankPitch);
    shankMin = math.min(shankMin, s[i].shankPitch);
  }

  // pressure in stance
  final peak = [0.0, 0.0, 0.0], pti = [0.0, 0.0, 0.0];
  final cop = <({double x, double y})>[];
  var forward = 0, moves = 0;
  var wobbleSq = 0.0;
  for (var i = hs; i < to; i++) {
    final dt = i + 1 < s.length ? s[i + 1].t - s[i].t : kDt;
    for (var k = 0; k < 3; k++) {
      peak[k] = math.max(peak[k], s[i].pct[k]);
      pti[k] += s[i].pct[k] * dt;
    }
    final c = centreOfPressure(s[i].pct);
    if (c != null) {
      if (cop.isNotEmpty) {
        final dx = c.x - cop.last.x;
        if (dx.abs() > 1e-4) {
          moves++;
          if (dx > 0) forward++;
        }
      }
      cop.add(c);
    }
    wobbleSq += s[i].shankFrontalRate * s[i].shankFrontalRate;
  }
  var path = 0.0;
  for (var i = 1; i < cop.length; i++) {
    final dx = cop[i].x - cop[i - 1].x, dy = cop[i].y - cop[i - 1].y;
    path += math.sqrt(dx * dx + dy * dy);
  }
  final ptiTot = pti[0] + pti[1] + pti[2];
  var dom = 0;
  for (var k = 1; k < 3; k++) {
    if (pti[k] > pti[dom]) dom = k;
  }

  // heel loading rate: from crossing kZoneOnPct to the first local peak
  double? loadingRate;
  int? heelOn;
  for (var i = hs; i < to; i++) {
    if (s[i].pct[0] >= kZoneOnPct) {
      heelOn = i;
      break;
    }
  }
  if (heelOn != null) {
    var p = heelOn;
    while (p + 1 < to && s[p + 1].pct[0] >= s[p].pct[0]) {
      p++;
    }
    final dt = s[p].t - s[heelOn].t;
    if (dt > 0) loadingRate = (s[p].pct[0] - s[heelOn].pct[0]) / dt;
  }

  // strike pattern: which zone crosses first
  double? firstT(int zone) {
    for (var i = hs; i < to; i++) {
      if (s[i].pct[zone] >= kZoneOnPct) return s[i].t;
    }
    return null;
  }

  final th = firstT(0), tb = firstT(1), tt = firstT(2);
  final fore = [tb, tt].whereType<double>().fold<double?>(
    null,
    (a, b) => a == null ? b : math.min(a, b),
  );
  StrikePattern strike;
  if (th == null) {
    strike = StrikePattern.forefoot;
  } else if (fore == null || th + kMidfootStrikeWindowSeconds < fore) {
    strike = StrikePattern.rearfoot;
  } else if ((th - fore).abs() <= kMidfootStrikeWindowSeconds) {
    strike = StrikePattern.midfoot;
  } else {
    strike = StrikePattern.forefoot;
  }

  // impact
  var impact = 0.0;
  for (var i = hs; i < to && s[i].t - s[hs].t <= kImpactWindowSeconds; i++) {
    impact = math.max(impact, s[i].shankAccMag);
  }

  final shankRange = (shankMax - shankMin) * math.pi / 180;
  final length =
      2 * kLegLengthM * math.sin(shankRange / 2) * kStrideLengthGain;

  return StrideMetrics(
    ev: e,
    tStart: s[hs].t,
    duration: duration,
    stanceTime: stance,
    swingTime: duration - stance,
    stancePct: stance / duration * 100,
    swingPct: (duration - stance) / duration * 100,
    kneeAtHeelStrike: s[hs].knee,
    kneeAtFootFlat: s[e.footFlat].knee,
    kneeAtHeelOff: s[e.heelOff].knee,
    kneeAtToeOff: s[to].knee,
    peakSwingFlexion: peakSwing,
    minStanceAngle: minStance,
    rom: kMax - kMin,
    peakFlexVel: flexVel,
    peakExtVel: extVel,
    peakPct: peak,
    pti: pti,
    dominant: ZoneShare(
      FootZone.values[dom],
      ptiTot <= 0 ? 0 : pti[dom] / ptiTot * 100,
    ),
    copPath: cop,
    copPathLength: path * 100,
    copSmoothness: moves == 0 ? 100 : forward / moves * 100,
    heelLoadingRate: loadingRate,
    strike: strike,
    rollOffTime: stance,
    impactG: impact,
    wobbleRms: to > hs ? math.sqrt(wobbleSq / (to - hs)) : 0,
    strideLengthEst: length,
    speedEst: length / duration,
  );
}

// ===========================================================================
// Gait-cycle curves
// ===========================================================================

List<double> _resample(List<double> v, int n) {
  if (v.length == 1) return List.filled(n, v.first);
  return List.generate(n, (i) {
    final x = i / (n - 1) * (v.length - 1);
    final a = x.floor(), b = math.min(a + 1, v.length - 1);
    final f = x - a;
    return v[a] * (1 - f) + v[b] * f;
  });
}

GaitCycleCurves? gaitCycleCurves(
  List<ProcessedSample> s,
  List<GaitEvents> events,
) {
  if (events.isEmpty) return null;
  final knees = <List<double>>[];
  final zones = [<List<double>>[], <List<double>>[], <List<double>>[]];
  for (final e in events) {
    final seg = s.sublist(e.heelStrike, e.nextHeelStrike + 1);
    knees.add(_resample([for (final p in seg) p.knee], kCyclePoints));
    for (var k = 0; k < 3; k++) {
      zones[k].add(_resample([for (final p in seg) p.pct[k]], kCyclePoints));
    }
  }
  List<double> mu(List<List<double>> rows) =>
      List.generate(kCyclePoints, (i) => mean(rows.map((r) => r[i])));
  List<double> sd(List<List<double>> rows) =>
      List.generate(kCyclePoints, (i) => stdDev(rows.map((r) => r[i])));
  return GaitCycleCurves(
    kneeMean: mu(knees),
    kneeSd: sd(knees),
    zoneMean: [for (final z in zones) mu(z)],
    zoneSd: [for (final z in zones) sd(z)],
    strides: events.length,
  );
}

// ===========================================================================
// Activity, balance, fatigue
// ===========================================================================

/// Rule-based activity label for a short window of samples.
Activity classifyActivity(List<ProcessedSample> w, {bool thighOk = true}) {
  if (w.length < 10) return Activity.unknown;
  final gyroRms = math.sqrt(mean(w.map((p) => p.shankRate * p.shankRate)));
  final load = mean(w.map((p) => p.total));
  final kneePeak = w.map((p) => p.knee).reduce(math.max);
  final thigh = mean(w.map((p) => p.thighPitch));
  if (gyroRms > kMovingGyroRmsDps) {
    return kneePeak > kStairsKneeDeg ? Activity.stairs : Activity.walking;
  }
  if (thighOk && thigh > kSittingThighDeg) return Activity.sitting;
  if (load < kContactThresholdPct) {
    return thighOk ? Activity.standing : Activity.sitting;
  }
  return Activity.standing;
}

Map<Activity, double> activityBreakdown(
  List<ProcessedSample> s, {
  bool thighOk = true,
}) {
  final out = <Activity, double>{};
  if (s.isEmpty) return out;
  final n = (kActivityWindowSeconds * kSampleHz).round();
  for (var i = 0; i < s.length; i += n) {
    final w = s.sublist(i, math.min(i + n, s.length));
    if (w.length < 2) continue;
    final a = classifyActivity(w, thighOk: thighOk);
    out[a] = (out[a] ?? 0) + (w.last.t - w.first.t + kDt);
  }
  return out;
}

/// Static balance from CoP while the foot is loaded.
BalanceMetrics? balanceMetrics(List<ProcessedSample> s) {
  final xs = <double>[], ys = <double>[];
  var dur = 0.0;
  for (var i = 0; i < s.length; i++) {
    if (!s[i].contact) continue;
    final c = centreOfPressure(s[i].pct);
    if (c == null) continue;
    xs.add(c.x * 100);
    ys.add(c.y * 100);
    dur += kDt;
  }
  if (xs.length < 25) return null;
  final mx = mean(xs), my = mean(ys);
  var sxx = 0.0, syy = 0.0, sxy = 0.0, path = 0.0;
  for (var i = 0; i < xs.length; i++) {
    sxx += (xs[i] - mx) * (xs[i] - mx);
    syy += (ys[i] - my) * (ys[i] - my);
    sxy += (xs[i] - mx) * (ys[i] - my);
    if (i > 0) {
      final dx = xs[i] - xs[i - 1], dy = ys[i] - ys[i - 1];
      path += math.sqrt(dx * dx + dy * dy);
    }
  }
  final n = xs.length - 1;
  sxx /= n;
  syy /= n;
  sxy /= n;
  final det = math.max(0.0, sxx * syy - sxy * sxy);
  return BalanceMetrics(
    duration: dur,
    copSdX: math.sqrt(sxx),
    copSdY: math.sqrt(syy),
    swayArea: math.pi * 5.991 * math.sqrt(det), // 95 % confidence ellipse
    pathLength: path,
  );
}

FatigueResult? fatigueAnalysis(List<StrideMetrics> st) {
  if (st.length < kFatigueMinStrides) return null;
  final third = st.length ~/ 3;
  final a = st.sublist(0, third), b = st.sublist(st.length - third);
  double pct(double x, double y) => x == 0 ? 0 : (y - x) / x * 100;
  final cadA = 60 / mean(a.map((s) => s.duration));
  final cadB = 60 / mean(b.map((s) => s.duration));
  return FatigueResult(
    pct(cadA, cadB),
    pct(mean(a.map((s) => s.rom)), mean(b.map((s) => s.rom))),
    pct(mean(a.map((s) => s.impactG)), mean(b.map((s) => s.impactG))),
  );
}

// ===========================================================================
// Score + flags
// ===========================================================================

double _ramp(double v, double zero, double full) {
  final t = (v - zero) / (full - zero);
  return (t.clamp(0.0, 1.0)) * 100;
}

GaitScore? gaitScore(SessionAnalysis a) {
  if (a.strideCount < kScoreMinStrides) return null;
  final rom = _ramp(a.peakSwingFlexion!, kRomScoreZeroDeg, kRomScoreFullDeg);
  var loading = 100.0;
  final lr = a.heelLoadingRate;
  if (lr != null && lr > kHighLoadingRatePctPerS) loading -= 30;
  final fr = a.foreRearRatio;
  if (fr != null && (fr < kForeRearRatioLow || fr > kForeRearRatioHigh)) {
    loading -= 25;
  }
  if (a.loadShare.any((v) => v > kOverloadSharePct)) loading -= 25;
  final cv = a.strideCvPct;
  final consistency = cv == null ? 100.0 : _ramp(cv, kCvScoreZeroPct, kCvScoreFullPct);
  final stability = _ramp(a.wobbleRms!, kWobbleScoreZeroDps, kWobbleScoreFullDps);
  final impact = _ramp(a.impactG!, kImpactScoreZeroG, kImpactScoreFullG);
  final sub = {
    'rom': rom,
    'loading': loading.clamp(0.0, 100.0),
    'consistency': consistency,
    'stability': stability,
    'impact': impact,
  };
  final total =
      sub['rom']! * kScoreWeightRom +
      sub['loading']! * kScoreWeightLoading +
      sub['consistency']! * kScoreWeightConsistency +
      sub['stability']! * kScoreWeightStability +
      sub['impact']! * kScoreWeightImpact;
  return GaitScore(total, sub);
}

List<GaitFlag> gaitFlags(SessionAnalysis a) {
  final f = <GaitFlag>[];
  String d(double? v, [int p = 0]) => v == null ? '—' : v.toStringAsFixed(p);
  if (a.strideCount >= kScoreMinStrides) {
    final sw = a.peakSwingFlexion!;
    if (sw < kStiffKneeSwingDeg) {
      f.add(GaitFlag(
        'stiff_knee',
        FlagSeverity.alert,
        'Your knee is bending less than usual when you swing your leg. Gentle knee-bending exercises may help.',
        'Stiff-knee gait: peak swing flexion ${d(sw)}° (normal $kSwingFlexionNormalLow–$kSwingFlexionNormalHigh°).',
      ));
    }
    final lr = a.heelLoadingRate;
    if (lr != null && lr > kHighLoadingRatePctPerS) {
      f.add(GaitFlag(
        'high_loading_rate',
        FlagSeverity.watch,
        'Your heel lands hard. Try softer, quieter steps or cushioned shoes.',
        'High heel loading rate: ${d(lr)} %BW/s (> $kHighLoadingRatePctPerS).',
      ));
    }
    final fr = a.foreRearRatio;
    if (a.loadShare[1] + a.loadShare[2] > kOverloadSharePct + 10 ||
        (fr != null && fr > kForeRearRatioHigh)) {
      f.add(GaitFlag(
        'forefoot_overload',
        FlagSeverity.watch,
        'Too much load on the front of your foot. Try rolling from heel to toe.',
        'Forefoot overload: forefoot:rearfoot ${d(fr, 2)} (range $kForeRearRatioLow–$kForeRearRatioHigh), forefoot share ${d(a.loadShare[1] + a.loadShare[2])}%.',
      ));
    }
    final cv = a.strideCvPct;
    if (cv != null && cv > kStrideCvHighPct) {
      f.add(GaitFlag(
        'high_variability',
        FlagSeverity.watch,
        'Your step timing is uneven. Walking to a steady beat can help.',
        'High stride-time variability: CV ${d(cv, 1)} % (> $kStrideCvHighPct %).',
      ));
    }
    final imp = a.impactG;
    if (imp != null && imp > kHighImpactG) {
      f.add(GaitFlag(
        'high_impact',
        FlagSeverity.watch,
        'High impact when your foot lands. Try softer steps.',
        'High heel-strike impact: shank ${d(imp, 1)} g (> $kHighImpactG g).',
      ));
    }
    final wb = a.wobbleRms;
    if (wb != null && wb > kWobbleHighDps) {
      f.add(GaitFlag(
        'knee_wobble',
        FlagSeverity.watch,
        'Your knee wobbles sideways while your foot is on the ground. Balance and hip exercises may help.',
        'Frontal-plane knee wobble: RMS ${d(wb, 1)} °/s in stance (> $kWobbleHighDps).',
      ));
    }
    final cad = a.cadence;
    if (cad != null && cad < kCadenceNormalLow) {
      f.add(GaitFlag(
        'low_cadence',
        FlagSeverity.info,
        'You are walking slower than a typical pace.',
        'Low cadence: ${d(cad)} steps/min (normal $kCadenceNormalLow–$kCadenceNormalHigh).',
      ));
    }
    final st = a.stancePct;
    if (st != null && (st > kStanceNormalHigh + 3 || st < kStanceNormalLow - 3)) {
      f.add(GaitFlag(
        'stance_ratio',
        FlagSeverity.info,
        'The time your foot spends on the ground is different from usual.',
        'Stance ${d(st)} % / swing ${d(a.swingPct)} % (normal ~60/40).',
      ));
    }
  }
  if (a.fatigue?.fatigued ?? false) {
    final x = a.fatigue!;
    f.add(GaitFlag(
      'fatigue',
      FlagSeverity.info,
      'Your walking changed towards the end. You may be getting tired, so take breaks.',
      'Fatigue pattern last vs first third: cadence ${d(x.cadenceChangePct, 1)} %, ROM ${d(x.romChangePct, 1)} %, impact ${d(x.impactChangePct, 1)} %.',
    ));
  }
  final b = a.balance;
  if (b != null && (b.swayArea > kSwayAreaHigh || math.max(b.copSdX, b.copSdY) > kCopSdHigh)) {
    f.add(GaitFlag(
      'poor_balance',
      FlagSeverity.watch,
      'You swayed a lot while standing. Practise balance near a wall for support.',
      'Poor static balance: sway area ${d(b.swayArea, 1)} (%FL)², CoP SD ${d(b.copSdX, 1)}/${d(b.copSdY, 1)} %FL.',
    ));
  }
  return f;
}

// ===========================================================================
// Entry point
// ===========================================================================

SessionAnalysis analyzeSession(
  List<ProcessedSample> s, {
  bool kneeIsEstimate = false,
  bool includeBalance = false,
}) {
  final events = detectGaitEvents(s);
  final strides = [for (final e in events) strideMetrics(s, e)];
  var wb = 0.0;
  final sum = [0.0, 0.0, 0.0];
  for (final p in s) {
    if (!p.contact) continue;
    wb += kDt;
    for (var k = 0; k < 3; k++) {
      sum[k] += p.pct[k];
    }
  }
  final tot = sum[0] + sum[1] + sum[2];
  final share = tot <= 0 ? [0.0, 0.0, 0.0] : [for (final v in sum) v / tot * 100];
  final partial = SessionAnalysis(
    duration: s.isEmpty ? 0 : s.last.t - s.first.t,
    strides: strides,
    curves: gaitCycleCurves(s, events),
    weightBearingTime: wb,
    loadShare: share,
    foreRearRatio: share[0] > 0 ? (share[1] + share[2]) / share[0] : null,
    activitySeconds: activityBreakdown(s, thighOk: !kneeIsEstimate),
    fatigue: fatigueAnalysis(strides),
    balance: includeBalance ? balanceMetrics(s) : null,
    flags: const [],
    score: null,
    kneeIsEstimate: kneeIsEstimate,
  );
  return SessionAnalysis(
    duration: partial.duration,
    strides: partial.strides,
    curves: partial.curves,
    weightBearingTime: partial.weightBearingTime,
    loadShare: partial.loadShare,
    foreRearRatio: partial.foreRearRatio,
    activitySeconds: partial.activitySeconds,
    fatigue: partial.fatigue,
    balance: partial.balance,
    flags: gaitFlags(partial),
    score: gaitScore(partial),
    kneeIsEstimate: kneeIsEstimate,
  );
}
