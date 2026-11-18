import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomatolog/controllers/app_controller.dart';
import 'package:tomatolog/models/time_log.dart';
import 'package:tomatolog/services/app_platform_service.dart';
import 'package:tomatolog/services/app_storage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'count-up pause survives restart and excludes paused time from logs',
    () async {
      final start = DateTime.now().subtract(const Duration(seconds: 120));
      final storage = MemoryAppStorage()
        ..value = {
          'countUp': true,
          'timer': {
            'phase': 'running',
            'sessionStartedAt': start.toIso8601String(),
          },
        };
      final controller = AppController(storage);
      addTearDown(controller.dispose);
      await controller.load();
      controller.toggleTimerPause();
      final frozen = controller.elapsedSeconds;
      final portable = await controller.exportPortableData();
      expect((storage.value!['timer'] as Map)['pausedAt'], isNotNull);
      expect((portable['timer'] as Map)['pausedAt'], isNull);
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      expect(controller.timerSeconds, frozen);
      expect(controller.isPaused, isTrue);

      final restored = AppController(storage);
      addTearDown(restored.dispose);
      await restored.load();
      expect(restored.isPaused, isTrue);
      expect(restored.elapsedSeconds, frozen);
      restored.completeCurrentPhaseForTesting();
      expect(restored.logs, isEmpty);
      restored.toggleTimerPause();
      expect(restored.isPaused, isFalse);
      expect(restored.elapsedSeconds, inInclusiveRange(frozen, frozen + 1));
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      final activeSeconds = restored.elapsedSeconds;
      restored.stopTimer();
      expect(activeSeconds, greaterThanOrEqualTo(frozen + 1));
      expect(restored.logs.single.startedAt, start);
      expect(
        restored.logs.single.actualSeconds,
        inInclusiveRange(activeSeconds, activeSeconds + 1),
      );
      expect(restored.logs.single.status, LogStatus.completed);
      expect(restored.isPaused, isFalse);
      expect(restored.phase, TimerPhase.idle);
    },
  );

  test(
    'paused break ignores an expired deadline and resumes the same phase',
    () async {
      final pausedAt = DateTime.now().subtract(const Duration(minutes: 10));
      final start = pausedAt.subtract(const Duration(seconds: 35));
      final storage = MemoryAppStorage()
        ..value = {
          'plannedMinutes': 1,
          'cycleCount': 2,
          'intervalMinutes': 1,
          'recordIntervals': true,
          'timer': {
            'phase': 'interval',
            'remainingSeconds': 30,
            'sessionStartedAt': start.toIso8601String(),
            'targetEndAt': pausedAt
                .add(const Duration(seconds: 30))
                .toIso8601String(),
            'pausedAt': pausedAt.toIso8601String(),
            'pausedMilliseconds': 5000,
            'currentCycle': 1,
          },
        };
      final controller = AppController(storage);
      addTearDown(controller.dispose);
      await controller.load();
      expect(controller.isPaused, isTrue);
      expect(controller.phase, TimerPhase.interval);
      expect(controller.remainingSeconds, 30);
      expect(controller.elapsedSeconds, 30);
      controller.completeCurrentPhaseForTesting();
      expect(controller.phase, TimerPhase.interval);
      expect(controller.logs, isEmpty);
      controller.toggleTimerPause();
      expect(controller.isPaused, isFalse);
      expect(controller.remainingSeconds, 30);
      controller.completeCurrentPhaseForTesting();
      expect(controller.logs.single.startedAt, start);
      expect(controller.logs.single.actualSeconds, 60);
      expect(controller.logs.single.kind, LogKind.interval);
      expect(controller.phase, TimerPhase.running);
      expect(controller.currentCycle, 2);
      expect(controller.isPaused, isFalse);
      expect(controller.elapsedSeconds, 0);
      final portable = await controller.exportPortableData();
      expect((storage.value!['timer'] as Map)['pausedMilliseconds'], 0);
      expect((portable['timer'] as Map)['phase'], 'idle');
    },
  );

  test(
    'system accent follows the device while persisting the custom color',
    () async {
      const channel = MethodChannel('tomatolog/platform');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var systemColor = 0xFF2255CC;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'getSystemAccentColor') return systemColor;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      const customColor = 0xFF123456;
      final storage = MemoryAppStorage();
      final controller = AppController(storage, AppPlatformService());
      addTearDown(controller.dispose);
      await controller.load();
      controller.setAccentColor(customColor);
      await controller.setUseSystemAccentColor(true);
      expect(controller.accentColorValue, systemColor);
      await controller.exportPortableData();
      expect(storage.value!['useSystemAccentColor'], isTrue);
      expect(storage.value!['accentColorValue'], customColor);
      systemColor = 0xFF339966;
      controller.setAppInForeground(true);
      await Future<void>.delayed(Duration.zero);
      expect(controller.accentColorValue, systemColor);
      systemColor = 0xFF996633;
      controller.setAppInForeground(false);
      controller.setAppInForeground(true);
      await Future<void>.delayed(Duration.zero);
      expect(controller.accentColorValue, systemColor);

      final restored = AppController(storage, AppPlatformService());
      addTearDown(restored.dispose);
      await restored.load();
      expect(restored.useSystemAccentColor, isTrue);
      expect(restored.accentColorValue, systemColor);
      restored.setAccentColor(customColor);
      expect(restored.useSystemAccentColor, isFalse);
      expect(restored.accentColorValue, customColor);
      await restored.exportPortableData();
      expect(storage.value!['useSystemAccentColor'], isFalse);

      final fallback = AppController(MemoryAppStorage());
      addTearDown(fallback.dispose);
      await fallback.load();
      await fallback.setUseSystemAccentColor(true);
      expect(fallback.accentColorValue, AppController.defaultAccentColorValue);
    },
  );
}
