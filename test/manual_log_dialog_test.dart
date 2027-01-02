import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomatolog/controllers/app_controller.dart';
import 'package:tomatolog/screens/logs_screen.dart';
import 'package:tomatolog/services/app_storage.dart';

Future<AppController> _open(
  WidgetTester tester, {
  double textScale = 1,
  Size size = const Size(400, 850),
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final controller = AppController(MemoryAppStorage());
  await controller.load();
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          alwaysUse24HourFormat: true,
          textScaler: TextScaler.linear(textScale),
        ),
        child: child!,
      ),
      home: AnimatedBuilder(
        animation: controller,
        builder: (context, _) => LogsScreen(controller: controller),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('补记'));
  await tester.pumpAndSettle();
  return controller;
}

void main() {
  testWidgets('date and time pickers save history in the correct group', (
    tester,
  ) async {
    final controller = await _open(tester);
    await tester.tap(find.byKey(const Key('manual-log-date')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Switch to input'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(DatePickerDialog),
        matching: find.byType(TextField),
      ),
      '05/09/2024',
    );
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('manual-log-time')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Switch to text input mode'));
    await tester.pumpAndSettle();
    final timeInputs = find.descendant(
      of: find.byType(TimePickerDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(timeInputs.at(0), '00');
    await tester.enterText(timeInputs.at(1), '10');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('manual-log-minutes')), '30');
    await tester.enterText(find.byType(TextField).last, '历史专注');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(controller.logs.single.startedAt, DateTime(2024, 5, 8, 23, 40));
    expect(controller.logs.single.endedAt, DateTime(2024, 5, 9, 0, 10));
    expect(controller.logs.single.note, '历史专注');
    expect(find.text('2024年5月8日'), findsOneWidget);
    expect(find.text('23:40–2024/5/9 00:10'), findsOneWidget);
    expect(find.text('已补记，可在对应日期查看记录'), findsOneWidget);
    expect(tester.takeException(), isNull);
    controller.dispose();
  });

  testWidgets('invalid input stays editable and cancel writes nothing', (
    tester,
  ) async {
    final controller = await _open(tester);
    for (final value in ['0', '1441', 'abc']) {
      await tester.enterText(
        find.byKey(const Key('manual-log-minutes')),
        value,
      );
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('请输入 1–1440 分钟'), findsOneWidget);
      expect(controller.logs, isEmpty);
    }
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(controller.logs, isEmpty);
    expect(find.byType(AlertDialog), findsNothing);
    expect(tester.takeException(), isNull);
    controller.dispose();
  });

  testWidgets('a category archived while editing cannot silently lose a log', (
    tester,
  ) async {
    final controller = await _open(tester);
    controller.setCategoryArchived(controller.categoryById('work')!, true);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('分类已归档或删除，请取消后重新选择'), findsOneWidget);
    expect(controller.logs, isEmpty);
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    controller.dispose();
  });

  testWidgets('a narrow dialog with large text can scroll and save', (
    tester,
  ) async {
    final controller = await _open(
      tester,
      textScale: 1.6,
      size: const Size(320, 650),
    );
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    controller.addCategory(
      name: '很长很长的专注分类名称',
      colorValue: 0xFF123456,
      iconKey: 'work',
    );
    controller.selectCategory(controller.categories.last.id);
    await tester.pumpAndSettle();
    await tester.tap(find.text('补记'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.byType(TextField).last);
    await tester.enterText(find.byType(TextField).last, '窄屏补记');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(controller.logs.single.note, '窄屏补记');
    expect(tester.takeException(), isNull);
    controller.dispose();
  });

  testWidgets('a clock change cannot save a future end time', (tester) async {
    final controller = await _open(tester);
    await runZoned(
      () => tester.tap(find.text('保存')),
      zoneValues: {#tomatologNow: DateTime(2000)},
    );
    await tester.pumpAndSettle();
    expect(find.text('结束时间不能晚于当前时间'), findsOneWidget);
    expect(controller.logs, isEmpty);
    await runZoned(
      () => tester.tap(find.byKey(const Key('manual-log-date'))),
      zoneValues: {#tomatologNow: DateTime(2000)},
    );
    await tester.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    controller.dispose();
  });
}
