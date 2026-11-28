import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osteocare_ai/core/theme.dart';
import 'package:osteocare_ai/data/ai_repository.dart';
import 'package:osteocare_ai/data/sensor_repository.dart';
import 'package:osteocare_ai/state/providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A fixed "now" during walking hours, so demo data is stable.
final fixedNow = DateTime(2026, 11, 26, 18, 30); // a Thursday

bool _fontsLoaded = false;

/// Loads the bundled fonts so text sizes (and overflow checks) are realistic.
Future<void> loadFonts() async {
  if (_fontsLoaded) return;
  _fontsLoaded = true;
  for (final (family, files) in [
    ('Manrope', ['Manrope-400', 'Manrope-500', 'Manrope-600', 'Manrope-700']),
    ('Newsreader', ['Newsreader-400', 'Newsreader-500', 'Newsreader-600']),
  ]) {
    final loader = FontLoader(family);
    for (final f in files) {
      loader.addFont(rootBundle.load('assets/fonts/$f.ttf'));
    }
    await loader.load();
  }
}

/// Pumps [child] on a 360 x 800 phone with mock data.
Future<void> pumpScreen(
  WidgetTester tester,
  Widget child, {
  SensorRepository? repo,
  AiRepository ai = const OfflineAiRepository(delay: Duration.zero),
}) async {
  await tester.runAsync(loadFonts);
  tester.view.physicalSize = const Size(360 * 3, 800 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);

  SharedPreferences.setMockInitialValues({
    'name': 'Asha Raman',
    'device_id': 'esp32-leg-01',
    'demo_mode': true,
    'onboarded': true,
  });
  final prefs = await SharedPreferences.getInstance();
  DateTime clock() => fixedNow;

  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
        prefsProvider.overrideWithValue(prefs),
        clockProvider.overrideWithValue(clock),
        sensorRepositoryProvider.overrideWithValue(repo ?? MockSensorRepository(now: clock)),
        aiRepositoryProvider.overrideWithValue(ai),
      ],
      child: MaterialApp(theme: buildTheme(), home: child),
    ),
  );
  // Let futures resolve and a few replay ticks run.
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 250));
  }
}

/// Disposes the scope so timers (live replay) are cancelled.
Future<void> unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 3));
}
