import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomatolog/controllers/app_controller.dart';
import 'package:tomatolog/main.dart';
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
