import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tomatolog/controllers/app_controller.dart';
import 'package:tomatolog/services/app_platform_service.dart';
import 'package:tomatolog/services/app_storage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'false preferences write retains disk state and native journal until retry',
    () async {
      const preferencesChannel = MethodChannel(
        'plugins.flutter.io/shared_preferences',
      );
      const nativeChannel = MethodChannel('tomatolog/platform');
      const key = 'flutter.tomatolog_data_v1';
      const sessionId = 'storage-session';
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final start = DateTime.fromMillisecondsSinceEpoch(
        DateTime.now().millisecondsSinceEpoch,
      ).subtract(const Duration(seconds: 20));
      final original = jsonEncode({
        'selectedCategoryId': 'work',
        'countUp': true,
        'plannedMinutes': 1,
        'timer': {
          'phase': 'running',
          'remainingSeconds': 0,
          'sessionStartedAt': start.toIso8601String(),
          'sessionId': sessionId,
          'lastNativeActionId': 0,
          'pausedAt': null,
          'pausedMilliseconds': 0,
          'currentCycle': 1,
          'currentGroup': 1,
        },
      });
      final disk = <String, Object>{key: original};
      Map diskTimer() =>
          (jsonDecode(disk[key] as String) as Map)['timer'] as Map;
      final journal = <Map<String, Object?>>[];
      final acknowledgements = <int>[];
      final storageCalls = <String>[];
      final ordering = <String>[];
      var writeAttempts = 0;
      final storage = SharedPreferencesAppStorage();
      final controller = AppController(storage, AppPlatformService());
      SharedPreferences.resetStatic();
      try {
        messenger.setMockMethodCallHandler(preferencesChannel, (call) async {
          storageCalls.add(call.method);
          if (call.method == 'getAll') return Map<String, Object>.of(disk);
          expect(call.method, 'setString');
          final arguments = call.arguments as Map;
          expect(arguments['key'], key);
          if (++writeAttempts == 1) {
            ordering.add('write:false');
            return false;
          }
          disk[key] = arguments['value'] as String;
          ordering.add('write:true');
          return true;
        });
        messenger.setMockMethodCallHandler(nativeChannel, (call) async {
          if (call.method == 'getTimerActions') {
            return {
              'actions': [
                for (final action in journal) {...action},
              ],
              'readAtMillis': DateTime.now().millisecondsSinceEpoch,
            };
          }
          if (call.method == 'ackTimerActions') {
            final id = call.arguments as int;
            // Inspect the backend, not SharedPreferences' optimistic Dart cache.
            final saved = diskTimer();
            expect(saved['lastNativeActionId'], id);
            expect(saved['pausedAt'], isNotNull);
            ordering.add('ack:$id');
            acknowledgements.add(id);
            journal.removeWhere((action) => (action['id'] as int) <= id);
          }
          return null;
        });

        await controller.load();
        expect(controller.phase, TimerPhase.running);
        expect(controller.countUp, isTrue);
        expect(controller.isPaused, isFalse);
        expect(storageCalls, ['getAll']);
        expect(writeAttempts, 0);
        expect(disk[key], original);
        expect(acknowledgements, isEmpty);

        final pauseAt = DateTime.fromMillisecondsSinceEpoch(
          DateTime.now().millisecondsSinceEpoch,
        );
        journal.add({
          'id': 1,
          'atMillis': pauseAt.millisecondsSinceEpoch,
          'paused': true,
          'sessionId': sessionId,
        });
        await expectLater(
          controller.refreshNativeTimerActions(),
          throwsStateError,
        );
        expect(writeAttempts, 1);
        expect(disk[key], original);
        expect(diskTimer()['lastNativeActionId'], 0);
        expect(diskTimer()['pausedAt'], isNull);
        expect(journal, hasLength(1));
        expect(acknowledgements, isEmpty);
        expect(ordering, ['write:false']);
        // SDK setters update cache even when the backend returns false.
        final cached = (await storage.read())!['timer'] as Map;
        expect(cached['lastNativeActionId'], 1);
        expect(cached['pausedAt'], pauseAt.toUtc().toIso8601String());

        await controller.refreshNativeTimerActions();
        expect(controller.isPaused, isTrue);
        expect(writeAttempts, 2);
        expect(diskTimer()['lastNativeActionId'], 1);
        expect(diskTimer()['phase'], 'running');
        expect(diskTimer()['pausedAt'], pauseAt.toUtc().toIso8601String());
        expect(journal, isEmpty);
        expect(acknowledgements, [1]);
        expect(ordering, ['write:false', 'write:true', 'ack:1']);
        expect(storageCalls, ['getAll', 'setString', 'setString']);
      } finally {
        controller.dispose();
        messenger.setMockMethodCallHandler(preferencesChannel, null);
        messenger.setMockMethodCallHandler(nativeChannel, null);
        preferencesChannel.setMethodCallHandler(null);
        nativeChannel.setMethodCallHandler(null);
        SharedPreferences.resetStatic();
      }
    },
  );

  for (final failWrite in [true, false]) {
    test(
      'terminal retry after ${failWrite ? 'empty-journal write false' : 'journal ack failure'} completes once',
      () async {
        const preferencesChannel = MethodChannel(
          'plugins.flutter.io/shared_preferences',
        );
        const nativeChannel = MethodChannel('tomatolog/platform');
        const key = 'flutter.tomatolog_data_v1';
        const sessionId = 'terminal-session';
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final now = DateTime.fromMillisecondsSinceEpoch(
          DateTime.now().millisecondsSinceEpoch,
        );
        final start = now.subtract(const Duration(seconds: 61));
        final end = start.add(const Duration(minutes: 1));
        final original = jsonEncode({
          'selectedCategoryId': 'work',
          'plannedMinutes': 1,
          'cycleCount': 1,
          'groupCount': 1,
          'countUp': false,
          'logs': [],
          'timer': {
            'phase': 'running',
            'remainingSeconds': 60,
            'sessionStartedAt': start.toIso8601String(),
            'targetEndAt': end.toIso8601String(),
            'sessionId': sessionId,
            'lastNativeActionId': 0,
          },
        });
        final disk = <String, Object>{key: original};
        Map diskData() => jsonDecode(disk[key] as String) as Map;
        final journal = <Map<String, Object?>>[
          if (!failWrite)
            {
              'id': 1,
              'atMillis': now.millisecondsSinceEpoch,
              'paused': false,
              'sessionId': sessionId,
            },
        ];
        final ordering = <String>[];
        var writeAttempts = 0;
        var ackAttempts = 0;
        var completions = 0;
        final controller = AppController(
          SharedPreferencesAppStorage(),
          AppPlatformService(),
        );
        SharedPreferences.resetStatic();
        try {
          messenger.setMockMethodCallHandler(preferencesChannel, (call) async {
            if (call.method == 'getAll') return Map<String, Object>.of(disk);
            expect(call.method, 'setString');
            final arguments = call.arguments as Map;
            expect(arguments['key'], key);
            if (++writeAttempts == 1 && failWrite) {
              ordering.add('write:false');
              return false;
            }
            disk[key] = arguments['value'] as String;
            ordering.add('save:$writeAttempts');
            return true;
          });
          messenger.setMockMethodCallHandler(nativeChannel, (call) async {
            if (call.method == 'getTimerActions') {
              return {
                'actions': [
                  for (final action in journal) {...action},
                ],
                'readAtMillis': DateTime.now().millisecondsSinceEpoch,
              };
            }
            if (call.method == 'ackTimerActions') {
              final id = call.arguments as int;
              final saved = diskData();
              expect((saved['timer'] as Map)['phase'], 'idle');
              expect((saved['timer'] as Map)['lastNativeActionId'], id);
              expect(saved['logs'], hasLength(1));
              if (++ackAttempts == 1) {
                ordering.add('ack:error');
                throw PlatformException(code: 'journal_io');
              }
              journal.removeWhere((action) => (action['id'] as int) <= id);
              ordering.add('ack:$id');
            }
            if (call.method == 'completeTimer') {
              expect((diskData()['timer'] as Map)['phase'], 'idle');
              expect(diskData()['logs'], hasLength(1));
              expect(journal, isEmpty);
              ordering.add('complete');
              completions++;
            }
            return null;
          });

          await expectLater(
            controller.load(),
            failWrite
                ? throwsStateError
                : throwsA(
                    isA<PlatformException>().having(
                      (error) => error.code,
                      'code',
                      'journal_io',
                    ),
                  ),
          );
          expect(controller.phase, TimerPhase.idle);
          final completedLog = controller.logs.single;
          expect(completedLog.actualSeconds, 60);
          expect(completedLog.startedAt, start);
          expect(completedLog.endedAt, end);
          expect(writeAttempts, 1);
          expect(ackAttempts, failWrite ? 0 : 1);
          expect(completions, 0);
          expect(journal, failWrite ? isEmpty : hasLength(1));
          expect(
            ordering,
            failWrite ? ['write:false'] : ['save:1', 'ack:error'],
          );
          if (failWrite) expect(disk[key], original);

          await controller.refreshNativeTimerActions();
          expect(controller.phase, TimerPhase.idle);
          expect(controller.logs, [completedLog]);
          expect(diskData()['logs'], [completedLog.toJson()]);
          expect((diskData()['timer'] as Map)['phase'], 'idle');
          expect(
            (diskData()['timer'] as Map)['lastNativeActionId'],
            failWrite ? 0 : 1,
          );
          expect(journal, isEmpty);
          expect(writeAttempts, 2);
          expect(ackAttempts, failWrite ? 0 : 2);
          expect(completions, 1);
          expect(
            ordering,
            failWrite
                ? ['write:false', 'save:2', 'complete']
                : ['save:1', 'ack:error', 'save:2', 'ack:1', 'complete'],
          );

          final settledOrdering = ordering.toList();
          await controller.refreshNativeTimerActions();
          expect(ordering, settledOrdering);
          expect(completions, 1);
          expect(controller.logs, [completedLog]);
          expect(diskData()['logs'], [completedLog.toJson()]);
        } finally {
          controller.dispose();
          messenger.setMockMethodCallHandler(preferencesChannel, null);
          messenger.setMockMethodCallHandler(nativeChannel, null);
          preferencesChannel.setMethodCallHandler(null);
          nativeChannel.setMethodCallHandler(null);
          SharedPreferences.resetStatic();
        }
      },
    );
  }
}
