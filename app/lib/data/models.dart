import 'dart:math' as math;

double? _d(Object? v) => v is num ? v.toDouble() : (v is String ? double.tryParse(v) : null);

/// One row of public.sensor_readings. Column names are kept exactly as in the
/// database (snake_case in JSON).
class SensorReading {
  final DateTime recordedAt;
  final String deviceId;
  final double? heelKpa, ballKpa, toeKpa;
  final double? heelN, ballN, toeN;
  final double? thighAx, thighAy, thighAz, thighGx, thighGy, thighGz;
  final double? shankAx, shankAy, shankAz, shankGx, shankGy, shankGz;
  final double? kneeAngle;
  final bool singleMpu;

  const SensorReading({
    required this.recordedAt,
    required this.deviceId,
    this.heelKpa,
    this.ballKpa,
    this.toeKpa,
    this.heelN,
    this.ballN,
    this.toeN,
    this.thighAx,
    this.thighAy,
    this.thighAz,
    this.thighGx,
    this.thighGy,
    this.thighGz,
    this.shankAx,
    this.shankAy,
    this.shankAz,
    this.shankGx,
    this.shankGy,
    this.shankGz,
    this.kneeAngle,
    this.singleMpu = false,
  });

  factory SensorReading.fromJson(Map<String, dynamic> j) => SensorReading(
        recordedAt: DateTime.tryParse('${j['recorded_at']}')?.toLocal() ?? DateTime.now(),
        deviceId: '${j['device_id'] ?? ''}',
        heelKpa: _d(j['heel_kpa']),
        ballKpa: _d(j['ball_kpa']),
        toeKpa: _d(j['toe_kpa']),
        heelN: _d(j['heel_n']),
        ballN: _d(j['ball_n']),
        toeN: _d(j['toe_n']),
        thighAx: _d(j['thigh_ax']),
        thighAy: _d(j['thigh_ay']),
        thighAz: _d(j['thigh_az']),
        thighGx: _d(j['thigh_gx']),
        thighGy: _d(j['thigh_gy']),
        thighGz: _d(j['thigh_gz']),
        shankAx: _d(j['shank_ax']),
        shankAy: _d(j['shank_ay']),
        shankAz: _d(j['shank_az']),
        shankGx: _d(j['shank_gx']),
        shankGy: _d(j['shank_gy']),
        shankGz: _d(j['shank_gz']),
        kneeAngle: _d(j['knee_angle']),
        singleMpu: j['single_mpu'] == true,
      );

  double get totalKpa => (heelKpa ?? 0) + (ballKpa ?? 0) + (toeKpa ?? 0);

  bool get hasMotion => kneeAngle != null || shankAx != null;

  /// Shank acceleration magnitude in g.
  double? get shankAccelG {
    if (shankAx == null || shankAy == null || shankAz == null) return null;
    final s = shankAx! * shankAx! + shankAy! * shankAy! + shankAz! * shankAz!;
    return math.sqrt(s);
  }
}

/// One row returned by public.readings_buckets().
class ReadingBucket {
  final DateTime bucket;
  final int n;
  final double? heel, ball, toe;
  final double? heelPeak, ballPeak, toePeak;
  final double? kneeAvg, kneeMin, kneeMax;
  final double? gyroPeak;
  final bool anySingle;

  const ReadingBucket({
    required this.bucket,
    required this.n,
    this.heel,
    this.ball,
    this.toe,
    this.heelPeak,
    this.ballPeak,
    this.toePeak,
    this.kneeAvg,
    this.kneeMin,
    this.kneeMax,
    this.gyroPeak,
    this.anySingle = false,
  });

  factory ReadingBucket.fromJson(Map<String, dynamic> j) => ReadingBucket(
        bucket: DateTime.tryParse('${j['bucket']}')?.toLocal() ?? DateTime.now(),
        n: (j['n'] as num?)?.toInt() ?? 0,
        heel: _d(j['heel']),
        ball: _d(j['ball']),
        toe: _d(j['toe']),
        heelPeak: _d(j['heel_peak']),
        ballPeak: _d(j['ball_peak']),
        toePeak: _d(j['toe_peak']),
        kneeAvg: _d(j['knee_avg']),
        kneeMin: _d(j['knee_min']),
        kneeMax: _d(j['knee_max']),
        gyroPeak: _d(j['gyro_peak']),
        anySingle: j['any_single'] == true,
      );

  double get avgTotal => (heel ?? 0) + (ball ?? 0) + (toe ?? 0);

  double? get peak {
    final v = [heelPeak, ballPeak, toePeak].whereType<double>();
    return v.isEmpty ? null : v.reduce((a, b) => a > b ? a : b);
  }

  double? get kneeRange =>
      (kneeMin == null || kneeMax == null) ? null : kneeMax! - kneeMin!;
}

/// Steps counted for one calendar day. [steps] is null when unknown.
class DaySteps {
  final DateTime day;
  final int? steps;
  const DaySteps(this.day, this.steps);
}

/// Newest row time for a device (from the sensor_devices view).
class DeviceStatus {
  final String deviceId;
  final DateTime? lastSeen;
  final Duration onlineWindow;
  const DeviceStatus(this.deviceId, this.lastSeen, this.onlineWindow);

  bool isOnline(DateTime now) =>
      lastSeen != null && now.difference(lastSeen!) <= onlineWindow;
}

enum RiskLevel { low, watch, attention, unknown }

RiskLevel parseRisk(Object? v) => switch ('$v'.toLowerCase()) {
      'low' => RiskLevel.low,
      'watch' => RiskLevel.watch,
      'attention' => RiskLevel.attention,
      _ => RiskLevel.unknown,
    };

class Recommendation {
  final String title;
  final String detail;
  const Recommendation(this.title, this.detail);
}

/// Reply of the ai-recommend Edge Function (default schema).
class AiAdvice {
  final String summary;
  final RiskLevel risk;
  final List<Recommendation> recommendations;
  final String seeProfessional;
  final DateTime generatedAt;
  final bool isOffline;

  const AiAdvice({
    required this.summary,
    required this.risk,
    required this.recommendations,
    required this.seeProfessional,
    required this.generatedAt,
    this.isOffline = false,
  });

  factory AiAdvice.fromJson(Map<String, dynamic> j) {
    final recs = <Recommendation>[];
    final raw = j['recommendations'];
    if (raw is List) {
      for (final r in raw) {
        if (r is Map) {
          recs.add(Recommendation('${r['title'] ?? ''}', '${r['detail'] ?? ''}'));
        } else if (r != null) {
          recs.add(Recommendation('$r', ''));
        }
      }
    }
    return AiAdvice(
      summary: '${j['summary'] ?? ''}',
      risk: parseRisk(j['risk_level']),
      recommendations: recs,
      seeProfessional: '${j['see_professional'] ?? ''}',
      generatedAt: DateTime.tryParse('${j['generated_at']}')?.toLocal() ?? DateTime.now(),
    );
  }
}
