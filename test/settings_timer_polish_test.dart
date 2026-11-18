import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_colorpicker/flutter_colorpicker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomatolog/controllers/app_controller.dart';
import 'package:tomatolog/screens/settings_screen.dart';
import 'package:tomatolog/screens/timer_screen.dart';
import 'package:tomatolog/services/app_storage.dart';

const _primary = Key('timer-primary-button');
const _countUp = Key('timer-count-up-switch');
const _floating = Key('timer-floating-switch');
const _systemAccent = Key('settings-system-accent-switch');
const _accentPicker = Key('settings-accent-picker-button');
const _presetHint = '长按修改配置名';
const _accentValues = [
  AppController.defaultAccentColorValue,
  0xFFF59E0B,
  0xFF19A974,
  0xFF138DAB,
  0xFF4D7CFE,
  0xFF8B5CF6,
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final android = TargetPlatformVariant.only(TargetPlatform.android);

  for (final width in [320.0, 360.0]) {
    for (final scale in [1.0, 1.5, 2.0]) {
      testWidgets(
        'theme segments stay equal and single-line at $width/$scale',
        (tester) async {
          final storage = MemoryAppStorage();
          final controller = AppController(storage);
          try {
            await controller.load();
            await _pumpScreen(
              tester,
              controller,
              width: width,
              scale: scale,
              settings: true,
            );
            final segments = find.byType(SegmentedButton<AppThemePreference>);
            final buttons = find.descendant(
              of: segments,
              matching: find.byType(TextButton),
            );
            expect(buttons, findsNWidgets(3));
            final sizes = buttons.evaluate().map(
              (element) => (element.renderObject! as RenderBox).size,
            );
            for (final size in sizes) {
              expect(size.width, closeTo((width - 40) / 3, 0.01));
              expect(size.height, sizes.first.height);
            }
            for (final (name, preference) in const [
              ('浅色', AppThemePreference.light),
              ('纯黑', AppThemePreference.dark),
              ('跟随系统', AppThemePreference.system),
            ]) {
              final label = find.text(name);
              final text = tester.widget<Text>(label);
              expect(text.maxLines, 1);
              expect(text.softWrap, isFalse);
              expect(
                tester.renderObject<RenderParagraph>(label).didExceedMaxLines,
                isFalse,
              );
              final painted = _paintRect(tester, label);
              final segment = _paintRect(
                tester,
                find
                    .ancestor(of: label, matching: find.byType(TextButton))
                    .first,
              );
              expect(painted.left, greaterThanOrEqualTo(segment.left));
              expect(painted.right, lessThanOrEqualTo(segment.right));
              expect(painted.height, greaterThanOrEqualTo(16));
              await tester.tap(label);
              await tester.pumpAndSettle();
              expect(controller.themePreference, preference);
              await controller.exportPortableData();
              expect(storage.value!['themePreference'], preference.name);
              expect(
                tester
                    .widget<SegmentedButton<AppThemePreference>>(segments)
                    .selected,
                {preference},
              );
            }
            expect(tester.takeException(), isNull);
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            controller.dispose();
            await tester.binding.setSurfaceSize(null);
          }
        },
      );

      testWidgets('timer dial fits and footer scrolls at $width/$scale', (
        tester,
      ) async {
        final controller = AppController(MemoryAppStorage());
        try {
          await controller.load();
          controller
            ..setGroupCount(10)
            ..setCycleCount(10)
            ..setIntervalMinutes(60)
            ..setLongIntervalMinutes(60);
          await _pumpScreen(tester, controller, width: width, scale: scale);
          final ring = find.byType(CircularProgressIndicator);
          final dial = _paintRect(tester, ring);
          expect(tester.getSize(ring), const Size.square(248));
          expect(dial.left - 8, greaterThanOrEqualTo(16));
          expect(dial.right + 8, lessThanOrEqualTo(width - 16));
          final category = find
              .ancestor(
                of: find.byType(DropdownButtonHideUnderline),
                matching: find.byType(Container),
              )
              .first;
          expect(
            dial.top - _paintRect(tester, category).bottom,
            closeTo(24, 0.01),
          );
          final preset = find.byKey(const Key('timer-preset-0'));
          expect(
            _paintRect(tester, preset).top - dial.bottom,
            greaterThanOrEqualTo(24),
          );
          for (final label in ['正计时', '悬浮倒计时']) {
            final textFinder = find.text(label);
            final column = find
                .ancestor(
                  of: textFinder,
                  matching: find.byWidgetPredicate(
                    (widget) => widget is SizedBox && widget.width == 72,
                  ),
                )
                .first;
            expect(tester.getSize(column).width, 72);
            expect(tester.widget<Text>(textFinder).maxLines, 1);
            expect(tester.widget<Text>(textFinder).softWrap, isFalse);
            final painted = _paintRect(tester, textFinder);
            expect(dial.contains(painted.topLeft), isTrue);
            expect(dial.contains(painted.bottomRight), isTrue);
          }
          for (final key in [_countUp, _floating]) {
            final toggle = find.byKey(key);
            expect(tester.getSize(toggle).height, 28);
            final transform = tester.widget<Transform>(
              find.ancestor(of: toggle, matching: find.byType(Transform)).first,
            );
            expect(transform.transform.entry(0, 0), 0.68);
            expect(transform.transform.entry(1, 1), 0.68);
          }
          final clock = _paintRect(
            tester,
            find.byKey(const Key('timer-clock')),
          );
          expect(clock.left, greaterThanOrEqualTo(dial.left + 39.99));
          expect(clock.right, lessThanOrEqualTo(dial.right - 39.99));
          expect(clock.top, greaterThanOrEqualTo(dial.top));
          expect(clock.bottom, lessThanOrEqualTo(dial.bottom));
          expect(clock.height, greaterThanOrEqualTo(32));
          expect(tester.takeException(), isNull);

          final scroll = tester.state<ScrollableState>(find.byType(Scrollable));
          expect(scroll.position.maxScrollExtent, greaterThan(0));
          await tester.ensureVisible(find.text('间隔计入统计'));
          await tester.pumpAndSettle();
          expect(find.text('间隔计入统计').hitTestable(), findsOneWidget);
          final viewport = _paintRect(
            tester,
            find.byType(SingleChildScrollView),
          );
          final footer = _paintRect(tester, find.text('间隔计入统计'));
          expect(footer.bottom, lessThanOrEqualTo(viewport.bottom));
          await tester.tap(find.text('间隔计入统计'));
          await tester.pumpAndSettle();
          expect(controller.recordIntervals, isTrue);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          controller.dispose();
          await tester.binding.setSurfaceSize(null);
        }
      }, variant: android);
    }
  }

  testWidgets(
    'built-in colors leave system mode and HSV keeps cancel/save persistence',
    (tester) async {
      final storage = MemoryAppStorage();
      final controller = AppController(storage);
      try {
        await controller.load();
        await _pumpScreen(
          tester,
          controller,
          width: 320,
          scale: 2,
          settings: true,
        );
        await tester.tap(find.byKey(_systemAccent));
        await tester.pumpAndSettle();
        expect(controller.useSystemAccentColor, isTrue);
        for (final value in _accentValues) {
          expect(
            tester
                .widget<IconButton>(find.byKey(Key('settings-accent-$value')))
                .isSelected,
            isFalse,
          );
        }
        // The default swatch equals the system fallback; selecting it must still exit system mode.
        for (final value in _accentValues) {
          final swatch = find.byKey(Key('settings-accent-$value'));
          await tester.ensureVisible(swatch);
          await tester.tap(swatch);
          await tester.pumpAndSettle();
          expect(controller.accentColorValue, value);
          expect(controller.useSystemAccentColor, isFalse);
          for (final candidate in _accentValues) {
            expect(
              tester
                  .widget<IconButton>(
                    find.byKey(Key('settings-accent-$candidate')),
                  )
                  .isSelected,
              candidate == value,
            );
          }
          expect(
            find.descendant(
              of: swatch,
              matching: find.byIcon(Icons.check_rounded),
            ),
            findsOneWidget,
          );
          await controller.exportPortableData();
          expect(storage.value!['accentColorValue'], value);
          expect(storage.value!['useSystemAccentColor'], isFalse);
        }
        await tester.scrollUntilVisible(find.byKey(_systemAccent), -120);
        await tester.tap(find.byKey(_systemAccent));
        await tester.pumpAndSettle();
        final systemColor = controller.accentColorValue;
        const hsv = HSVColor.fromAHSV(0.3, 197.25, 0.63, 0.87);
        await tester.scrollUntilVisible(find.byKey(_accentPicker), 120);
        await tester.tap(find.byKey(_accentPicker));
        await tester.pumpAndSettle();
        tester
            .widget<ColorPickerHueRing>(find.byType(ColorPickerHueRing))
            .onColorChanged(hsv);
        await tester.pump();
        expect(controller.accentColorValue, systemColor);
        await tester.tap(_dialogAction('取消'));
        await tester.pumpAndSettle();
        expect(controller.useSystemAccentColor, isTrue);
        expect(controller.accentColorValue, systemColor);

        await tester.tap(find.byKey(_accentPicker));
        await tester.pumpAndSettle();
        tester
            .widget<ColorPickerArea>(find.byType(ColorPickerArea))
            .onColorChanged(hsv);
        await tester.pump();
        expect(controller.useSystemAccentColor, isTrue);
        await tester.tap(_dialogAction('使用此颜色'));
        await tester.pumpAndSettle();
        final color = hsv.withAlpha(1).toColor().toARGB32();
        expect(controller.accentColorValue, color);
        expect(controller.useSystemAccentColor, isFalse);
        await controller.exportPortableData();
        final restored = AppController(storage);
        try {
          await restored.load();
          expect(restored.accentColorValue, color);
          expect(restored.useSystemAccentColor, isFalse);
        } finally {
          restored.dispose();
        }
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        controller.dispose();
        await tester.binding.setSurfaceSize(null);
      }
    },
    variant: android,
  );

  testWidgets(
    'all three presets expose the hint and keep long-press rename',
    (tester) async {
      final storage = MemoryAppStorage();
      final controller = AppController(storage);
      try {
        await controller.load();
        await _pumpScreen(tester, controller, width: 320, scale: 2);
        expect(find.byTooltip(_presetHint), findsNWidgets(3));
        expect(find.text(_presetHint), findsOneWidget);
        await tester.ensureVisible(find.text(_presetHint));
        expect(find.text(_presetHint).hitTestable(), findsOneWidget);
        for (var index = 0; index < 3; index++) {
          final preset = find.byKey(Key('timer-preset-$index'));
          final tooltip = tester.widget<Tooltip>(
            find.ancestor(of: preset, matching: find.byType(Tooltip)).first,
          );
          expect(tooltip.triggerMode, TooltipTriggerMode.manual);
          await tester.ensureVisible(preset);
          await tester.tap(preset);
          await tester.pumpAndSettle();
          expect(controller.activeTimerPresetIndex, index);
          final oldName = controller.timerPresets[index].name;
          await tester.longPress(preset);
          await tester.pumpAndSettle();
          expect(find.text('修改配置名称'), findsOneWidget);
          await tester.enterText(find.byType(TextField), '新名${index + 1}');
          await tester.tap(_dialogAction('取消'));
          await tester.pumpAndSettle();
          expect(controller.timerPresets[index].name, oldName);
          await tester.longPress(preset);
          await tester.pumpAndSettle();
          await tester.enterText(find.byType(TextField), '新名${index + 1}');
          await tester.tap(_dialogAction('确定'));
          await tester.pumpAndSettle();
          expect(controller.timerPresets[index].name, '新名${index + 1}');
          expect(
            find.text(
              '新名${index + 1} ${controller.timerPresets[index].minutes}分',
            ),
            findsOneWidget,
          );
        }
        await controller.exportPortableData();
        expect(
          (storage.value!['timerPresets']! as List).map(
            (preset) => (preset as Map)['name'],
          ),
          ['新名1', '新名2', '新名3'],
        );
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        controller.dispose();
        await tester.binding.setSurfaceSize(null);
      }
    },
    variant: android,
  );

  for (final countUp in [false, true]) {
    testWidgets(
      '${countUp ? 'count-up' : 'countdown'} keeps pause/end semantics at 320/2.0',
      (tester) async {
        final now = DateTime.now();
        final storage = MemoryAppStorage()
          ..value = {
            'countUp': countUp,
            'plannedMinutes': 25,
            'cycleCount': 1,
            'timer': {
              'phase': 'running',
              'sessionStartedAt': now
                  .subtract(const Duration(minutes: 2))
                  .toIso8601String(),
              'targetEndAt': now
                  .add(const Duration(minutes: 23))
                  .toIso8601String(),
              'remainingSeconds': 23 * 60,
              'currentGroup': 1,
              'currentCycle': 1,
            },
          };
        final controller = AppController(storage);
        try {
          await controller.load();
          await _pumpScreen(tester, controller, width: 320, scale: 2);
          final primary = find.byKey(_primary);
          expect(find.byKey(_countUp), findsNothing);
          await tester.tap(primary);
          await tester.pumpAndSettle();
          expect(controller.isPaused, isTrue);
          await tester.tap(primary);
          await tester.pumpAndSettle();
          expect(controller.isPaused, isFalse);
          for (final wasPaused in [false, true]) {
            if (controller.isPaused != wasPaused) controller.toggleTimerPause();
            await tester.pumpAndSettle();
            await tester.longPress(primary);
            await tester.pumpAndSettle();
            expect(controller.isPaused, isTrue);
            await tester.tapAt(const Offset(5, 5));
            await tester.pumpAndSettle();
            expect(controller.isPaused, wasPaused);
          }
          await tester.longPress(primary);
          await tester.pumpAndSettle();
          await tester.tap(_dialogAction('继续'));
          await tester.pumpAndSettle();
          expect(controller.isPaused, isFalse);
          await tester.longPress(primary);
          await tester.pumpAndSettle();
          final frozen = controller.elapsedSeconds;
          expect(frozen, greaterThanOrEqualTo(120));
          await tester.tap(_dialogAction('保存'));
          await tester.pumpAndSettle();
          expect(controller.phase, TimerPhase.idle);
          expect(controller.logs.single.actualSeconds, frozen);
          expect(find.byKey(_countUp), findsOneWidget);
          await tester.ensureVisible(primary);
          await tester.tap(primary);
          await tester.pumpAndSettle();
          expect(controller.phase, TimerPhase.running);
          expect(find.byKey(_countUp), findsNothing);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          controller.dispose();
          await tester.binding.setSurfaceSize(null);
        }
      },
      variant: android,
    );
  }
}

Finder _dialogAction(String text) =>
    find.descendant(of: find.byType(AlertDialog), matching: find.text(text));

Rect _paintRect(WidgetTester tester, Finder finder) {
  final box = tester.renderObject<RenderBox>(finder);
  return MatrixUtils.transformRect(
    box.getTransformTo(null),
    Offset.zero & box.size,
  );
}

Future<void> _pumpScreen(
  WidgetTester tester,
  AppController controller, {
  required double width,
  required double scale,
  bool settings = false,
}) async {
  await tester.binding.setSurfaceSize(Size(width, 640));
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: ListenableBuilder(
        listenable: controller,
        builder: (context, child) => settings
            ? SettingsScreen(controller: controller)
            : Scaffold(
                body: TimerScreen(controller: controller),
                bottomNavigationBar: const SizedBox(height: 80),
              ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}
