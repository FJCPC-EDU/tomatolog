import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomatolog/controllers/app_controller.dart';
import 'package:tomatolog/main.dart';
import 'package:tomatolog/screens/logs_screen.dart';
import 'package:tomatolog/services/app_platform_service.dart';
import 'package:tomatolog/services/app_storage.dart';

const _channel = MethodChannel('tomatolog/platform');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<MethodCall> calls;

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    calls = [];
    messenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'exportBackupFile' => true,
        _ => null,
      };
    });
  });

  tearDown(() => messenger.setMockMethodCallHandler(_channel, null));

  testWidgets('the logs header exports CSV through the platform channel', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final controller = AppController(MemoryAppStorage(), AppPlatformService());
    await controller.load();
    controller.addManualLog(categoryId: 'work', minutes: 30);
    await tester.pumpWidget(TomatoLogApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.text('日志'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('logs-export-csv')));
    await tester.pumpAndSettle();

    final export = calls.firstWhere(
      (call) => call.method == 'exportBackupFile',
    );
    final arguments = export.arguments as Map;
    expect(arguments['mimeType'], 'text/csv');
    expect(arguments['fileName'] as String, endsWith('.csv'));
    expect(arguments['bytes'], isA<Uint8List>());
    controller.dispose();
  });

  testWidgets('log dates and keywords filter the list and exported CSV', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final controller = AppController(MemoryAppStorage(), AppPlatformService());
    await controller.load();
    for (final (end, note) in [
      (DateTime(2024, 5, 7, 18), 'project-before'),
      (DateTime(2024, 5, 8, 0, 30), 'project-first'),
      (DateTime(2024, 5, 9, 23, 59), 'project-last'),
      (DateTime(2024, 5, 9, 12), 'other-note'),
    ]) {
      runZoned(
        () => controller.addManualLog(
          categoryId: 'work',
          minutes: 30,
          note: note,
        ),
        zoneValues: {#tomatologNow: end},
      );
    }
    await tester.pumpWidget(
      MaterialApp(home: LogsScreen(controller: controller)),
    );
    await tester.pumpAndSettle();
    final search = find.byType(TextField);
    await tester.enterText(search, '  PROJECT  ');
    await tester.pump();
    expect(find.text('3 条 · 3 天 · 1 小时 30 分钟'), findsOneWidget);
    await tester.tap(find.byKey(const Key('logs-filter-date')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Switch to input'));
    await tester.pumpAndSettle();
    final dates = find.descendant(
      of: find.byType(DateRangePickerDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(dates.at(0), '05/08/2024');
    await tester.enterText(dates.at(1), '05/09/2024');
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();

    expect(find.text('project-first'), findsOneWidget);
    expect(find.text('2 条 · 2 天 · 1 小时'), findsOneWidget);
    expect(find.text('project-last'), findsOneWidget);
    expect(find.text('project-before'), findsNothing);
    expect(find.text('other-note'), findsNothing);

    final exportButton = find.byKey(const Key('logs-export-csv'));
    await tester.tap(exportButton);
    await tester.pumpAndSettle();
    final export = calls.singleWhere(
      (call) => call.method == 'exportBackupFile',
    );
    final csv = utf8.decode((export.arguments as Map)['bytes'] as Uint8List);
    expect(csv, contains('project-first'));
    expect(csv, contains('project-last'));
    expect(csv, isNot(contains('project-before')));
    expect(csv, isNot(contains('other-note')));
    expect(find.text('已导出 2 条记录'), findsOneWidget);

    await tester.enterText(search, 'absent');
    await tester.pumpAndSettle();
    expect(find.text('没有匹配的记录'), findsOneWidget);
    expect(find.text('0 条 · 0 天 · 0 秒'), findsOneWidget);
    expect(tester.widget<IconButton>(exportButton).onPressed, isNull);

    await tester.enterText(search, '');
    await tester.pumpAndSettle();
    expect(find.text('3 条 · 2 天 · 1 小时 30 分钟'), findsOneWidget);
    await tester.enterText(search, 'project');
    await tester.tap(find.byTooltip('清除日期筛选'));
    await tester.pumpAndSettle();
    expect(find.text('project-before'), findsOneWidget);
    await tester.tap(find.text('清空筛选'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(search).controller!.text, isEmpty);
    expect(find.text('清空筛选'), findsNothing);
    expect(find.text('other-note'), findsOneWidget);
    expect(find.byTooltip('导出 CSV'), findsOneWidget);
    controller.dispose();
  });

  test('a failed goal reminder can be retried', () async {
    final controller = AppController(MemoryAppStorage(), AppPlatformService());
    addTearDown(controller.dispose);
    await controller.load();
    controller.setWeeklyGoalMinutes(AppController.weeklyGoalMinMinutes);
    controller.addManualLog(categoryId: 'work', minutes: 90);
    var attempts = 0;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      if (call.method == 'showGoalReminder' && ++attempts == 1) {
        throw PlatformException(code: 'reminder_failed');
      }
      return null;
    });
    await controller.setGoalReminderEnabled(true);
    await controller.checkGoalReminder(force: true);
    await controller.checkGoalReminder(force: true);
    expect(attempts, 2);
  });

  test('goal reminder fires once per week even when forced', () async {
    final controller = AppController(MemoryAppStorage(), AppPlatformService());
    await controller.load();
    controller.setWeeklyGoalMinutes(AppController.weeklyGoalMinMinutes);
    controller.addManualLog(categoryId: 'work', minutes: 90);
    calls.clear();

    // Turning the reminder on checks the goal right away.
    await Future.wait([
      controller.setGoalReminderEnabled(true),
      controller.checkGoalReminder(force: true),
    ]);
    expect(
      calls.where((call) => call.method == 'showGoalReminder'),
      hasLength(1),
    );

    // A reached goal still only notifies once per week.
    await controller.checkGoalReminder(force: true);
    expect(
      calls.where((call) => call.method == 'showGoalReminder'),
      hasLength(1),
    );
    controller.dispose();
  });
}
