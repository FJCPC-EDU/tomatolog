import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tomatolog/controllers/app_controller.dart';
import 'package:tomatolog/main.dart';
import 'package:tomatolog/services/app_storage.dart';
import 'package:tomatolog/services/desktop_platform_service.dart';
import 'package:tomatolog/services/desktop_ui_scale.dart';
import 'package:tomatolog/services/platform_capabilities.dart';
import 'package:tomatolog/widgets/desktop_workspace.dart';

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
  test('desktop UI scale follows the whole window and compact window size', () {
    expect(desktopUiScaleFor(const Size(1180, 800)), 1);
    expect(desktopUiScaleFor(const Size(1770, 1200)), 1.5);
    expect(desktopUiScaleFor(const Size(590, 400)), 0.7);
    expect(desktopUiScaleFor(const Size(360, 260), compact: true), 1);
    expect(desktopUiScaleFor(const Size(720, 520), compact: true), 2);
  });
  testWidgets('app text baseline neutralises material double underline fallback', (
    tester,
  ) async {
    // Reproduces exactly what WidgetsApp does: the routed subtree is wrapped in
    // DefaultTextStyle(_errorTextStyle = yellow double underline). The app's
    // builder merges kAppTextBaseline on top, which must remove the underline.
    const errorStyle = TextStyle(
      decoration: TextDecoration.underline,
      decorationColor: Color(0xFFFFFF00),
      decorationStyle: TextDecorationStyle.double,
    );
    TextStyle resolved = const TextStyle();
    await tester.pumpWidget(
      DefaultTextStyle(
        style: errorStyle,
        child: DefaultTextStyle.merge(
          style: kAppTextBaseline,
          child: Builder(
            builder: (context) {
              resolved = DefaultTextStyle.of(context).style;
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
    expect(resolved.decoration, isNot(TextDecoration.underline));
  });

  test('desktop window rectangle is remembered and restored', () async {
    SharedPreferences.setMockInitialValues({});
    const channel = MethodChannel('window_manager');
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == 'isMaximized') return false;
          if (call.method == 'getBounds') {
            return {'x': 120.0, 'y': 80.0, 'width': 1000.0, 'height': 700.0};
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    await DesktopPlatformService.saveWindowState();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getDouble('desktop.window.x'), 120.0);
    expect(prefs.getDouble('desktop.window.y'), 80.0);
    expect(prefs.getDouble('desktop.window.width'), 1000.0);
    expect(prefs.getDouble('desktop.window.height'), 700.0);
    expect(prefs.getBool('desktop.window.maximized'), isFalse);

    expect(await DesktopPlatformService.restoreWindowState(), isTrue);
    final setBounds = calls.lastWhere((c) => c.method == 'setBounds');
    expect(setBounds.arguments['x'], 120.0);
    expect(setBounds.arguments['width'], 1000.0);
  });

  test('restore ignores an out-of-range saved rectangle', () async {
    SharedPreferences.setMockInitialValues({
      'desktop.window.x': -999999.0,
      'desktop.window.y': 0.0,
      'desktop.window.width': 1000.0,
      'desktop.window.height': 700.0,
    });
    const channel = MethodChannel('window_manager');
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
    expect(await DesktopPlatformService.restoreWindowState(), isFalse);
    expect(calls.any((c) => c.method == 'setBounds'), isFalse);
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
  test('closing while compact preserves the normal window rectangle', () async {
    SharedPreferences.setMockInitialValues({});
    const channel = MethodChannel('window_manager');
    var compact = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'isMaximized') return false;
          if (call.method == 'getBounds') {
            return compact
                ? {'x': 10.0, 'y': 20.0, 'width': 360.0, 'height': 260.0}
                : {'x': 40.0, 'y': 60.0, 'width': 1180.0, 'height': 800.0};
          }
          if (call.method == 'setSize') compact = true;
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    await DesktopPlatformService.toggleCompact();
    await DesktopPlatformService.saveWindowState();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getDouble('desktop.window.x'), 40.0);
    expect(prefs.getDouble('desktop.window.y'), 60.0);
    expect(prefs.getDouble('desktop.window.width'), 1180.0);
    expect(prefs.getDouble('desktop.window.height'), 800.0);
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
      expect(
        DefaultTextStyle.of(
          tester.element(find.byType(DesktopWorkspace)),
        ).style.decoration,
        TextDecoration.none,
      );
      for (final element in find.byType(Text).evaluate()) {
        final text = element.widget as Text;
        expect(
          element.findAncestorWidgetOfExactType<Material>(),
          isNotNull,
          reason: 'Material ancestor missing for text="${text.data}"',
        );
        final resolvedStyle = DefaultTextStyle.of(
          element,
        ).style.merge(text.style);
        expect(
          resolvedStyle.decoration,
          isNot(anyOf(TextDecoration.underline, TextDecoration.overline)),
          reason: 'text="${text.data}" platform=$platform',
        );
      }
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

  testWidgets('desktop workspace reflows and scales at window size changes', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final controller = AppController(MemoryAppStorage());
    await controller.load();
    for (final size in [const Size(760, 600), const Size(1440, 900)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(TomatoLogApp(controller: controller));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('desktop-navigation')),
        size.width >= 900 ? findsOneWidget : findsNothing,
      );
      expect(tester.takeException(), isNull, reason: 'window size=$size');
    }

    DesktopPlatformService.compact.value = true;
    tester.view.physicalSize = const Size(360, 260);
    await tester.pumpWidget(TomatoLogApp(controller: controller));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('desktop-compact-toggle')), findsNothing);
    expect(tester.takeException(), isNull, reason: 'compact window 360x260');

    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('desktop painted text scales with full and compact windows', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    tester.view.devicePixelRatio = 1;
    final controller = AppController(MemoryAppStorage());
    await controller.load();
    tester.view.physicalSize = const Size(1180, 800);
    await tester.pumpWidget(TomatoLogApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.text('计时').first);
    await tester.pumpAndSettle();

    Future<double> paintScaleFor(Size size, String text) async {
      tester.view.physicalSize = size;
      await tester.pumpWidget(TomatoLogApp(controller: controller));
      await tester.pumpAndSettle();
      final textElement = tester.element(find.text(text).first);
      final renderBox = textElement.findRenderObject()! as RenderBox;
      return renderBox.getTransformTo(null).getMaxScaleOnAxis();
    }

    expect(await paintScaleFor(const Size(1180, 800), 'Tomatolog · 番茄日志'), 1);
    expect(
      await paintScaleFor(const Size(1770, 1200), 'Tomatolog · 番茄日志'),
      1.5,
    );

    DesktopPlatformService.compact.value = true;
    expect(await paintScaleFor(const Size(360, 260), '开始'), 1);
    expect(await paintScaleFor(const Size(540, 390), '开始'), 1.5);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
    debugDefaultTargetPlatformOverride = null;
  });
}
