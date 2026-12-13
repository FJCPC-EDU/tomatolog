import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomatolog/controllers/app_controller.dart';
import 'package:tomatolog/models/daily_plan.dart';
import 'package:tomatolog/models/time_log.dart';
import 'package:tomatolog/services/app_platform_service.dart';
import 'package:tomatolog/services/app_storage.dart';

class _FlakyMemoryStorage extends MemoryAppStorage {
  int writes = 0;

  @override
  Future<void> write(Map<String, Object?> data) async {
    if (++writes == 1) throw StateError('first write fails');
    await super.write(data);
  }
}

void _expectPlanCompletionsMatchFocusLogs(
  AppController controller, {
  required DateTime startDate,
  required DateTime endDate,
  required int plannedMinutes,
}) {
  var day = DateTime(startDate.year, startDate.month, startDate.day);
  final lastDay = DateTime(endDate.year, endDate.month, endDate.day);
  while (!day.isAfter(lastDay)) {
    final focusSeconds = controller.logs
        .where((log) => log.kind == LogKind.focus)
        .fold<int>(0, (total, log) => total + log.secondsOnDay(day));
    expect(
      controller.plans.single.isCompletedOn(day),
      focusSeconds >= plannedMinutes * 60,
      reason: 'Plan completion should reflect focus time on $day only.',
    );
    day = DateTime(day.year, day.month, day.day + 1);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('persists later settings after a storage write fails', () async {
    final storage = _FlakyMemoryStorage()..value = {};
    final controller = AppController(storage);
    await controller.load();
    addTearDown(controller.dispose);

    controller.setPlannedMinutes(30);
    await expectLater(controller.exportPortableData(), throwsStateError);
    controller.setPlannedMinutes(45);
    await controller.exportPortableData();

    expect(storage.writes, 2);
    expect(storage.value?['plannedMinutes'], 45);
  });

  test('loads defaults and persists a manual time log', () async {
    final storage = MemoryAppStorage();
    final controller = AppController(storage);
    await controller.load();

    expect(controller.activeCategories.length, 4);
    expect(controller.selectedCategoryId, 'work');

    controller.addCategory(
      name: '写作',
      colorValue: 0xFF123456,
      iconKey: 'creative',
    );
    controller.addManualLog(
      categoryId: controller.categories.last.id,
      minutes: 30,
      note: '完成文章初稿',
    );
    await Future<void>.delayed(Duration.zero);

    expect(controller.logs.single.actualSeconds, 1800);
    expect(controller.logs.single.note, '完成文章初稿');
    expect(storage.value, isNotNull);
    controller.dispose();
  });

  test('can start and discard a timer', () async {
    final controller = AppController(MemoryAppStorage());
    await controller.load();

    controller.startTimer();
    expect(controller.phase, TimerPhase.running);

    controller.stopTimer(saveInterrupted: false);
    expect(controller.phase, TimerPhase.idle);
    expect(controller.logs, isEmpty);
    controller.dispose();
  });

  test('uses standard pomodoro defaults', () async {
    final controller = AppController(MemoryAppStorage());
    await controller.load();

    expect(controller.plannedMinutes, 25);
    expect(controller.intervalMinutes, 5);
    expect(controller.cycleCount, 4);
    expect(controller.longIntervalMinutes, 0);
    expect(controller.groupCount, 1);
    controller.dispose();
  });

  test('persists editable timer presets and rejects invalid values', () async {
    final storage = MemoryAppStorage();
    final controller = AppController(storage);
    await controller.load();

    expect(controller.timerPresets.map((preset) => preset.minutes), [
      15,
      25,
      45,
    ]);
    for (final (index, (name, minutes)) in const [
      ('冲刺', 10),
      ('番茄', 30),
      ('深度', 60),
    ].indexed) {
      controller
        ..selectTimerPreset(index)
        ..renameTimerPreset(index, name)
        ..setPlannedMinutes(minutes);
    }
    await controller.exportPortableData();

    final restored = AppController(storage);
    await restored.load();
    expect(
      restored.timerPresets.map((preset) => '${preset.name}:${preset.minutes}'),
      ['冲刺:10', '番茄:30', '深度:60'],
    );
    restored.renameTimerPreset(0, '');
    expect(restored.timerPresets.first.name, '冲刺');
    controller.dispose();
    restored.dispose();
  });

  test('applies and automatically updates a complete timer preset', () async {
    final storage = MemoryAppStorage();
    final controller = AppController(storage);
    await controller.load();
    controller
      ..selectTimerPreset(0)
      ..renameTimerPreset(0, '冲刺')
      ..setPlannedMinutes(10)
      ..setGroupCount(2)
      ..setCycleCount(3)
      ..setIntervalMinutes(4)
      ..setLongIntervalMinutes(12)
      ..setRecordIntervals(true);
    controller.selectTimerPreset(1);

    controller.selectTimerPreset(0);
    expect(controller.activeTimerPresetIndex, 0);
    expect(controller.plannedMinutes, 10);
    expect(controller.groupCount, 2);
    expect(controller.cycleCount, 3);
    expect(controller.intervalMinutes, 4);
    expect(controller.longIntervalMinutes, 12);
    expect(controller.recordIntervals, isTrue);

    controller
      ..setPlannedMinutes(11)
      ..setCycleCount(2)
      ..setIntervalMinutes(6)
      ..setRecordIntervals(false);
    expect(controller.timerPresets.first.minutes, 11);
    expect(controller.timerPresets.first.cycleCount, 2);
    expect(controller.timerPresets.first.intervalMinutes, 6);
    expect(controller.timerPresets.first.recordIntervals, isFalse);
    await Future<void>.delayed(Duration.zero);

    final restored = AppController(storage);
    await restored.load();
    expect(restored.activeTimerPresetIndex, isNull);
    expect(restored.plannedMinutes, 11);
    expect(restored.timerPresets.first.minutes, 11);
    expect(restored.timerPresets.first.intervalMinutes, 6);
    controller.dispose();
    restored.dispose();
  });

  test(
    'runs configured focus cycles and optionally records intervals',
    () async {
      final controller = AppController(MemoryAppStorage());
      await controller.load();
      controller
        ..setPlannedMinutes(1)
        ..setCycleCount(2)
        ..setIntervalMinutes(1)
        ..setLongIntervalMinutes(1)
        ..startTimer();

      controller.completeCurrentPhaseForTesting();
      expect(controller.phase, TimerPhase.interval);
      expect(controller.currentCycle, 1);
      expect(controller.logs, hasLength(1));

      controller.completeCurrentPhaseForTesting();
      expect(controller.phase, TimerPhase.running);
      expect(controller.currentCycle, 2);
      expect(controller.logs, hasLength(1));

      controller.completeCurrentPhaseForTesting();
      expect(controller.phase, TimerPhase.idle);
      expect(controller.logs, hasLength(2));
      expect(controller.logs.every((log) => log.note == null), isTrue);
      controller.dispose();

      final recorded = AppController(MemoryAppStorage());
      await recorded.load();
      recorded
        ..setPlannedMinutes(1)
        ..setCycleCount(2)
        ..setIntervalMinutes(1)
        ..setLongIntervalMinutes(1)
        ..setRecordIntervals(true)
        ..startTimer();
      recorded.completeCurrentPhaseForTesting();
      recorded.completeCurrentPhaseForTesting();
      recorded.completeCurrentPhaseForTesting();

      expect(recorded.logs, hasLength(3));
      expect(
        recorded.logs.where((log) => log.kind == LogKind.interval),
        hasLength(1),
      );
      expect(
        recorded.logs.fold<int>(0, (sum, log) => sum + log.actualSeconds),
        3 * 60,
      );
      recorded.dispose();
    },
  );

  test(
    'recorded intervals count in statistics but not daily plan progress',
    () async {
      final controller = AppController(MemoryAppStorage());
      await controller.load();
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final tomorrow = DateTime(today.year, today.month, today.day + 1);
      controller.addPlan(
        startDate: today,
        endDate: tomorrow,
        categoryId: 'work',
        plannedMinutes: 2,
      );
      controller
        ..setPlannedMinutes(1)
        ..setCycleCount(2)
        ..setIntervalMinutes(1)
        ..setLongIntervalMinutes(1)
        ..setRecordIntervals(true)
        ..startTimer();

      controller.completeCurrentPhaseForTesting();
      controller.completeCurrentPhaseForTesting();
      expect(controller.logs, hasLength(2));
      _expectPlanCompletionsMatchFocusLogs(
        controller,
        startDate: today,
        endDate: tomorrow,
        plannedMinutes: 2,
      );

      controller.completeCurrentPhaseForTesting();
      _expectPlanCompletionsMatchFocusLogs(
        controller,
        startDate: today,
        endDate: tomorrow,
        plannedMinutes: 2,
      );
      expect(controller.phase, TimerPhase.idle);
      expect(
        controller.logs.fold<int>(0, (sum, log) => sum + log.actualSeconds),
        3 * 60,
      );
      controller.dispose();
    },
  );

  test(
    'completed focus phase refreshes plan progress across midnight',
    () async {
      await runZoned(
        () async {
          final controller = AppController(MemoryAppStorage());
          addTearDown(controller.dispose);
          await controller.load();
          final startDate = DateTime(2026, 12, 14);
          final nextDate = DateTime(2026, 12, 15);
          controller.addPlan(
            startDate: startDate,
            endDate: nextDate,
            categoryId: 'work',
            plannedMinutes: 1,
          );
          controller
            ..setPlannedMinutes(2)
            ..setCycleCount(1)
            ..startTimer();

          controller.completeCurrentPhaseForTesting();

          expect(controller.logs, hasLength(1));
          expect(
            controller.logs.single.startedAt,
            DateTime(2026, 12, 14, 23, 59),
          );
          expect(
            controller.logs.single.endedAt,
            DateTime(2026, 12, 15, 0, 1),
          );
          expect(controller.logs.single.secondsOnDay(startDate), 60);
          expect(controller.logs.single.secondsOnDay(nextDate), 60);
          expect(controller.plans.single.isCompletedOn(startDate), isTrue);
          expect(controller.plans.single.isCompletedOn(nextDate), isTrue);
        },
        zoneValues: {#tomatologNow: DateTime(2026, 12, 14, 23, 59)},
      );
    },
  );

  test(
    'runs short breaks within groups and long breaks between groups',
    () async {
      final controller = AppController(MemoryAppStorage());
      await controller.load();
      controller
        ..setPlannedMinutes(1)
        ..setCycleCount(2)
        ..setGroupCount(2)
        ..setIntervalMinutes(1)
        ..setLongIntervalMinutes(1)
        ..setRecordIntervals(true)
        ..startTimer();

      expect(controller.currentGroup, 1);
      expect(controller.currentCycle, 1);
      controller.completeCurrentPhaseForTesting();
      expect(controller.phase, TimerPhase.interval);
      controller.completeCurrentPhaseForTesting();
      expect(controller.currentCycle, 2);
      controller.completeCurrentPhaseForTesting();
      expect(controller.phase, TimerPhase.longInterval);
      controller.completeCurrentPhaseForTesting();
      expect(controller.phase, TimerPhase.running);
      expect(controller.currentGroup, 2);
      expect(controller.currentCycle, 1);
      controller.completeCurrentPhaseForTesting();
      controller.completeCurrentPhaseForTesting();
      controller.completeCurrentPhaseForTesting();
      expect(controller.phase, TimerPhase.longInterval);
      controller.completeCurrentPhaseForTesting();

      expect(controller.phase, TimerPhase.idle);
      expect(controller.logs, hasLength(8));
      expect(controller.logs.where((log) => log.note == '组内休息'), hasLength(2));
      expect(controller.logs.where((log) => log.note == '长休息'), hasLength(2));
      controller.dispose();
    },
  );

  test(
    'disables unused break durations and skips zero-length phases',
    () async {
      final controller = AppController(MemoryAppStorage());
      await controller.load();

      controller
        ..setGroupCount(2)
        ..setLongIntervalMinutes(10)
        ..setGroupCount(1)
        ..setLongIntervalMinutes(5)
        ..setCycleCount(1)
        ..setIntervalMinutes(5);

      expect(controller.longIntervalMinutes, 0);
      expect(controller.intervalMinutes, 0);

      controller
        ..setGroupCount(2)
        ..setCycleCount(2);
      expect(controller.longIntervalMinutes, 15);
      expect(controller.intervalMinutes, 5);
      controller
        ..setGroupCount(1)
        ..setCycleCount(1);

      controller.startTimer();
      controller.completeCurrentPhaseForTesting();
      expect(controller.phase, TimerPhase.idle);
      controller.dispose();
    },
  );

  test('normalizes legacy zero-break configurations when loading', () async {
    final storage = MemoryAppStorage();
    final initial = AppController(storage);
    await initial.load();
    await Future<void>.delayed(Duration.zero);
    initial.dispose();

    final now = DateTime.now();
    storage.value!
      ..['cycleCount'] = 1
      ..['groupCount'] = 1
      ..['intervalMinutes'] = 5
      ..['longIntervalMinutes'] = 15
      ..['timer'] = {
        'phase': 'longInterval',
        'remainingSeconds': 15 * 60,
        'sessionStartedAt': now.toIso8601String(),
        'targetEndAt': now.add(const Duration(minutes: 15)).toIso8601String(),
        'currentCycle': 1,
        'currentGroup': 1,
      };

    final restored = AppController(storage);
    await restored.load();
    expect(restored.intervalMinutes, 0);
    expect(restored.longIntervalMinutes, 0);
    expect(restored.phase, TimerPhase.idle);
    restored.dispose();
  });

  test('persists cycle settings', () async {
    final storage = MemoryAppStorage();
    final controller = AppController(storage);
    await controller.load();
    controller
      ..setCycleCount(4)
      ..setGroupCount(3)
      ..setIntervalMinutes(8)
      ..setLongIntervalMinutes(20)
      ..setRecordIntervals(true);
    await Future<void>.delayed(Duration.zero);

    final restored = AppController(storage);
    await restored.load();
    expect(restored.cycleCount, 4);
    expect(restored.groupCount, 3);
    expect(restored.intervalMinutes, 8);
    expect(restored.longIntervalMinutes, 20);
    expect(restored.recordIntervals, isTrue);
    controller.dispose();
    restored.dispose();
  });

  test('restores across elapsed focus and interval phases', () async {
    final storage = MemoryAppStorage();
    final initial = AppController(storage);
    await initial.load();
    await Future<void>.delayed(Duration.zero);
    initial.dispose();

    final now = DateTime.now();
    storage.value!
      ..['plannedMinutes'] = 1
      ..['cycleCount'] = 3
      ..['intervalMinutes'] = 1
      ..['recordIntervals'] = true
      ..['timer'] = {
        'phase': 'running',
        'remainingSeconds': 0,
        'sessionStartedAt': now
            .subtract(const Duration(seconds: 130))
            .toIso8601String(),
        'targetEndAt': now
            .subtract(const Duration(seconds: 70))
            .toIso8601String(),
        'currentCycle': 1,
      };

    final restored = AppController(storage);
    await restored.load();
    expect(restored.phase, TimerPhase.running);
    expect(restored.currentCycle, 2);
    expect(restored.remainingSeconds, inInclusiveRange(49, 50));
    expect(restored.logs, hasLength(2));
    expect(
      restored.logs.where((log) => log.kind == LogKind.interval),
      hasLength(1),
    );
    restored.stopTimer(saveInterrupted: false);
    restored.dispose();
  });

  test('long countdown uses its full duration as the ring scale', () async {
    final storage = MemoryAppStorage();
    final initial = AppController(storage);
    await initial.load();
    await Future<void>.delayed(Duration.zero);
    initial.dispose();

    final now = DateTime.now();
    storage.value!
      ..['plannedMinutes'] = 90
      ..['timer'] = {
        'phase': 'running',
        'remainingSeconds': 3600,
        'sessionStartedAt': now
            .subtract(const Duration(minutes: 30))
            .toIso8601String(),
        'targetEndAt': now.add(const Duration(minutes: 60)).toIso8601String(),
      };

    final restored = AppController(storage);
    await restored.load();
    expect(restored.plannedMinutes, 90);
    expect(restored.progress, closeTo(60 / 90, 0.01));
    restored.stopTimer(saveInterrupted: false);
    restored.dispose();
  });

  test('restores a legacy paused timer as running', () async {
    final storage = MemoryAppStorage();
    final initial = AppController(storage);
    await initial.load();
    await Future<void>.delayed(Duration.zero);
    initial.dispose();

    final data = storage.value!;
    data['timer'] = {
      'phase': 'paused',
      'remainingSeconds': 20 * 60,
      'sessionStartedAt': DateTime.now()
          .subtract(const Duration(minutes: 5))
          .toIso8601String(),
      'targetEndAt': null,
    };
    final restored = AppController(storage);
    await restored.load();

    expect(restored.phase, TimerPhase.running);
    expect(restored.remainingSeconds, inInclusiveRange(1199, 1200));
    restored.stopTimer(saveInterrupted: false);
    restored.dispose();
  });

  test('idle timer restores the last global configuration', () async {
    final storage = MemoryAppStorage();
    final controller = AppController(storage);
    await controller.load();
    controller.setPlannedMinutes(45);
    await Future<void>.delayed(Duration.zero);
    controller.dispose();

    final restored = AppController(storage);
    await restored.load();
    expect(restored.plannedMinutes, 45);
    expect(restored.activeTimerPresetIndex, isNull);
    restored.dispose();
  });

  test('load is idempotent and preserves invalid stored data', () async {
    final storage = MemoryAppStorage();
    final controller = AppController(storage);
    addTearDown(controller.dispose);

    await controller.load();
    await controller.load();
    expect(controller.categories, hasLength(4));

    final invalidData = {'categories': 'invalid'};
    storage.value = invalidData;
    await expectLater(controller.load(), throwsA(isA<TypeError>()));
    expect(storage.value, same(invalidData));
  });

  test('manual logs stay sorted and complete per-day plan targets', () async {
    final controller = AppController(MemoryAppStorage());
    addTearDown(controller.dispose);
    await controller.load();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = DateTime(today.year, today.month, today.day - 1);
    final tomorrow = DateTime(today.year, today.month, today.day + 1);
    controller.addPlan(
      startDate: yesterday,
      endDate: tomorrow,
      categoryId: 'work',
      plannedMinutes: 25,
    );
    controller.addManualLog(categoryId: 'work', minutes: 10);
    controller.addManualLog(categoryId: 'work', minutes: 15);
    expect(controller.logs.first.actualSeconds, 10 * 60);
    _expectPlanCompletionsMatchFocusLogs(
      controller,
      startDate: yesterday,
      endDate: tomorrow,
      plannedMinutes: 25,
    );

    controller.deleteLog(controller.logs.first.id);
    _expectPlanCompletionsMatchFocusLogs(
      controller,
      startDate: yesterday,
      endDate: tomorrow,
      plannedMinutes: 25,
    );
    await controller.exportPortableData();
  });

  test('deleting a plan removes its generated entry only', () async {
    final controller = AppController(MemoryAppStorage());
    addTearDown(controller.dispose);
    await controller.load();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    controller.addPlan(
      startDate: today,
      endDate: today,
      categoryId: 'work',
      plannedMinutes: 10,
    );
    final plan = controller.plans.single;
    controller.setPlanCompleted(plan.id, today, true);
    controller.addManualLog(categoryId: 'work', minutes: 10);
    controller.deletePlan(plan.id);
    expect(controller.logs.single.status, LogStatus.manuallyAdded);
    await controller.exportPortableData();
  });

  test('rejects invalid selections and manual logs', () async {
    final controller = AppController(MemoryAppStorage());
    await controller.load();

    controller.selectCategory('missing');
    controller.setPlannedMinutes(0);
    controller.addCategory(
      name: '   ',
      colorValue: 0xFF123456,
      iconKey: 'work',
    );
    controller.addManualLog(categoryId: 'missing', minutes: 25);
    controller.addManualLog(categoryId: 'work', minutes: 0);

    expect(controller.selectedCategoryId, 'work');
    expect(controller.plannedMinutes, 25);
    expect(controller.categories, hasLength(4));
    expect(controller.logs, isEmpty);
    controller.dispose();
  });

  test('generates unique IDs for rapid consecutive changes', () async {
    final controller = AppController(MemoryAppStorage());
    await controller.load();

    controller.addCategory(
      name: '分类一',
      colorValue: 0xFF123456,
      iconKey: 'work',
    );
    controller.addCategory(
      name: '分类二',
      colorValue: 0xFF654321,
      iconKey: 'study',
    );

    final ids = controller.categories.map((category) => category.id).toSet();
    expect(ids, hasLength(controller.categories.length));
    controller.dispose();
  });

  test('persists and completes a daily plan', () async {
    final storage = MemoryAppStorage();
    final controller = AppController(storage);
    await controller.load();

    controller.addPlan(
      startDate: DateTime(2026, 7, 30),
      endDate: DateTime(2026, 8, 2),
      categoryId: 'work',
      plannedMinutes: 45,
    );
    controller.setPlanCompleted(
      controller.plans.single.id,
      DateTime(2026, 7, 31),
      true,
    );
    await Future<void>.delayed(Duration.zero);

    final restored = AppController(storage);
    await restored.load();
    expect(restored.plans.single.occursOn(DateTime(2026, 8, 2)), isTrue);
    expect(restored.plans.single.occursOn(DateTime(2026, 8, 3)), isFalse);
    expect(restored.plans.single.isCompletedOn(DateTime(2026, 7, 31)), isTrue);
    expect(restored.plans.single.plannedMinutes, 45);
    expect(restored.logs.single.actualSeconds, 45 * 60);
    controller.dispose();
    restored.dispose();
  });

  test('migrates old plan time ranges to target minutes', () {
    final plan = DailyPlan.fromJson({
      'id': 'old-plan',
      'startDate': '2026-07-31T00:00:00.000',
      'endDate': '2026-08-02T00:00:00.000',
      'categoryId': 'work',
      'startMinute': 9 * 60,
      'endMinute': 9 * 60 + 45,
    });

    expect(plan.plannedMinutes, 45);
    expect(plan.toJson(), isNot(contains('startMinute')));
  });

  test('persists the selected accent color', () async {
    final storage = MemoryAppStorage();
    final controller = AppController(storage);
    await controller.load();

    controller.setAccentColor(0xFF4169C1);
    await Future<void>.delayed(Duration.zero);

    final restored = AppController(storage);
    await restored.load();
    expect(restored.accentColorValue, 0xFF4169C1);
    controller.dispose();
    restored.dispose();
  });

  test('persists category hierarchy and prevents cycles', () async {
    final storage = MemoryAppStorage();
    final controller = AppController(storage);
    await controller.load();

    controller.addCategory(
      name: '健身',
      colorValue: 0xFF19A974,
      iconKey: 'exercise',
      parentId: 'exercise',
    );
    final fitness = controller.categories.last;
    controller.addCategory(
      name: '力量',
      colorValue: 0xFF19A974,
      iconKey: 'exercise',
      parentId: fitness.id,
    );
    final strength = controller.categories.last;

    expect(controller.categoryPath(strength), '运动 / 健身 / 力量');
    expect(controller.categoryDepth(strength), 2);
    controller.updateCategory(
      controller.categoryById('exercise')!,
      name: '运动',
      colorValue: 0xFF19A974,
      iconKey: 'exercise',
      parentId: strength.id,
    );
    expect(controller.categoryById('exercise')!.parentId, isNull);

    expect(
      controller.setCategoryArchived(
        controller.categoryById('exercise')!,
        true,
      ),
      isTrue,
    );
    expect(controller.categoryById(fitness.id)!.isArchived, isTrue);
    expect(controller.setCategoryArchived(strength, false), isTrue);
    expect(controller.categoryById('exercise')!.isArchived, isFalse);
    await Future<void>.delayed(Duration.zero);

    final restored = AppController(storage);
    await restored.load();
    expect(
      restored.categoryPath(restored.categoryById(strength.id)!),
      '运动 / 健身 / 力量',
    );
    controller.dispose();
    restored.dispose();
  });

  test('deleting a category cascades to children, logs and plans', () async {
    final storage = MemoryAppStorage();
    final controller = AppController(storage);
    await controller.load();

    controller.addCategory(
      name: '健身',
      colorValue: 0xFF19A974,
      iconKey: 'exercise',
      parentId: 'exercise',
    );
    final fitness = controller.categories.last;
    controller.addManualLog(categoryId: fitness.id, minutes: 20);
    // Put the log in the bin first: deleting the category must also clear bins
    // rows that could never be restored.
    controller.deleteLog(controller.logs.single.id);
    expect(controller.trashedLogs, hasLength(1));
    controller.addPlan(
      startDate: DateTime(2026, 7, 31),
      endDate: DateTime(2026, 8, 2),
      categoryId: fitness.id,
      plannedMinutes: 60,
    );

    expect(
      controller.deleteCategory(controller.categoryById('exercise')!),
      isTrue,
    );
    expect(controller.categoryById('exercise'), isNull);
    expect(controller.categoryById(fitness.id), isNull);
    expect(controller.logs, isEmpty);
    expect(controller.plans, isEmpty);
    expect(controller.trashedLogs, isEmpty);
    await Future<void>.delayed(Duration.zero);

    final restored = AppController(storage);
    await restored.load();
    expect(restored.categoryById('exercise'), isNull);
    expect(restored.logs, isEmpty);
    expect(restored.plans, isEmpty);
    controller.dispose();
    restored.dispose();
  });

  test('daily logs automatically complete a plan target', () async {
    final controller = AppController(MemoryAppStorage());
    await controller.load();
    final today = DateTime.now();
    controller.addPlan(
      startDate: today,
      endDate: today.add(const Duration(days: 2)),
      categoryId: 'work',
      plannedMinutes: 25,
    );
    final plan = controller.plans.single;

    controller.addManualLog(categoryId: 'work', minutes: 10);
    expect(plan.isCompletedOn(today), isFalse);
    controller.addManualLog(categoryId: 'work', minutes: 15);
    _expectPlanCompletionsMatchFocusLogs(
      controller,
      startDate: today,
      endDate: today.add(const Duration(days: 2)),
      plannedMinutes: 25,
    );

    controller.deleteLog(controller.logs.first.id);
    expect(controller.plans.single.isCompletedOn(today), isFalse);
    controller.dispose();
  });

  test(
    'unchecking a manually completed plan removes its generated log',
    () async {
      final controller = AppController(MemoryAppStorage());
      await controller.load();
      final today = DateTime.now();
      controller.addPlan(
        startDate: today,
        endDate: today,
        categoryId: 'work',
        plannedMinutes: 25,
      );
      final id = controller.plans.single.id;

      controller.setPlanCompleted(id, today, true);
      expect(controller.logs, hasLength(1));
      expect(controller.plans.single.isCompletedOn(today), isTrue);
      controller.setPlanCompleted(id, today, false);
      expect(controller.logs, isEmpty);
      expect(controller.plans.single.isCompletedOn(today), isFalse);
      controller.dispose();
    },
  );

  test(
    'sends category and countdown to the Android notification bridge',
    () async {
      const channel = MethodChannel('tomatolog/platform');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final controller = AppController(
        MemoryAppStorage(),
        AppPlatformService(),
      );
      await controller.load();
      controller.startTimer();
      await pumpEventQueue(times: 20);

      expect(calls.where((call) => call.method == 'showTimer'), hasLength(1));
      final show = calls.lastWhere((call) => call.method == 'showTimer');
      final arguments = (show.arguments as Map).cast<String, Object?>();
      expect(arguments['category'], '工作');
      expect(arguments['remainingSeconds'], 25 * 60);
      expect(arguments, isNot(contains('totalSeconds')));
      expect(arguments['phase'], 'running');
      expect(arguments['currentCycle'], 1);
      expect(arguments['cycleCount'], 4);
      expect(arguments['currentGroup'], 1);
      expect(arguments['groupCount'], 1);
      expect(arguments['focusSeconds'], 25 * 60);
      expect(arguments['intervalSeconds'], 5 * 60);
      expect(arguments['longIntervalSeconds'], 0);
      expect(arguments, isNot(contains('isRunning')));
      expect(arguments['icon'], isNotNull);

      await controller.requestBatteryOptimizationExemption();
      expect(calls.last.method, 'requestBatteryOptimizationExemption');
      controller.dispose();
    },
  );

  test(
    'shows the floating timer only while the app is in background',
    () async {
      const channel = MethodChannel('tomatolog/platform');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            if (call.method == 'floatingTimerPermissionGranted') return true;
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });
      final controller = AppController(
        MemoryAppStorage(),
        AppPlatformService(),
      );
      await controller.load();

      await controller.setFloatingTimerEnabled(true);
      controller.startTimer();
      await pumpEventQueue(times: 20);

      expect(controller.floatingTimerEnabled, isTrue);
      expect(
        calls.where((call) => call.method == 'showFloatingTimer'),
        isEmpty,
      );

      controller.setAppInForeground(false);
      await pumpEventQueue(times: 20);
      expect(
        calls.where((call) => call.method == 'showFloatingTimer'),
        hasLength(1),
      );
      final arguments =
          (calls
                      .lastWhere((call) => call.method == 'showFloatingTimer')
                      .arguments
                  as Map)
              .cast<String, Object?>();
      expect(arguments['category'], '工作');
      expect(arguments['remainingSeconds'], 25 * 60);
      expect(arguments['icon'], isNotNull);

      controller.setAppInForeground(true);
      await pumpEventQueue(times: 20);
      expect(
        calls.where((call) => call.method == 'hideFloatingTimer'),
        hasLength(1),
      );
      expect(
        calls.where((call) => call.method == 'showFloatingTimer'),
        hasLength(1),
      );
      expect(calls.last.method, 'showTimer');
      controller.stopTimer(saveInterrupted: false);
      controller.dispose();
    },
  );
}
