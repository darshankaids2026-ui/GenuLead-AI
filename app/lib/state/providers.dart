import 'dart:async';
import 'dart:collection';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../analysis/gait.dart';
import '../core/config.dart';
import '../data/ai_repository.dart';
import '../data/models.dart';
import '../data/sensor_repository.dart';

// ---------------------------------------------------------------------------
// Basics
// ---------------------------------------------------------------------------

/// Overridden in main() and in tests.
final prefsProvider = Provider<SharedPreferences>(
  (ref) => throw UnimplementedError('prefsProvider must be overridden'),
);

/// The clock. Tests override it for stable output.
final clockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// Supabase client when the build has settings, else null.
final supabaseClientProvider = Provider<SupabaseClient?>((ref) {
  if (!AppConfig.hasSupabase || AppConfig.looksLikeSecretKey) return null;
  try {
    return Supabase.instance.client;
  } catch (_) {
    return null;
  }
});

// ---------------------------------------------------------------------------
// Settings (saved on the phone)
// ---------------------------------------------------------------------------

class AppSettings {
  final String name;
  final String deviceId;
  final bool demoMode;
  final bool onboarded;
  const AppSettings({
    required this.name,
    required this.deviceId,
    required this.demoMode,
    required this.onboarded,
  });

  AppSettings copyWith({String? name, String? deviceId, bool? demoMode, bool? onboarded}) => AppSettings(
        name: name ?? this.name,
        deviceId: deviceId ?? this.deviceId,
        demoMode: demoMode ?? this.demoMode,
        onboarded: onboarded ?? this.onboarded,
      );

  String get firstName {
    final n = name.trim();
    return n.isEmpty ? 'there' : n.split(RegExp(r'\s+')).first;
  }
}

class SettingsNotifier extends Notifier<AppSettings> {
  SharedPreferences get _p => ref.read(prefsProvider);

  @override
  AppSettings build() {
    final p = ref.watch(prefsProvider);
    return AppSettings(
      name: p.getString('name') ?? '',
      deviceId: p.getString('device_id') ?? AppConfig.defaultDeviceId,
      demoMode: p.getBool('demo_mode') ?? !AppConfig.hasSupabase,
      onboarded: p.getBool('onboarded') ?? false,
    );
  }

  Future<void> completeOnboarding({required String name, required String deviceId}) async {
    final id = deviceId.trim().isEmpty ? AppConfig.defaultDeviceId : deviceId.trim();
    await _p.setString('name', name.trim());
    await _p.setString('device_id', id);
    await _p.setBool('onboarded', true);
    state = state.copyWith(name: name.trim(), deviceId: id, onboarded: true);
  }

  Future<void> setName(String v) async {
    await _p.setString('name', v.trim());
    state = state.copyWith(name: v.trim());
  }

  Future<void> setDeviceId(String v) async {
    final id = v.trim().isEmpty ? AppConfig.defaultDeviceId : v.trim();
    await _p.setString('device_id', id);
    state = state.copyWith(deviceId: id);
  }

  Future<void> setDemoMode(bool v) async {
    await _p.setBool('demo_mode', v);
    state = state.copyWith(demoMode: v);
  }

  Future<void> resetOnboarding() async {
    await _p.setBool('onboarded', false);
    state = state.copyWith(onboarded: false);
  }
}

final settingsProvider = NotifierProvider<SettingsNotifier, AppSettings>(SettingsNotifier.new);

// ---------------------------------------------------------------------------
// Repositories
// ---------------------------------------------------------------------------

final sensorRepositoryProvider = Provider<SensorRepository>((ref) {
  final demo = ref.watch(settingsProvider.select((s) => s.demoMode));
  final clock = ref.watch(clockProvider);
  if (demo) return MockSensorRepository(now: clock);
  final client = ref.watch(supabaseClientProvider);
  if (client == null) return const UnconfiguredRepository();
  return SupabaseSensorRepository(client, now: clock);
});

final aiRepositoryProvider = Provider<AiRepository>((ref) {
  final client = ref.watch(supabaseClientProvider);
  return client == null ? const OfflineAiRepository() : SupabaseAiRepository(client);
});

/// The device id the data screens use (demo data has its own id).
final activeDeviceProvider = Provider<String>((ref) {
  final s = ref.watch(settingsProvider);
  return s.deviceId;
});

// ---------------------------------------------------------------------------
// Device status
// ---------------------------------------------------------------------------

final deviceStatusProvider = FutureProvider<DeviceStatus>((ref) {
  final repo = ref.watch(sensorRepositoryProvider);
  return repo.deviceStatus(ref.watch(activeDeviceProvider));
});

// ---------------------------------------------------------------------------
// Live stream with smooth replay
// ---------------------------------------------------------------------------

enum LiveStatus { connecting, streaming, waiting, error }

class LiveState {
  final LiveStatus status;
  final SensorReading? current;
  final List<SensorReading> history; // last 60 s, oldest first
  final DateTime? lastPacketAt; // when a batch last arrived (phone time)
  final DateTime checkedAt;
  final int queued;
  final String? error;
  const LiveState({
    required this.status,
    required this.checkedAt,
    this.current,
    this.history = const [],
    this.lastPacketAt,
    this.queued = 0,
    this.error,
  });

  LiveState copyWith({
    LiveStatus? status,
    SensorReading? current,
    List<SensorReading>? history,
    DateTime? lastPacketAt,
    DateTime? checkedAt,
    int? queued,
    String? error,
    bool clearError = false,
  }) =>
      LiveState(
        status: status ?? this.status,
        current: current ?? this.current,
        history: history ?? this.history,
        lastPacketAt: lastPacketAt ?? this.lastPacketAt,
        checkedAt: checkedAt ?? this.checkedAt,
        queued: queued ?? this.queued,
        error: clearError ? null : (error ?? this.error),
      );

  bool get hasData => current != null;
  bool get singleMpu => current?.singleMpu ?? false;
}

/// Subscribes to INSERTs on sensor_readings for the device. Rows arrive in
/// ~2 s batches; they are queued and played back at 5 rows/s so the gauges
/// move smoothly. If the queue grows (e.g. after a pause) it skips ahead.
class LiveController extends Notifier<LiveState> {
  final Queue<SensorReading> _queue = Queue();
  StreamSubscription<List<SensorReading>>? _sub;
  Timer? _timer;
  int _idleTicks = 0;

  static const _maxQueue = 15; // ~3 s of latency at most

  @override
  LiveState build() {
    final repo = ref.watch(sensorRepositoryProvider);
    final device = ref.watch(activeDeviceProvider);
    final clock = ref.read(clockProvider);
    _queue.clear();
    _sub?.cancel();
    _timer?.cancel();

    _sub = repo.liveInserts(device).listen(
      (rows) {
        if (rows.isEmpty) return;
        final sorted = [...rows]..sort((a, b) => a.recordedAt.compareTo(b.recordedAt));
        _queue.addAll(sorted);
        state = state.copyWith(lastPacketAt: clock(), status: LiveStatus.streaming, clearError: true);
      },
      onError: (Object e) {
        state = state.copyWith(status: LiveStatus.error, error: '$e');
      },
    );
    _timer = Timer.periodic(AppConfig.replayInterval, (_) => _tick(clock));
    ref.onDispose(() {
      _sub?.cancel();
      _timer?.cancel();
    });

    // Seed with the last minute so the chart is not empty on open.
    unawaited(_seed(repo, device, clock));
    return LiveState(status: LiveStatus.connecting, checkedAt: clock());
  }

  Future<void> _seed(SensorRepository repo, String device, DateTime Function() clock) async {
    try {
      final rows = await repo.readings(device, from: clock().subtract(AppConfig.liveWindow), limit: 400);
      if (!ref.mounted) return;
      if (rows.isEmpty) {
        if (state.status == LiveStatus.connecting) {
          state = state.copyWith(status: LiveStatus.waiting);
        }
        return;
      }
      if (state.current != null) return; // live data already flowing
      state = state.copyWith(
        current: rows.last,
        history: rows,
        status: LiveStatus.waiting,
      );
    } catch (e) {
      if (!ref.mounted) return;
      state = state.copyWith(status: LiveStatus.error, error: '$e');
    }
  }

  void _tick(DateTime Function() clock) {
    if (_queue.isEmpty) {
      // No data: refresh the status every ~5 s so "online" can expire.
      if (++_idleTicks >= 25) {
        _idleTicks = 0;
        final stale = state.lastPacketAt == null ||
            clock().difference(state.lastPacketAt!) > AppConfig.onlineWindow;
        state = state.copyWith(
          checkedAt: clock(),
          status: stale && state.status == LiveStatus.streaming ? LiveStatus.waiting : null,
        );
      }
      return;
    }
    _idleTicks = 0;
    while (_queue.length > _maxQueue) {
      _queue.removeFirst();
    }
    final row = _queue.removeFirst();
    final cutoff = row.recordedAt.subtract(AppConfig.liveWindow);
    final hist = [
      for (final r in state.history)
        if (r.recordedAt.isAfter(cutoff) && r.recordedAt.isBefore(row.recordedAt)) r,
      row,
    ];
    state = state.copyWith(
      current: row,
      history: hist,
      queued: _queue.length,
      checkedAt: clock(),
      status: LiveStatus.streaming,
    );
  }
}

final liveProvider = NotifierProvider<LiveController, LiveState>(LiveController.new);

/// Online when a live batch arrived recently or the newest row is recent.
final deviceOnlineProvider = Provider<bool>((ref) {
  final live = ref.watch(liveProvider);
  final status = ref.watch(deviceStatusProvider).value;
  final now = live.checkedAt;
  final last = [live.lastPacketAt, status?.lastSeen].whereType<DateTime>();
  return last.any((t) => now.difference(t) <= AppConfig.onlineWindow);
});

// ---------------------------------------------------------------------------
// Home
// ---------------------------------------------------------------------------

DateTime _startOfDay(DateTime d) => DateTime(d.year, d.month, d.day);

/// Monday..Sunday of the current week.
List<DateTime> weekDays(DateTime now) {
  final monday = _startOfDay(now).subtract(Duration(days: now.weekday - 1));
  return [for (var i = 0; i < 7; i++) DateTime(monday.year, monday.month, monday.day + i)];
}

final weekStepsProvider = FutureProvider<List<DaySteps>>((ref) {
  final repo = ref.watch(sensorRepositoryProvider);
  final now = ref.watch(clockProvider)();
  return repo.dailySteps(ref.watch(activeDeviceProvider), weekDays(now));
});

class DayRom {
  final DateTime day;
  final double? rom;
  const DayRom(this.day, this.rom);
}

/// Daily knee range (max - min of hourly buckets) over the last 7 days.
final romTrendProvider = FutureProvider<List<DayRom>>((ref) async {
  final repo = ref.watch(sensorRepositoryProvider);
  final now = ref.watch(clockProvider)();
  final from = _startOfDay(now).subtract(const Duration(days: 6));
  final buckets = await repo.buckets(ref.watch(activeDeviceProvider),
      from: from, to: now, bucketSeconds: 3600);
  final out = <DayRom>[];
  for (var i = 0; i < 7; i++) {
    final d = DateTime(from.year, from.month, from.day + i);
    final inDay = buckets.where((b) =>
        b.bucket.year == d.year && b.bucket.month == d.month && b.bucket.day == d.day && b.n > 0);
    final mins = inDay.map((b) => b.kneeMin).whereType<double>();
    final maxs = inDay.map((b) => b.kneeMax).whereType<double>();
    out.add(DayRom(
      d,
      mins.isEmpty || maxs.isEmpty ? null : maxs.reduce((a, b) => a > b ? a : b) - mins.reduce((a, b) => a < b ? a : b),
    ));
  }
  return out;
});

/// Newest reading, for when nothing is streaming.
final latestReadingProvider = FutureProvider<SensorReading?>((ref) async {
  final repo = ref.watch(sensorRepositoryProvider);
  final now = ref.watch(clockProvider)();
  final status = await ref.watch(deviceStatusProvider.future);
  if (status.lastSeen == null) return null;
  final rows = await repo.readings(ref.watch(activeDeviceProvider),
      from: status.lastSeen!.subtract(const Duration(seconds: 5)),
      to: now.add(const Duration(minutes: 1)),
      limit: 30);
  return rows.isEmpty ? null : rows.last;
});

// ---------------------------------------------------------------------------
// History
// ---------------------------------------------------------------------------

enum HistoryRange { hour, day, week }

extension HistoryRangeInfo on HistoryRange {
  String get label => switch (this) {
        HistoryRange.hour => '1h',
        HistoryRange.day => '24h',
        HistoryRange.week => '7d',
      };
  int get bucketSeconds => switch (this) {
        HistoryRange.hour => 60,
        HistoryRange.day => 900,
        HistoryRange.week => 3 * 3600,
      };
}

class HistoryQuery {
  final DateTime day;
  final HistoryRange range;
  const HistoryQuery(this.day, this.range);
  @override
  bool operator ==(Object other) => other is HistoryQuery && other.day == day && other.range == range;
  @override
  int get hashCode => Object.hash(day, range);
}

class HistoryResult {
  final DateTime from, to;
  final List<ReadingBucket> buckets;
  final String caption;
  const HistoryResult(this.from, this.to, this.buckets, this.caption);

  bool get isEmpty => buckets.every((b) => b.n == 0);
  int get readings => buckets.fold(0, (a, b) => a + b.n);
  bool get anySingle => buckets.any((b) => b.anySingle);
}

final historyProvider = FutureProvider.family<HistoryResult, HistoryQuery>((ref, q) async {
  final repo = ref.watch(sensorRepositoryProvider);
  final device = ref.watch(activeDeviceProvider);
  final now = ref.watch(clockProvider)();
  final dayStart = _startOfDay(q.day);
  final dayEnd = DateTime(dayStart.year, dayStart.month, dayStart.day + 1);
  final isToday = dayStart == _startOfDay(now);
  final end = isToday ? now : dayEnd;

  switch (q.range) {
    case HistoryRange.week:
      final from = DateTime(dayStart.year, dayStart.month, dayStart.day - 6);
      final b = await repo.buckets(device, from: from, to: end, bucketSeconds: q.range.bucketSeconds);
      return HistoryResult(from, end, b, '7 days to ${isToday ? 'now' : 'end of day'}');
    case HistoryRange.day:
      final b = await repo.buckets(device, from: dayStart, to: end, bucketSeconds: q.range.bucketSeconds);
      return HistoryResult(dayStart, end, b, isToday ? 'Today so far' : 'Whole day');
    case HistoryRange.hour:
      if (isToday) {
        final from = now.subtract(const Duration(hours: 1));
        final b = await repo.buckets(device, from: from, to: now, bucketSeconds: 60);
        return HistoryResult(from, now, b, 'Last hour');
      }
      // Past day: show its busiest hour.
      final coarse = await repo.buckets(device, from: dayStart, to: dayEnd, bucketSeconds: 3600);
      if (coarse.isEmpty) {
        return HistoryResult(dayStart, dayStart.add(const Duration(hours: 1)), const [], 'No data that day');
      }
      final busiest = coarse.reduce((a, b) => b.n > a.n ? b : a).bucket;
      final to = busiest.add(const Duration(hours: 1));
      final b = await repo.buckets(device, from: busiest, to: to, bucketSeconds: 60);
      return HistoryResult(busiest, to, b, 'Busiest hour that day');
  }
});

// ---------------------------------------------------------------------------
// Insights
// ---------------------------------------------------------------------------

enum InsightWindow { min15, hour, today }

extension InsightWindowInfo on InsightWindow {
  String get label => switch (this) {
        InsightWindow.min15 => '15 min',
        InsightWindow.hour => '1 hour',
        InsightWindow.today => 'Today',
      };
  String get phrase => switch (this) {
        InsightWindow.min15 => 'last 15 minutes',
        InsightWindow.hour => 'last hour',
        InsightWindow.today => 'today',
      };
}

class InsightData {
  final InsightWindow window;
  final GaitMetrics metrics;
  final List<ScreeningFlag> flags;
  final OverallStatus status;
  final bool capped;
  const InsightData(this.window, this.metrics, this.flags, this.status, {this.capped = false});
}

const insightRowLimit = 18000; // about one hour at 5 rows/s

final insightWindowProvider = NotifierProvider<InsightWindowNotifier, InsightWindow>(InsightWindowNotifier.new);

class InsightWindowNotifier extends Notifier<InsightWindow> {
  @override
  InsightWindow build() => InsightWindow.min15;
  void set(InsightWindow w) => state = w;
}

final insightsProvider = FutureProvider.family<InsightData, InsightWindow>((ref, w) async {
  final repo = ref.watch(sensorRepositoryProvider);
  final now = ref.watch(clockProvider)();
  final from = switch (w) {
    InsightWindow.min15 => now.subtract(const Duration(minutes: 15)),
    InsightWindow.hour => now.subtract(const Duration(hours: 1)),
    InsightWindow.today => _startOfDay(now),
  };
  final rows = await repo.readings(ref.watch(activeDeviceProvider), from: from, to: now, limit: insightRowLimit);
  final m = computeMetrics(rows);
  final f = computeFlags(m);
  return InsightData(w, m, f, overallStatus(m, f), capped: rows.length >= insightRowLimit);
});

/// AI advice for the current insight window. Null until requested.
class AdviceController extends AsyncNotifier<AiAdvice?> {
  @override
  Future<AiAdvice?> build() async {
    // Reset when the window or data source changes.
    ref.watch(insightWindowProvider);
    ref.watch(sensorRepositoryProvider);
    return null;
  }

  Future<void> request(InsightData data) async {
    state = const AsyncLoading();
    final ai = ref.read(aiRepositoryProvider);
    final next = await AsyncValue.guard(() => ai.recommend(
          window: data.window.phrase,
          metrics: data.metrics,
          flags: data.flags,
        ));
    if (ref.mounted) state = next;
  }
}

final adviceProvider = AsyncNotifierProvider<AdviceController, AiAdvice?>(AdviceController.new);
