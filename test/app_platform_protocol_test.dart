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
    'native timer actions share hot/cold dispatch and retain plan opens',
    () async {
      String? pending;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'consumeNotificationAction') return pending;
        if (call.method == 'consumeWidgetPlanAction') return 'cold-plan';
        return null;
      });
      final actions = <String>[];
      final platform = AppPlatformService();
      for (final action in ['stopTimer', 'toggleTimerPause', 'openTimer']) {
        pending = action;
        actions.clear();
        await platform.listenForNotificationActions(
          () => actions.add('stopTimer'),
          onPause: () => actions.add('toggleTimerPause'),
          onOpenTimer: () => actions.add('openTimer'),
          onOpenPlan: (id) => actions.add('plan:$id'),
        );
        expect(actions, [action, 'plan:cold-plan']);
        actions.clear();
        await messenger.handlePlatformMessage(
          channel.name,
          const StandardMethodCodec().encodeMethodCall(MethodCall(action)),
          (_) {},
        );
        expect(actions, [action]);
      }
      await messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('openPlanTimer', 'hot-plan'),
        ),
        (_) {},
      );
      expect(actions, ['openTimer', 'plan:hot-plan']);
      pending = 'toggleTimerPause';
      await platform.listenForNotificationActions(
        () => actions.add('stopTimer'),
      );
      expect(actions, ['openTimer', 'plan:hot-plan']);
    },
  );

  test('native timer starts before an online icon is available', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    const iconKey = 'test:notification-cache';
    final platform = AppPlatformService();
    final response = Completer<http.Response>();
    var requests = 0;
    await http.runWithClient(
      () async {
        try {
          await _show(
            platform,
            floating: false,
            iconKey: iconKey,
          ).timeout(const Duration(seconds: 2));
          expect(calls.map((call) => call.method), ['showTimer']);
          expect(calls.single.arguments, isNot(contains('icon')));
          expect(calls.single.arguments['remainingSeconds'], 300);
          expect(calls.single.arguments['elapsedSeconds'], 123);

          final floating = _show(platform, floating: true, iconKey: iconKey);
          response.complete(_icon());
          await floating;
          expect(calls.map((call) => call.method), [
            'showTimer',
            'showFloatingTimer',
          ]);
          await _show(platform, floating: false, iconKey: iconKey);
          expect(calls.last.arguments['icon'], isA<Uint8List>());
          expect(requests, 1);
        } finally {
          if (!response.isCompleted) response.complete(_icon());
        }
      },
      () => MockClient((_) {
        requests++;
        return response.future;
      }),
    );
  });

  test(
    'slow floating icons freeze paused snapshots but running clocks still compensate',
    () async {
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
      final cases = [
        for (final countUp in [false, true])
          for (final paused in [false, true]) (countUp, paused),
      ];
      final requested = Completer<void>();
      final response = Completer<http.Response>();
      var requests = 0;
      await http.runWithClient(
        () async {
          final showing = Future.wait([
            for (var i = 0; i < cases.length; i++)
              _show(
                AppPlatformService(),
                floating: true,
                countUp: cases[i].$1,
                paused: cases[i].$2,
                iconKey: 'test:paused-clock-$i',
              ),
          ]);
          await requested.future;
          await Future<void>.delayed(const Duration(seconds: 2));
          response.complete(_icon());
          await showing;
        },
        () => MockClient((_) {
          if (++requests == cases.length) requested.complete();
          return response.future;
        }),
      );
      expect(calls, hasLength(cases.length));
      for (final call in calls) {
        final arguments = call.arguments as Map;
        final countUp = arguments['countUp'] == true;
        final paused = arguments['paused'] == true;
        expect(arguments['paused'], isA<bool>());
        expect(
          arguments['remainingSeconds'],
          countUp
              ? 0
              : paused
              ? 300
              : lessThan(300),
        );
        expect(
          arguments['elapsedSeconds'],
          countUp && !paused ? greaterThanOrEqualTo(125) : 123,
        );
      }
    },
  );

  test(
    'cancellation generations discard pending paused icon updates',
    () async {
      for (final operation in [
        'cancelTimer',
        'completeTimer',
        'hideFloatingTimer',
      ]) {
        final calls = <MethodCall>[];
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return null;
        });
        final platform = AppPlatformService();
        final requested = Completer<void>();
        final response = Completer<http.Response>();
        var requests = 0;
        final floatingOnly = operation == 'hideFloatingTimer';
        await http.runWithClient(
          () async {
            final showing = Future.wait([
              if (!floatingOnly)
                _show(
                  platform,
                  floating: false,
                  paused: true,
                  iconKey: 'test:$operation-notification',
                ),
              _show(
                platform,
                floating: true,
                paused: true,
                iconKey: 'test:$operation-floating',
              ),
            ]);
            await requested.future;
            switch (operation) {
              case 'cancelTimer':
                await platform.cancelTimer();
              case 'completeTimer':
                await platform.completeTimer();
              case 'hideFloatingTimer':
                await platform.hideFloatingTimer();
            }
            response.complete(_icon());
            await showing;
          },
          () => MockClient((_) {
            if (++requests == (floatingOnly ? 1 : 2)) requested.complete();
            return response.future;
          }),
        );
        expect(calls.map((call) => call.method), [
          if (!floatingOnly) 'showTimer',
          operation,
        ]);
      }
    },
  );

  test(
    'system accent preserves unsigned ARGB and supports absent platform colors',
    () async {
      int? accent = 0xff1a73e8;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'getSystemAccentColor');
        return accent;
      });
      final platform = AppPlatformService();
      expect(await platform.getSystemAccentColor(), 0xff1a73e8);
      accent = null;
      expect(await platform.getSystemAccentColor(), isNull);
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => throw MissingPluginException(),
      );
      expect(await platform.getSystemAccentColor(), isNull);
    },
  );
}

Future<void> _show(
  AppPlatformService platform, {
  required bool floating,
  required String iconKey,
  bool countUp = false,
  bool paused = false,
}) {
  if (floating) {
    return platform.showFloatingTimer(
      categoryName: '测试',
      iconKey: iconKey,
      colorValue: 0xff000000,
      remainingSeconds: 300,
      countUp: countUp,
      elapsedSeconds: 123,
      paused: paused,
    );
  }
  return platform.showTimer(
    categoryName: '测试',
    iconKey: iconKey,
    colorValue: 0xff000000,
    remainingSeconds: 300,
    phase: 'running',
    currentCycle: 1,
    cycleCount: 2,
    currentGroup: 1,
    groupCount: 2,
    focusSeconds: 300,
    intervalSeconds: 60,
    longIntervalSeconds: 120,
    countUp: countUp,
    elapsedSeconds: 123,
    paused: paused,
  );
}

http.Response _icon() => http.Response(
  '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24">'
  '<path d="M0 0h24v24H0z"/></svg>',
  200,
);
