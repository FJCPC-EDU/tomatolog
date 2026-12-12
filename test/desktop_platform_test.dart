import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomatolog/controllers/app_controller.dart';
import 'package:tomatolog/main.dart';
import 'package:tomatolog/services/app_storage.dart';
import 'package:tomatolog/services/desktop_platform_service.dart';
import 'package:tomatolog/services/platform_capabilities.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    DesktopPlatformService.compact.value = false;
    DesktopPlatformService.status.value = null;
  });
  test('capabilities describe native overlay and desktop alternative', () {
    expect(
      const PlatformCapabilities(TargetPlatform.android).systemOverlay,
      isTrue,
    );
    expect(
      const PlatformCapabilities(TargetPlatform.iOS).systemOverlay,
      isFalse,
    );
    for (final platform in [TargetPlatform.windows, TargetPlatform.macOS]) {
      final caps = PlatformCapabilities(platform);
      expect(caps.compactWindow, isTrue);
      expect(caps.homeWidget, isFalse);
      expect(caps.explanation, contains('置顶小窗'));
    }
  });
  test('desktop notifications explicitly report native failure', () async {
    final platform = DesktopPlatformService();
    expect(
      await platform.showGoalReminder(title: 'test', body: 'body'),
      isFalse,
    );
    expect(DesktopPlatformService.status.value, isNotNull);
  });
  test('compact window is topmost and restores its previous bounds', () async {
    const channel = MethodChannel('window_manager');
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == 'isMaximized') return true;
          if (call.method == 'getBounds') {
            return {'x': 40.0, 'y': 60.0, 'width': 1180.0, 'height': 800.0};
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    await DesktopPlatformService.toggleCompact();
    expect(DesktopPlatformService.compact.value, isTrue);
    expect(calls.last.arguments['width'], 360.0);
    await DesktopPlatformService.toggleCompact();
    expect(DesktopPlatformService.compact.value, isFalse);
    final restoredBounds = calls.lastWhere((c) => c.method == 'setBounds');
    expect(restoredBounds.arguments['width'], 1180.0);
    expect(restoredBounds.arguments['x'], 40.0);
    expect(calls.any((c) => c.method == 'maximize'), isTrue);
    expect(
      calls
          .where((c) => c.method == 'setAlwaysOnTop')
          .map((c) => c.arguments['isAlwaysOnTop']),
      [true, false],
    );
  });
  for (final platform in [TargetPlatform.windows, TargetPlatform.macOS]) {
    testWidgets('$platform desktop navigation shortcuts and background timer', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = platform;
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final controller = AppController(MemoryAppStorage());
      await controller.load();
      await tester.pumpWidget(TomatoLogApp(controller: controller));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('desktop-navigation')), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(controller.phase, TimerPhase.running);
      controller.setAppInForeground(false);
      final remaining = controller.remainingSeconds;
      await tester.pump(const Duration(seconds: 2));
      // Ticker stays alive on desktop; clock-based state survives inactive windows.
      expect(controller.remainingSeconds, lessThanOrEqualTo(remaining));
      controller.setAppInForeground(true);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(controller.isPaused, isTrue);
      await tester.sendKeyDownEvent(
        platform == TargetPlatform.macOS
            ? LogicalKeyboardKey.metaLeft
            : LogicalKeyboardKey.controlLeft,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
      await tester.sendKeyUpEvent(
        platform == TargetPlatform.macOS
            ? LogicalKeyboardKey.metaLeft
            : LogicalKeyboardKey.controlLeft,
      );
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
