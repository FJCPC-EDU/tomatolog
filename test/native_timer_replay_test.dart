import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomatolog/controllers/app_controller.dart';
import 'package:tomatolog/main.dart';
import 'package:tomatolog/models/time_log.dart';
import 'package:tomatolog/screens/home_shell.dart';
import 'package:tomatolog/screens/timer_screen.dart';
import 'package:tomatolog/services/app_platform_service.dart';
import 'package:tomatolog/services/app_storage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'cold count-up replays every native pause before advancing time',
    () async {
      final now = _now();
      final start = now.subtract(const Duration(seconds: 120));
      final storage = _storage(start, countUp: true);
      final actions = [
        _action(3, now.subtract(const Duration(seconds: 10)), true),
        _action(1, start.add(const Duration(seconds: 40)), true),
        _action(2, now.subtract(const Duration(seconds: 20)), false),
      ];
      final acknowledgements = _bridge(storage, actions);
      final controller = AppController(storage, AppPlatformService());
      addTearDown(controller.dispose);
      await controller.load();
      expect(controller.isPaused, isTrue);
      expect(controller.elapsedSeconds, 50);
      expect(controller.logs, isEmpty);
      expect(controller.widgetTimerNavigationRevision, 0);
      expect(acknowledgements, [3]);
      expect(actions, isEmpty);
      final saved = storage.value!['timer'] as Map;
      expect(saved['sessionId'], 'test-session');
      expect(saved['lastNativeActionId'], 3);
      expect(saved['pausedMilliseconds'], 60000);

      // A crash after the write but before ack must not replay the same pause.
      actions.add(_action(3, now.subtract(const Duration(seconds: 10)), true));
      final restored = AppController(storage, AppPlatformService());
      addTearDown(restored.dispose);
      await restored.load();
      expect(restored.elapsedSeconds, 50);
      expect(restored.isPaused, isTrue);
      expect(acknowledgements, [3, 3]);
      restored.stopTimer();
      expect(restored.logs.single.startedAt, start);
      expect(restored.logs.single.actualSeconds, 50);
      expect(restored.logs.single.status, LogStatus.completed);
    },
  );

  test('cold countdown pause prevents phantom expired-cycle logs', () async {
    final start = _now().subtract(const Duration(minutes: 5));
    final storage = _storage(start);
    final actions = [_action(1, start.add(const Duration(seconds: 20)), true)];
    _bridge(storage, actions);
    final controller = AppController(storage, AppPlatformService());
    addTearDown(controller.dispose);
    await controller.load();
    expect(controller.phase, TimerPhase.running);
    expect(controller.isPaused, isTrue);
    expect(controller.remainingSeconds, 40);
    expect(controller.logs, isEmpty);
    controller.stopTimer();
    expect(controller.logs.single.actualSeconds, 20);
  });

  test(
    'native pause in a later stage retains the run and exact phase',
    () async {
      final start = _now().subtract(const Duration(minutes: 5));
      final storage = _storage(start);
      final actions = [
        _action(1, start.add(const Duration(seconds: 70)), true),
      ];
      _bridge(storage, actions);
      final controller = AppController(storage, AppPlatformService());
      addTearDown(controller.dispose);
      await controller.load();
      expect(controller.phase, TimerPhase.interval);
      expect(controller.currentCycle, 1);
      expect(controller.isPaused, isTrue);
      expect(controller.remainingSeconds, 50);
      expect(controller.logs.single.actualSeconds, 60);
      expect((storage.value!['timer'] as Map)['sessionId'], 'test-session');
      actions.add(_action(2, _now(), false));
      await controller.refreshNativeTimerActions();
      expect(controller.phase, TimerPhase.interval);
      expect(controller.isPaused, isFalse);
      expect(controller.remainingSeconds, inInclusiveRange(49, 50));
      controller.stopTimer();
      expect(controller.logs.first.kind, LogKind.interval);
      expect(controller.logs.first.actualSeconds, inInclusiveRange(10, 11));
      expect(controller.logs.last.actualSeconds, 60);
    },
  );

  test(
    'native callbacks are idempotent, validate data and never navigate',
    () async {
      final start = _now().subtract(const Duration(seconds: 20));
      final storage = _storage(start, countUp: true);
      final actions = <Map<String, Object?>>[];
      final acknowledgements = _bridge(storage, actions);
      final platform = AppPlatformService();
      final controller = AppController(storage, platform);
      addTearDown(controller.dispose);
      await controller.load();
      await platform.listenForNotificationActions(
        () {},
        onOpenTimer: controller.openTimer,
        onTimerActions: controller.refreshNativeTimerActions,
      );
      actions.add(_action(1, _now(), true));
      await _nativeChanged();
      final frozen = controller.elapsedSeconds;
      expect(controller.isPaused, isTrue);
      actions.addAll([
        _action(1, _now(), false),
        _action(2, _now(), true),
        {..._action(3, _now(), false), 'sessionId': 'different-run'},
        {..._action(4, _now(), false), 'atMillis': 8640000000000001},
        {..._action(5, _now(), false), 'sessionId': ''},
      ]);
      await _nativeChanged();
      expect(controller.isPaused, isTrue);
      expect(controller.elapsedSeconds, frozen);
      expect(controller.widgetTimerNavigationRevision, 0);
      expect(acknowledgements, [1, 5]);
      expect(actions, isEmpty);
    },
  );

  test(
    'a failed state write retains native journal until retry succeeds',
    () async {
      final storage = _FailingStorage()
        ..value = _storage(_now(), countUp: true).value;
      final actions = <Map<String, Object?>>[];
      final acknowledgements = _bridge(storage, actions);
      final controller = AppController(storage, AppPlatformService());
      addTearDown(controller.dispose);
      await controller.load();
      actions.add(_action(1, _now(), true));
      await expectLater(
        controller.refreshNativeTimerActions(),
        throwsA(isA<StateError>()),
      );
      expect(acknowledgements, isEmpty);
      expect(actions, hasLength(1));
      expect((storage.value!['timer'] as Map)['lastNativeActionId'], 0);
      await controller.refreshNativeTimerActions();
      expect(controller.isPaused, isTrue);
      expect(acknowledgements, [1]);
      expect(actions, isEmpty);
    },
  );

  test(
    'foreground before load never consumes constructor-default state',
    () async {
      final start = _now().subtract(const Duration(seconds: 30));
      final storage = _storage(start, countUp: true);
      final actions = [
        _action(1, start.add(const Duration(seconds: 10)), true),
      ];
      final acknowledgements = _bridge(storage, actions);
      final controller = AppController(storage, AppPlatformService());
      addTearDown(controller.dispose);
      controller.setAppInForeground(true);
      await controller.refreshNativeTimerActions();
      expect(actions, hasLength(1));
      expect(acknowledgements, isEmpty);
      expect(storage.value!['countUp'], isTrue);
      await controller.load();
      expect(controller.isPaused, isTrue);
      expect(controller.elapsedSeconds, 10);
      expect(acknowledgements, [1]);
    },
  );

  test('a delayed empty read never outruns an appended native pause', () async {
    const channel = MethodChannel('tomatolog/platform');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    for (final cycles in [1, 2]) {
      final deadline = _now().subtract(const Duration(seconds: 1));
      final storage = _storage(deadline.subtract(const Duration(minutes: 1)))
        ..value!['cycleCount'] = cycles;
      final actions = <Map<String, Object?>>[];
      final readTaken = Completer<void>();
      final reply = Completer<Object?>();
      final acknowledgements = <int>[];
      var firstRead = true;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'getTimerActions') {
          if (firstRead) {
            firstRead = false;
            readTaken.complete();
            return reply.future;
          }
          return {
            'actions': [for (final action in actions) Map.of(action)],
            'readAtMillis': _now().millisecondsSinceEpoch,
          };
        }
        if (call.method == 'ackTimerActions') {
          final id = call.arguments as int;
          expect(
            (storage.value!['timer'] as Map)['lastNativeActionId'],
            greaterThanOrEqualTo(id),
          );
          acknowledgements.add(id);
          actions.removeWhere((action) => (action['id']! as int) <= id);
        }
        return null;
      });
      final controller = AppController(storage, AppPlatformService());
      try {
        final loading = controller.load();
        await readTaken.future;
        // The empty snapshot was read before T; its response arrives after T
        // and after the pause at T-5ms was appended to the native journal.
        actions.add(
          _action(1, deadline.subtract(const Duration(milliseconds: 5)), true),
        );
        reply.complete({
          'actions': [],
          'readAtMillis': deadline
              .subtract(const Duration(milliseconds: 10))
              .millisecondsSinceEpoch,
        });
        await loading;
        expect(controller.phase, TimerPhase.running);
        expect(controller.logs, isEmpty);
        expect(acknowledgements, isEmpty);
        await controller.refreshNativeTimerActions();
        expect(controller.phase, TimerPhase.running);
        expect(controller.isPaused, isTrue);
        expect(controller.remainingSeconds, 1);
        expect(controller.logs, isEmpty);
        expect(acknowledgements, [1]);
      } finally {
        controller.dispose();
      }
    }
  });

  testWidgets('notification shade stops Dart ticks until resumed', (
    tester,
  ) async {
    final binding = tester.binding;
    final previousState = binding.lifecycleState;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final storage = _storage(_now(), countUp: true);
    _bridge(storage, []);
    final controller = AppController(storage, AppPlatformService());
    var notifications = 0;
    void onChanged() => notifications++;
    try {
      await controller.load();
      await tester.pumpWidget(TomatoLogApp(controller: controller));
      await tester.pumpAndSettle();
      controller.timerTicks.addListener(onChanged);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pumpAndSettle();
      notifications = 0;
      await tester.pump(const Duration(seconds: 2));
      expect(notifications, 0);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      notifications = 0;
      await tester.pump(const Duration(seconds: 1));
      expect(notifications, greaterThan(0));
    } finally {
      controller.timerTicks.removeListener(onChanged);
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
      binding.handleAppLifecycleStateChanged(
        previousState ?? AppLifecycleState.resumed,
      );
    }
  });
  testWidgets('end dialog keeps a pause discovered during expiry retry', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const channel = MethodChannel('tomatolog/platform');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final deadline = _now().subtract(const Duration(seconds: 1));
    final storage = _storage(deadline.subtract(const Duration(minutes: 1)));
    final actions = <Map<String, Object?>>[];
    var dialogReads = 0;
    var openingDialog = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getTimerActions') {
        if (!openingDialog || ++dialogReads == 1) {
          if (openingDialog) {
            actions.add(
              _action(
                1,
                deadline.subtract(const Duration(milliseconds: 5)),
                true,
              ),
            );
          }
          return {
            'actions': [],
            'readAtMillis': deadline
                .subtract(const Duration(milliseconds: 10))
                .millisecondsSinceEpoch,
          };
        }
        return {
          'actions': [for (final action in actions) Map.of(action)],
          'readAtMillis': _now().millisecondsSinceEpoch,
        };
      }
      if (call.method == 'ackTimerActions') {
        actions.removeWhere(
          (action) => (action['id']! as int) <= (call.arguments as int),
        );
      }
      return null;
    });
    final controller = AppController(storage, AppPlatformService());
    try {
      await controller.load();
      await tester.pumpWidget(TomatoLogApp(controller: controller));
      await tester.pumpAndSettle();
      openingDialog = true;
      final dialog = showTimerEndDialog(
        tester.element(find.byType(HomeShell)),
        controller,
      );
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(controller.isPaused, isTrue);
      expect(controller.remainingSeconds, 1);
      expect(controller.logs, isEmpty);
      Navigator.of(tester.element(find.byType(AlertDialog))).pop();
      await tester.pumpAndSettle();
      await dialog;
      expect(controller.isPaused, isTrue);
      expect(controller.logs, isEmpty);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
      messenger.setMockMethodCallHandler(channel, null);
      channel.setMethodCallHandler(null);
    }
  });
}

DateTime _now() =>
    DateTime.fromMillisecondsSinceEpoch(DateTime.now().millisecondsSinceEpoch);

MemoryAppStorage _storage(DateTime start, {bool countUp = false}) =>
    MemoryAppStorage()
      ..value = {
        'selectedCategoryId': 'work',
        'countUp': countUp,
        'plannedMinutes': 1,
        'cycleCount': 2,
        'intervalMinutes': 1,
        'recordIntervals': true,
        'timer': {
          'phase': 'running',
          'remainingSeconds': 60,
          'sessionStartedAt': start.toIso8601String(),
          'targetEndAt': start
              .add(const Duration(minutes: 1))
              .toIso8601String(),
          'sessionId': 'test-session',
          'lastNativeActionId': 0,
          'currentCycle': 1,
          'currentGroup': 1,
        },
      };

Map<String, Object?> _action(int id, DateTime at, bool paused) => {
  'id': id,
  'atMillis': at.millisecondsSinceEpoch,
  'paused': paused,
  'sessionId': 'test-session',
};

List<int> _bridge(AppStorage storage, List<Map<String, Object?>> actions) {
  const channel = MethodChannel('tomatolog/platform');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final acknowledgements = <int>[];
  messenger.setMockMethodCallHandler(channel, (call) async {
    if (call.method == 'getTimerActions') {
      return [for (final action in actions) Map<String, Object?>.of(action)];
    }
    if (call.method == 'ackTimerActions') {
      final id = call.arguments as int;
      final timer = (await storage.read())!['timer'] as Map;
      expect(timer['lastNativeActionId'], greaterThanOrEqualTo(id));
      acknowledgements.add(id);
      actions.removeWhere((action) => (action['id']! as int) <= id);
    }
    return null;
  });
  addTearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    channel.setMethodCallHandler(null);
  });
  return acknowledgements;
}

Future<void> _nativeChanged() async {
  const channel = MethodChannel('tomatolog/platform');
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('timerActionsChanged'),
        ),
        (_) {},
      );
}

class _FailingStorage extends MemoryAppStorage {
  bool fail = true;

  @override
  Future<void> write(Map<String, Object?> data) async {
    if (fail) {
      fail = false;
      throw StateError('native state write failed');
    }
    await super.write(data);
  }
}
