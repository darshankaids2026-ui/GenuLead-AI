/// Plain data types shared by the analysis module, data sources and UI.
library;

/// One 50 Hz sample from the ESP32, in firmware units.
class SensorSample {
  /// ESP32 millis() when the sample was taken.
  final int tMs;

  /// Untared FSR force estimates (firmware newtons).
  final double heel, ball, toe;

  /// Thigh accel [x, y, z] in g and gyro [x, y, z] in deg/s.
  final List<double> thighAcc, thighGyro;

  /// Shank accel [x, y, z] in g and gyro [x, y, z] in deg/s.
  final List<double> shankAcc, shankGyro;

  const SensorSample({
    required this.tMs,
    required this.heel,
    required this.ball,
    required this.toe,
    required this.thighAcc,
    required this.thighGyro,
    required this.shankAcc,
    required this.shankGyro,
  });

  /// Parses one row of the firmware's compact array format:
  /// [t_ms, heel, ball, toe, tax, tay, taz, tgx, tgy, tgz, sax, say, saz, sgx, sgy, sgz]
  factory SensorSample.fromRow(List<dynamic> r) {
    double d(int i) => (r[i] as num).toDouble();
    return SensorSample(
      tMs: (r[0] as num).toInt(),
      heel: d(1),
      ball: d(2),
      toe: d(3),
      thighAcc: [d(4), d(5), d(6)],
      thighGyro: [d(7), d(8), d(9)],
      shankAcc: [d(10), d(11), d(12)],
      shankGyro: [d(13), d(14), d(15)],
    );
  }

  List<num> toRow() => [
    tMs,
    heel,
    ball,
    toe,
    ...thighAcc,
    ...thighGyro,
    ...shankAcc,
    ...shankGyro,
  ];

  static const csvHeader =
      't_ms,heel,ball,toe,thigh_ax,thigh_ay,thigh_az,thigh_gx,thigh_gy,thigh_gz,'
      'shank_ax,shank_ay,shank_az,shank_gx,shank_gy,shank_gz';
}

/// One upload from the ESP32 (a row of `sensor_batches`).
class SensorBatch {
  final String deviceId;
  final int seq;
  final DateTime? recordedAt;
  final DateTime receivedAt;
  final double sampleHz;
  final bool thighOk;
  final bool shankOk;

  /// Saturated-sample counts for heel, ball, toe.
  final List<int> fsrSat;
  final int dropped;
  final List<SensorSample> samples;

  const SensorBatch({
    required this.deviceId,
    required this.seq,
    required this.receivedAt,
    required this.samples,
    this.recordedAt,
    this.sampleHz = 50,
    this.thighOk = true,
    this.shankOk = true,
    this.fsrSat = const [0, 0, 0],
    this.dropped = 0,
  });

  /// From a Supabase row (REST or realtime payload).
  factory SensorBatch.fromJson(Map<String, dynamic> j) {
    final raw = j['samples'] as List<dynamic>;
    return SensorBatch(
      deviceId: j['device_id'] as String? ?? 'unknown',
      seq: (j['seq'] as num).toInt(),
      recordedAt: j['recorded_at'] == null
          ? null
          : DateTime.tryParse(j['recorded_at'] as String),
      receivedAt:
          DateTime.tryParse(j['received_at'] as String? ?? '') ??
          DateTime.now().toUtc(),
      sampleHz: (j['sample_hz'] as num?)?.toDouble() ?? 50,
      thighOk: j['thigh_ok'] as bool? ?? true,
      shankOk: j['shank_ok'] as bool? ?? true,
      fsrSat:
          (j['fsr_sat'] as List<dynamic>?)
              ?.map((e) => (e as num).toInt())
              .toList() ??
          const [0, 0, 0],
      dropped: (j['dropped'] as num?)?.toInt() ?? 0,
      samples: raw
          .map((r) => SensorSample.fromRow(r as List<dynamic>))
          .toList(),
    );
  }
}

enum FootZone { heel, ball, toe }

extension FootZoneLabel on FootZone {
  String get label => switch (this) {
    FootZone.heel => 'Heel',
    FootZone.ball => 'Ball',
    FootZone.toe => 'Toe',
  };
}

/// Stored calibration (table `calibration`).
class Calibration {
  final String deviceId;
  final DateTime createdAt;

  /// Foot-lifted FSR readings (firmware N) for heel, ball, toe.
  final List<double> fsrZero;

  /// Summed zeroed FSR signal while standing on the sensor foot = 100 % BW.
  final double fsrBodyRef;

  /// Residual gyro offsets [x, y, z] deg/s.
  final List<double> thighGyroOffset, shankGyroOffset;

  /// Standing pose segment angles (deg), used as the 0 deg knee reference.
  final double thighPitch0, shankPitch0, thighRoll0, shankRoll0;

  const Calibration({
    required this.deviceId,
    required this.createdAt,
    required this.fsrZero,
    required this.fsrBodyRef,
    required this.thighGyroOffset,
    required this.shankGyroOffset,
    required this.thighPitch0,
    required this.shankPitch0,
    this.thighRoll0 = 0,
    this.shankRoll0 = 0,
  });

  Map<String, dynamic> toJson() => {
    'device_id': deviceId,
    'created_at': createdAt.toUtc().toIso8601String(),
    'fsr_zero': {'heel': fsrZero[0], 'ball': fsrZero[1], 'toe': fsrZero[2]},
    'fsr_body_ref': fsrBodyRef,
    'gyro_offset': {'thigh': thighGyroOffset, 'shank': shankGyroOffset},
    'standing_pose': {
      'thigh_pitch': thighPitch0,
      'shank_pitch': shankPitch0,
      'thigh_roll': thighRoll0,
      'shank_roll': shankRoll0,
    },
  };

  factory Calibration.fromJson(Map<String, dynamic> j) {
    final z = j['fsr_zero'] as Map<String, dynamic>;
    final g = j['gyro_offset'] as Map<String, dynamic>;
    final p = j['standing_pose'] as Map<String, dynamic>;
    List<double> v(dynamic l) =>
        (l as List<dynamic>).map((e) => (e as num).toDouble()).toList();
    double n(dynamic x) => (x as num?)?.toDouble() ?? 0;
    return Calibration(
      deviceId: j['device_id'] as String,
      createdAt:
          DateTime.tryParse(j['created_at'] as String? ?? '') ??
          DateTime.now(),
      fsrZero: [n(z['heel']), n(z['ball']), n(z['toe'])],
      fsrBodyRef: n(j['fsr_body_ref']),
      thighGyroOffset: v(g['thigh']),
      shankGyroOffset: v(g['shank']),
      thighPitch0: n(p['thigh_pitch']),
      shankPitch0: n(p['shank_pitch']),
      thighRoll0: n(p['thigh_roll']),
      shankRoll0: n(p['shank_roll']),
    );
  }
}
