import 'package:flutter_test/flutter_test.dart';
import 'package:tomatolog/controllers/app_controller.dart';
import 'package:tomatolog/services/app_storage.dart';
import 'package:tomatolog/services/white_noise.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MemoryAppStorage storage;
  late AppController controller;

  setUp(() async {
    storage = MemoryAppStorage();
    controller = AppController(storage);
    await controller.load();
  });

  tearDown(() => controller.dispose());

  test('deleted logs move to trash and can be restored', () {
    controller.addManualLog(categoryId: 'work', minutes: 30);
    final log = controller.logs.first;

    controller.deleteLog(log.id);
    expect(controller.logs, isEmpty);
    expect(controller.trashedLogs.single.id, log.id);

    controller.restoreLog(log.id);
    expect(controller.trashedLogs, isEmpty);
    expect(controller.logs.single.id, log.id);

    controller.deleteLog(log.id);
    controller.purgeTrashedLog(log.id);
    expect(controller.trashedLogs, isEmpty);
    expect(controller.logs, isEmpty);
  });

  test('week totals split this week from last week', () {
    final now = DateTime.now();
    controller.addManualLog(categoryId: 'work', minutes: 60);
    expect(controller.weekFocusSeconds, greaterThanOrEqualTo(3600));
    expect(controller.todayFocusSeconds, controller.focusSecondsOn(now));
    expect(controller.focusSecondsInWeek(now), controller.weekFocusSeconds);
    // A week earlier is a different bucket.
    expect(
      controller.weekFocusSeconds,
      greaterThan(controller.lastWeekFocusSeconds),
    );
  });

  test('goal minutes clamp to a sane range', () {
    controller.setDailyGoalMinutes(1);
    expect(controller.dailyGoalMinutes, 5);
    controller.setDailyGoalMinutes(100000);
    expect(controller.dailyGoalMinutes, AppController.maxMinutes);
    controller.setWeeklyGoalMinutes(1);
    expect(controller.weeklyGoalMinutes, 5);
  });

  test('white noise wav has a valid riff header', () {
    final bytes = whiteNoiseWav(seconds: 1);
    expect(String.fromCharCodes(bytes.sublist(0, 4)), 'RIFF');
    expect(String.fromCharCodes(bytes.sublist(8, 12)), 'WAVE');
    expect(bytes.length, greaterThan(20000));
  });
}
