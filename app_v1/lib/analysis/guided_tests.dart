/// Pure scoring functions for the guided tests.
library;

import 'dart:math' as math;

import 'constants.dart';
import 'live_analyzer.dart';
import 'session_analysis.dart';

/// Counts completed sit-to-stand transitions (seated -> standing).
/// Uses thigh pitch, or foot load when the thigh sensor is missing.
int countChairStands(List<ProcessedSample> s, {bool thighOk = true}) {
  var seated = true; // the test starts seated
  var count = 0;
  for (final p in s) {
    if (thighOk) {
      if (seated && p.thighPitch < kChairStandingThighDeg) {
        seated = false;
        count++;
      } else if (!seated && p.thighPitch > kChairSeatedThighDeg) {
        seated = true;
      }
    } else {
      if (seated && p.total > kChairStandingLoadPct) {
        seated = false;
        count++;
      } else if (!seated && p.total < kChairSeatedLoadPct) {
        seated = true;
      }
    }
  }
  return count;
}

class TugResult {
  final double? startT, endT;
  const TugResult(this.startT, this.endT);
  double? get seconds => startT == null || endT == null ? null : endT! - startT!;
}

/// Timed Up-and-Go: starts when the person begins to rise (thigh pitch drops
/// below the seated threshold), ends when they are seated again for 1 s after
/// at least two strides. Without a thigh sensor, start = first movement and
/// end = foot load low and still after walking.
TugResult tugTiming(List<ProcessedSample> s, {bool thighOk = true, required List<double> strideTimes}) {
  double? start;
  for (final p in s) {
    final moving = thighOk ? p.thighPitch < kChairSeatedThighDeg : p.shankRate.abs() > kMovingGyroRmsDps;
    if (moving) {
      start = p.t;
      break;
    }
  }
  if (start == null) return const TugResult(null, null);
  final walked = strideTimes.where((t) => t > start!).toList();
  if (walked.length < 2) return TugResult(start, null);
  final after = walked[1];
  double? seatedSince;
  for (final p in s) {
    if (p.t < after) continue;
    final seated = thighOk
        ? p.thighPitch > kChairSeatedThighDeg
        : (p.total < kChairSeatedLoadPct && p.shankRate.abs() < 20);
    if (seated) {
      seatedSince ??= p.t;
      if (p.t - seatedSince >= 1.0) return TugResult(start, seatedSince);
    } else {
      seatedSince = null;
    }
  }
  return TugResult(start, null);
}

class RomResult {
  final double maxFlexion; // deg
  final double maxExtension; // deg (min knee angle; negative = hyperextension)
  const RomResult(this.maxFlexion, this.maxExtension);
  double get extensionDeficit => math.max(0, maxExtension);
  double get arc => maxFlexion - maxExtension;
}

/// Max flexion / extension, using a 3-sample median to ignore single spikes.
RomResult? romTest(List<ProcessedSample> s) {
  if (s.length < 5) return null;
  final k = [for (final p in s) p.knee];
  final med = <double>[
    for (var i = 1; i < k.length - 1; i++) ([k[i - 1], k[i], k[i + 1]]..sort())[1],
  ];
  return RomResult(med.reduce(math.max), med.reduce(math.min));
}

class BalanceTestResult {
  final double heldSeconds;
  final BalanceMetrics? metrics;
  const BalanceTestResult(this.heldSeconds, this.metrics);
}

/// Single-leg balance: held until the sensor foot's load drops below
/// [kBalanceTouchdownPct] for 0.3 s (other foot down) or the test ends.
BalanceTestResult balanceTest(List<ProcessedSample> s) {
  if (s.isEmpty) return const BalanceTestResult(0, null);
  // start once the person is actually on one leg
  final i0 = s.indexWhere((p) => p.total >= kBalanceTouchdownPct + 10);
  if (i0 < 0) return const BalanceTestResult(0, null);
  var end = s.length;
  double? lowSince;
  for (var i = i0; i < s.length; i++) {
    if (s[i].total < kBalanceTouchdownPct) {
      lowSince ??= s[i].t;
      if (s[i].t - lowSince >= 0.3) {
        end = s.indexWhere((p) => p.t >= lowSince!, i0);
        break;
      }
    } else {
      lowSince = null;
    }
  }
  final held = s.sublist(i0, end);
  return BalanceTestResult(
    held.isEmpty ? 0 : held.last.t - held.first.t,
    balanceMetrics(held),
  );
}
