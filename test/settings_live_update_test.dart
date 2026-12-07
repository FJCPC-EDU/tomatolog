import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomatolog/controllers/app_controller.dart';
import 'package:tomatolog/screens/settings_screen.dart';
import 'package:tomatolog/services/app_storage.dart';

void main() {
  testWidgets('settings switches repaint without leaving the page', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final controller = AppController(MemoryAppStorage());
    await controller.load();
    // No ListenableBuilder around the screen: the page itself has to react to
    // controller changes, otherwise a toggle only shows up after reopening.
    await tester.pumpWidget(
      MaterialApp(home: SettingsScreen(controller: controller)),
    );
    await tester.pumpAndSettle();

    final whiteNoise = find.byKey(const Key('settings-white-noise'));
    await tester.scrollUntilVisible(whiteNoise, 200);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(whiteNoise).value, isFalse);

    await tester.tap(whiteNoise);
    await tester.pump();
    expect(controller.whiteNoiseEnabled, isTrue);
    expect(tester.widget<SwitchListTile>(whiteNoise).value, isTrue);

    final reminder = find.byKey(const Key('settings-goal-reminder'));
    await tester.scrollUntilVisible(reminder, 200);
    await tester.pumpAndSettle();
    await tester.tap(reminder);
    await tester.pump();
    expect(controller.goalReminderEnabled, isTrue);
    expect(tester.widget<SwitchListTile>(reminder).value, isTrue);

    final daily = find.byKey(const Key('settings-daily-goal'));
    await tester.scrollUntilVisible(daily, -200);
    await tester.pumpAndSettle();
    controller.setDailyGoalMinutes(200);
    await tester.pump();
    expect(tester.widget<Slider>(daily).value, 200);

    controller.dispose();
  });
}
