// Generates the demo replay recordings in assets/demo/.
// Run from the app folder:  dart run tool/gen_demo.dart
import 'dart:convert';
import 'dart:io';

import 'package:osteocare_app/analysis/calibration.dart';
import 'package:osteocare_app/analysis/models.dart';
import 'package:osteocare_app/analysis/synthetic.dart';

void main() {
  final dir = Directory('assets/demo')..createSync(recursive: true);

  // One simulated board, so one calibration fits every demo recording.
  final calSim = GaitSimulator(seed: 100);
  final w = calSim.calibrationWindows();
  final b = CalibrationBuilder('demo')
    ..submit(CalibrationStep.footLifted, w.footLifted)
    ..submit(CalibrationStep.standOnFoot, w.standOnFoot)
    ..submit(CalibrationStep.stayStill, w.stayStill)
    ..submit(CalibrationStep.standStraight, w.standStraight);
  File('${dir.path}/demo_calibration.json').writeAsStringSync(
    const JsonEncoder.withIndent('  ').convert(b.build().toJson()),
  );

  void write(String name, GaitProfile g, int seed, int strides) {
    final rec = GaitSimulator(seed: seed).session(
      g,
      strides: strides,
      standBefore: 5,
      standAfter: 6,
    );
    final sb = StringBuffer('${SensorSample.csvHeader}\n');
    for (final s in rec.samples) {
      sb.writeln(
        s.toRow().map((v) => v is int ? '$v' : (v as double).toStringAsFixed(3)).join(','),
      );
    }
    File('${dir.path}/$name.csv').writeAsStringSync(sb.toString());
    stdout.writeln('$name.csv: ${rec.samples.length} samples');
  }

  write('demo_normal_walk', GaitProfile.normal, 21, 50);
  write('demo_stiff_knee_walk', GaitProfile.stiffKnee, 22, 45);
}
