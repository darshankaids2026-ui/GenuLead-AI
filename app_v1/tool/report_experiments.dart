// Reproduces the simulated-data results in the project report.
//
// Every number printed here comes from the synthetic gait generator
// (lib/analysis/synthetic.dart). None of it is a recording of a person.
//
// Run from app_v1:  dart run tool/report_experiments.dart > report_results.json
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:osteocare_app/analysis/calibration.dart';
import 'package:osteocare_app/analysis/live_analyzer.dart';
import 'package:osteocare_app/analysis/models.dart';
import 'package:osteocare_app/analysis/session_analysis.dart';
import 'package:osteocare_app/analysis/signal.dart';
import 'package:osteocare_app/analysis/synthetic.dart';

const runs = 30, strides = 30, standSeconds = 4.0;

Calibration calibrate(GaitSimulator sim) {
  final w = sim.calibrationWindows();
  return (CalibrationBuilder('sim')
        ..submit(CalibrationStep.footLifted, w.footLifted)
        ..submit(CalibrationStep.standOnFoot, w.standOnFoot)
        ..submit(CalibrationStep.stayStill, w.stayStill)
        ..submit(CalibrationStep.standStraight, w.standStraight))
      .build();
}

/// MPU6050 at +-250 deg/s: anything faster reads as full scale.
SensorSample clipGyro(SensorSample s, double limit) {
  List<double> c(List<double> v) => [for (final x in v) x.clamp(-limit, limit).toDouble()];
  return SensorSample(
    tMs: s.tMs,
    heel: s.heel,
    ball: s.ball,
    toe: s.toe,
    thighAcc: s.thighAcc,
    thighGyro: c(s.thighGyro),
    shankAcc: s.shankAcc,
    shankGyro: c(s.shankGyro),
  );
}

class Run {
  final SessionAnalysis a;
  final double rmse, peakError, maxShankRate;
  final int strideError;
  Run(this.a, this.rmse, this.peakError, this.strideError, this.maxShankRate);
}

Run simulate(GaitProfile g, int seed, {bool thighOk = true, double? gyroLimit, double batchLoss = 0}) {
  final sim = GaitSimulator(seed: seed);
  final cal = calibrate(sim);
  final rec = sim.session(g, strides: strides, standBefore: standSeconds, standAfter: standSeconds);
  final live = LiveAnalyzer(cal)..thighOk = thighOk;
  final drop = math.Random(seed * 7919);
  final truth = <double>[];
  var maxRate = 0.0;
  for (var i = 0; i < rec.samples.length; i += 50) {
    // One batch = one second, as the firmware sends it.
    final lost = batchLoss > 0 && drop.nextDouble() < batchLoss;
    for (var j = i; j < math.min(i + 50, rec.samples.length); j++) {
      if (lost) continue;
      final s = rec.samples[j];
      maxRate = math.max(maxRate, s.shankGyro[1].abs());
      live.add(gyroLimit == null ? s : clipGyro(s, gyroLimit));
      truth.add(rec.truth.knee[j]);
    }
  }
  final a = analyzeSession(live.session, kneeIsEstimate: !thighOk);
  var sq = 0.0, n = 0;
  final lastWalk = live.session.last.t - standSeconds;
  for (var i = 0; i < live.session.length; i++) {
    final t = live.session[i].t;
    if (t < standSeconds || t > lastWalk) continue;
    final e = live.session[i].knee - truth[i];
    sq += e * e;
    n++;
  }
  return Run(
    a,
    math.sqrt(sq / n),
    (a.peakSwingFlexion ?? double.nan) - mean(rec.truth.swingPeaks.sublist(1, strides - 1)),
    live.totalStrides - strides,
    maxRate,
  );
}

Map<String, dynamic> ms(Iterable<double> v) => {
  'mean': double.parse(mean(v).toStringAsFixed(3)),
  'sd': double.parse(stdDev(v).toStringAsFixed(3)),
};

Map<String, dynamic> summarise(List<Run> r) {
  final flags = <String, int>{};
  for (final x in r) {
    for (final f in x.a.flags) {
      flags[f.code] = (flags[f.code] ?? 0) + 1;
    }
  }
  Map<String, dynamic> m(double? Function(SessionAnalysis) f) =>
      ms([for (final x in r) f(x.a)].whereType<double>());
  return {
    'runs': r.length,
    'knee_rmse_deg': ms(r.map((x) => x.rmse)),
    'swing_peak_error_deg': ms(r.map((x) => x.peakError)),
    'stride_count_error': ms(r.map((x) => x.strideError.toDouble())),
    'stride_count_error_range': [r.map((x) => x.strideError).reduce(math.min), r.map((x) => x.strideError).reduce(math.max)],
    'max_shank_rate_dps': ms(r.map((x) => x.maxShankRate)),
    'strides_analysed': m((a) => a.strideCount.toDouble()),
    'cadence_spm': m((a) => a.cadence),
    'stride_time_s': m((a) => a.meanStrideTime),
    'stride_cv_pct': m((a) => a.strideCvPct),
    'stance_pct': m((a) => a.stancePct),
    'peak_swing_flexion_deg': m((a) => a.peakSwingFlexion),
    'knee_rom_deg': m((a) => a.kneeRom),
    'heel_share_pct': m((a) => a.loadShare[0]),
    'ball_share_pct': m((a) => a.loadShare[1]),
    'toe_share_pct': m((a) => a.loadShare[2]),
    'impact_g': m((a) => a.impactG),
    'wobble_dps': m((a) => a.wobbleRms),
    'score': m((a) => a.score?.total),
    'sub_scores': {
      for (final k in ['rom', 'loading', 'consistency', 'stability', 'impact']) k: m((a) => a.score?.sub[k]),
    },
    'status': {
      for (final s in ScoreStatus.values) s.name: r.where((x) => x.a.score?.status == s).length,
    },
    'flags': flags,
  };
}

void main() {
  List<Run> many(GaitProfile g, {bool thighOk = true, double? gyroLimit, double batchLoss = 0}) => [
    for (var s = 1; s <= runs; s++)
      simulate(g, s, thighOk: thighOk, gyroLimit: gyroLimit, batchLoss: batchLoss),
  ];
  final out = <String, dynamic>{};
  for (final g in [GaitProfile.normal, GaitProfile.stiffKnee]) {
    final base = many(g);
    out[g.name] = {
      'two_imu': summarise(base),
      'shank_only': summarise(many(g, thighOk: false)),
      'gyro_clipped_250': summarise(many(g, gyroLimit: 250)),
      for (final p in [5, 10, 20]) 'batch_loss_$p': summarise(many(g, batchLoss: p / 100)),
      'curves_seed_1': base.first.a.curves!.toJson(),
    };
  }
  stdout.writeln(const JsonEncoder.withIndent(' ').convert(out));
}
