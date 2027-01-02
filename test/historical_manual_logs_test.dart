import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tomatolog/controllers/app_controller.dart';
import 'package:tomatolog/models/time_log.dart';
import 'package:tomatolog/screens/insights_screen.dart';
import 'package:tomatolog/services/app_storage.dart';
import 'package:tomatolog/services/sync_backup_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppController controller;

  setUp(() async {
    controller = AppController(MemoryAppStorage());
    await controller.load();
  });
  tearDown(() => controller.dispose());

  test(
    'default end remains now and UTC history is inserted in start order',
    () {
      final now = DateTime(2027, 1, 3, 12);
      runZoned(() {
        expect(
          controller.addManualLog(categoryId: 'work', minutes: 25),
          isTrue,
        );
        expect(controller.logs.single.endedAt, now);
        expect(
          controller.addManualLog(
            categoryId: 'work',
            minutes: 30,
            endedAt: DateTime(2024, 5, 8, 10).toUtc(),
            note: '  昨天的工作  ',
          ),
          isTrue,
        );
      }, zoneValues: {#tomatologNow: now});
      final historical = controller.logs.last;
      expect(controller.logs.first.endedAt, now);
      expect(historical.startedAt, DateTime(2024, 5, 8, 9, 30));
      expect(historical.endedAt, DateTime(2024, 5, 8, 10));
      expect(historical.status, LogStatus.manuallyAdded);
      expect(historical.actualSeconds, 1800);
      expect(historical.plannedSeconds, 1800);
      expect(historical.note, '昨天的工作');
    },
  );

  test('historical midnight shares update plans, deletion and restoration', () {
    final first = DateTime(2024, 5, 8);
    final second = DateTime(2024, 5, 9);
    controller.addPlan(
      startDate: first,
      endDate: second,
      categoryId: 'work',
      plannedMinutes: 10,
    );
    expect(
      controller.addManualLog(
        categoryId: 'work',
        minutes: 30,
        endedAt: DateTime(2024, 5, 9, 0, 10),
      ),
      isTrue,
    );
    final log = controller.logs.single;
    expect(controller.focusSecondsOn(first), 1200);
    expect(controller.focusSecondsOn(second), 600);
    expect(controller.plans.single.isCompletedOn(first), isTrue);
    expect(controller.plans.single.isCompletedOn(second), isTrue);
    final calendar = insightsDailyCategorySeconds(controller.logs);
    expect(calendar[first]!.single, (categoryId: 'work', seconds: 1200));
    expect(calendar[second]!.single, (categoryId: 'work', seconds: 600));

    controller.deleteLog(log.id);
    expect(controller.plans.single.completedDates, isEmpty);
    expect(controller.focusSecondsOn(first), 0);
    controller.restoreLog(log.id);
    expect(controller.logs.single.id, log.id);
    expect(controller.plans.single.isCompletedOn(first), isTrue);
    expect(controller.plans.single.isCompletedOn(second), isTrue);
  });

  test('end at midnight and a 24 hour duration retain the exact day', () {
    final day = DateTime(2024, 5, 8);
    expect(
      controller.addManualLog(
        categoryId: 'work',
        minutes: 1440,
        endedAt: DateTime(2024, 5, 9),
      ),
      isTrue,
    );
    expect(controller.logs.single.spannedDays, [day]);
    expect(controller.focusSecondsOn(day), 86400);
    expect(controller.focusSecondsOn(DateTime(2024, 5, 9)), 0);
  });

  test(
    'invalid duration, future time and unavailable categories do not write',
    () async {
      final before = await controller.exportPortableData();
      var changes = 0;
      controller.addListener(() => changes++);
      for (final minutes in [-1, 0, 1441]) {
        expect(
          controller.addManualLog(categoryId: 'work', minutes: minutes),
          isFalse,
        );
      }
      expect(
        controller.addManualLog(
          categoryId: 'work',
          minutes: 25,
          endedAt: DateTime.now().add(const Duration(days: 1)),
        ),
        isFalse,
      );
      expect(
        controller.addManualLog(categoryId: 'missing', minutes: 25),
        isFalse,
      );
      expect(changes, 0);
      expect(await controller.exportPortableData(), before);
      controller.setCategoryArchived(controller.categoryById('work')!, true);
      expect(controller.addManualLog(categoryId: 'work', minutes: 25), isFalse);
      expect(controller.logs, isEmpty);
    },
  );

  test(
    'history survives local reload and the existing backup format',
    () async {
      final storage = MemoryAppStorage();
      final original = AppController(storage);
      await original.load();
      addTearDown(original.dispose);
      final end = DateTime(2024, 5, 8, 10);
      original.addManualLog(
        categoryId: 'study',
        minutes: 60,
        endedAt: end,
        note: '历史学习',
      );
      final portable = await original.exportPortableData();
      final reloaded = AppController(storage);
      await reloaded.load();
      addTearDown(reloaded.dispose);
      expect(reloaded.logs.single.toJson(), original.logs.single.toJson());

      final backup = BackupSnapshot.decode(
        BackupSnapshot(createdAt: DateTime.now(), data: portable).encode(),
      );
      await controller.importPortableData(backup.data);
      expect(controller.logs.single.toJson(), original.logs.single.toJson());
      expect(controller.focusSecondsOn(end), 3600);
    },
  );

  test(
    'reloaded trash IDs remain reserved when the clock repeats',
    () => runZoned(() async {
      final storage = MemoryAppStorage();
      final original = AppController(storage);
      await original.load();
      original.addManualLog(categoryId: 'work', minutes: 25);
      final id = original.logs.single.id;
      original.deleteLog(id);
      await original.exportPortableData();
      original.dispose();

      final reloaded = AppController(storage);
      await reloaded.load();
      addTearDown(reloaded.dispose);
      reloaded.addManualLog(categoryId: 'work', minutes: 10);
      expect(reloaded.logs.single.id, isNot(id));
      reloaded.restoreLog(id);
      expect(reloaded.logs, hasLength(2));
      expect(reloaded.trashedLogs, isEmpty);
    }, zoneValues: {#tomatologNow: DateTime(2027, 1, 3, 12)}),
  );

  test('trash loading drops duplicate and missing-category records', () async {
    controller.addManualLog(categoryId: 'work', minutes: 25);
    final data = await controller.exportPortableData();
    final log = controller.logs.single.toJson();
    data['trash'] = [
      log,
      {...log, 'id': 'trash-valid'},
      {...log, 'id': 'trash-valid'},
      {...log, 'id': 'missing-category', 'categoryId': 'missing'},
    ];
    final reloaded = AppController(MemoryAppStorage()..value = data);
    await reloaded.load();
    addTearDown(reloaded.dispose);
    expect(reloaded.logs, hasLength(1));
    expect(reloaded.trashedLogs.single.id, 'trash-valid');
  });
}
