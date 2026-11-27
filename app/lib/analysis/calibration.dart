/// Turns the four captured calibration windows into a [Calibration].
library;

import 'constants.dart';
import 'models.dart';
import 'signal.dart';

enum CalibrationStep { footLifted, standOnFoot, stayStill, standStraight }

extension CalibrationStepInfo on CalibrationStep {
  String get title => switch (this) {
    CalibrationStep.footLifted => 'Lift your foot',
    CalibrationStep.standOnFoot => 'Stand on the sensor foot',
    CalibrationStep.stayStill => 'Stay completely still',
    CalibrationStep.standStraight => 'Stand up straight',
  };

  String get instruction => switch (this) {
    CalibrationStep.footLifted =>
      'Sit down and hold the sensor foot just off the floor so nothing presses on the insole.',
    CalibrationStep.standOnFoot =>
      'Stand on the sensor leg only, holding a wall or chair for balance. Keep your weight centred.',
    CalibrationStep.stayStill =>
      'Stand on both feet and do not move at all. This measures the motion sensors at rest.',
    CalibrationStep.standStraight =>
      'Stand tall with your knee fully straight, feet hip-width apart, looking ahead.',
  };

  double get seconds => switch (this) {
    CalibrationStep.footLifted => kCalibFootLiftedSeconds,
    CalibrationStep.standOnFoot => kCalibStandSeconds,
    CalibrationStep.stayStill => kCalibStillSeconds,
    CalibrationStep.standStraight => kCalibPoseSeconds,
  };
}

/// Result of checking one captured window.
class StepCheck {
  final bool ok;
  final String message;
  const StepCheck(this.ok, this.message);
}

class CalibrationBuilder {
  final String deviceId;
  final Map<CalibrationStep, List<SensorSample>> _windows = {};

  CalibrationBuilder(this.deviceId);

  bool has(CalibrationStep s) => _windows.containsKey(s);
  bool get complete => CalibrationStep.values.every(has);

  /// Stores a captured window and validates it. A failed window is not kept.
  StepCheck submit(CalibrationStep step, List<SensorSample> samples) {
    if (samples.length < (step.seconds * kSampleHz * 0.6)) {
      return const StepCheck(
        false,
        'Too few samples arrived. Check the sensor connection and try again.',
      );
    }
    final check = _validate(step, samples);
    if (check.ok) _windows[step] = List.of(samples);
    return check;
  }

  StepCheck _validate(CalibrationStep step, List<SensorSample> w) {
    switch (step) {
      case CalibrationStep.footLifted:
        return const StepCheck(true, 'Pressure zero recorded.');
      case CalibrationStep.standOnFoot:
        final lifted = _windows[CalibrationStep.footLifted];
        if (lifted == null) {
          return const StepCheck(false, 'Do the "lift your foot" step first.');
        }
        final ref = _bodyRef(lifted, w);
        return ref < kCalibMinBodyRefN
            ? const StepCheck(
                false,
                'The insole barely changed. Make sure all your weight is on the sensor foot.',
              )
            : const StepCheck(true, 'Body-weight reference recorded.');
      case CalibrationStep.stayStill:
        for (final g in [_gyroStd(w, thigh: true), _gyroStd(w, thigh: false)]) {
          if (g > kCalibStillMaxStdDps) {
            return const StepCheck(
              false,
              'Movement detected. Stay perfectly still and try again.',
            );
          }
        }
        return const StepCheck(true, 'Motion sensors zeroed.');
      case CalibrationStep.standStraight:
        return const StepCheck(true, 'Straight-knee pose recorded.');
    }
  }

  static List<double> _zero(List<SensorSample> lifted) => [
    mean(lifted.map((s) => s.heel)),
    mean(lifted.map((s) => s.ball)),
    mean(lifted.map((s) => s.toe)),
  ];

  static double _bodyRef(List<SensorSample> lifted, List<SensorSample> stand) {
    final z = _zero(lifted);
    return mean(stand.map((s) => s.heel + s.ball + s.toe)) - (z[0] + z[1] + z[2]);
  }

  static double _gyroStd(List<SensorSample> w, {required bool thigh}) {
    var worst = 0.0;
    for (var a = 0; a < 3; a++) {
      final sd = stdDev(w.map((s) => (thigh ? s.thighGyro : s.shankGyro)[a]));
      if (sd > worst) worst = sd;
    }
    return worst;
  }

  Calibration build() {
    if (!complete) throw StateError('Calibration incomplete');
    final lifted = _windows[CalibrationStep.footLifted]!;
    final stand = _windows[CalibrationStep.standOnFoot]!;
    final still = _windows[CalibrationStep.stayStill]!;
    final pose = _windows[CalibrationStep.standStraight]!;
    List<double> gOff(bool thigh) => List.generate(
      3,
      (a) => mean(still.map((s) => (thigh ? s.thighGyro : s.shankGyro)[a])),
    );
    return Calibration(
      deviceId: deviceId,
      createdAt: DateTime.now().toUtc(),
      fsrZero: _zero(lifted),
      fsrBodyRef: _bodyRef(lifted, stand),
      thighGyroOffset: gOff(true),
      shankGyroOffset: gOff(false),
      thighPitch0: mean(pose.map((s) => accelPitch(s.thighAcc, kThighAxes))),
      shankPitch0: mean(pose.map((s) => accelPitch(s.shankAcc, kShankAxes))),
      thighRoll0: mean(pose.map((s) => accelRoll(s.thighAcc, kThighAxes))),
      shankRoll0: mean(pose.map((s) => accelRoll(s.shankAcc, kShankAxes))),
    );
  }
}
