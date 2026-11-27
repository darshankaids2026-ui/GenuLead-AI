/// Data-quality tracking: packet loss, real sample rate, ADC saturation.
library;

import 'constants.dart';
import 'models.dart';

enum QualityLevel { good, fair, poor, noData }

class DataQuality {
  final double sampleHz;
  final double packetLossPct;
  final double saturationPct;
  final int droppedSamples;
  final bool thighOk;
  final bool shankOk;
  final QualityLevel level;
  final List<String> issues;

  const DataQuality({
    required this.sampleHz,
    required this.packetLossPct,
    required this.saturationPct,
    required this.droppedSamples,
    required this.thighOk,
    required this.shankOk,
    required this.level,
    required this.issues,
  });

  static const empty = DataQuality(
    sampleHz: 0,
    packetLossPct: 0,
    saturationPct: 0,
    droppedSamples: 0,
    thighOk: false,
    shankOk: false,
    level: QualityLevel.noData,
    issues: ['Waiting for sensor data'],
  );
}

/// Keeps statistics over the last [windowBatches] batches.
class QualityTracker {
  final int windowBatches;
  final List<SensorBatch> _recent = [];
  int? _firstSeq;
  int? _lastSeq;
  int _received = 0;
  int _dropped = 0;

  QualityTracker({this.windowBatches = 10});

  void add(SensorBatch b) {
    _firstSeq ??= b.seq;
    // Device restarted (seq went backwards): start counting again.
    if (_lastSeq != null && b.seq < _lastSeq!) {
      _firstSeq = b.seq;
      _received = 0;
    }
    _lastSeq = b.seq;
    _received++;
    _dropped += b.dropped;
    _recent.add(b);
    if (_recent.length > windowBatches) _recent.removeAt(0);
  }

  DataQuality get current {
    if (_recent.isEmpty) return DataQuality.empty;
    final expected = _lastSeq! - _firstSeq! + 1;
    final loss = expected <= 0 ? 0.0 : (1 - _received / expected) * 100;

    var n = 0, sat = 0;
    for (final b in _recent) {
      n += b.samples.length;
      sat += b.fsrSat.fold(0, (a, c) => a > c ? a : c);
    }
    final first = _recent.first.samples.first.tMs;
    final last = _recent.last.samples.last.tMs;
    final hz = last > first ? (n - 1) / ((last - first) / 1000) : 0.0;
    final satPct = n == 0 ? 0.0 : sat / n * 100;
    final b = _recent.last;

    final issues = <String>[];
    var level = QualityLevel.good;
    void worse(QualityLevel l) {
      if (l.index > level.index) level = l;
    }

    if (loss > kPacketLossWarnPct * 3) {
      issues.add('${loss.toStringAsFixed(0)}% of uploads lost');
      worse(QualityLevel.poor);
    } else if (loss > kPacketLossWarnPct) {
      issues.add('Some uploads lost (${loss.toStringAsFixed(1)}%)');
      worse(QualityLevel.fair);
    }
    if (hz < kSampleHz * kSampleRateWarnRatio) {
      issues.add('Sample rate low (${hz.toStringAsFixed(0)} Hz)');
      worse(QualityLevel.fair);
    }
    if (satPct > kSaturationWarnPct) {
      issues.add('Pressure sensor maxed out ${satPct.toStringAsFixed(0)}% of the time');
      worse(QualityLevel.fair);
    }
    if (!b.thighOk) {
      issues.add('Thigh sensor not responding: knee angle is an estimate');
      worse(QualityLevel.fair);
    }
    if (!b.shankOk) {
      issues.add('Shank sensor not responding');
      worse(QualityLevel.poor);
    }
    return DataQuality(
      sampleHz: hz,
      packetLossPct: loss < 0 ? 0 : loss,
      saturationPct: satPct,
      droppedSamples: _dropped,
      thighOk: b.thighOk,
      shankOk: b.shankOk,
      level: level,
      issues: issues,
    );
  }
}
