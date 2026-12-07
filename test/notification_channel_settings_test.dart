import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomatolog/controllers/app_controller.dart';
import 'package:tomatolog/screens/settings_screen.dart';
import 'package:tomatolog/services/app_platform_service.dart';
import 'package:tomatolog/services/app_storage.dart';

const _channel = MethodChannel('tomatolog/platform');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<({AppController controller, List<String> calls})> pumpSettings(
    WidgetTester tester, {
    required Map<String, Object?> status,
  }) async {
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
          switch (call.method) {
            case 'notificationStatus':
              return status;
            case 'openCompletionNotificationSettings':
              calls.add(call.method);
              return null;
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, null),
    );
    await tester.binding.setSurfaceSize(const Size(400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final controller = AppController(MemoryAppStorage(), AppPlatformService());
    await controller.load();
    await tester.pumpWidget(
      MaterialApp(home: SettingsScreen(controller: controller)),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('settings-lockscreen-banner')),
      200,
    );
    await tester.pumpAndSettle();
    return (controller: controller, calls: calls);
  }

  testWidgets(
    'warns when the ROM turned off banner or lock screen',
    (tester) async {
      final settings = await pumpSettings(
        tester,
        status: const {
          'granted': true,
          'channelHigh': false,
          'lockscreenVisible': true,
          'miui': true,
        },
      );

      expect(find.text('锁屏与横幅', skipOffstage: false), findsOneWidget);
      expect(
        find.text('系统关掉了横幅或锁屏显示，点这里去打开', skipOffstage: false),
        findsOneWidget,
      );
      expect(find.text('去开启', skipOffstage: false), findsOneWidget);
      expect(
        find.textContaining('小米系统不提供自定义通知音', skipOffstage: false),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('settings-lockscreen-banner')));
      await tester.pumpAndSettle();
      expect(settings.calls, ['openCompletionNotificationSettings']);
      settings.controller.dispose();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'stays quiet once the channel allows banners',
    (tester) async {
      final quiet = await pumpSettings(
        tester,
        status: const {
          'granted': true,
          'channelHigh': true,
          'lockscreenVisible': true,
          'miui': false,
        },
      );

      expect(
        find.text('系统已允许提醒出现在锁屏和横幅上', skipOffstage: false),
        findsOneWidget,
      );
      expect(find.text('已开启', skipOffstage: false), findsOneWidget);
      expect(
        find.textContaining('小米系统不提供自定义通知音', skipOffstage: false),
        findsNothing,
      );
      quiet.controller.dispose();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
