import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../analysis/live_analyzer.dart';
import '../analysis/models.dart';
import '../analysis/quality.dart';
import '../analysis/session_analysis.dart';
import '../analysis/constants.dart';
import '../data/ai_service.dart';
import '../data/app_config.dart';
import '../data/calibration_repository.dart';
import '../data/session_models.dart';
import '../data/session_repository.dart';
import '../data/sources.dart';

/// Overridden in main() with the loaded instance.
final prefsProvider = Provider<SharedPreferences>(
  (ref) => throw UnimplementedError('prefsProvider must be overridden'),
);

enum SourceKind { demoNormal, demoStiff, live }

extension SourceKindInfo on SourceKind {
  String get title => switch (this) {
    SourceKind.demoNormal => 'Demo · normal walk',
    SourceKind.demoStiff => 'Demo · stiff-knee walk',
    SourceKind.live => 'Live · ESP32 sensor',
  };
}

enum AppRole { user, doctor }

class AppSettings {
  final SourceKind source;
  final String deviceId;
  final AppRole role;
  const AppSettings({
    required this.source,
    required this.deviceId,
    required this.role,
  });

  /// The device whose calibration applies right now.
  String get activeDeviceId => source == SourceKind.live ? deviceId : 'demo';

  AppSettings copyWith({SourceKind? source, String? deviceId, AppRole? role}) =>
      AppSettings(
        source: source ?? this.source,
        deviceId: deviceId ?? this.deviceId,
        role: role ?? this.role,
      );
}

class SettingsNotifier extends Notifier<AppSettings> {
  SharedPreferences get _p => ref.read(prefsProvider);

  @override
  AppSettings build() {
    final p = ref.watch(prefsProvider);
    return AppSettings(
      source: SourceKind.values.firstWhere(
        (s) => s.name == p.getString('source'),
        orElse: () =>
            AppConfig.supabaseReady ? SourceKind.live : SourceKind.demoNormal,
      ),
      deviceId: p.getString('device_id') ?? 'esp32-leg-01',
      role: p.getString('role') == 'doctor' ? AppRole.doctor : AppRole.user,
    );
  }

  void setSource(SourceKind s) {
    _p.setString('source', s.name);
    state = state.copyWith(source: s);
  }

  void setDeviceId(String id) {
    _p.setString('device_id', id);
    state = state.copyWith(deviceId: id);
  }

  void setRole(AppRole r) {
    _p.setString('role', r.name);
    state = state.copyWith(role: r);
  }
}

final settingsProvider = NotifierProvider<SettingsNotifier, AppSettings>(
  SettingsNotifier.new,
);

final calibrationRepoProvider = Provider<CalibrationRepository>(
  (ref) => CalibrationRepository(ref.watch(prefsProvider)),
);

class CalibrationNotifier extends AsyncNotifier<Calibration?> {
  @override
  Future<Calibration?> build() {
    final id = ref.watch(settingsProvider.select((s) => s.activeDeviceId));
    return ref.read(calibrationRepoProvider).load(id);
  }

  /// Saves and activates a new calibration. Returns true if synced to Supabase.
  Future<bool> save(Calibration c) async {
    final synced = await ref.read(calibrationRepoProvider).save(c);
    state = AsyncData(c);
    return synced;
  }
}

final calibrationProvider =
    AsyncNotifierProvider<CalibrationNotifier, Calibration?>(
      CalibrationNotifier.new,
    );

/// The active batch source (demo replay or Supabase realtime).
final batchSourceProvider = Provider<BatchSource?>((ref) {
  final s = ref.watch(settingsProvider);
  final BatchSource? src = switch (s.source) {
    SourceKind.demoNormal => ReplaySource(
      'assets/demo/demo_normal_walk.csv',
      label: 'Demo · normal walk',
    ),
    SourceKind.demoStiff => ReplaySource(
      'assets/demo/demo_stiff_knee_walk.csv',
      label: 'Demo · stiff-knee walk',
    ),
    SourceKind.live =>
      AppConfig.client == null
          ? null
          : SupabaseBatchSource(AppConfig.client!, s.deviceId),
  };
  ref.onDispose(() => src?.stop());
  return src;
});

class LiveState {
  final String sourceLabel;
  final bool isDemo;
  final bool sourceAvailable;
  final bool connected;
  final bool needsCalibration;
  final LiveSnapshot snapshot;
  final DataQuality quality;
  final List<ProcessedSample> recent;
  final String? error;

  /// Rolling analysis of the last minute (score, flags) for the dashboard.
  final SessionAnalysis? rolling;
  final Activity activity;

  /// Session recording in progress.
  final SessionType? recordingType;
  final DateTime? recordingSince;
  final LiveSnapshot? recordingSnapshot;

  bool get recording => recordingType != null;

  const LiveState({
    this.rolling,
    this.activity = Activity.unknown,
    this.recordingType,
    this.recordingSince,
    this.recordingSnapshot,
    required this.sourceLabel,
    required this.isDemo,
    required this.sourceAvailable,
    required this.connected,
    required this.needsCalibration,
    required this.snapshot,
    required this.quality,
    required this.recent,
    this.error,
  });
}

/// Receives batches, plays their samples out at the real 50 Hz rate so the
/// UI moves smoothly, and runs them through the analyzer.
class LiveController extends Notifier<LiveState> {
  final _raw = StreamController<SensorSample>.broadcast();
  final List<SensorSample> _pending = [];
  LiveAnalyzer? _analyzer;
  QualityTracker _quality = QualityTracker();
  StreamSubscription<SensorBatch>? _sub;
  Timer? _tick;
  DateTime? _lastBatchAt;
  bool _thighOk = true;
  double _owed = 0;
  int _ticks = 0;
  SessionAnalysis? _rolling;
  Activity _activity = Activity.unknown;

  // recording
  LiveAnalyzer? _rec;
  final List<SensorSample> _recRaw = [];
  SessionType? _recType;
  DateTime? _recSince;

  /// Analyzer of the session being recorded (guided tests read it live).
  LiveAnalyzer? get recorder => _rec;

  Calibration? _cal;

  /// Every sample as it is played out (used by calibration capture).
  Stream<SensorSample> get rawSamples => _raw.stream;

  @override
  LiveState build() {
    final src = ref.watch(batchSourceProvider);
    final cal = ref.watch(calibrationProvider).value;
    _analyzer = cal == null ? null : LiveAnalyzer(cal);
    _cal = cal;
    _rec = null;
    _recRaw.clear();
    _recType = null;
    _recSince = null;
    _rolling = null;
    _quality = QualityTracker();
    _pending.clear();
    _sub?.cancel();
    _tick?.cancel();

    if (src != null) {
      _sub = src.batches.listen(_onBatch, onError: (Object e) {
        state = _copy(error: 'Bad data from sensor: $e');
      });
      src.start();
      _tick = Timer.periodic(const Duration(milliseconds: 40), (_) => _onTick());
    }
    ref.onDispose(() {
      _sub?.cancel();
      _tick?.cancel();
    });

    return LiveState(
      sourceLabel: src?.label ?? 'No source',
      isDemo: src?.isDemo ?? false,
      sourceAvailable: src != null,
      connected: false,
      needsCalibration: cal == null,
      snapshot: LiveSnapshot.empty,
      quality: DataQuality.empty,
      recent: const [],
    );
  }

  void _onBatch(SensorBatch b) {
    _quality.add(b);
    _thighOk = b.thighOk;
    _lastBatchAt = DateTime.now();
    _pending.addAll(b.samples);
  }

  void _onTick() {
    // 50 Hz playback; catch up if more than ~2 s is queued.
    _owed += 0.04 * 50;
    var n = _owed.floor();
    _owed -= n;
    if (_pending.length > 100) n += _pending.length - 100;
    if (n > _pending.length) n = _pending.length;
    final a = _analyzer;
    for (var i = 0; i < n; i++) {
      final s = _pending.removeAt(0);
      _raw.add(s);
      if (a != null) {
        a.thighOk = _thighOk;
        a.add(s);
      }
      final r = _rec;
      if (r != null) {
        r.thighOk = _thighOk;
        r.add(s);
        _recRaw.add(s);
      }
    }
    _ticks++;
    if (a != null && _ticks % 75 == 0) {
      // every ~3 s: rolling score over the last minute, activity label, trim
      _rolling = analyzeSession(
        a.recent(kLiveScoreWindowSeconds),
        kneeIsEstimate: !_thighOk,
      );
      _activity = classifyActivity(a.recent(kActivityWindowSeconds), thighOk: _thighOk);
      a.trimHistory(kLiveScoreWindowSeconds * 2);
    }
    final connected =
        _lastBatchAt != null &&
        DateTime.now().difference(_lastBatchAt!) < const Duration(seconds: 4);
    if (n > 0 || connected != state.connected) {
      state = _copy(connected: connected);
    }
  }

  /// Starts recording a session (walk, guided test, ...). Needs calibration.
  bool startRecording(SessionType type) {
    final cal = _cal;
    if (cal == null) return false;
    _rec = LiveAnalyzer(cal)..thighOk = _thighOk;
    _recRaw.clear();
    _recType = type;
    _recSince = DateTime.now();
    state = _copy();
    return true;
  }

  void cancelRecording() {
    _rec = null;
    _recRaw.clear();
    _recType = null;
    _recSince = null;
    state = _copy();
  }

  /// Stops, analyses and saves the session. [test] holds guided-test results.
  Future<SessionRecord?> stopRecording({
    Map<String, dynamic>? test,
    bool includeBalance = false,
    List<GaitFlag> extraFlags = const [],
  }) async {
    final r = _rec, type = _recType, since = _recSince;
    if (r == null || type == null || since == null) return null;
    final raw = List.of(_recRaw);
    cancelRecording();
    final an = analyzeSession(
      r.session,
      kneeIsEstimate: !r.thighOk,
      includeBalance: includeBalance || type == SessionType.balance,
    );
    final metrics = an.toJson();
    if (test != null) metrics['test'] = test;
    final flags = [...an.flags, ...extraFlags];
    final b = an.balance;
    if (test != null && type == SessionType.balance && b != null) {
      final held = (test['held_s'] as num?)?.toDouble() ?? 0;
      if (held < kSingleLegMinSeconds && !flags.any((f) => f.code == 'poor_balance')) {
        flags.add(GaitFlag(
          'poor_balance',
          FlagSeverity.watch,
          'You could not hold the one-leg stand for long. Practise near a wall.',
          'Single-leg stance held ${held.toStringAsFixed(1)} s (< $kSingleLegMinSeconds s).',
        ));
      }
    }
    final settings = ref.read(settingsProvider);
    final rec = SessionRecord(
      id: newUuid(),
      type: type,
      startedAt: since,
      endedAt: DateTime.now(),
      deviceId: settings.activeDeviceId,
      isDemo: state.isDemo,
      metrics: metrics,
      flags: flags,
      score: an.score?.total,
    );
    return ref.read(sessionsProvider.notifier).add(rec, raw);
  }

  LiveState _copy({bool? connected, String? error}) => LiveState(
    rolling: _rolling,
    activity: _activity,
    recordingType: _recType,
    recordingSince: _recSince,
    recordingSnapshot: _rec?.snapshot,
    sourceLabel: state.sourceLabel,
    isDemo: state.isDemo,
    sourceAvailable: state.sourceAvailable,
    connected: connected ?? state.connected,
    needsCalibration: _analyzer == null,
    snapshot: _analyzer?.snapshot ?? LiveSnapshot.empty,
    quality: _quality.current,
    recent: _analyzer?.recent() ?? const [],
    error: error ?? state.error,
  );
}

final liveProvider = NotifierProvider<LiveController, LiveState>(
  LiveController.new,
);


final sessionRepoProvider = Provider<SessionRepository>(
  (ref) => SessionRepository(webPrefs: kIsWeb ? ref.watch(prefsProvider) : null),
);
final aiServiceProvider = Provider<AiService>((ref) => AiService());

class SessionsNotifier extends AsyncNotifier<List<SessionRecord>> {
  SessionRepository get _repo => ref.read(sessionRepoProvider);

  @override
  Future<List<SessionRecord>> build() => _repo.list();

  Future<SessionRecord> add(SessionRecord r, List<SensorSample> raw) async {
    final saved = await _repo.save(r, raw);
    state = AsyncData([saved, ...?state.value]);
    return saved;
  }

  Future<void> setAdvice(SessionRecord r, AiAdvice a) async {
    await _repo.updateAdvice(r, a);
    final list = [
      for (final x in state.value ?? <SessionRecord>[]) x.id == r.id ? x.copyWith(advice: a) : x,
    ];
    state = AsyncData(list);
  }

  Future<void> remove(String id) async {
    await _repo.delete(id);
    state = AsyncData([
      for (final x in state.value ?? <SessionRecord>[])
        if (x.id != id) x,
    ]);
  }

  /// How many of the last 5 sessions carried each flag (for the AI).
  Map<String, int> persistentFlags() {
    final out = <String, int>{};
    for (final r in (state.value ?? const <SessionRecord>[]).take(5)) {
      for (final f in r.flags) {
        out[f.code] = (out[f.code] ?? 0) + 1;
      }
    }
    return out;
  }
}

final sessionsProvider = AsyncNotifierProvider<SessionsNotifier, List<SessionRecord>>(
  SessionsNotifier.new,
);

/// Daily step goal (steps recorded in sessions).
class GoalNotifier extends Notifier<int> {
  @override
  int build() => ref.watch(prefsProvider).getInt('daily_step_goal') ?? 2000;
  void set(int v) {
    ref.read(prefsProvider).setInt('daily_step_goal', v);
    state = v;
  }
}

final goalProvider = NotifierProvider<GoalNotifier, int>(GoalNotifier.new);
