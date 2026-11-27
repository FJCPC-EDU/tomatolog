import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomatolog/controllers/app_controller.dart';
import 'package:tomatolog/models/focus_category.dart';
import 'package:tomatolog/models/time_log.dart';
import 'package:tomatolog/screens/categories_screen.dart';
import 'package:tomatolog/services/app_storage.dart';
import 'package:tomatolog/ui/ui_helpers.dart';

void main() {
  test('daily totals count same-day logs and group their seconds', () {
    final today = DateTime(2026, 11, 27);
    final yesterday = today.subtract(const Duration(days: 1));
    final totals = dailyFocusTotals([
      _log('work', today, 30),
      _log('work', today.add(const Duration(hours: 23)), 40),
      _log('reading', today, 90),
      _log('work', yesterday, 100),
    ], today);

    expect(totals.logCount, 3);
    expect(totals.secondsByCategory, {'work': 70, 'reading': 90});
  });

  testWidgets('deep categories stay within a narrow screen and can fold', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    final storage = MemoryAppStorage()
      ..value = {
        'categories': [
          for (var i = 0; i <= 15; i++)
            FocusCategory(
              id: 'category-$i',
              name: '分类 $i',
              colorValue: 0xFF4D7CFE,
              iconKey: 'work',
              parentId: i == 0 ? null : 'category-${i - 1}',
            ).toJson(),
        ],
      };
    final controller = AppController(storage);
    try {
      await controller.load();
      await tester.pumpWidget(
        MaterialApp(home: CategoriesScreen(controller: controller)),
      );

      await tester.tap(find.text('一键折叠'));
      await tester.pumpAndSettle();
      expect(find.text('分类 1'), findsNothing);
      await tester.tap(find.text('全部展开'));
      await tester.pumpAndSettle();
      final last = find.text('分类 15');
      await tester.scrollUntilVisible(last, 320);
      expect(tester.getRect(last).right, lessThanOrEqualTo(320));
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
      await tester.binding.setSurfaceSize(null);
    }
  });
}

TimeLog _log(String categoryId, DateTime start, int seconds) => TimeLog(
  id: '$categoryId-$start',
  categoryId: categoryId,
  startedAt: start,
  endedAt: start.add(Duration(seconds: seconds)),
  plannedSeconds: seconds,
  actualSeconds: seconds,
  status: LogStatus.completed,
);
