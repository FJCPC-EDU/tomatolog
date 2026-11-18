import 'package:flutter/material.dart';
import 'package:flutter_colorpicker/flutter_colorpicker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomatolog/controllers/app_controller.dart';
import 'package:tomatolog/screens/settings_screen.dart';
import 'package:tomatolog/screens/timer_screen.dart';
import 'package:tomatolog/services/app_platform_service.dart';
import 'package:tomatolog/services/app_storage.dart';

const _primary = Key('timer-primary-button');
const _countUp = Key('timer-count-up-switch');
const _floating = Key('timer-floating-switch');
const _systemAccent = Key('settings-system-accent-switch');
const _accentPicker = Key('settings-accent-picker-button');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final android = TargetPlatformVariant.only(TargetPlatform.android);

  testWidgets(
    'dial labels and switches share left-aligned columns and size',
    (tester) async {
      final controller = await _controller();
      try {
        await _pumpScreen(tester, controller);
        for (final countUp in [false, true]) {
          controller.setCountUp(countUp);
          await tester.pump();
          final label = find.text('正计时');
          final floatingLabel = find.text(countUp ? '悬浮正计时' : '悬浮倒计时');
          final countUpSwitch = find.byKey(_countUp);
          final floatingSwitch = find.byKey(_floating);
          expect(
            tester.getTopLeft(label).dx,
            closeTo(tester.getTopLeft(floatingLabel).dx, 0.01),
          );
          expect(tester.getSize(label).width, 72);
          expect(tester.getSize(floatingLabel).width, 72);
          expect(tester.widget<Text>(label).textAlign, TextAlign.left);
          expect(tester.widget<Text>(floatingLabel).textAlign, TextAlign.left);
          expect(
            tester.getTopLeft(countUpSwitch).dx,
            closeTo(tester.getTopLeft(floatingSwitch).dx, 0.01),
          );
          expect(tester.getSize(countUpSwitch), tester.getSize(floatingSwitch));
          expect(tester.getSize(countUpSwitch).height, 28);
          for (final toggle in [countUpSwitch, floatingSwitch]) {
            final scale = tester.widget<Transform>(
              find.ancestor(of: toggle, matching: find.byType(Transform)).first,
            );
            expect(scale.transform.entry(0, 0), 0.68);
            expect(scale.transform.entry(1, 1), 0.68);
            expect(
              tester.widget<Switch>(toggle).materialTapTargetSize,
              MaterialTapTargetSize.shrinkWrap,
            );
          }
        }
        expect(tester.takeException(), isNull);
      } finally {
        controller.dispose();
      }
    },
    variant: android,
  );

  for (final countUp in [false, true]) {
    testWidgets(
      '${countUp ? 'count-up' : 'countdown'} tap pauses/resumes and long press ends',
      (tester) async {
        final controller = await _controller();
        try {
          controller.setCountUp(countUp);
          await _pumpScreen(tester, controller);
          final primary = find.byKey(_primary);
          expect(find.byKey(_countUp), findsOneWidget);
          await tester.tap(primary);
          await tester.pump();
          expect(controller.phase, TimerPhase.running);
          expect(find.byKey(_countUp), findsNothing);
          expect(find.text('暂停'), findsOneWidget);
          expect(
            find.descendant(
              of: primary,
              matching: find.byIcon(Icons.pause_rounded),
            ),
            findsOneWidget,
          );
          await tester.tap(find.byKey(_floating));
          await tester.pump();
          expect(controller.floatingTimerEnabled, isTrue);
          expect(
            tester.widget<Switch>(find.byKey(_floating)).onChanged,
            isNotNull,
          );
          await tester.tap(primary);
          await tester.pump();
          expect(controller.isPaused, isTrue);
          expect(find.byKey(_countUp), findsNothing);
          expect(find.text('继续'), findsOneWidget);
          expect(find.text('计时已暂停，点击继续恢复。'), findsOneWidget);
          expect(
            find.descendant(
              of: primary,
              matching: find.byIcon(Icons.play_arrow_rounded),
            ),
            findsOneWidget,
          );
          final frozen = controller.timerSeconds;
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 1100)),
          );
          await tester.pump(const Duration(seconds: 2));
          expect(controller.timerSeconds, frozen);
          await tester.tap(primary);
          await tester.pump();
          expect(controller.isPaused, isFalse);
          expect(find.text('暂停'), findsOneWidget);
          await tester.longPress(primary);
          await tester.pumpAndSettle();
          expect(find.byType(AlertDialog), findsOneWidget);
          expect(controller.isPaused, isTrue);
          await tester.tap(_dialogAction('继续'));
          await tester.pumpAndSettle();
          expect(controller.isPaused, isFalse);
          controller.stopTimer(saveInterrupted: false);
          await tester.pump();
          expect(find.byKey(_countUp), findsOneWidget);
        } finally {
          controller.dispose();
        }
      },
      variant: android,
    );
  }

  testWidgets(
    'end dialog freezes time; cancel restores only a running timer',
    (tester) async {
      final controller = await _controller();
      try {
        controller
          ..setCountUp(true)
          ..startTimer();
        await _pumpScreen(tester, controller);
        for (final wasPaused in [false, true]) {
          if (controller.isPaused != wasPaused) controller.toggleTimerPause();
          await tester.pump();
          await tester.longPress(find.byKey(_primary));
          await tester.pumpAndSettle();
          expect(controller.isPaused, isTrue);
          final frozen = controller.timerSeconds;
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 1100)),
          );
          await tester.pump(const Duration(seconds: 2));
          expect(controller.timerSeconds, frozen);
          await tester.tapAt(const Offset(5, 5));
          await tester.pumpAndSettle();
          expect(find.byType(AlertDialog), findsNothing);
          expect(controller.phase, TimerPhase.running);
          expect(controller.isPaused, wasPaused);
          if (wasPaused) {
            await tester.longPress(find.byKey(_primary));
            await tester.pumpAndSettle();
            await tester.tap(_dialogAction('继续'));
            await tester.pumpAndSettle();
            expect(controller.isPaused, isFalse);
          }
        }
      } finally {
        controller.dispose();
      }
    },
    variant: android,
  );

  for (final cycles in [1, 2]) {
    testWidgets(
      'end dialog handles a deadline crossing with $cycles cycles',
      (tester) async {
        final deadline = DateTime.now().add(const Duration(seconds: 3));
        final storage = MemoryAppStorage()
          ..value = {
            'plannedMinutes': 1,
            'cycleCount': cycles,
            'intervalMinutes': 1,
            'timer': {
              'phase': 'running',
              'sessionStartedAt': deadline
                  .subtract(const Duration(minutes: 1))
                  .toIso8601String(),
              'targetEndAt': deadline.toIso8601String(),
              'remainingSeconds': 3,
              'currentGroup': 1,
              'currentCycle': 1,
            },
          };
        final controller = await _controller(storage: storage);
        try {
          await _pumpScreen(tester, controller);
          expect(controller.phase, TimerPhase.running);
          // Expire wall-clock time before pumping the fake ticker.
          await tester.runAsync(
            () => Future<void>.delayed(
              deadline.difference(DateTime.now()) +
                  const Duration(milliseconds: 100),
            ),
          );
          final ending = showTimerEndDialog(
            tester.element(find.byKey(_primary)),
            controller,
          );
          await tester.pumpAndSettle();
          if (cycles == 1) {
            expect(controller.phase, TimerPhase.idle);
            expect(find.byType(AlertDialog), findsNothing);
          } else {
            expect(controller.phase, TimerPhase.interval);
            expect(controller.isPaused, isTrue);
            expect(find.byType(AlertDialog), findsOneWidget);
            await tester.tap(_dialogAction('继续'));
            await tester.pumpAndSettle();
            expect(controller.isPaused, isFalse);
          }
          await ending;
        } finally {
          controller.dispose();
        }
      },
      variant: android,
    );
  }

  for (final save in [true, false]) {
    testWidgets(
      'end dialog ${save ? 'saves' : 'discards'} the frozen session',
      (tester) async {
        final storage = MemoryAppStorage()
          ..value = {
            'countUp': true,
            'timer': {
              'phase': 'running',
              'sessionStartedAt': DateTime.now()
                  .subtract(const Duration(minutes: 2))
                  .toIso8601String(),
              'currentGroup': 1,
              'currentCycle': 1,
              'remainingSeconds': 0,
            },
          };
        final controller = await _controller(storage: storage);
        try {
          await _pumpScreen(tester, controller);
          await tester.longPress(find.byKey(_primary));
          await tester.pumpAndSettle();
          expect(controller.isPaused, isTrue);
          final frozen = controller.elapsedSeconds;
          expect(frozen, greaterThanOrEqualTo(120));
          await tester.tap(_dialogAction(save ? '保存' : '丢弃'));
          await tester.pumpAndSettle();
          expect(controller.phase, TimerPhase.idle);
          expect(controller.isPaused, isFalse);
          expect(find.byKey(_countUp), findsOneWidget);
          expect(controller.logs, hasLength(save ? 1 : 0));
          if (save) expect(controller.logs.single.actualSeconds, frozen);
          await showTimerEndDialog(
            tester.element(find.byKey(_primary)),
            controller,
          );
          expect(find.byType(AlertDialog), findsNothing);
        } finally {
          controller.dispose();
        }
      },
      variant: android,
    );
  }

  testWidgets(
    'accent picker stages arbitrary opaque colors and switches system mode',
    (tester) async {
      final controller = await _controller(platform: _SystemAccentPlatform());
      try {
        controller.setAccentColor(0xFF976431);
        await _pumpScreen(tester, controller, settings: true);
        expect(find.byType(ChoiceChip), findsNothing);
        await tester.tap(find.byKey(_systemAccent));
        await tester.pumpAndSettle();
        expect(controller.useSystemAccentColor, isTrue);
        expect(controller.accentColorValue, _SystemAccentPlatform.color);
        expect(
          tester.widget<SwitchListTile>(find.byKey(_systemAccent)).value,
          isTrue,
        );
        await tester.tap(find.byKey(_accentPicker));
        await tester.pumpAndSettle();
        final ring = tester.widget<ColorPickerHueRing>(
          find.byType(ColorPickerHueRing),
        );
        expect(ring.hsvColor.toColor().toARGB32(), _SystemAccentPlatform.color);
        const picked = HSVColor.fromAHSV(0.3, 197.25, 0.63, 0.87);
        ring.onColorChanged(picked);
        await tester.pump();
        expect(
          tester
              .widget<ColorPickerArea>(find.byType(ColorPickerArea))
              .hsvColor
              .alpha,
          1,
        );
        expect(controller.accentColorValue, _SystemAccentPlatform.color);
        await tester.tap(_dialogAction('取消'));
        await tester.pumpAndSettle();
        expect(controller.useSystemAccentColor, isTrue);
        expect(controller.accentColorValue, _SystemAccentPlatform.color);
        await tester.tap(find.byKey(_accentPicker));
        await tester.pumpAndSettle();
        final area = tester.widget<ColorPickerArea>(
          find.byType(ColorPickerArea),
        );
        expect(area.hsvColor.toColor().toARGB32(), _SystemAccentPlatform.color);
        area.onColorChanged(picked);
        await tester.pump();
        expect(controller.useSystemAccentColor, isTrue);
        expect(controller.accentColorValue, _SystemAccentPlatform.color);
        await tester.tap(_dialogAction('使用此颜色'));
        await tester.pumpAndSettle();
        final customColor = picked.withAlpha(1).toColor().toARGB32();
        expect(controller.accentColorValue, customColor);
        expect(controller.useSystemAccentColor, isFalse);
        expect(
          tester.widget<SwitchListTile>(find.byKey(_systemAccent)).value,
          isFalse,
        );
        await tester.tap(find.byKey(_systemAccent));
        await tester.pumpAndSettle();
        expect(controller.accentColorValue, _SystemAccentPlatform.color);
        await tester.tap(find.byKey(_systemAccent));
        await tester.pumpAndSettle();
        expect(controller.accentColorValue, customColor);
        expect(controller.useSystemAccentColor, isFalse);
        expect(tester.takeException(), isNull);
      } finally {
        controller.dispose();
      }
    },
    variant: android,
  );
}

Finder _dialogAction(String text) =>
    find.descendant(of: find.byType(AlertDialog), matching: find.text(text));

Future<AppController> _controller({
  MemoryAppStorage? storage,
  AppPlatformService? platform,
}) async {
  final controller = AppController(storage ?? MemoryAppStorage(), platform);
  await controller.load();
  return controller;
}

Future<void> _pumpScreen(
  WidgetTester tester,
  AppController controller, {
  bool settings = false,
}) async {
  await tester.binding.setSurfaceSize(const Size(400, 800));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      home: ListenableBuilder(
        listenable: controller,
        builder: (context, child) => Scaffold(
          body: settings
              ? SettingsScreen(controller: controller)
              : TimerScreen(controller: controller),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

class _SystemAccentPlatform extends AppPlatformService {
  static const color = 0xFF138DAB;

  @override
  Future<int?> getSystemAccentColor() async => color;

  @override
  Future<({List<Map<String, Object?>> actions, int readAtMillis})>
  getTimerActionBatch() async => (
    actions: <Map<String, Object?>>[],
    readAtMillis: DateTime.now().millisecondsSinceEpoch,
  );
}
