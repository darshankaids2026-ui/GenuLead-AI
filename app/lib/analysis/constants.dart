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
const double kForeRearRatioHigh = 2.0;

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

// ---------------------------------------------------------------------------
// Gait events and per-stride metrics (P1)
// ---------------------------------------------------------------------------

/// A single zone counts as loaded above this % BW (foot flat / heel off / strike pattern).
const double kZoneOnPct = 8;

/// A zone counts as unloaded below this % BW (heel off).
const double kZoneOffPct = 5;

/// Strides shorter / longer than this (s) are rejected as not walking.
const double kStrideMinSeconds = 0.6;
const double kStrideMaxSeconds = 2.5;

/// Normal stance / swing split of a stride (% of stride): ~60 / 40.
const double kStanceNormalLow = 56;
const double kStanceNormalHigh = 64;

/// Peak swing knee flexion, normal ~60-70 deg (Perry & Burnfield).
const double kSwingFlexionNormalLow = 60;
const double kSwingFlexionNormalHigh = 70;

/// Below this peak swing flexion the gait is flagged as stiff-knee.
const double kStiffKneeSwingDeg = 45;

/// Heel-strike impact window after initial contact (s).
const double kImpactWindowSeconds = 0.1;

/// Peak shank acceleration at contact above this (g) = high impact.
const double kHighImpactG = 3.0;

/// Heel loading rate above this (% BW per second) = high loading rate.
/// FSR-relative, prototype value; normal synthetic walking gives ~400-800.
const double kHighLoadingRatePctPerS = 1500;

/// Knee wobble (RMS shank frontal-plane angular velocity in stance, deg/s).
const double kWobbleHighDps = 10;

/// Stride-time variability: CV above this (%) is flagged.
const double kStrideCvHighPct = 5;

/// Strike pattern: if heel and ball cross kZoneOnPct within this time (s), "midfoot".
const double kMidfootStrikeWindowSeconds = 0.03;

/// Shank-swing stride-length model: stride = 2 * L * sin(shank range / 2) * gain.
/// L = leg length (m); gain is empirical. Tune against a measured 10 m walk.
const double kLegLengthM = 0.9;
const double kStrideLengthGain = 1.5;

/// Fatigue: compare first vs last third of the session.
const int kFatigueMinStrides = 9;
const double kFatigueRomDropPct = 10;
const double kFatigueCadenceDropPct = 8;
const double kFatigueImpactRisePct = 15;

/// Points per normalised gait cycle (0..100 %).
const int kCyclePoints = 101;

// ---------------------------------------------------------------------------
// Activity recognition (rule based)
// ---------------------------------------------------------------------------

/// Window used to label the current activity (s).
const double kActivityWindowSeconds = 4;

/// Thigh pitch above this (deg from standing) and still = sitting.
const double kSittingThighDeg = 55;

/// Shank gyro RMS above this (deg/s) = moving.
const double kMovingGyroRmsDps = 35;

/// Peak knee flexion in the window above this = stairs (stair gait needs ~85-100 deg).
const double kStairsKneeDeg = 85;

// ---------------------------------------------------------------------------
// Static balance
// ---------------------------------------------------------------------------

/// CoP is expressed in % of foot length (foot coordinates x 100).
/// 95 % confidence ellipse sway area above this (% foot length ^2) = poor balance.
const double kSwayAreaHigh = 40;

/// CoP standard deviation (either axis) above this (% foot length) = poor balance.
const double kCopSdHigh = 4;

/// Single-leg stance shorter than this (s) is flagged (adults 60-69 typically > 20 s).
const double kSingleLegMinSeconds = 10;

// ---------------------------------------------------------------------------
// Gait Quality Score (0-100)
// ---------------------------------------------------------------------------

/// Sub-score weights (sum to 1).
const double kScoreWeightRom = 0.30;
const double kScoreWeightLoading = 0.20;
const double kScoreWeightConsistency = 0.20;
const double kScoreWeightStability = 0.15;
const double kScoreWeightImpact = 0.15;

/// Traffic light: score >= green is green, >= amber is amber, else red.
const double kScoreGreen = 75;
const double kScoreAmber = 50;

/// Sub-score ramps: value at which the sub-score is 0 and 100.
const double kRomScoreZeroDeg = 30, kRomScoreFullDeg = 60;
const double kCvScoreFullPct = 3, kCvScoreZeroPct = 10;
const double kWobbleScoreFullDps = 6, kWobbleScoreZeroDps = 25;
const double kImpactScoreFullG = 2.5, kImpactScoreZeroG = 4.5;

/// Live dashboard score uses the last this-many seconds.
const double kLiveScoreWindowSeconds = 60;

/// Minimum strides before a score is shown.
const int kScoreMinStrides = 4;

// ---------------------------------------------------------------------------
// Guided tests (P2)
// ---------------------------------------------------------------------------

/// Chair stand: thigh pitch above this = seated, below the other = standing.
const double kChairSeatedThighDeg = 60;
const double kChairStandingThighDeg = 20;

/// Chair stand fallback without a thigh sensor: foot load (% BW) seated / standing.
const double kChairSeatedLoadPct = 30;
const double kChairStandingLoadPct = 40;

/// 30-second chair stand: fewer stands than this is flagged (CDC STEADI uses
/// age-specific norms, e.g. < 12 for 60-64 year-olds; this is a single cut-off).
const int kChairStandLowReps = 12;

/// TUG: slower than this (s) is flagged (common screening cut-off 12 s).
const double kTugSlowSeconds = 12;

/// ROM test: active knee flexion below this (deg) and extension deficit above
/// this (deg) are flagged.
const double kRomFlexionLowDeg = 120;
const double kRomExtensionDeficitDeg = 5;

/// Single-leg balance: total load below this % BW means the other foot touched down.
const double kBalanceTouchdownPct = 70;

/// Single-leg balance test length (s).
const double kBalanceTestSeconds = 30;
