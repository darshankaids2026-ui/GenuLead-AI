import 'dart:math' as math;

import '../analysis/session_analysis.dart';

enum SessionType { walk, chairStand, tug, romTest, balance, free }

extension SessionTypeInfo on SessionType {
  /// Value stored in gait_sessions.type.
  String get db => switch (this) {
    SessionType.walk => 'walk',
    SessionType.chairStand => 'chair_stand',
    SessionType.tug => 'tug',
    SessionType.romTest => 'rom_test',
    SessionType.balance => 'balance',
    SessionType.free => 'free',
  };

  String get title => switch (this) {
    SessionType.walk => 'Walk',
    SessionType.chairStand => '30-second chair stand',
    SessionType.tug => 'Timed Up-and-Go',
    SessionType.romTest => 'Knee range of motion',
    SessionType.balance => 'Single-leg balance',
    SessionType.free => 'Free recording',
  };

  static SessionType fromDb(String s) =>
      SessionType.values.firstWhere((t) => t.db == s, orElse: () => SessionType.free);
}

String newUuid() {
  final r = math.Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  String h(int i) => b[i].toRadixString(16).padLeft(2, '0');
  final s = List.generate(16, h).join();
  return '${s.substring(0, 8)}-${s.substring(8, 12)}-${s.substring(12, 16)}-${s.substring(16, 20)}-${s.substring(20)}';
}

/// AI (or offline) advice, shown as cards.
class AiAdvice {
  final String summary;
  final List<String> concerns;
  final List<({String name, String how, String dose})> exercises;
  final List<String> lifestyleTips;
  final List<String> footwearTips;
  final bool seeDoctor;
  final String reason;
  final DateTime generatedAt;
  final bool fromAi;

  const AiAdvice({
    required this.summary,
    required this.concerns,
    required this.exercises,
    required this.lifestyleTips,
    required this.footwearTips,
    required this.seeDoctor,
    required this.reason,
    required this.generatedAt,
    required this.fromAi,
  });

  factory AiAdvice.fromJson(Map<String, dynamic> j, {bool? fromAi}) {
    List<String> l(dynamic v) =>
        v is List ? v.map((e) => '$e').where((e) => e.isNotEmpty).toList() : const [];
    return AiAdvice(
      summary: '${j['summary'] ?? ''}',
      concerns: l(j['concerns']),
      exercises: [
        for (final e in (j['exercises'] as List? ?? const []))
          if (e is Map)
            (name: '${e['name'] ?? ''}', how: '${e['how'] ?? ''}', dose: '${e['dose'] ?? ''}')
          else
            (name: '$e', how: '', dose: ''),
      ],
      lifestyleTips: l(j['lifestyle_tips']),
      footwearTips: l(j['footwear_tips']),
      seeDoctor: j['see_doctor'] == true,
      reason: '${j['reason'] ?? ''}',
      generatedAt: DateTime.tryParse('${j['generated_at']}') ?? DateTime.now(),
      fromAi: fromAi ?? (j['source'] != 'offline'),
    );
  }

  Map<String, dynamic> toJson() => {
    'summary': summary,
    'concerns': concerns,
    'exercises': [
      for (final e in exercises) {'name': e.name, 'how': e.how, 'dose': e.dose},
    ],
    'lifestyle_tips': lifestyleTips,
    'footwear_tips': footwearTips,
    'see_doctor': seeDoctor,
    'reason': reason,
    'generated_at': generatedAt.toUtc().toIso8601String(),
    'source': fromAi ? 'ai' : 'offline',
  };
}

/// One saved session (row of gait_sessions + session_metrics).
class SessionRecord {
  final String id;
  final SessionType type;
  final DateTime startedAt;
  final DateTime endedAt;
  final String deviceId;
  final bool isDemo;
  final Map<String, dynamic> metrics; // SessionAnalysis.toJson (+ 'test' for guided tests)
  final List<GaitFlag> flags;
  final double? score;
  final AiAdvice? advice;
  final bool synced;

  const SessionRecord({
    required this.id,
    required this.type,
    required this.startedAt,
    required this.endedAt,
    required this.deviceId,
    required this.isDemo,
    required this.metrics,
    required this.flags,
    required this.score,
    this.advice,
    this.synced = false,
  });

  int get steps => (metrics['steps'] as num?)?.toInt() ?? 0;
  double? get cadence => (metrics['cadence_spm'] as num?)?.toDouble();
  double? get peakSwing =>
      ((metrics['knee'] as Map?)?['peak_swing_flexion_deg'] as num?)?.toDouble();
  Map<String, dynamic>? get test => metrics['test'] as Map<String, dynamic>?;
  GaitCycleCurves? get curves => metrics['curves'] == null
      ? null
      : GaitCycleCurves.fromJson(metrics['curves'] as Map<String, dynamic>);
  Duration get duration => endedAt.difference(startedAt);

  SessionRecord copyWith({AiAdvice? advice, bool? synced}) => SessionRecord(
    id: id,
    type: type,
    startedAt: startedAt,
    endedAt: endedAt,
    deviceId: deviceId,
    isDemo: isDemo,
    metrics: metrics,
    flags: flags,
    score: score,
    advice: advice ?? this.advice,
    synced: synced ?? this.synced,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'type': type.db,
    'started_at': startedAt.toUtc().toIso8601String(),
    'ended_at': endedAt.toUtc().toIso8601String(),
    'device_id': deviceId,
    'is_demo': isDemo,
    'metrics': metrics,
    'flags': [for (final f in flags) f.toJson()],
    'score': score,
    'ai_advice': advice?.toJson(),
    'synced': synced,
  };

  factory SessionRecord.fromJson(Map<String, dynamic> j) => SessionRecord(
    id: j['id'] as String,
    type: SessionTypeInfo.fromDb(j['type'] as String? ?? 'free'),
    startedAt: DateTime.parse(j['started_at'] as String).toLocal(),
    endedAt: DateTime.parse(j['ended_at'] as String).toLocal(),
    deviceId: j['device_id'] as String? ?? '',
    isDemo: j['is_demo'] as bool? ?? false,
    metrics: (j['metrics'] as Map).cast<String, dynamic>(),
    flags: [
      for (final f in (j['flags'] as List? ?? const []))
        GaitFlag.fromJson((f as Map).cast<String, dynamic>()),
    ],
    score: (j['score'] as num?)?.toDouble(),
    advice: j['ai_advice'] == null
        ? null
        : AiAdvice.fromJson((j['ai_advice'] as Map).cast<String, dynamic>()),
    synced: j['synced'] as bool? ?? false,
  );
}
