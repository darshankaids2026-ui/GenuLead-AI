import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import '../analysis/reference_ranges.dart';
import 'session_models.dart';
import 'session_repository.dart';

/// Flattens nested metrics into "a.b.c,value" rows.
String metricsCsv(SessionRecord r) {
  final rows = <String>['metric,value'];
  void walk(String prefix, dynamic v) {
    if (v is Map) {
      for (final e in v.entries) {
        if (e.key == 'curves') continue;
        walk(prefix.isEmpty ? '${e.key}' : '$prefix.${e.key}', e.value);
      }
    } else if (v is List && v.every((x) => x is num || x == null)) {
      for (var i = 0; i < v.length; i++) {
        walk('$prefix[$i]', v[i]);
      }
    } else {
      rows.add('$prefix,${v ?? ''}');
    }
  }

  walk('', {
    'session_id': r.id,
    'type': r.type.db,
    'started_at': r.startedAt.toIso8601String(),
    'ended_at': r.endedAt.toIso8601String(),
    'device_id': r.deviceId,
    ...r.metrics,
  });
  for (final f in r.flags) {
    rows.add('flag.${f.code},"${f.clinicalText.replaceAll('"', "'")}"');
  }
  final c = r.curves;
  if (c != null) {
    rows.add('');
    rows.add('cycle_pct,knee_mean,knee_sd,heel_mean,ball_mean,toe_mean');
    for (var i = 0; i < c.kneeMean.length; i++) {
      rows.add('$i,${c.kneeMean[i]},${c.kneeSd[i]},${c.zoneMean[0][i]},${c.zoneMean[1][i]},${c.zoneMean[2][i]}');
    }
  }
  return rows.join('\n');
}

Future<void> shareCsv(SessionRecord r, SessionRepository repo) async {
  if (kIsWeb) {
    final raw = await repo.rawCsv(r.id);
    final files = [
      XFile.fromData(utf8.encode(metricsCsv(r)), mimeType: 'text/csv', name: 'osteocare_${r.id.substring(0, 8)}_metrics.csv'),
      if (raw != null)
        XFile.fromData(utf8.encode(raw), mimeType: 'text/csv', name: 'osteocare_${r.id.substring(0, 8)}_raw.csv'),
    ];
    await SharePlus.instance.share(ShareParams(files: files));
    return;
  }
  final tmp = await getTemporaryDirectory();
  final metrics = File('${tmp.path}/osteocare_${r.id.substring(0, 8)}_metrics.csv');
  await metrics.writeAsString(metricsCsv(r));
  final files = [XFile(metrics.path, mimeType: 'text/csv')];
  final raw = await repo.rawCsvFile(r.id);
  if (await raw.exists()) {
    final out = File('${tmp.path}/osteocare_${r.id.substring(0, 8)}_raw.csv');
    await raw.copy(out.path);
    files.add(XFile(out.path, mimeType: 'text/csv'));
  }
  await SharePlus.instance.share(ShareParams(files: files, subject: 'OsteoCare session ${r.id.substring(0, 8)}'));
}

Future<void> sharePdf(SessionRecord r, {required String patientName, String? patientInfo}) async {
  final bytes = await buildPdf(r, patientName: patientName, patientInfo: patientInfo);
  await Printing.sharePdf(bytes: bytes, filename: 'osteocare_report_${r.id.substring(0, 8)}.pdf');
}

Future<Uint8List> buildPdf(SessionRecord r, {required String patientName, String? patientInfo}) async {
  final doc = pw.Document(title: 'OsteoCare gait report');
  const ink = PdfColor.fromInt(0xFF16130F);
  const soft = PdfColor.fromInt(0xFF5E5444);
  const line = PdfColor.fromInt(0xFFD9CCB4);
  const bad = PdfColor.fromInt(0xFFB0502F);
  final m = r.metrics;
  String d(DateTime t) =>
      '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')} '
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  pw.Widget table(String title, List<MetricDef> defs) {
    final rows = defs.where((x) => x.valueIn(m) != null).toList();
    if (rows.isEmpty) return pw.SizedBox();
    return pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      pw.SizedBox(height: 10),
      pw.Text(title, style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold, color: ink)),
      pw.SizedBox(height: 4),
      pw.TableHelper.fromTextArray(
        headers: ['Metric', 'Value', 'Reference', ''],
        headerStyle: pw.TextStyle(fontSize: 8, color: soft, fontWeight: pw.FontWeight.bold),
        cellStyle: const pw.TextStyle(fontSize: 9),
        border: const pw.TableBorder(horizontalInside: pw.BorderSide(color: line, width: 0.4)),
        headerDecoration: const pw.BoxDecoration(),
        cellAlignments: {1: pw.Alignment.centerRight, 2: pw.Alignment.centerRight},
        data: [
          for (final x in rows)
            [
              '${x.label}${x.estimate ? ' (est.)' : ''}',
              '${x.format(x.valueIn(m))} ${x.unit}',
              x.rangeText,
              x.inRange(x.valueIn(m)) == false ? 'OUT' : '',
            ],
        ],
        cellDecoration: (i, data, row) => const pw.BoxDecoration(),
      ),
    ]);
  }

  pw.Widget curveChart() {
    final c = r.curves;
    if (c == null) return pw.SizedBox();
    final maxY = (c.kneeMean.reduce((a, b) => a > b ? a : b) / 10).ceil() * 10 + 10.0;
    return pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      pw.SizedBox(height: 12),
      pw.Text('Knee flexion over the gait cycle (mean ± SD, ${c.strides} strides)',
          style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold, color: ink)),
      pw.SizedBox(height: 6),
      pw.SizedBox(
        height: 150,
        child: pw.Chart(
          grid: pw.CartesianGrid(
            xAxis: pw.FixedAxis([0, 20, 40, 60, 80, 100], textStyle: const pw.TextStyle(fontSize: 7)),
            yAxis: pw.FixedAxis(
              [for (var v = 0.0; v <= maxY; v += 20) v],
              textStyle: const pw.TextStyle(fontSize: 7),
              divisions: true,
              divisionsColor: line,
            ),
          ),
          datasets: [
            for (final (vals, col, w) in [
              ([for (var i = 0; i < c.kneeMean.length; i++) c.kneeMean[i] + c.kneeSd[i]], line, 0.8),
              ([for (var i = 0; i < c.kneeMean.length; i++) c.kneeMean[i] - c.kneeSd[i]], line, 0.8),
              (c.kneeMean, ink, 1.6),
            ])
              pw.LineDataSet(
                drawPoints: false,
                isCurved: true,
                lineWidth: w,
                color: col,
                data: [
                  for (var i = 0; i < vals.length; i += 2)
                    pw.PointChartValue(i.toDouble(), vals[i].clamp(0, maxY).toDouble()),
                ],
              ),
          ],
        ),
      ),
      pw.Text('% of gait cycle (0 = heel strike)', style: const pw.TextStyle(fontSize: 7, color: soft)),
    ]);
  }

  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(36),
      build: (ctx) => [
        pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
          pw.Text('OsteoCare AI · Gait screening report',
              style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold, color: ink)),
          pw.Text(d(r.startedAt), style: const pw.TextStyle(fontSize: 9, color: soft)),
        ]),
        pw.SizedBox(height: 4),
        pw.Divider(color: line),
        pw.Text('Patient: $patientName${patientInfo == null || patientInfo.isEmpty ? '' : ' · $patientInfo'}',
            style: const pw.TextStyle(fontSize: 10)),
        pw.Text(
          'Session: ${r.type.title} · ${r.duration.inMinutes} min ${r.duration.inSeconds % 60} s · device ${r.deviceId}'
          '${r.isDemo ? ' · DEMO DATA' : ''}',
          style: const pw.TextStyle(fontSize: 10),
        ),
        if (r.score != null)
          pw.Text('Gait quality score: ${r.score!.round()} / 100',
              style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
        if (r.test != null)
          pw.Text('Test result: ${r.test!['summary'] ?? jsonEncode(r.test)}', style: const pw.TextStyle(fontSize: 10)),
        if ((m['knee'] as Map?)?['is_estimate'] == true)
          pw.Text('Note: thigh sensor unavailable; knee angles are shank-only estimates.',
              style: const pw.TextStyle(fontSize: 9, color: bad)),
        for (final g in metricGroups.entries) table(g.key, g.value),
        curveChart(),
        pw.SizedBox(height: 12),
        pw.Text('Screening flags', style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold, color: ink)),
        if (r.flags.isEmpty) pw.Text('None.', style: const pw.TextStyle(fontSize: 9)),
        for (final f in r.flags)
          pw.Bullet(text: '[${f.severity.name}] ${f.clinicalText}', style: const pw.TextStyle(fontSize: 9)),
        pw.SizedBox(height: 16),
        pw.Text(
          'Pressure values are relative (% of a calibrated body-weight reference from three insole sensors). '
          'Stride length and speed are model estimates. This report comes from a student screening prototype; '
          'it is not a diagnosis and must be interpreted by a qualified clinician.',
          style: const pw.TextStyle(fontSize: 8, color: soft),
        ),
      ],
    ),
  );
  return doc.save();
}
