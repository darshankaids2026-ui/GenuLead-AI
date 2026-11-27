/// Every threshold, normal range and tunable used by the analysis module.
///
/// All values are prototype screening values, not clinical cut-offs. Sources are
/// noted where a published normal range exists; everything else was tuned on
/// synthetic gait and should be re-checked once real recordings exist.
library;

// ---------------------------------------------------------------------------
// Sampling
// ---------------------------------------------------------------------------

/// Nominal ESP32 sample rate (firmware SAMPLE_PERIOD_US = 20000).
const double kSampleHz = 50;

/// Nominal sample period in seconds.
const double kDt = 1 / kSampleHz;

/// How much history the live analyzer keeps for charts / rolling windows (s).
const double kLiveHistorySeconds = 12;

// ---------------------------------------------------------------------------
// FSR (foot pressure)
// ---------------------------------------------------------------------------

/// Moving-average length for the FSR low-pass filter. At 50 Hz a 3-sample
/// average has its -3 dB point at ~7 Hz and its first null at ~17 Hz, which is
/// the closest integer window to the spec's "~10 Hz" smoothing.
const int kFsrMovingAverage = 3;

/// A zone (or the whole foot) counts as "in contact" above this % of body weight.
const double kContactThresholdPct = 10;

/// Hysteresis: contact ends only when total load falls below this % BW.
const double kContactReleasePct = 5;

/// Rolling window for the live "dominant zone" label (s).
const double kDominantWindowSeconds = 5;

/// Sustained overload: one zone carrying more than this share of the load ...
const double kOverloadSharePct = 60;

/// ... for longer than this many seconds of contact (rolling window).
const double kOverloadSeconds = 5;

/// Normal-ish standing load split heel / ball / toe (% of total). Rough
/// reference from plantar pressure literature: rearfoot ~50-60 %, forefoot 40-50 %.
const double kNormalHeelSharePct = 50;

/// Forefoot:rearfoot ratio range treated as balanced during walking.
const double kForeRearRatioLow = 0.6;
const double kForeRearRatioHigh = 1.6;

/// Centre-of-pressure coordinates of each sensor on a normalised foot
/// (x = heel->toe 0..1, y = medial(+)/lateral(-)). Change if the insole differs.
const ({double x, double y}) kCopHeel = (x: 0.0, y: 0.0);
const ({double x, double y}) kCopBall = (x: 0.6, y: 0.1);
const ({double x, double y}) kCopToe = (x: 0.95, y: 0.0);

/// ESP32 ADC saturation share above which the data-quality badge turns amber.
const double kSaturationWarnPct = 5;

// ---------------------------------------------------------------------------
// IMU orientation
// ---------------------------------------------------------------------------

/// Complementary filter weight on the integrated gyro (rest = accelerometer).
/// 0.98 at 50 Hz is a ~1 s time constant.
const double kComplementaryAlpha = 0.98;

/// Axis indices into the [x, y, z] arrays sent by the firmware.
enum Axis { x, y, z }

/// How an MPU6050 is mounted on its segment. The firmware comment says:
/// "X axis along the leg, Y sideways (knee bends around Y)" and computes tilt
/// as atan2(az, ax), so the defaults are: longitudinal = X, anterior = Z,
/// lateral = Y, sagittal (flexion) gyro = Y, frontal (wobble) gyro = Z.
///
/// If a sensor is mounted differently, change ONLY these values. To check the
/// gyro sign: slowly swing the lower leg forward; the shank pitch shown on the
/// calibration screen must increase. If it decreases, flip [sagittalGyroSign].
class AxisMapping {
  final Axis longitudinal;
  final Axis anterior;
  final Axis lateral;
  final Axis sagittalGyro;
  final Axis frontalGyro;
  final double sagittalGyroSign;
  final double frontalGyroSign;

  const AxisMapping({
    this.longitudinal = Axis.x,
    this.anterior = Axis.z,
    this.lateral = Axis.y,
    this.sagittalGyro = Axis.y,
    this.frontalGyro = Axis.z,
    this.sagittalGyroSign = 1,
    this.frontalGyroSign = 1,
  });
}

const AxisMapping kThighAxes = AxisMapping();
const AxisMapping kShankAxes = AxisMapping();

/// Knee flexion = (thigh pitch - shank pitch) * sign, zeroed at the standing pose.
/// Flip to -1 if bending the knee shows a negative angle.
const double kKneeSign = 1;

// ---------------------------------------------------------------------------
// Steps / cadence
// ---------------------------------------------------------------------------

/// Mid-swing shank angular velocity peak must exceed this (deg/s).
/// Normal walking peaks at 250-400 deg/s; slow or stiff gait ~120-200.
const double kSwingGyroPeakDps = 100;

/// Minimum time between two strides of the instrumented leg (s). Running
/// stride time is ~0.7 s, so 0.5 s rejects double detections.
const double kMinStrideSeconds = 0.5;

/// A heel strike confirms a stride if it comes this soon after a swing peak (s).
const double kSwingToStrikeMaxSeconds = 0.6;

/// One sensor leg sees one stride per two steps.
const int kStepsPerStride = 2;

/// Cadence is averaged over strides in this many most recent seconds.
const double kCadenceWindowSeconds = 10;

/// Normal adult cadence (steps/min), e.g. Tudor-Locke 2018: ~100-120.
const double kCadenceNormalLow = 95;
const double kCadenceNormalHigh = 125;

// ---------------------------------------------------------------------------
// Data quality
// ---------------------------------------------------------------------------

/// Packet loss above this % = amber, above 3x = red.
const double kPacketLossWarnPct = 2;

/// Measured sample rate below this share of nominal = amber.
const double kSampleRateWarnRatio = 0.9;

// ---------------------------------------------------------------------------
// Calibration
// ---------------------------------------------------------------------------

/// Seconds captured per calibration step.
const double kCalibFootLiftedSeconds = 3;
const double kCalibStandSeconds = 3;
const double kCalibStillSeconds = 5;
const double kCalibPoseSeconds = 3;

/// Max gyro standard deviation (deg/s) accepted as "still".
const double kCalibStillMaxStdDps = 2.5;

/// Standing on the sensor foot must raise the summed FSR signal by at least this
/// many (firmware) newtons over the lifted zero, otherwise the sensor is not loaded.
const double kCalibMinBodyRefN = 5;
