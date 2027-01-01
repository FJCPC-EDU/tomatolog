import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomatolog/controllers/app_controller.dart';
import 'package:tomatolog/main.dart';
import 'package:tomatolog/models/time_log.dart';
import 'package:tomatolog/screens/today_screen.dart';
import 'package:tomatolog/services/app_storage.dart';
import 'package:tomatolog/ui/ui_helpers.dart';

TimeLog _log(
  String id,
  String categoryId,
  DateTime start,
  int minutes, {
  LogKind kind = LogKind.focus,
}) => TimeLog(
  id: id,
  categoryId: categoryId,
  startedAt: start,
  endedAt: start.add(Duration(minutes: minutes)),
  plannedSeconds: minutes * 60,
  actualSeconds: minutes * 60,
  status: LogStatus.completed,
  kind: kind,
);

void main() {
  test('daily totals separate breaks and split focus at local midnight', () {
    final day = DateTime(2027, 1, 2);
    final totals = dailyFocusTotals([
      _log('midnight', 'study', day.subtract(const Duration(minutes: 10)), 30),
      _log(
        'break',
        'study',
        day.add(const Duration(hours: 1)),
        10,
        kind: LogKind.interval,
      ),
      _log('other', 'work', day.add(const Duration(hours: 2)), 5),
      _log('old', 'study', day.subtract(const Duration(days: 1)), 60),
      _log('next', 'study', day.add(const Duration(days: 1)), 60),
    ], day);
    expect(totals.logCount, 3);
    expect(totals.secondsByCategory, {'study': 1800, 'work': 300});
    expect(totals.focusSecondsByCategory, {'study': 1200, 'work': 300});
  });

  testWidgets(
    'plan progress follows focus, completion, undo, deletion and restore',
    (tester) async {
      final now = DateTime.now();
      final day = DateTime(now.year, now.month, now.day);
      final storage = MemoryAppStorage()
        ..value = {
          'logs': [
            _log(
              'midnight',
              'study',
              day.subtract(const Duration(minutes: 10)),
              30,
            ).toJson(),
            _log(
              'break',
              'study',
              day.add(const Duration(hours: 1)),
              10,
              kind: LogKind.interval,
            ).toJson(),
            _log(
              'other',
              'work',
              day.add(const Duration(hours: 2)),
              5,
            ).toJson(),
          ],
        };
      final controller = AppController(storage);
      await controller.load();
      controller.addPlan(
        startDate: day,
        endDate: day,
        categoryId: 'study',
        plannedMinutes: 25,
      );
      final id = controller.plans.single.id;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AnimatedBuilder(
              animation: controller,
              builder: (_, _) => TodayScreen(controller: controller),
            ),
          ),
        ),
      );
      final progress = find.byKey(ValueKey('plan-progress-$id'));
      final timer = find.byKey(ValueKey('plan-timer-$id'));
      double? value() => tester.widget<LinearProgressIndicator>(progress).value;
      bool enabled() => tester.widget<IconButton>(timer).onPressed != null;
      expect(value(), 0.8);
      expect(find.text('已专注 20 分钟 / 目标 25 分钟'), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const Key('today-focus-total'))).data,
        '25 分钟',
      );
      expect(
        tester
            .widget<CircularProgressIndicator>(
              find.byKey(const Key('today-goal-ring')),
            )
            .value,
        25 / controller.dailyGoalMinutes,
      );
      expect(enabled(), isTrue);
      await tester.ensureVisible(find.byType(Checkbox));
      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();
      expect(value(), 1);
      expect(enabled(), isFalse);
      expect(controller.todayFocusSeconds, 30 * 60);
      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();
      expect(value(), 0.8);
      expect(controller.todayFocusSeconds, 25 * 60);
      controller.deleteLog('midnight');
      await tester.pumpAndSettle();
      expect(value(), 0);
      controller.restoreLog('midnight');
      await tester.pumpAndSettle();
      expect(value(), 0.8);
      controller.addManualLog(categoryId: 'study', minutes: 15);
      await tester.pumpAndSettle();
      expect(value(), 1);
      expect(find.text('已专注 35 分钟 / 目标 25 分钟'), findsOneWidget);
      expect(enabled(), isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    },
  );

  testWidgets(
    'plan opens exact countdown and protects active and archived categories',
    (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final controller = AppController(MemoryAppStorage());
      await controller.load();
      final day = DateTime.now();
      controller.addPlan(
        startDate: day,
        endDate: day,
        categoryId: 'study',
        plannedMinutes: 45,
      );
      controller.setCountUp(true);
      final preset = controller.timerPresets.first.toJson();
      final id = controller.plans.single.id;
      final timer = find.byKey(ValueKey('plan-timer-$id'));
      await tester.pumpWidget(TomatoLogApp(controller: controller));
      await tester.tap(find.text('今天'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(timer);
      await tester.tap(timer);
      await tester.pumpAndSettle();
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        2,
      );
      expect(find.text('45:00'), findsOneWidget);
      expect(controller.selectedCategoryId, 'study');
      expect(controller.countUp, isFalse);
      expect(controller.phase, TimerPhase.idle);
      expect(controller.timerPresets.first.toJson(), preset);
      controller.startTimer();
      await tester.pump();
      await tester.tap(find.text('今天'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(timer);
      expect(tester.widget<IconButton>(timer).onPressed, isNull);
      controller.toggleTimerPause();
      await tester.pumpAndSettle();
      expect(tester.widget<IconButton>(timer).onPressed, isNull);
      controller.stopTimer(saveInterrupted: false);
      controller.setCategoryArchived(controller.categoryById('study')!, true);
      await tester.pumpAndSettle();
      expect(tester.widget<IconButton>(timer).onPressed, isNull);
      controller.setCategoryArchived(controller.categoryById('study')!, false);
      await tester.pumpAndSettle();
      expect(tester.widget<IconButton>(timer).onPressed, isNotNull);
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    },
  );

  testWidgets('plan card fits a narrow screen with large text', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 740));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final controller = AppController(MemoryAppStorage());
    await controller.load();
    controller.addPlan(
      startDate: DateTime.now(),
      endDate: DateTime.now(),
      categoryId: 'study',
      plannedMinutes: 1440,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 740),
            textScaler: TextScaler.linear(1.5),
          ),
          child: Scaffold(body: TodayScreen(controller: controller)),
        ),
      ),
    );
    final timer = find.byKey(
      ValueKey('plan-timer-${controller.plans.single.id}'),
    );
    await tester.ensureVisible(timer);
    await tester.pumpAndSettle();
    expect(tester.getRect(timer).right, lessThanOrEqualTo(320));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });
}
