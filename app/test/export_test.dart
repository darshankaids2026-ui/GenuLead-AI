import 'package:flutter_test/flutter_test.dart';
import 'package:osteocare_app/analysis/session_analysis.dart';
import 'package:osteocare_app/analysis/synthetic.dart';
import 'package:osteocare_app/data/ai_service.dart';
import 'package:osteocare_app/data/export.dart';
import 'package:osteocare_app/data/session_models.dart';

import 'analysis/p1_session_test.dart' show analyse;

void main() {
  late SessionRecord r;
  setUpAll(() {
    final a = analyse(GaitProfile.stiffKnee, seed: 9);
    r = SessionRecord(
      id: newUuid(),
      type: SessionType.walk,
      startedAt: DateTime(2026, 11, 27, 9),
      endedAt: DateTime(2026, 11, 27, 9, 1),
      deviceId: 'demo',
      isDemo: true,
      metrics: a.toJson(),
      flags: a.flags,
      score: a.score?.total,
    );
  });

  test('record JSON round-trip keeps flags and curves', () {
    final back = SessionRecord.fromJson(r.toJson());
    expect(back.flags.map((f) => f.code), r.flags.map((f) => f.code));
    expect(back.curves!.kneeMean.length, 101);
    expect(back.score, r.score);
  });

  test('metrics CSV flattens nested values', () {
    final csv = metricsCsv(r);
    expect(csv, contains('knee.peak_swing_flexion_deg,'));
    expect(csv, contains('pressure.load_share_pct[0],'));
    expect(csv, contains('flag.stiff_knee,'));
    expect(csv, contains('cycle_pct,knee_mean'));
  });

  test('PDF report builds', () async {
    final bytes = await buildPdf(r, patientName: 'Test Patient');
    expect(bytes.length, greaterThan(5000));
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
  });

  test('offline advice recommends a doctor when flags persist', () {
    final a = AiService.offlineAdvice(r.flags, {'stiff_knee': 4});
    expect(a.seeDoctor, isTrue);
    expect(a.exercises.first.name, 'Heel slides');
    expect(a.fromAi, isFalse);
    final calm = AiService.offlineAdvice(const <GaitFlag>[], const {});
    expect(calm.seeDoctor, isFalse);
  });

  test('AI v2 JSON parses into cards', () {
    final a = AiAdvice.fromJson({
      'summary': 's',
      'concerns': ['c1'],
      'exercises': [
        {'name': 'Sit-to-stand', 'how': 'h', 'dose': '2 x 10'},
      ],
      'lifestyle_tips': ['l'],
      'footwear_tips': [],
      'see_doctor': true,
      'reason': 'r',
    }, fromAi: true);
    expect(a.exercises.single.dose, '2 x 10');
    expect(a.seeDoctor, isTrue);
  });
}
