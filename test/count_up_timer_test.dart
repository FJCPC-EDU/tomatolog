import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tomatolog/controllers/app_controller.dart';
import 'package:tomatolog/models/time_log.dart';
import 'package:tomatolog/screens/timer_screen.dart';
import 'package:tomatolog/services/app_platform_service.dart';
import 'package:tomatolog/services/app_storage.dart';
import 'package:tomatolog/ui/ui_helpers.dart';
import 'package:tomatolog/widgets/landscape_timer_mode.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'count-up settings and presets persist, sync and preserve countdown',
    () async {
      final storage = MemoryAppStorage();
      final controller = AppController(storage);
      await controller.load();
      addTearDown(controller.dispose);
      expect(controller.countUp, isFalse);
      expect(controller.timerSeconds, 1500);
      controller
        ..selectTimerPreset(0)
        ..setGroupCount(2)
        ..setCycleCount(3)
        ..setRecordIntervals(true)
        ..setCountUp(true);
      expect(controller.timerPresets.first.countUp, isTrue);
      expect(controller.timerSeconds, 0);
      final portable = await controller.exportPortableData();

      final restored = AppController(storage);
      await restored.load();
      addTearDown(restored.dispose);
      expect(restored.countUp, isTrue);
      expect(restored.groupCount, 2);
      expect(restored.cycleCount, 3);
      expect(restored.recordIntervals, isTrue);
      expect(restored.timerPresets.first.countUp, isTrue);
      restored.setCountUp(false);
      expect(restored.timerSeconds, 900);
      restored.selectTimerPreset(0);
      expect(restored.countUp, isTrue);
      restored.selectTimerPreset(1);
      expect(restored.countUp, isFalse);
      expect(restored.timerSeconds, 1500);

      await restored.importPortableData(portable);
      expect(restored.countUp, isTrue);
      expect(restored.phase, TimerPhase.idle);
      expect(restored.timerSeconds, 0);
      portable.remove('countUp');
      for (final preset in portable['timerPresets']! as List) {
        (preset as Map).remove('countUp');
      }
      await restored.importPortableData(portable);
      expect(restored.countUp, isFalse);
      expect(restored.timerPresets.every((preset) => !preset.countUp), isTrue);
    },
  );

  test('count-up uses the existing preference store across restarts', () async {
    SharedPreferences.setMockInitialValues({});
    final storage = SharedPreferencesAppStorage();
    final controller = AppController(storage);
    await controller.load();
    controller
      ..selectTimerPreset(0)
      ..setCountUp(true)
      ..startTimer();
    await controller.exportPortableData();
    final savedTimer = (await storage.read())!['timer']! as Map;
    expect(savedTimer['phase'], 'running');
    expect(savedTimer['targetEndAt'], isNull);
    controller.dispose();

    final restored = AppController(SharedPreferencesAppStorage());
    await restored.load();
    addTearDown(restored.dispose);
    expect(restored.countUp, isTrue);
    expect(restored.timerPresets.first.countUp, isTrue);
    expect(restored.phase, TimerPhase.running);
    expect(restored.remainingSeconds, 0);
    restored
      ..stopTimer(saveInterrupted: false)
      ..setCountUp(false);
    await restored.exportPortableData();
    final disabled = AppController(SharedPreferencesAppStorage());
    await disabled.load();
    addTearDown(disabled.dispose);
    expect(disabled.countUp, isFalse);
    expect(disabled.timerSeconds, 900);
  });

  test(
    'restored count-up ignores deadlines and saves actual completed time',
    () async {
      final startedAt = DateTime.now().subtract(
        const Duration(minutes: 90, seconds: 5),
      );
      final storage = _runningCountUpStorage(startedAt);
      final controller = AppController(storage);
      await controller.load();
      addTearDown(controller.dispose);
      expect(controller.phase, TimerPhase.running);
      expect(controller.timerSeconds, inInclusiveRange(5405, 5420));
      expect(controller.remainingSeconds, 0);
      expect(controller.currentPhaseSeconds, 0);
      expect(controller.currentGroup, 1);
      expect(controller.currentCycle, 1);
      expect(controller.progress, 1);
      expect(controller.logs, isEmpty);
      controller.completeCurrentPhaseForTesting();
      expect(controller.phase, TimerPhase.running);
      controller.setCountUp(false);
      expect(controller.countUp, isTrue);

      controller.stopTimer();
      final log = controller.logs.single;
      expect(log.startedAt, startedAt);
      expect(log.actualSeconds, inInclusiveRange(5405, 5420));
      expect(log.plannedSeconds, 0);
      expect(log.status, LogStatus.completed);
      expect(log.kind, LogKind.focus);
      expect(log.note, '正计时');
      expect(controller.phase, TimerPhase.idle);
      expect(controller.timerSeconds, 0);
      expect(controller.countUp, isTrue);
      await controller.exportPortableData();
      expect((storage.value!['timer']! as Map)['targetEndAt'], isNull);
    },
  );

  test('count-up ticks from zero and discard resets without a log', () async {
    final controller = AppController(MemoryAppStorage());
    await controller.load();
    addTearDown(controller.dispose);
    controller
      ..setCountUp(true)
      ..startTimer();
    expect(controller.timerSeconds, 0);
    await Future<void>.delayed(const Duration(seconds: 2));
    expect(controller.timerSeconds, greaterThanOrEqualTo(2));
    expect(controller.phase, TimerPhase.running);
    controller.stopTimer(saveInterrupted: false);
    expect(controller.logs, isEmpty);
    expect(controller.timerSeconds, 0);
    controller.setCountUp(false);
    controller.startTimer();
    expect(controller.timerSeconds, 1500);
    controller.stopTimer(saveInterrupted: false);
  });

  testWidgets(
    'ring switch disables countdown controls and locks during focus',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final controller = AppController(MemoryAppStorage());
      await controller.load();
      await tester.pumpWidget(
        MaterialApp(
          home: ListenableBuilder(
            listenable: controller,
            builder: (_, _) =>
                Scaffold(body: TimerScreen(controller: controller)),
          ),
        ),
      );
      final toggle = find.byKey(const Key('timer-count-up-switch'));
      final floatingToggle = find.descendant(
        of: find
            .ancestor(of: find.text('悬浮倒计时'), matching: find.byType(Row))
            .first,
        matching: find.byType(Switch),
      );
      expect(floatingToggle, findsOneWidget);
      expect(tester.getSize(toggle), tester.getSize(floatingToggle));
      for (final finder in [toggle, floatingToggle]) {
        final scale = tester.widget<Transform>(
          find.ancestor(of: finder, matching: find.byType(Transform)).first,
        );
        expect(scale.transform[0], 0.68);
        expect(scale.transform[5], 0.68);
        expect(tester.getSize(finder).height, 28);
      }
      final ring = tester.getRect(find.byType(CircularProgressIndicator));
      expect(ring.contains(tester.getCenter(toggle)), isTrue);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(find.text('00:00'), findsOneWidget);
      expect(find.text('循环次数').hitTestable(), findsNothing);
      expect(find.text('组内轮次').hitTestable(), findsNothing);
      final before = controller.plannedMinutes;
      final center = ring.center;
      final gesture = await tester.startGesture(
        Offset(center.dx, ring.top + 8),
      );
      await gesture.moveTo(center + const Offset(116, 0));
      await gesture.up();
      await tester.pump();
      expect(controller.plannedMinutes, before);

      await tester.tap(find.byKey(const Key('timer-primary-button')));
      await tester.pump(const Duration(seconds: 2));
      expect(controller.phase, TimerPhase.running);
      expect(toggle, findsNothing);
      expect(find.text('正计时 · 专注中'), findsOneWidget);
      await tester.tap(find.byKey(const Key('timer-primary-button')));
      await tester.pumpAndSettle();
      expect(controller.isPaused, isTrue);
      expect(toggle, findsNothing);
      await tester.tap(find.text('继续'));
      await tester.pumpAndSettle();
      expect(controller.phase, TimerPhase.running);
      expect(controller.isPaused, isFalse);
      await tester.longPress(find.byKey(const Key('timer-primary-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('丢弃'));
      await tester.pumpAndSettle();
      expect(controller.phase, TimerPhase.idle);
      expect(tester.widget<Switch>(toggle).value, isTrue);
      expect(find.text('00:00'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    },
  );

  testWidgets('landscape clock uses elapsed rather than remaining time', (
    tester,
  ) async {
    final controller = AppController(
      _runningCountUpStorage(DateTime.now().subtract(const Duration(hours: 2))),
    );
    await controller.load();
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(800, 400)),
          child: LandscapeTimerMode(
            controller: controller,
            child: const Text('普通页面'),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(
      tester.widget<Text>(find.byKey(const Key('landscape-timer-clock'))).data,
      formatClock(controller.elapsedSeconds),
    );
    expect(controller.timerSeconds, greaterThanOrEqualTo(7200));
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });

  test(
    'slow icons do not subtract time from the native count-up clock',
    () async {
      const channel = MethodChannel('tomatolog/platform');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      final requested = Completer<void>();
      final response = Completer<http.Response>();
      final showing = http.runWithClient(
        () => AppPlatformService().showFloatingTimer(
          categoryName: '专注',
          iconKey: 'test:delayed-count-up',
          colorValue: 0xff000000,
          remainingSeconds: 0,
          countUp: true,
          elapsedSeconds: 120,
        ),
        () => MockClient((_) {
          requested.complete();
          return response.future;
        }),
      );
      await requested.future;
      await Future<void>.delayed(const Duration(seconds: 2));
      response.complete(
        http.Response(
          '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24">'
          '<path d="M0 0h24v24H0z"/></svg>',
          200,
        ),
      );
      await showing;
      final arguments = calls.single.arguments as Map;
      expect(arguments['elapsedSeconds'], greaterThanOrEqualTo(122));
      expect(arguments['remainingSeconds'], 0);
    },
  );

  test(
    'notifications and floating timer receive elapsed count-up state',
    () async {
      const channel = MethodChannel('tomatolog/platform');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      final storage = _runningCountUpStorage(
        DateTime.now().subtract(const Duration(minutes: 2)),
      );
      storage.value!['floatingTimerEnabled'] = true;
      final controller = AppController(storage, AppPlatformService());
      await controller.load();
      addTearDown(controller.dispose);
      controller.setAppInForeground(false);
      await pumpEventQueue(times: 20);
      for (final method in ['showTimer', 'showFloatingTimer']) {
        final arguments =
            calls.lastWhere((call) => call.method == method).arguments as Map;
        expect(arguments['countUp'], isTrue);
        expect(arguments['elapsedSeconds'], inInclusiveRange(120, 135));
        expect(arguments['remainingSeconds'], 0);
        expect(arguments, isNot(contains('totalSeconds')));
      }
      calls.clear();
      controller.setAppInForeground(true);
      await pumpEventQueue(times: 20);
      expect(calls.where((call) => call.method == 'showTimer'), hasLength(1));
      expect(
        calls.where((call) => call.method == 'showFloatingTimer'),
        isEmpty,
      );
      calls.clear();
      await controller.requestNotificationPermission();
      await pumpEventQueue(times: 20);
      expect(calls.where((call) => call.method == 'showTimer'), hasLength(1));

      controller.stopTimer(saveInterrupted: false);
      calls.clear();
      controller.startTimer();
      controller.setAppInForeground(false);
      controller.stopTimer(saveInterrupted: false);
      await pumpEventQueue(times: 20);
      expect(calls.where((call) => call.method == 'cancelTimer'), isNotEmpty);
      expect(calls.where((call) => call.method == 'showTimer'), isEmpty);
      expect(
        calls.where((call) => call.method == 'showFloatingTimer'),
        isEmpty,
      );
    },
  );
}

MemoryAppStorage _runningCountUpStorage(DateTime startedAt) =>
    MemoryAppStorage()
      ..value = {
        'countUp': true,
        'groupCount': 2,
        'cycleCount': 3,
        'intervalMinutes': 5,
        'longIntervalMinutes': 15,
        'recordIntervals': true,
        'timer': {
          'phase': 'running',
          'currentGroup': 2,
          'currentCycle': 3,
          'sessionStartedAt': startedAt.toIso8601String(),
          'remainingSeconds': 0,
          'targetEndAt': startedAt
              .add(const Duration(minutes: 25))
              .toIso8601String(),
        },
      };
