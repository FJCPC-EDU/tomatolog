import 'package:flutter_test/flutter_test.dart';
import 'package:tomatolog/controllers/app_controller.dart';
import 'package:tomatolog/services/app_storage.dart';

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

  test('goal minutes clamp to the range the sliders offer', () {
    controller.setDailyGoalMinutes(1);
    expect(controller.dailyGoalMinutes, AppController.dailyGoalMinMinutes);
    controller.setDailyGoalMinutes(100000);
    expect(controller.dailyGoalMinutes, AppController.dailyGoalMaxMinutes);
    controller.setWeeklyGoalMinutes(1);
    expect(controller.weeklyGoalMinutes, AppController.weeklyGoalMinMinutes);
    controller.setWeeklyGoalMinutes(100000);
    expect(controller.weeklyGoalMinutes, AppController.weeklyGoalMaxMinutes);
  });
}
