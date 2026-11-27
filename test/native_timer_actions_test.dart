import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tomatolog/services/app_platform_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('tomatolog/platform');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    channel.setMethodCallHandler(null);
  });

  test(
    'journal reads do not consume and ack retains actions appended later',
    () async {
      final journal = <Map<String, Object?>>[
        {'id': 100, 'atMillis': 1000, 'paused': true, 'sessionId': 'run'},
      ];
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'getTimerActions') return journal.toList();
        if (call.method == 'ackTimerActions') {
          expect(call.arguments, isA<int>());
          journal.removeWhere(
            (action) => (action['id'] as int) <= (call.arguments as int),
          );
        }
        return null;
      });
      final platform = AppPlatformService();
      final first = await platform.getTimerActions();
      expect(first.single, journal.single);
      expect(await platform.getTimerActions(), first);
      expect(calls.map((call) => call.method), [
        'getTimerActions',
        'getTimerActions',
      ]);
      journal.add({
        'id': 101,
        'atMillis': 1001,
        'paused': false,
        'sessionId': 'run',
      });
      await platform.ackTimerActions(first.single['id'] as int);
      expect(await platform.getTimerActions(), [journal.single]);
      expect(journal.single['id'], 101);
      expect(calls[2].arguments, 100);
    },
  );

  test(
    'native batch watermark survives a delivery gap and later appends',
    () async {
      final journal = <Map<String, Object?>>[
        {'id': 10, 'atMillis': 900, 'paused': false, 'sessionId': 'run'},
      ];
      final captured = Completer<void>();
      final release = Completer<void>();
      var reads = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'getTimerActions') {
          final batch = <String, Object?>{
            'actions': [
              for (final action in journal) {...action},
            ],
            'readAtMillis': reads++ == 0 ? 1000 : 1002,
          };
          if (reads == 1) {
            captured.complete();
            await release.future;
          }
          return batch;
        }
        if (call.method == 'ackTimerActions') {
          journal.removeWhere(
            (action) => (action['id'] as int) <= (call.arguments as int),
          );
        }
        return null;
      });
      final platform = AppPlatformService();
      final pending = platform.getTimerActionBatch();
      await captured.future;
      journal.add({
        'id': 11,
        'atMillis': 1001,
        'paused': true,
        'sessionId': 'run',
      });
      release.complete();
      final batch = await pending;
      expect(batch.readAtMillis, 1000);
      expect(batch.actions.single['id'], 10);
      await platform.ackTimerActions(batch.actions.single['id'] as int);
      expect(await platform.getTimerActions(), [journal.single]);
      expect(journal.single['id'], 11);
    },
  );

  test(
    'legacy and absent batch barriers use request start, not reply time',
    () async {
      final platform = AppPlatformService();
      for (final missing in [false, true]) {
        final entered = Completer<void>();
        final release = Completer<void>();
        late int enteredAtMillis;
        messenger.setMockMethodCallHandler(channel, (_) async {
          enteredAtMillis = DateTime.now().millisecondsSinceEpoch;
          entered.complete();
          await release.future;
          if (missing) throw MissingPluginException();
          return <Object?>[];
        });
        final before = DateTime.now().millisecondsSinceEpoch;
        final pending = platform.getTimerActionBatch();
        await entered.future;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        release.complete();
        final batch = await pending;
        expect(batch.readAtMillis, inInclusiveRange(before, enteredAtMillis));
        expect(batch.actions, isEmpty);
      }
    },
  );

  test(
    'new journal callback covers ready gap without pause/open navigation',
    () async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'getTimerActions') {
          return [
            {'id': 200, 'atMillis': 2000, 'paused': true, 'sessionId': 'run'},
          ];
        }
        return null;
      });
      var callbacks = 0;
      final legacy = <String>[];
      final platform = AppPlatformService();
      await platform.listenForNotificationActions(
        () => legacy.add('stop'),
        onPause: () => legacy.add('pause'),
        onOpenTimer: () => legacy.add('open'),
        onTimerActions: () async {
          callbacks++;
          expect((await platform.getTimerActions()).single['paused'], true);
        },
      );
      expect(calls, [
        'consumeNotificationAction',
        'getTimerActions',
        'consumeWidgetPlanAction',
      ]);
      await messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('timerActionsChanged'),
        ),
        (_) {},
      );
      expect(callbacks, 2);
      expect(legacy, isEmpty);
      expect(calls.where((method) => method == 'ackTimerActions'), isEmpty);
    },
  );

  test(
    'journal tolerates old native plugins and ignores malformed action rows',
    () async {
      final platform = AppPlatformService();
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => throw MissingPluginException(),
      );
      expect(await platform.getTimerActions(), isEmpty);
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => [
          null,
          {'id': 'bad', 'atMillis': 1, 'paused': true, 'sessionId': 'run'},
          {'id': 1, 'atMillis': 1, 'paused': 'bad', 'sessionId': 'run'},
          {'id': 2, 'atMillis': 1, 'paused': false, 'sessionId': 'run'},
        ],
      );
      expect(await platform.getTimerActions(), [
        {'id': 2, 'atMillis': 1, 'paused': false, 'sessionId': 'run'},
      ]);
    },
  );

  test(
    'journal failures are neither empty reads nor successful acks',
    () async {
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => throw PlatformException(code: 'journal_io'),
      );
      final platform = AppPlatformService();
      await expectLater(
        platform.getTimerActions(),
        throwsA(isA<PlatformException>()),
      );
      await expectLater(
        platform.ackTimerActions(1),
        throwsA(isA<PlatformException>()),
      );
    },
  );

  test(
    'session and explicit epoch reach both native clocks unchanged',
    () async {
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
      for (final floating in [false, true]) {
        for (final countUp in [false, true]) {
          await _show(
            AppPlatformService(),
            floating: floating,
            countUp: countUp,
            iconKey: 'work',
            timeBaseMillis: 1700000000123,
          );
        }
      }
      expect(calls, hasLength(4));
      for (final call in calls) {
        final arguments = call.arguments as Map;
        expect(arguments['sessionId'], 'run');
        expect(arguments['timeBaseMillis'], 1700000000123);
        expect(arguments['snapshotAtMillis'], isA<int>());
        expect(arguments['countUp'], isA<bool>());
      }
    },
  );

  test(
    'default epoch is captured before icons and changed events invalidate pending floating updates',
    () async {
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
      final platform = AppPlatformService();
      var callbacks = 0;
      await platform.listenForNotificationActions(
        () {},
        onTimerActions: () async {
          callbacks++;
        },
      );
      for (final invalidate in [false, true]) {
        final requested = Completer<void>();
        final response = Completer<http.Response>();
        var requests = 0;
        await http.runWithClient(
          () async {
            final showing = Future.wait([
              _show(
                platform,
                floating: false,
                countUp: false,
                iconKey: 'test:epoch-$invalidate-notification',
              ),
              _show(
                platform,
                floating: true,
                countUp: true,
                iconKey: 'test:epoch-$invalidate-floating',
              ),
            ]);
            await requested.future;
            if (invalidate) {
              await messenger.handlePlatformMessage(
                channel.name,
                const StandardMethodCodec().encodeMethodCall(
                  const MethodCall('timerActionsChanged'),
                ),
                (_) {},
              );
            }
            response.complete(
              http.Response(
                '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24"><path d="M0 0h24v24H0z"/></svg>',
                200,
              ),
            );
            await showing;
          },
          () => MockClient((_) {
            if (++requests == 2) requested.complete();
            return response.future;
          }),
        );
      }
      final showing = calls
          .where((call) => call.method.startsWith('show'))
          .toList();
      expect(showing.map((call) => call.method), [
        'showTimer',
        'showFloatingTimer',
        'showTimer',
      ]);
      for (final call in showing) {
        final arguments = call.arguments as Map;
        expect(
          arguments['timeBaseMillis'],
          (arguments['snapshotAtMillis'] as int) +
              (arguments['countUp'] == true ? -123 : 300) * 1000,
        );
      }
      expect(callbacks, 2);
    },
  );
}

Future<void> _show(
  AppPlatformService platform, {
  required bool floating,
  required bool countUp,
  required String iconKey,
  int? timeBaseMillis,
}) {
  if (floating) {
    return platform.showFloatingTimer(
      categoryName: '测试',
      iconKey: iconKey,
      colorValue: 0xff000000,
      remainingSeconds: 300,
      elapsedSeconds: 123,
      countUp: countUp,
      sessionId: 'run',
      timeBaseMillis: timeBaseMillis,
    );
  }
  return platform.showTimer(
    categoryName: '测试',
    iconKey: iconKey,
    colorValue: 0xff000000,
    remainingSeconds: 300,
    elapsedSeconds: 123,
    phase: 'running',
    currentCycle: 1,
    cycleCount: 2,
    currentGroup: 1,
    groupCount: 2,
    focusSeconds: 300,
    intervalSeconds: 60,
    longIntervalSeconds: 120,
    countUp: countUp,
    sessionId: 'run',
    timeBaseMillis: timeBaseMillis,
  );
}
