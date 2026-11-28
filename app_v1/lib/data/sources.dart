import 'dart:async';

import 'package:flutter/services.dart' show rootBundle;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../analysis/models.dart';

/// Something that delivers ESP32-style batches.
abstract class BatchSource {
  Stream<SensorBatch> get batches;
  Future<void> start();
  Future<void> stop();
  String get label;
  bool get isDemo;
}

/// Plays a recorded CSV through the pipeline in (scaled) real time, looping.
/// CSV columns: SensorSample.csvHeader. Used for demos without hardware.
class ReplaySource implements BatchSource {
  final String assetPath;
  @override
  final String label;
  final double speed;
  final bool thighOk;
  final _ctrl = StreamController<SensorBatch>.broadcast();
  Timer? _timer;
  List<SensorSample>? _samples;
  int _pos = 0;
  int _seq = 0;
  int _loopOffsetMs = 0;

  ReplaySource(
    this.assetPath, {
    required this.label,
    this.speed = 1,
    this.thighOk = true,
  });

  @override
  bool get isDemo => true;

  @override
  Stream<SensorBatch> get batches => _ctrl.stream;

  static List<SensorSample> parseCsv(String text) {
    final out = <SensorSample>[];
    for (final line in text.split('\n')) {
      final l = line.trim();
      if (l.isEmpty || l.startsWith('t_ms') || l.startsWith('#')) continue;
      out.add(SensorSample.fromRow(l.split(',').map(num.parse).toList()));
    }
    return out;
  }

  @override
  Future<void> start() async {
    _samples ??= parseCsv(await rootBundle.loadString(assetPath));
    _timer?.cancel();
    final period = Duration(milliseconds: (1000 / speed).round());
    _emit();
    _timer = Timer.periodic(period, (_) => _emit());
  }

  void _emit() {
    final s = _samples!;
    if (s.isEmpty) return;
    final batch = <SensorSample>[];
    for (var i = 0; i < 50; i++) {
      if (_pos >= s.length) {
        _pos = 0;
        _loopOffsetMs += s.last.tMs + 20;
      }
      final x = s[_pos++];
      batch.add(
        SensorSample(
          tMs: x.tMs + _loopOffsetMs,
          heel: x.heel,
          ball: x.ball,
          toe: x.toe,
          thighAcc: x.thighAcc,
          thighGyro: x.thighGyro,
          shankAcc: x.shankAcc,
          shankGyro: x.shankGyro,
        ),
      );
    }
    _ctrl.add(
      SensorBatch(
        deviceId: 'demo',
        seq: _seq++,
        receivedAt: DateTime.now().toUtc(),
        thighOk: thighOk,
        samples: batch,
      ),
    );
  }

  @override
  Future<void> stop() async {
    _timer?.cancel();
    _timer = null;
  }
}

/// Live ESP32 data: Supabase realtime inserts on `sensor_batches`.
class SupabaseBatchSource implements BatchSource {
  final SupabaseClient client;
  final String deviceId;
  final _ctrl = StreamController<SensorBatch>.broadcast();
  RealtimeChannel? _channel;

  SupabaseBatchSource(this.client, this.deviceId);

  @override
  String get label => 'ESP32 · $deviceId';

  @override
  bool get isDemo => false;

  @override
  Stream<SensorBatch> get batches => _ctrl.stream;

  @override
  Future<void> start() async {
    await stop();
    _channel = client
        .channel('sensor_batches:$deviceId')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'sensor_batches',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'device_id',
            value: deviceId,
          ),
          callback: (payload) {
            try {
              _ctrl.add(SensorBatch.fromJson(payload.newRecord));
            } catch (e) {
              _ctrl.addError(e);
            }
          },
        )
        .subscribe();
  }

  @override
  Future<void> stop() async {
    final c = _channel;
    _channel = null;
    if (c != null) await client.removeChannel(c);
  }
}
