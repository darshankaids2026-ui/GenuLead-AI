import 'package:flutter_test/flutter_test.dart';
import 'package:osteocare_ai/data/models.dart';
import 'package:osteocare_ai/data/sensor_repository.dart';
import 'package:osteocare_ai/features/home/home_screen.dart';

import 'helpers.dart';

class _EmptyRepo extends MockSensorRepository {
  _EmptyRepo() : super(now: () => fixedNow);
  @override
  Future<DeviceStatus> deviceStatus(String deviceId) async => DeviceStatus(deviceId, null, const Duration(seconds: 30));
  @override
  Future<List<SensorReading>> readings(String deviceId, {required DateTime from, DateTime? to, int limit = 6000}) async => [];
  @override
  Future<List<ReadingBucket>> buckets(String deviceId, {required DateTime from, required DateTime to, required int bucketSeconds}) async => [];
  @override
  Future<List<DaySteps>> dailySteps(String deviceId, List<DateTime> days) async => [for (final d in days) DaySteps(d, 0)];
  @override
  Stream<List<SensorReading>> liveInserts(String deviceId) => const Stream.empty();
}

void main() {
  testWidgets('Home shows greeting and all four cards with mock data', (tester) async {
    await pumpScreen(tester, const HomeScreen());

    expect(find.text('Hi, Asha!'), findsOneWidget);
    expect(find.text('A quick look\nat your knee health'), findsOneWidget);
    expect(find.text('Online'), findsOneWidget);
    expect(find.text('Demo data'), findsOneWidget);
    expect(find.text('Foot pressure'), findsOneWidget);
    expect(find.text('Heel'), findsOneWidget);
    expect(find.text('Knee angle'), findsOneWidget);
    expect(find.text('estimate (one motion sensor)'), findsOneWidget);
    expect(find.text('Steps today (est.)'), findsOneWidget);
    for (final d in ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun']) {
      expect(find.text(d), findsWidgets);
    }
    await tester.scrollUntilVisible(find.text('Knee range of motion\n7-day trend'), 200);
    expect(find.text('Knee range of motion\n7-day trend'), findsOneWidget);
    expect(tester.takeException(), isNull); // no overflow at 360 px
    await unmount(tester);
  });

  testWidgets('Home shows empty states when the device has no data', (tester) async {
    await pumpScreen(tester, const HomeScreen(), repo: _EmptyRepo());
    expect(find.text('Offline'), findsOneWidget);
    expect(find.text('No readings yet'), findsOneWidget);
    expect(find.text('No steps this week yet'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Trend needs two days of data'), 200);
    expect(find.text('Trend needs two days of data'), findsOneWidget);
    await unmount(tester);
  });
}
