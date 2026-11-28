/// Doctor-mode metric table definition: where each value lives in the
/// session summary JSON and its prototype reference range.
library;

import 'constants.dart';

class MetricDef {
  final String label;
  final List<Object> path; // keys / list indices into SessionAnalysis.toJson()
  final String unit;
  final double? low, high;
  final int decimals;
  final bool estimate;
  const MetricDef(
    this.label,
    this.path,
    this.unit, {
    this.low,
    this.high,
    this.decimals = 0,
    this.estimate = false,
  });

  double? valueIn(Map<String, dynamic> m) {
    dynamic v = m;
    for (final k in path) {
      if (v is Map && k is String) {
        v = v[k];
      } else if (v is List && k is int && k < v.length) {
        v = v[k];
      } else {
        return null;
      }
    }
    return (v as num?)?.toDouble();
  }

  bool? inRange(double? v) {
    if (v == null || (low == null && high == null)) return null;
    if (low != null && v < low!) return false;
    if (high != null && v > high!) return false;
    return true;
  }

  String get rangeText {
    if (low == null && high == null) return '—';
    if (low == null) return '≤ ${_f(high!)}';
    if (high == null) return '≥ ${_f(low!)}';
    return '${_f(low!)}–${_f(high!)}';
  }

  String format(double? v) => v == null ? '—' : v.toStringAsFixed(decimals);
  static String _f(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();
}

const metricGroups = <String, List<MetricDef>>{
  'Spatiotemporal': [
    MetricDef('Cadence', ['cadence_spm'], 'steps/min', low: kCadenceNormalLow, high: kCadenceNormalHigh),
    MetricDef('Stride time', ['stride_time_s'], 's', decimals: 2),
    MetricDef('Stride time variability (CV)', ['stride_cv_pct'], '%', high: kStrideCvHighPct, decimals: 1),
    MetricDef('Stance', ['stance_pct'], '% cycle', low: kStanceNormalLow, high: kStanceNormalHigh),
    MetricDef('Swing', ['swing_pct'], '% cycle', low: 100 - kStanceNormalHigh, high: 100 - kStanceNormalLow),
    MetricDef('Stride length', ['stride_length_m_est'], 'm', low: 1.1, high: 1.6, decimals: 2, estimate: true),
    MetricDef('Walking speed', ['speed_mps_est'], 'm/s', low: 1.0, high: 1.5, decimals: 2, estimate: true),
  ],
  'Knee kinematics': [
    MetricDef('Peak swing flexion', ['knee', 'peak_swing_flexion_deg'], '°', low: kSwingFlexionNormalLow, high: kSwingFlexionNormalHigh),
    MetricDef('Flexion at heel strike', ['knee', 'at_heel_strike_deg'], '°', low: 0, high: 10),
    MetricDef('Minimum stance angle', ['knee', 'min_stance_deg'], '°', low: -5, high: 10),
    MetricDef('Knee ROM (stride)', ['knee', 'rom_deg'], '°', low: 55, high: 75),
    MetricDef('Peak flexion velocity', ['knee', 'peak_flex_vel_dps'], '°/s'),
    MetricDef('Peak extension velocity', ['knee', 'peak_ext_vel_dps'], '°/s'),
    MetricDef('Frontal wobble (stance RMS)', ['wobble_rms_dps'], '°/s', high: kWobbleHighDps, decimals: 1),
    MetricDef('Heel-strike impact', ['impact_g'], 'g', high: kHighImpactG, decimals: 2),
  ],
  'Plantar loading (relative)': [
    MetricDef('Heel share of load', ['pressure', 'load_share_pct', 0], '%'),
    MetricDef('Ball share of load', ['pressure', 'load_share_pct', 1], '%'),
    MetricDef('Toe share of load', ['pressure', 'load_share_pct', 2], '%'),
    MetricDef('Forefoot : rearfoot', ['pressure', 'fore_rear_ratio'], '', low: kForeRearRatioLow, high: kForeRearRatioHigh, decimals: 2),
    MetricDef('Peak heel (mean / step)', ['pressure', 'peak_mean_pct_bw', 0], '% BW'),
    MetricDef('Peak ball (mean / step)', ['pressure', 'peak_mean_pct_bw', 1], '% BW'),
    MetricDef('Peak toe (mean / step)', ['pressure', 'peak_mean_pct_bw', 2], '% BW'),
    MetricDef('PTI heel / step', ['pressure', 'pti_mean_pct_bw_s', 0], '% BW·s', decimals: 1),
    MetricDef('PTI ball / step', ['pressure', 'pti_mean_pct_bw_s', 1], '% BW·s', decimals: 1),
    MetricDef('PTI toe / step', ['pressure', 'pti_mean_pct_bw_s', 2], '% BW·s', decimals: 1),
    MetricDef('Heel loading rate', ['pressure', 'heel_loading_rate_pct_bw_s'], '% BW/s', high: kHighLoadingRatePctPerS),
    MetricDef('Roll-off time', ['pressure', 'roll_off_s'], 's', decimals: 2),
    MetricDef('CoP path length / step', ['pressure', 'cop_path_length_pct_fl'], '% FL'),
    MetricDef('CoP progression smoothness', ['pressure', 'cop_smoothness_pct'], '%', low: 80),
    MetricDef('Weight-bearing time', ['pressure', 'weight_bearing_s'], 's'),
  ],
  'Balance': [
    MetricDef('CoP SD (AP)', ['balance', 'cop_sd_x'], '% FL', high: kCopSdHigh, decimals: 1),
    MetricDef('CoP SD (ML)', ['balance', 'cop_sd_y'], '% FL', high: kCopSdHigh, decimals: 1),
    MetricDef('Sway area (95 % ellipse)', ['balance', 'sway_area'], '% FL²', high: kSwayAreaHigh, decimals: 1),
  ],
};

/// Key metrics used for baseline vs follow-up comparison.
const comparisonMetrics = <MetricDef>[
  MetricDef('Gait score', ['score', 'total'], '', low: kScoreGreen),
  MetricDef('Cadence', ['cadence_spm'], 'steps/min', low: kCadenceNormalLow, high: kCadenceNormalHigh),
  MetricDef('Stride CV', ['stride_cv_pct'], '%', high: kStrideCvHighPct, decimals: 1),
  MetricDef('Peak swing flexion', ['knee', 'peak_swing_flexion_deg'], '°', low: kSwingFlexionNormalLow, high: kSwingFlexionNormalHigh),
  MetricDef('Knee ROM', ['knee', 'rom_deg'], '°', low: 55, high: 75),
  MetricDef('Forefoot : rearfoot', ['pressure', 'fore_rear_ratio'], '', low: kForeRearRatioLow, high: kForeRearRatioHigh, decimals: 2),
  MetricDef('Heel loading rate', ['pressure', 'heel_loading_rate_pct_bw_s'], '% BW/s', high: kHighLoadingRatePctPerS),
  MetricDef('Impact', ['impact_g'], 'g', high: kHighImpactG, decimals: 2),
  MetricDef('Wobble', ['wobble_rms_dps'], '°/s', high: kWobbleHighDps, decimals: 1),
];
