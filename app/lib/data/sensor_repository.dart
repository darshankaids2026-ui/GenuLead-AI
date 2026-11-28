import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../analysis/gait.dart';
import '../core/config.dart';
import 'models.dart';
import 'synthetic.dart';

/// A readable error for the UI.
class DataException implements Exception {
  final String message;
  final bool notConfigured;
  const DataException(this.message, {this.notConfigured = false});
  @override
  String toString() => message;
}

/// Everything the screens need from the sensor data.
abstract class SensorRepository {
  bool get isDemo;

  /// Newest row time for the device.
  Future<DeviceStatus> deviceStatus(String deviceId);

  /// Rows in [from, to), oldest first, capped at [limit] newest rows.
  Future<List<SensorReading>> readings(
    String deviceId, {
    required DateTime from,
    DateTime? to,
    int limit = 6000,
  });

  /// public.readings_buckets().
  Future<List<ReadingBucket>> buckets(
    String deviceId, {
    required DateTime from,
    required DateTime to,
    required int bucketSeconds,
  });

  /// Estimated steps for each local calendar day in [days].
  Future<List<DaySteps>> dailySteps(String deviceId, List<DateTime> days);

  /// New rows as they are inserted (Supabase Realtime). Each event is one
  /// batch of rows (often a single row).
  Stream<List<SensorReading>> liveInserts(String deviceId);
}

/// Used when the build has no Supabase settings and demo mode is off.
class UnconfiguredRepository implements SensorRepository {
  const UnconfiguredRepository();
  static const _e = DataException(
    'This build has no Supabase settings. Turn on demo data in Profile, or rebuild '
    'with --dart-define=SUPABASE_URL and SUPABASE_PUBLISHABLE_KEY.',
    notConfigured: true,
  );
  @override
  bool get isDemo => false;
  @override
  Future<DeviceStatus> deviceStatus(String deviceId) => Future.error(_e);
  @override
  Future<List<SensorReading>> readings(String deviceId,
          {required DateTime from, DateTime? to, int limit = 6000}) =>
      Future.error(_e);
  @override
  Future<List<ReadingBucket>> buckets(String deviceId,
          {required DateTime from, required DateTime to, required int bucketSeconds}) =>
      Future.error(_e);
  @override
  Future<List<DaySteps>> dailySteps(String deviceId, List<DateTime> days) => Future.error(_e);
  @override
  Stream<List<SensorReading>> liveInserts(String deviceId) => Stream.error(_e);
}

/// Reads public.sensor_readings with the publishable key.
class SupabaseSensorRepository implements SensorRepository {
  final SupabaseClient client;
  final DateTime Function() now;
  SupabaseSensorRepository(this.client, {this.now = DateTime.now});

  static const _table = 'sensor_readings';
  static const _page = 1000; // PostgREST default max rows per request

  @override
  bool get isDemo => false;

  Future<T> _guard<T>(Future<T> Function() f) async {
    try {
      return await f().timeout(const Duration(seconds: 20));
    } on TimeoutException {
      throw const DataException('Supabase did not answer in time. Check your internet connection.');
    } on PostgrestException catch (e) {
      throw DataException('Supabase error: ${e.message}');
    } on DataException {
      rethrow;
    } catch (e) {
      throw DataException('Could not reach Supabase ($e).');
    }
  }

  @override
  Future<DeviceStatus> deviceStatus(String deviceId) => _guard(() async {
        final rows = await client
            .from(_table)
            .select('recorded_at')
            .eq('device_id', deviceId)
            .order('recorded_at', ascending: false)
            .limit(1);
        final last = rows.isEmpty
            ? null
            : DateTime.tryParse('${rows.first['recorded_at']}')?.toLocal();
        return DeviceStatus(deviceId, last, AppConfig.onlineWindow);
      });

  @override
  Future<List<SensorReading>> readings(
    String deviceId, {
    required DateTime from,
    DateTime? to,
    int limit = 6000,
  }) =>
      _guard(() async {
        final out = <SensorReading>[];
        var offset = 0;
        while (out.length < limit) {
          var q = client
              .from(_table)
              .select()
              .eq('device_id', deviceId)
              .gte('recorded_at', from.toUtc().toIso8601String());
          if (to != null) q = q.lt('recorded_at', to.toUtc().toIso8601String());
          final n = (limit - out.length).clamp(1, _page);
          final rows = await q
              .order('recorded_at', ascending: false)
              .range(offset, offset + n - 1);
          out.addAll(rows.map(SensorReading.fromJson));
          if (rows.length < n) break;
          offset += rows.length;
        }
        return out.reversed.toList();
      });

  @override
  Future<List<ReadingBucket>> buckets(
    String deviceId, {
    required DateTime from,
    required DateTime to,
    required int bucketSeconds,
  }) =>
      _guard(() async {
        final rows = await client.rpc('readings_buckets', params: {
          'p_device': deviceId,
          'p_from': from.toUtc().toIso8601String(),
          'p_to': to.toUtc().toIso8601String(),
          'p_bucket_seconds': bucketSeconds,
        });
        if (rows is! List) return const <ReadingBucket>[];
        return [for (final r in rows) ReadingBucket.fromJson((r as Map).cast<String, dynamic>())];
      });

  @override
  Future<List<DaySteps>> dailySteps(String deviceId, List<DateTime> days) async {
    if (days.isEmpty) return const [];
    final first = DateTime(days.first.year, days.first.month, days.first.day);
    final last = DateTime(days.last.year, days.last.month, days.last.day).add(const Duration(days: 1));
    // Preferred: the optional SQL helper in supabase/app_setup.sql.
    try {
      final rows = await client.rpc('daily_steps', params: {
        'p_device': deviceId,
        'p_from': first.toUtc().toIso8601String(),
        'p_to': last.toUtc().toIso8601String(),
        'p_utc_offset_minutes': now().timeZoneOffset.inMinutes,
      }).timeout(const Duration(seconds: 20));
      final byDay = <String, int>{};
      if (rows is List) {
        for (final r in rows) {
          final m = (r as Map);
          byDay['${m['day']}'] = (m['steps'] as num?)?.toInt() ?? 0;
        }
      }
      return [
        for (final d in days)
          DaySteps(d, d.isAfter(now()) ? null : (byDay[_ymd(d)] ?? 0)),
      ];
    } on PostgrestException {
      // Helper not installed: count today's steps from raw rows only.
    } on TimeoutException {
      // fall through
    }
    final t = now();
    final today = DateTime(t.year, t.month, t.day);
    final rows = await readings(deviceId, from: today, limit: 20000);
    final steps = estimateSteps(rows);
    return [
      for (final d in days) DaySteps(d, _sameDay(d, today) ? steps : null),
    ];
  }

  @override
  Stream<List<SensorReading>> liveInserts(String deviceId) {
    late final RealtimeChannel channel;
    final ctrl = StreamController<List<SensorReading>>();
    ctrl.onListen = () {
      channel = client
          .channel('sensor_readings:$deviceId')
          .onPostgresChanges(
            event: PostgresChangeEvent.insert,
            schema: 'public',
            table: _table,
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'device_id',
              value: deviceId,
            ),
            callback: (payload) {
              try {
                ctrl.add([SensorReading.fromJson(payload.newRecord)]);
              } catch (_) {/* skip malformed row */}
            },
          )
          .subscribe((status, error) {
        if (status == RealtimeSubscribeStatus.channelError ||
            status == RealtimeSubscribeStatus.timedOut) {
          ctrl.addError(DataException(
              'Live connection problem (${status.name})${error == null ? '' : ': $error'}'));
        }
      });
    };
    ctrl.onCancel = () async {
      await client.removeChannel(channel);
    };
    return ctrl.stream;
  }
}

String _ymd(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

/// Demo data: synthetic walking that looks like the real stream. Batches of
/// 10 rows every 2 s, like the ESP32 in CLOUD_TARGET 0.
class MockSensorRepository implements SensorRepository {
  final DateTime Function() now;
  final SyntheticGait gait;
  final Duration batchEvery;
  MockSensorRepository({
    this.now = DateTime.now,
    this.gait = const SyntheticGait(deviceId: 'demo'),
    this.batchEvery = const Duration(seconds: 2),
  });

  @override
  bool get isDemo => true;

  @override
  Future<DeviceStatus> deviceStatus(String deviceId) async =>
      DeviceStatus(deviceId, now().subtract(const Duration(seconds: 1)), AppConfig.onlineWindow);

  @override
  Future<List<SensorReading>> readings(String deviceId,
      {required DateTime from, DateTime? to, int limit = 6000}) async {
    final t = now();
    final end = (to == null || to.isAfter(t)) ? t : to;
    var start = from;
    final maxSpan = Duration(milliseconds: limit * 200);
    if (end.difference(start) > maxSpan) start = end.subtract(maxSpan);
    return gait.range(start, end);
  }

  @override
  Future<List<ReadingBucket>> buckets(String deviceId,
      {required DateTime from, required DateTime to, required int bucketSeconds}) async {
    final end = to.isAfter(now()) ? now() : to;
    return gait.buckets(from, end, bucketSeconds);
  }

  @override
  Future<List<DaySteps>> dailySteps(String deviceId, List<DateTime> days) async {
    final t = now();
    return [
      for (final d in days)
        DaySteps(d, DateTime(d.year, d.month, d.day).isAfter(t) ? null : gait.stepsFor(d, t)),
    ];
  }

  @override
  Stream<List<SensorReading>> liveInserts(String deviceId) {
    late Timer timer;
    final ctrl = StreamController<List<SensorReading>>();
    var last = now();
    ctrl.onListen = () {
      timer = Timer.periodic(batchEvery, (_) {
        final end = now();
        ctrl.add(gait.range(last, end));
        last = end;
      });
    };
    ctrl.onCancel = () => timer.cancel();
    return ctrl.stream;
  }
}
