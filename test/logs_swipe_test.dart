import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomatolog/controllers/app_controller.dart';
import 'package:tomatolog/models/focus_category.dart';
import 'package:tomatolog/models/time_log.dart';
import 'package:tomatolog/screens/logs_screen.dart';
import 'package:tomatolog/services/app_storage.dart';

void main() {
  testWidgets('swiping a log moves it to trash and undo brings it back', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final startedAt = DateTime(2024, 5, 8, 9);
    final log = TimeLog(
      id: 'log-1',
      categoryId: 'a',
      startedAt: startedAt,
      endedAt: startedAt.add(const Duration(minutes: 25)),
      plannedSeconds: 1500,
      actualSeconds: 1500,
      status: LogStatus.completed,
      kind: LogKind.focus,
    );
    final controller = AppController(
      MemoryAppStorage()
        ..value = {
          'categories': const [
            FocusCategory(
              id: 'a',
              name: '工作',
              colorValue: 0xFFEE5533,
              iconKey: 'work',
            ),
          ].map((category) => category.toJson()).toList(),
          'logs': [log.toJson()],
          'plans': const <Map<String, Object?>>[],
        },
    );
    await controller.load();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: LogsScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('log-log-1')), findsOneWidget);

    await tester.drag(
      find.byKey(const ValueKey('log-log-1')),
      const Offset(-400, 0),
    );
    await tester.pumpAndSettle();
    expect(controller.logs, isEmpty);
    expect(controller.trashedLogs.single.id, 'log-1');

    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    expect(controller.logs.single.id, 'log-1');
    expect(controller.trashedLogs, isEmpty);
    controller.dispose();
  });

  testWidgets('confirming log deletion explains that it moves to trash', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final startedAt = DateTime(2024, 5, 8, 9);
    final log = TimeLog(
      id: 'log-delete-confirmation',
      categoryId: 'a',
      startedAt: startedAt,
      endedAt: startedAt.add(const Duration(minutes: 25)),
      plannedSeconds: 1500,
      actualSeconds: 1500,
      status: LogStatus.completed,
      kind: LogKind.focus,
    );
    final controller = AppController(
      MemoryAppStorage()
        ..value = {
          'categories': const [
            FocusCategory(
              id: 'a',
              name: '工作',
              colorValue: 0xFFEE5533,
              iconKey: 'work',
            ),
          ].map((category) => category.toJson()).toList(),
          'logs': [log.toJson()],
          'plans': const <Map<String, Object?>>[],
        },
    );
    await controller.load();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: LogsScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    await tester.longPress(
      find.byKey(const ValueKey('log-log-delete-confirmation')),
    );
    await tester.pumpAndSettle();
    expect(find.text('此记录会移入回收站，可在回收站恢复。'), findsOneWidget);
    expect(find.text('删除后无法恢复。'), findsNothing);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(controller.logs.single.id, log.id);
    expect(controller.trashedLogs, isEmpty);
    controller.dispose();
  });

  testWidgets('confirming log deletion moves it to trash and allows restore', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final startedAt = DateTime(2024, 5, 8, 9);
    final log = TimeLog(
      id: 'log-confirmed-delete',
      categoryId: 'a',
      startedAt: startedAt,
      endedAt: startedAt.add(const Duration(minutes: 25)),
      plannedSeconds: 1500,
      actualSeconds: 1500,
      status: LogStatus.completed,
      kind: LogKind.focus,
    );
    final controller = AppController(
      MemoryAppStorage()
        ..value = {
          'categories': const [
            FocusCategory(
              id: 'a',
              name: '工作',
              colorValue: 0xFFEE5533,
              iconKey: 'work',
            ),
          ].map((category) => category.toJson()).toList(),
          'logs': [log.toJson()],
          'plans': const <Map<String, Object?>>[],
        },
    );
    await controller.load();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: LogsScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    await tester.longPress(
      find.byKey(const ValueKey('log-log-confirmed-delete')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();

    expect(controller.logs, isEmpty);
    expect(controller.trashedLogs.single.id, log.id);
    controller.restoreLog(log.id);
    expect(controller.logs.single.id, log.id);
    expect(controller.trashedLogs, isEmpty);
    controller.dispose();
  });

  testWidgets('search filters rows by category name and note', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    TimeLog make(String id, String category, String? note) {
      final startedAt = DateTime(2024, 5, 8, 9);
      return TimeLog(
        id: id,
        categoryId: category,
        startedAt: startedAt,
        endedAt: startedAt.add(const Duration(minutes: 25)),
        plannedSeconds: 1500,
        actualSeconds: 1500,
        status: LogStatus.completed,
        kind: LogKind.focus,
        note: note,
      );
    }

    final controller = AppController(
      MemoryAppStorage()
        ..value = {
          'categories': const [
            FocusCategory(
              id: 'a',
              name: '工作',
              colorValue: 0xFFEE5533,
              iconKey: 'work',
            ),
            FocusCategory(
              id: 'b',
              name: '阅读',
              colorValue: 0xFF2266CC,
              iconKey: 'book',
            ),
          ].map((category) => category.toJson()).toList(),
          'logs': [
            make('log-1', 'a', null).toJson(),
            make('log-2', 'b', '读完第三章').toJson(),
          ],
          'plans': const <Map<String, Object?>>[],
        },
    );
    await controller.load();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: LogsScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('log-log-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('log-log-2')), findsOneWidget);

    await tester.enterText(find.byType(TextField), '阅读');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('log-log-1')), findsNothing);
    expect(find.byKey(const ValueKey('log-log-2')), findsOneWidget);

    await tester.enterText(find.byType(TextField), '第三章');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('log-log-2')), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'zzz');
    await tester.pumpAndSettle();
    expect(find.text('没有匹配的记录'), findsOneWidget);
    controller.dispose();
  });
}
