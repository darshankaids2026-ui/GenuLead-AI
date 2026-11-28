import 'dart:math' as math;

import '../data/models.dart';

/// Prototype screening thresholds. They match backend/app/analysis.py where
/// the same idea exists, so the website reports and the app agree.
class Thresholds {
  Thresholds._();
  static const minSamples = 50;
  static const minStrikesForGait = 8;
  static const strikeMinGapS = 0.25;
  static const walkingGapS = 2.5;
  static const minHeelSwingKpa = 15.0; // below this the heel signal is noise

  static const heelDominantShare = 0.60;
  static const toeDominantShare = 0.40;
  static const highPeakKpa = 400.0;
  static const veryHighPeakKpa = 600.0;
  static const lowRomDeg = 30.0; // backend LOW_ROM_DEG
  static const veryLowRomDeg = 20.0;
  static const stiffLoadingDeg = 5.0; // backend STIFF_LOADING_DEG
  static const loadingWindowS = 0.4;
  static const wobbleDps = 30.0; // backend WOBBLE_DPS
  static const strongWobbleDps = 45.0;
  static const hardImpactG = 3.0; // backend HARD_IMPACT_G
  static const hardImpactsWatch = 3;
  static const hardImpactsAttention = 10;
}

double percentile(List<double> v, double p) {
  if (v.isEmpty) return double.nan;
  final s = [...v]..sort();
  final i = (p.clamp(0, 1) * (s.length - 1));
  final lo = i.floor(), hi = i.ceil();
  return lo == hi ? s[lo] : s[lo] + (s[hi] - s[lo]) * (i - lo);
}

double _mean(Iterable<double> v) {
  var n = 0;
  var sum = 0.0;
  for (final x in v) {
    n++;
    sum += x;
  }
  return n == 0 ? double.nan : sum / n;
}

/// Indexes of heel strikes: rises of the heel signal with hysteresis.
/// Thresholds are relative to the signal's own floor (p5) and top (p95), so a
/// constant heel preload does not count as a step.
List<int> heelStrikes(List<SensorReading> rows) {
  final heel = [for (final r in rows) r.heelKpa ?? double.nan];
  final valid = heel.where((h) => !h.isNaN).toList();
  if (valid.length < 10) return const [];
  final floor = percentile(valid, 0.05), top = percentile(valid, 0.95);
  final swing = top - floor;
  if (swing < Thresholds.minHeelSwingKpa) return const [];
  final high = floor + 0.5 * swing, low = floor + 0.25 * swing;
  final out = <int>[];
  var armed = true;
  DateTime? last;
  for (var i = 0; i < rows.length; i++) {
    final h = heel[i];
    if (h.isNaN) continue;
    if (armed && h >= high) {
      final t = rows[i].recordedAt;
      if (last == null ||
          t.difference(last).inMilliseconds >= Thresholds.strikeMinGapS * 1000) {
        out.add(i);
        last = t;
      }
      armed = false;
    } else if (!armed && h <= low) {
      armed = true;
    }
  }
  return out;
}

/// The insole is on one foot, so each heel strike is one stride; walking
/// steps (both feet) are roughly twice that.
int estimateSteps(List<SensorReading> rows) => heelStrikes(rows).length * 2;

enum FlagLevel { watch, attention }

class ScreeningFlag {
  final String code;
  final String title;
  final String detail;
  final FlagLevel level;
  final double? value;
  final String? note;
  const ScreeningFlag({
    required this.code,
    required this.title,
    required this.detail,
    required this.level,
    this.value,
    this.note,
  });

  Map<String, dynamic> toJson() => {
        'code': code,
        'severity': level.name,
        'message': detail,
        if (value != null) 'value': double.parse(value!.toStringAsFixed(2)),
      };
}

class GaitMetrics {
  final int samples;
  final double durationMin;
  final double walkingMin;
  final int heelStrikes;
  final int stepsEstimate;
  final double? cadence; // steps / min while walking
  final double? heelShare, ballShare, toeShare;
  final double? peakKpa;
  final double? kneeRom;
  final double? loadingFlexion;
  final double? wobbleRms;
  final int hardImpacts;
  final double? impactPeakG;
  final bool singleMpu;
  final bool hasMotion;

  const GaitMetrics({
    required this.samples,
    required this.durationMin,
    required this.walkingMin,
    required this.heelStrikes,
    required this.stepsEstimate,
    this.cadence,
    this.heelShare,
    this.ballShare,
    this.toeShare,
    this.peakKpa,
    this.kneeRom,
    this.loadingFlexion,
    this.wobbleRms,
    this.hardImpacts = 0,
    this.impactPeakG,
    this.singleMpu = false,
    this.hasMotion = false,
  });

  bool get enoughData => samples >= Thresholds.minSamples;
  bool get walked => heelStrikes >= Thresholds.minStrikesForGait;

  Map<String, dynamic> toJson() {
    double? r(double? v, [int d = 1]) =>
        (v == null || v.isNaN) ? null : double.parse(v.toStringAsFixed(d));
    return {
      'samples': samples,
      'duration_min': r(durationMin),
      'walking_min': r(walkingMin),
      'steps_estimate': stepsEstimate,
      'cadence_steps_per_min': r(cadence),
      'heel_share': r(heelShare, 2),
      'ball_share': r(ballShare, 2),
      'toe_share': r(toeShare, 2),
      'peak_kpa': r(peakKpa, 0),
      'knee_rom_walking_deg': r(kneeRom),
      'loading_flexion_deg': r(loadingFlexion),
      'side_to_side_wobble_rms_dps': r(wobbleRms),
      'hard_impacts_over_3g': hardImpacts,
      'impact_peak_g': r(impactPeakG, 2),
      'single_mpu': singleMpu,
    };
  }
}

GaitMetrics computeMetrics(List<SensorReading> input) {
  final rows = [...input]..sort((a, b) => a.recordedAt.compareTo(b.recordedAt));
  if (rows.isEmpty) {
    return const GaitMetrics(samples: 0, durationMin: 0, walkingMin: 0, heelStrikes: 0, stepsEstimate: 0);
  }
  final strikes = heelStrikes(rows);
  final dur = rows.last.recordedAt.difference(rows.first.recordedAt).inMilliseconds / 60000.0;

  // Walking = stretches between strikes that are close together.
  final walking = List<bool>.filled(rows.length, false);
  var walkingMs = 0;
  for (var k = 1; k < strikes.length; k++) {
    final a = strikes[k - 1], b = strikes[k];
    final gap = rows[b].recordedAt.difference(rows[a].recordedAt).inMilliseconds;
    if (gap <= Thresholds.walkingGapS * 1000) {
      walkingMs += gap;
      for (var i = a; i <= b; i++) {
        walking[i] = true;
      }
    }
  }
  final walkRows = [for (var i = 0; i < rows.length; i++) if (walking[i]) rows[i]];
  final basis = walkRows.length >= Thresholds.minSamples ? walkRows : rows;

  // Load shares.
  final h = _mean(basis.map((r) => r.heelKpa ?? 0));
  final b = _mean(basis.map((r) => r.ballKpa ?? 0));
  final t = _mean(basis.map((r) => r.toeKpa ?? 0));
  final tot = h + b + t;
  final hasPressure = rows.any((r) => r.heelKpa != null || r.ballKpa != null || r.toeKpa != null);

  final peaks = [
    for (final r in rows)
      [r.heelKpa, r.ballKpa, r.toeKpa].whereType<double>().fold<double>(0, math.max)
  ];

  // Knee.
  final motionRows = rows.where((r) => r.kneeAngle != null).toList();
  final hasMotion = motionRows.isNotEmpty;
  double? rom;
  final kneeWalk = [for (final r in walkRows) if (r.kneeAngle != null) r.kneeAngle!];
  if (kneeWalk.length >= Thresholds.minSamples ~/ 2) {
    rom = percentile(kneeWalk, 0.95) - percentile(kneeWalk, 0.05);
  }

  double? loading;
  if (hasMotion && strikes.length >= Thresholds.minStrikesForGait) {
    final per = <double>[];
    for (final s in strikes) {
      // Bend gained after heel strike: highest angle in the next 0.4 s minus
      // the lowest angle just before it (5 Hz rows are coarse, so look a
      // little either side of the detected strike).
      final t0 = rows[s].recordedAt;
      double? before, after;
      for (var i = s; i >= 0; i--) {
        if (t0.difference(rows[i].recordedAt).inMilliseconds > 300) break;
        final k = rows[i].kneeAngle;
        if (k != null && (before == null || k < before)) before = k;
      }
      for (var i = s; i < rows.length; i++) {
        if (rows[i].recordedAt.difference(t0).inMilliseconds > Thresholds.loadingWindowS * 1000) break;
        final k = rows[i].kneeAngle;
        if (k != null && (after == null || k > after)) after = k;
      }
      if (before != null && after != null) per.add(after - before);
    }
    // At 5 rows/s many strides miss the moment of full extension, which
    // under-reads the bend. The upper quartile is the better-sampled strides.
    if (per.isNotEmpty) loading = percentile(per, 0.75);
  }

  // Side-to-side wobble: shank rotation about the axes the knee should not
  // bend around (x and z; the knee bends about y).
  final off = <double>[
    for (final r in walkRows) ...[if (r.shankGx != null) r.shankGx!, if (r.shankGz != null) r.shankGz!],
  ];
  final wobble = off.isEmpty ? null : math.sqrt(_mean(off.map((v) => v * v)));

  final accel = [for (final r in rows) if (r.shankAccelG != null) r.shankAccelG!];
  final hard = accel.where((g) => g >= Thresholds.hardImpactG).length;

  final steps = strikes.length * 2;
  return GaitMetrics(
    samples: rows.length,
    durationMin: dur,
    walkingMin: walkingMs / 60000.0,
    heelStrikes: strikes.length,
    stepsEstimate: steps,
    cadence: walkingMs > 0 ? steps / (walkingMs / 60000.0) : null,
    heelShare: hasPressure && tot > 0 ? h / tot : null,
    ballShare: hasPressure && tot > 0 ? b / tot : null,
    toeShare: hasPressure && tot > 0 ? t / tot : null,
    peakKpa: hasPressure ? percentile(peaks, 0.99) : null,
    kneeRom: rom,
    loadingFlexion: loading,
    wobbleRms: wobble,
    hardImpacts: hard,
    impactPeakG: accel.isEmpty ? null : accel.reduce(math.max),
    singleMpu: rows.any((r) => r.singleMpu),
    hasMotion: hasMotion,
  );
}

/// Rule-based screening flags. Wording describes sensor patterns only and
/// never names a condition.
List<ScreeningFlag> computeFlags(GaitMetrics m) {
  if (!m.enoughData) return const [];
  final out = <ScreeningFlag>[];
  String pct(double v) => '${(v * 100).round()}%';

  if (m.heelShare != null && m.heelShare! > Thresholds.heelDominantShare) {
    out.add(ScreeningFlag(
      code: 'heel_dominant_load',
      title: 'Heel-heavy loading',
      detail: 'About ${pct(m.heelShare!)} of foot pressure was on the heel. A more even '
          'roll from heel to toe spreads the load.',
      level: FlagLevel.watch,
      value: m.heelShare,
      note: 'On this prototype the heel sensor reads a little high even with no load, '
          'so treat this flag with care.',
    ));
  }
  if (m.toeShare != null && m.toeShare! > Thresholds.toeDominantShare) {
    out.add(ScreeningFlag(
      code: 'toe_dominant_load',
      title: 'Toe-heavy loading',
      detail: 'About ${pct(m.toeShare!)} of foot pressure was on the toes, more than usual '
          'for relaxed walking.',
      level: FlagLevel.watch,
      value: m.toeShare,
    ));
  }
  if (m.peakKpa != null && m.peakKpa! > Thresholds.highPeakKpa) {
    out.add(ScreeningFlag(
      code: 'high_peak_pressure',
      title: 'High peak pressure',
      detail: 'Peak pressure reached ${m.peakKpa!.round()} kPa. Cushioned footwear and '
          'softer landings can lower peaks.',
      level: m.peakKpa! > Thresholds.veryHighPeakKpa ? FlagLevel.attention : FlagLevel.watch,
      value: m.peakKpa,
    ));
  }
  if (m.walked && m.kneeRom != null && m.kneeRom! < Thresholds.lowRomDeg) {
    out.add(ScreeningFlag(
      code: 'low_knee_rom_walking',
      title: 'Limited knee bend while walking',
      detail: 'The knee moved through about ${m.kneeRom!.round()}° while walking. Relaxed '
          'walking usually bends it around 60°.',
      level: m.kneeRom! < Thresholds.veryLowRomDeg ? FlagLevel.attention : FlagLevel.watch,
      value: m.kneeRom,
      note: m.singleMpu ? 'Knee angle is an estimate (one motion sensor).' : null,
    ));
  }
  if (m.walked && m.loadingFlexion != null && m.loadingFlexion! < Thresholds.stiffLoadingDeg) {
    out.add(ScreeningFlag(
      code: 'stiff_landing',
      title: 'Stiff landing',
      detail: 'After heel strike the knee bent only about ${m.loadingFlexion!.toStringAsFixed(0)}°. '
          'A small bend (10–20°) helps absorb each step.',
      level: FlagLevel.watch,
      value: m.loadingFlexion,
      note: m.singleMpu ? 'Knee angle is an estimate (one motion sensor).' : null,
    ));
  }
  if (m.wobbleRms != null && m.wobbleRms! >= Thresholds.wobbleDps) {
    out.add(ScreeningFlag(
      code: 'side_to_side_wobble',
      title: 'Side-to-side wobble',
      detail: 'The lower leg rotated sideways at ${m.wobbleRms!.round()}°/s (RMS) while walking. '
          'Balance and hip-strength work can steady it.',
      level: m.wobbleRms! >= Thresholds.strongWobbleDps ? FlagLevel.attention : FlagLevel.watch,
      value: m.wobbleRms,
    ));
  }
  if (m.hardImpacts >= Thresholds.hardImpactsWatch) {
    out.add(ScreeningFlag(
      code: 'hard_impacts',
      title: 'Hard impacts',
      detail: '${m.hardImpacts} jolts above ${Thresholds.hardImpactG.toStringAsFixed(0)} g were '
          'recorded at the shin. Softer, shorter steps reduce them.',
      level: m.hardImpacts >= Thresholds.hardImpactsAttention ? FlagLevel.attention : FlagLevel.watch,
      value: m.hardImpacts.toDouble(),
    ));
  }
  return out;
}

enum OverallStatus { good, watch, attention, noData }

OverallStatus overallStatus(GaitMetrics m, List<ScreeningFlag> flags) {
  if (!m.enoughData) return OverallStatus.noData;
  if (flags.any((f) => f.level == FlagLevel.attention) ||
      flags.length >= 3) {
    return OverallStatus.attention;
  }
  if (flags.isNotEmpty) return OverallStatus.watch;
  return OverallStatus.good;
}
