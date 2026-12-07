import 'package:flutter_test/flutter_test.dart';
import 'package:tomatolog/controllers/app_controller.dart';
import 'package:tomatolog/models/time_log.dart';
import 'package:tomatolog/services/app_storage.dart';
import 'package:tomatolog/ui/ui_helpers.dart';

TimeLog _log({
  required DateTime startedAt,
  required DateTime endedAt,
  required int actualSeconds,
}) => TimeLog(
  id: 'split-log',
  categoryId: 'work',
  startedAt: startedAt,
  endedAt: endedAt,
  plannedSeconds: actualSeconds,
  actualSeconds: actualSeconds,
  status: LogStatus.completed,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final beforeMidnight = DateTime(2026, 3, 10, 23, 50);
  final afterMidnight = DateTime(2026, 3, 11, 0, 20);

  test('a session crossing midnight splits its seconds by wall clock', () {
    final log = _log(
      startedAt: beforeMidnight,
      endedAt: afterMidnight,
      actualSeconds: 1800,
    );

    expect(log.secondsOnDay(DateTime(2026, 3, 10)), 600);
    expect(log.secondsOnDay(DateTime(2026, 3, 11)), 1200);
    expect(log.secondsOnDay(DateTime(2026, 3, 12)), 0);
    expect(log.spannedDays, [DateTime(2026, 3, 10), DateTime(2026, 3, 11)]);
  });

  test('paused time is spread proportionally and never invented', () {
    final log = _log(
      startedAt: beforeMidnight,
      endedAt: afterMidnight,
      actualSeconds: 1200,
    );

    expect(log.secondsOnDay(DateTime(2026, 3, 10)), 400);
    expect(log.secondsOnDay(DateTime(2026, 3, 11)), 800);
  });

  test('a session inside one day is untouched', () {
    final log = _log(
      startedAt: DateTime(2026, 3, 11, 10),
      endedAt: DateTime(2026, 3, 11, 11),
      actualSeconds: 3600,
    );

    expect(log.secondsOnDay(DateTime(2026, 3, 11)), 3600);
    expect(log.secondsOnDay(DateTime(2026, 3, 10)), 0);
    expect(log.spannedDays, [DateTime(2026, 3, 11)]);
  });

  test('controller day totals and today card respect the split', () async {
    final storage = MemoryAppStorage();
    final controller = AppController(storage);
    await controller.load();
    addTearDown(controller.dispose);

    final data = await controller.exportPortableData();
    final logs = (data['logs'] as List<Object?>).toList()
      ..add(
        _log(
          startedAt: beforeMidnight,
          endedAt: afterMidnight,
          actualSeconds: 1800,
        ).toJson(),
      );
    data['logs'] = logs;
    await controller.importPortableData(data);

    expect(controller.logs.single.actualSeconds, 1800);
    expect(controller.focusSecondsOn(DateTime(2026, 3, 10)), 600);
    expect(controller.focusSecondsOn(DateTime(2026, 3, 11)), 1200);

    final totals = dailyFocusTotals(controller.logs, DateTime(2026, 3, 11));
    expect(totals.logCount, 1);
    expect(totals.secondsByCategory['work'], 1200);
  });
}
