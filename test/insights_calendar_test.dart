import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomatolog/controllers/app_controller.dart';
import 'package:tomatolog/models/daily_plan.dart';
import 'package:tomatolog/models/focus_category.dart';
import 'package:tomatolog/models/time_log.dart';
import 'package:tomatolog/screens/insights_screen.dart';
import 'package:tomatolog/screens/today_screen.dart';
import 'package:tomatolog/services/app_storage.dart';

const _red = Color(0xFFEE5533);
const _blue = Color(0xFF2266CC);
const _green = Color(0xFF269966);

void main() {
  test('daily actual seconds aggregate and sort two or three categories', () {
    final day = DateTime(2024, 1, 31);
    final two = insightsDailyCategorySeconds([
      _log('a', 20, day),
      _log('b', 60, day),
      _log('a', 20, DateTime(2024, 1, 31, 23)),
    ]);
    expect(two[day], [
      (categoryId: 'b', seconds: 60),
      (categoryId: 'a', seconds: 40),
    ]);

    final three = insightsDailyCategorySeconds([
      _log('a', 40, day),
      _log('b', 30, day, kind: LogKind.interval),
      _log('missing', 10, day),
      _log('z', 0, day),
      _log(
        'a',
        30,
        DateTime(2024, 1, 31, 23, 50),
        endedAt: DateTime(2024, 2, 1, 0, 20),
      ),
      _log('b', 999, DateTime(2024, 2, 1)),
    ]);
    // The 23:50–00:20 session belongs to both days: 10s before midnight and
    // 20s after, instead of loading all 30s onto Jan 31.
    expect(three[day], [
      (categoryId: 'a', seconds: 50),
      (categoryId: 'b', seconds: 30),
      (categoryId: 'missing', seconds: 10),
    ]);
    expect(three[DateTime(2024, 2, 1)], [
      (categoryId: 'b', seconds: 999),
      (categoryId: 'a', seconds: 20),
    ]);
    final utc = DateTime.utc(2024, 2, 29, 23, 55);
    final local = utc.toLocal();
    expect(
      insightsDailyCategorySeconds([_log('a', 1, utc)])[DateTime(
        local.year,
        local.month,
        local.day,
      )],
      [(categoryId: 'a', seconds: 1)],
    );
  });

  test('single, zero, empty, equal totals and civil-date boundaries', () {
    final leap = DateTime(2024, 2, 29);
    expect(insightsDailyCategorySeconds([]), isEmpty);
    expect(insightsDailyCategorySeconds([_log('a', 0, leap)])[leap], isEmpty);
    expect(insightsDailyCategorySeconds([_log('a', 90, leap)])[leap], [
      (categoryId: 'a', seconds: 90),
    ]);
    expect(
      insightsDailyCategorySeconds([
        _log('b', 10, leap),
        _log('a', 10, leap),
      ])[leap],
      [(categoryId: 'a', seconds: 10), (categoryId: 'b', seconds: 10)],
    );

    final dates = [
      DateTime(2023, 12, 31),
      DateTime(2023, 12, 32),
      DateTime(2024, 2, 28),
      DateTime(2024, 2, 29),
      DateTime(2024, 2, 30),
      DateTime(2025, 2, 29),
    ];
    final grouped = insightsDailyCategorySeconds([
      for (var i = 0; i < dates.length; i++) _log('a', i + 1, dates[i]),
    ]);
    expect(dates[1], DateTime(2024));
    expect(dates[4], DateTime(2024, 3, 1));
    expect(dates[5], DateTime(2025, 3, 1));
    for (var i = 0; i < dates.length; i++) {
      expect(grouped[dates[i]], [(categoryId: 'a', seconds: i + 1)]);
    }
  });

  testWidgets(
    'Chinese days share descending 60/30/10 rings and archived colors',
    (tester) async {
      final today = DateUtils.dateOnly(DateTime.now());
      final controller = AppController(
        _storage(
          logs: [
            _log('a', 40, today),
            _log('b', 30, today, kind: LogKind.interval),
            _log('c', 10, today),
            _log('a', 20, today),
            _log('z', 0, today),
          ],
        ),
      );
      final semantics = tester.ensureSemantics();
      try {
        await controller.load();
        await _pump(tester, controller);
        expect(find.text('${today.year}年${today.month}月'), findsOneWidget);
        expect(
          find.text('${today.year}年${today.month}月${today.day}日计划'),
          findsOneWidget,
        );
        final day = _day(today);
        final label = tester.getSemantics(day).getSemanticsData().label;
        expect(label, contains('${today.year}年${today.month}月${today.day}日'));
        expect(label, contains('今天'));
        expect(label, contains('工作占比百分之60.0'));
        expect(label, contains('阅读占比百分之30.0'));
        expect(label, contains('归档分类占比百分之10.0'));
        expect(tester.widget<Semantics>(day).properties.selected, isTrue);
        expect(tester.getSize(day).width, greaterThanOrEqualTo(48));
        expect(tester.getSize(day).height, greaterThanOrEqualTo(48));

        final expected = [
          (seconds: 60, color: _red),
          (seconds: 30, color: _blue),
          (seconds: 10, color: _green),
        ];
        expect(_slices(tester, _ring(today)), expected);
        expect(
          _slices(tester, find.byKey(const Key('insights-category-ring'))),
          expected,
        );
        expect(
          tester.widgetList<ListTile>(find.byType(ListTile)).map((w) => w.key),
          [
            const ValueKey('insights-category-a'),
            const ValueKey('insights-category-b'),
            const ValueKey('insights-category-c'),
          ],
        );
        expect(find.byKey(const ValueKey('insights-category-z')), findsNothing);

        final canvas = _ArcCanvas();
        tester
            .widget<CustomPaint>(_ring(today))
            .painter!
            .paint(canvas, const Size.square(40));
        var start = -math.pi / 2;
        for (var i = 0; i < expected.length; i++) {
          final sweep = expected[i].seconds / 100 * math.pi * 2;
          expect(canvas.arcs[i].color.toARGB32(), expected[i].color.toARGB32());
          expect(canvas.arcs[i].start, closeTo(start + 0.0125, 1e-10));
          expect(canvas.arcs[i].sweep, closeTo(sweep - 0.025, 1e-10));
          // Paint stores stroke width at float32 precision.
          expect(canvas.arcs[i].stroke, closeTo(6.4, 1e-6));
          start += sweep;
        }
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
        await _unmount(tester, controller);
      }
    },
  );

  testWidgets('day/week/month totals change without changing daily rings', (
    tester,
  ) async {
    final today = DateUtils.dateOnly(DateTime.now());
    final monday = DateTime(
      today.year,
      today.month,
      today.day - today.weekday + 1,
    );
    final neighbor = monday == today
        ? DateTime(monday.year, monday.month, monday.day + 1)
        : monday;
    final other = DateTime(today.year, today.month, today.day > 14 ? 1 : 28);
    final controller = AppController(
      _storage(
        logs: [
          _log('a', 60, today),
          _log('b', 40, today),
          _log('b', 200, neighbor),
          _log('c', 300, other),
        ],
      ),
    );
    try {
      await controller.load();
      await _pump(tester, controller);
      final daily = _slices(tester, _ring(today));
      final painter = tester.widget<CustomPaint>(_ring(today)).painter!;
      await _period(tester, '周');
      expect(_slices(tester, _ring(today)), daily);
      expect(_slices(tester, find.byKey(const Key('insights-category-ring'))), [
        (seconds: 240, color: _blue),
        (seconds: 60, color: _red),
      ]);
      expect(
        tester
            .widget<CustomPaint>(_ring(today))
            .painter!
            .shouldRepaint(painter),
        isFalse,
      );
      await _period(tester, '月');
      expect(_slices(tester, _ring(today)), daily);
      expect(
        _slices(tester, find.byKey(const Key('insights-category-ring'))).first,
        (seconds: 300, color: _green),
      );
      await _period(tester, '日');
      expect(_slices(tester, _ring(today)), daily);
      expect(
        _slices(tester, find.byKey(const Key('insights-category-ring'))),
        daily,
      );
    } finally {
      await _unmount(tester, controller);
    }
  });

  testWidgets('single full circle, zero and empty dates have no false slices', (
    tester,
  ) async {
    final today = DateUtils.dateOnly(DateTime.now());
    final zero = DateTime(today.year, today.month, today.day == 1 ? 2 : 1);
    final empty = DateTime(today.year, today.month, today.day >= 3 ? 2 : 3);
    final controller = AppController(
      _storage(
        logs: [_log('b', 120, today), _log('a', 0, today), _log('a', 0, zero)],
      ),
    );
    try {
      await controller.load();
      await _pump(tester, controller);
      expect(_slices(tester, _ring(today)), [(seconds: 120, color: _blue)]);
      final canvas = _ArcCanvas();
      tester
          .widget<CustomPaint>(_ring(today))
          .painter!
          .paint(canvas, const Size.square(40));
      expect(canvas.arcs.single.start, -math.pi / 2);
      expect(canvas.arcs.single.sweep, math.pi * 2);
      expect(_ring(zero), findsNothing);
      expect(_ring(empty), findsNothing);
      await tester.tap(_day(zero));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('insights-category-ring')), findsNothing);
      expect(find.text('这个周期还没有专注记录'), findsOneWidget);
      expect(
        tester.widget<Semantics>(_day(zero)).properties.label,
        contains('无用时记录'),
      );
      await tester.tap(_day(empty));
      await tester.pumpAndSettle();
      expect(tester.widget<Semantics>(_day(empty)).properties.selected, isTrue);
      expect(find.byKey(const Key('insights-category-ring')), findsNothing);
    } finally {
      await _unmount(tester, controller);
    }
  });

  testWidgets(
    'unknown category retains seconds and uses matching gray fallback',
    (tester) async {
      final today = DateUtils.dateOnly(DateTime.now());
      final controller = _ControllerWithOrphanLog(
        _storage(logs: [_log('a', 60, today)]),
        _log('missing', 40, today),
      );
      try {
        await controller.load();
        await _pump(tester, controller);
        final expected = [
          (seconds: 60, color: _red),
          (seconds: 40, color: const Color(0xFF757575)),
        ];
        expect(_slices(tester, _ring(today)), expected);
        expect(
          _slices(tester, find.byKey(const Key('insights-category-ring'))),
          expected,
        );
        expect(find.text('未知分类（missing）'), findsOneWidget);
        expect(
          tester.widget<Semantics>(_day(today)).properties.label,
          contains('未知分类（missing）占比百分之40.0'),
        );
      } finally {
        await _unmount(tester, controller);
      }
    },
  );

  testWidgets('native Chinese year/month selection and leap-day plan linkage', (
    tester,
  ) async {
    final leap = DateTime(2024, 2, 29);
    final next = DateTime(leap.year, leap.month, leap.day + 1);
    final controller = AppController(
      _storage(
        plans: [
          DailyPlan(
            id: 'plan',
            startDate: leap,
            endDate: next,
            categoryId: 'b',
            plannedMinutes: 1,
          ),
        ],
      ),
    );
    try {
      await controller.load();
      await _pump(tester, controller);
      await tester.tap(find.byKey(const Key('insights-month-picker')));
      await tester.pumpAndSettle();
      final picker = tester.widget<CalendarDatePicker>(
        find.byType(CalendarDatePicker),
      );
      expect(picker.initialCalendarMode, DatePickerMode.year);
      expect(picker.firstDate, DateTime(2020));
      expect(picker.lastDate, DateTime(DateTime.now().year + 5, 12, 31));
      expect(find.text('选择年月与日期'), findsOneWidget);
      final localizations = MaterialLocalizations.of(
        tester.element(find.byType(CalendarDatePicker)),
      );
      expect(
        Localizations.localeOf(
          tester.element(find.byType(CalendarDatePicker)),
        ).languageCode,
        'zh',
      );
      expect(localizations.okButtonLabel, '确定');
      final initialMonth = picker.initialDate!.month;
      await tester.tap(
        find.descendant(
          of: find.byType(YearPicker),
          matching: find.text(
            picker.calendarDelegate.formatYear(2024, localizations),
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (var month = initialMonth; month > 2; month--) {
        await tester.tap(find.byTooltip(localizations.previousMonthTooltip));
        await tester.pumpAndSettle();
      }
      for (var month = initialMonth; month < 2; month++) {
        await tester.tap(find.byTooltip(localizations.nextMonthTooltip));
        await tester.pumpAndSettle();
      }
      await tester.tap(
        find.descendant(
          of: find.byType(CalendarDatePicker),
          matching: find.text('29'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(localizations.okButtonLabel));
      await tester.pumpAndSettle();
      expect(find.text('2024年2月'), findsOneWidget);
      expect(find.text('2024年2月29日计划'), findsOneWidget);
      expect(_day(leap), findsOneWidget);
      expect(
        find.byKey(const ValueKey('insights-day-2024-02-30')),
        findsNothing,
      );
      expect(tester.widget<PlanTile>(find.byType(PlanTile)).date, leap);
      expect(tester.widget<PlanTile>(find.byType(PlanTile)).focusSeconds, 0);
      expect(
        tester
            .widget<IconButton>(find.byKey(const ValueKey('plan-timer-plan')))
            .onPressed,
        isNull,
      );

      await tester.tap(find.byTooltip('下一月'));
      await tester.pumpAndSettle();
      expect(find.text('2024年3月'), findsOneWidget);
      expect(tester.widget<PlanTile>(find.byType(PlanTile)).date, leap);
      await tester.tap(_day(next));
      await tester.pumpAndSettle();
      expect(tester.widget<PlanTile>(find.byType(PlanTile)).date, next);
      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();
      expect(controller.plans.single.isCompletedOn(next), isTrue);
      expect(controller.plans.single.isCompletedOn(leap), isFalse);
      expect(controller.logs.single.startedAt, next);
      expect(tester.widget<PlanTile>(find.byType(PlanTile)).focusSeconds, 60);
      expect(_slices(tester, _ring(next)), [(seconds: 60, color: _blue)]);
      await tester.tap(find.byTooltip('上一月'));
      await tester.pumpAndSettle();
      expect(find.text('2024年2月'), findsOneWidget);
      await tester.tap(find.text('今天'));
      await tester.pumpAndSettle();
      final today = DateUtils.dateOnly(DateTime.now());
      expect(tester.widget<Semantics>(_day(today)).properties.selected, isTrue);
      expect(find.text('${today.year}年${today.month}月'), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      await _unmount(tester, controller);
    }
  });

  testWidgets('calendar fits phone widths without horizontal scrolling', (
    tester,
  ) async {
    final today = DateUtils.dateOnly(DateTime.now());
    final controller = AppController(_storage(logs: [_log('a', 60, today)]));
    try {
      await controller.load();
      for (final width in [280.0, 320.0, 360.0, 390.0, 414.0]) {
        for (final textScale in [1.0, 2.0]) {
          await _pump(
            tester,
            controller,
            size: Size(width, 1000),
            textScale: textScale,
          );
          final calendar = find.byKey(const Key('insights-calendar'));
          final bounds = tester.getRect(calendar);
          expect(bounds.left, greaterThanOrEqualTo(0));
          expect(bounds.right, lessThanOrEqualTo(width));
          expect(
            find.descendant(of: calendar, matching: find.byType(Scrollable)),
            findsNothing,
          );
          final days = DateUtils.getDaysInMonth(today.year, today.month);
          for (var day = 1; day <= days; day++) {
            final rect = tester.getRect(
              _day(DateTime(today.year, today.month, day)),
            );
            expect(rect.left, greaterThanOrEqualTo(bounds.left));
            expect(rect.right, lessThanOrEqualTo(bounds.right));
            expect(rect.height, greaterThanOrEqualTo(48));
          }
          for (final button in [
            find.byKey(const Key('insights-month-picker')),
            find.byTooltip('上一月'),
            find.byTooltip('下一月'),
            find.widgetWithText(TextButton, '今天'),
          ]) {
            final rect = tester.getRect(button);
            expect(rect.left, greaterThanOrEqualTo(bounds.left));
            expect(rect.right, lessThanOrEqualTo(bounds.right));
            expect(rect.height, greaterThanOrEqualTo(48));
          }
          final ringSize = tester.getSize(_ring(today));
          expect(ringSize.width, closeTo(ringSize.height, 1e-6));
          expect(
            ringSize.width,
            lessThanOrEqualTo(tester.getSize(_day(today)).width),
          );
          await tester.tap(_day(DateTime(today.year, today.month, days)));
          await tester.pumpAndSettle();
          await tester.tap(find.widgetWithText(TextButton, '今天'));
          await tester.pumpAndSettle();
          expect(
            tester.widget<Semantics>(_day(today)).properties.selected,
            isTrue,
          );
          expect(tester.takeException(), isNull);
        }
      }
    } finally {
      await _unmount(tester, controller);
    }
  });

  final lastYear = DateTime.now().year + 5;
  for (final boundary in [
    (date: DateTime(lastYear, 2, 1), end: DateTime(lastYear, 2, 30)),
    (date: DateTime(lastYear, 12, 31), end: DateTime(lastYear, 12, 31)),
  ]) {
    testWidgets(
      'calendar add-plan date bounds ${DailyPlan.dayKey(boundary.date)}',
      (tester) async {
        final storage = _storage();
        final controller = AppController(storage);
        final lastDate = DateTime(lastYear, 12, 31);
        try {
          await controller.load();
          await _pump(tester, controller);
          await tester.tap(find.byKey(const Key('insights-month-picker')));
          await tester.pumpAndSettle();
          final picker = tester.widget<CalendarDatePicker>(
            find.byType(CalendarDatePicker),
          );
          final localizations = MaterialLocalizations.of(
            tester.element(find.byType(CalendarDatePicker)),
          );
          final initialMonth = picker.initialDate!.month;
          final year = find.descendant(
            of: find.byType(YearPicker),
            matching: find.text(
              picker.calendarDelegate.formatYear(lastYear, localizations),
            ),
          );
          await tester.ensureVisible(year);
          await tester.pumpAndSettle();
          await tester.tap(year);
          await tester.pumpAndSettle();
          for (var month = initialMonth; month > boundary.date.month; month--) {
            await tester.tap(
              find.byTooltip(localizations.previousMonthTooltip),
            );
            await tester.pumpAndSettle();
          }
          for (var month = initialMonth; month < boundary.date.month; month++) {
            await tester.tap(find.byTooltip(localizations.nextMonthTooltip));
            await tester.pumpAndSettle();
          }
          await tester.tap(
            find.descendant(
              of: find.byType(CalendarDatePicker),
              matching: find.text('${boundary.date.day}'),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text(localizations.okButtonLabel));
          await tester.pumpAndSettle();
          expect(
            tester.widget<Semantics>(_day(boundary.date)).properties.selected,
            isTrue,
          );

          await tester.tap(find.byTooltip('添加计划'));
          await tester.pumpAndSettle();
          expect(find.text('添加每日循环计划'), findsOneWidget);
          for (final field in [
            (label: '开始日期', date: boundary.date),
            (label: '结束日期', date: boundary.end),
          ]) {
            await tester.tap(find.widgetWithText(ListTile, field.label));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            final datePicker = tester.widget<CalendarDatePicker>(
              find.byType(CalendarDatePicker),
            );
            expect(datePicker.initialDate, field.date);
            expect(datePicker.firstDate, DateTime(2020));
            expect(datePicker.lastDate, lastDate);
            expect(datePicker.initialDate!.isAfter(lastDate), isFalse);
            await tester.tap(
              find.descendant(
                of: find.byType(DatePickerDialog),
                matching: find.text(localizations.cancelButtonLabel),
              ),
            );
            await tester.pumpAndSettle();
            expect(controller.plans, isEmpty);
          }
          await tester.tap(
            find.descendant(
              of: find.byType(AlertDialog),
              matching: find.text('取消'),
            ),
          );
          await tester.pumpAndSettle();
          expect(controller.plans, isEmpty);
          expect(storage.value!['plans'], isEmpty);

          await tester.tap(find.byTooltip('添加计划'));
          await tester.pumpAndSettle();
          await tester.tap(
            find.descendant(
              of: find.byType(AlertDialog),
              matching: find.text('保存'),
            ),
          );
          await tester.pumpAndSettle();
          expect(controller.plans, hasLength(1));
          expect(controller.plans.single.startDate, boundary.date);
          expect(controller.plans.single.endDate, boundary.end);
          expect(storage.value!['plans'], hasLength(1));
          expect(tester.takeException(), isNull);
        } finally {
          await _unmount(tester, controller);
        }
      },
    );
  }

  testWidgets('heatmap buckets logs by weekday and hour', (tester) async {
    final wednesdayAfternoon = DateTime(2024, 5, 8, 14, 30);
    final controller = AppController(
      _storage(
        logs: [
          _log(
            'a',
            5400,
            wednesdayAfternoon,
            endedAt: DateTime(2024, 5, 8, 16),
          ),
          _log('b', 1800, wednesdayAfternoon),
          _log('a', 600, DateTime(2024, 5, 9, 9)),
        ],
      ),
    );
    try {
      await controller.load();
      await _pump(tester, controller);
      expect(find.byKey(const Key('insights-heatmap')), findsOneWidget);
      expect(
        find.textContaining('最专注的时段：周三 14:00–14:59，共 1 小时'),
        findsOneWidget,
      );
      // Hour ticks must stay horizontal; 24 narrow columns used to stack them.
      expect(find.text('0时'), findsOneWidget);
      expect(tester.widget<Text>(find.text('0时')).maxLines, 1);
      final hourLabel = tester.getSize(find.text('0时'));
      expect(hourLabel.width, greaterThan(hourLabel.height));
    } finally {
      await _unmount(tester, controller);
    }
  });
}

TimeLog _log(
  String category,
  int seconds,
  DateTime startedAt, {
  LogKind kind = LogKind.focus,
  DateTime? endedAt,
}) => TimeLog(
  id: '$category/${startedAt.toIso8601String()}/$seconds',
  categoryId: category,
  startedAt: startedAt,
  endedAt: endedAt ?? startedAt.add(Duration(seconds: seconds)),
  plannedSeconds: seconds,
  actualSeconds: seconds,
  status: LogStatus.completed,
  kind: kind,
);

MemoryAppStorage _storage({
  List<TimeLog> logs = const [],
  List<DailyPlan> plans = const [],
}) => MemoryAppStorage()
  ..value = {
    'categories': const [
      FocusCategory(
        id: 'b',
        name: '阅读',
        colorValue: 0xFF2266CC,
        iconKey: 'book',
      ),
      FocusCategory(
        id: 'z',
        name: '零秒',
        colorValue: 0xFF757575,
        iconKey: 'work',
      ),
      FocusCategory(
        id: 'c',
        name: '归档分类',
        colorValue: 0xFF269966,
        iconKey: 'work',
        isArchived: true,
      ),
      FocusCategory(
        id: 'a',
        name: '工作',
        colorValue: 0xFFEE5533,
        iconKey: 'work',
      ),
    ].map((category) => category.toJson()).toList(),
    'logs': logs.map((log) => log.toJson()).toList(),
    'plans': plans.map((plan) => plan.toJson()).toList(),
  };

Finder _day(DateTime date) =>
    find.byKey(ValueKey('insights-day-${DailyPlan.dayKey(date)}'));
Finder _ring(DateTime date) =>
    find.byKey(ValueKey('insights-ring-${DailyPlan.dayKey(date)}'));

List<({int seconds, Color color})> _slices(WidgetTester tester, Finder ring) =>
    (tester.widget<CustomPaint>(ring).painter! as dynamic).slices
        as List<({int seconds, Color color})>;

Future<void> _pump(
  WidgetTester tester,
  AppController controller, {
  Size size = const Size(420, 1900),
  double textScale = 1,
}) async {
  await tester.binding.setSurfaceSize(size);
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: ListenableBuilder(
        listenable: controller,
        builder: (context, _) =>
            Scaffold(body: InsightsScreen(controller: controller)),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _period(WidgetTester tester, String label) async {
  await tester.tap(
    find.descendant(
      of: find.byWidgetPredicate((widget) => widget is SegmentedButton),
      matching: find.text(label),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _unmount(WidgetTester tester, AppController controller) async {
  try {
    await tester.pumpWidget(const SizedBox.shrink());
  } finally {
    controller.dispose();
    await tester.binding.setSurfaceSize(null);
  }
}

class _ControllerWithOrphanLog extends AppController {
  _ControllerWithOrphanLog(super.storage, this.orphan);
  final TimeLog orphan;

  @override
  List<TimeLog> get logs => [...super.logs, orphan];
}

class _ArcCanvas implements Canvas {
  final arcs = <({Color color, double start, double sweep, double stroke})>[];

  @override
  void drawArc(
    Rect rect,
    double startAngle,
    double sweepAngle,
    bool useCenter,
    Paint paint,
  ) => arcs.add((
    color: paint.color,
    start: startAngle,
    sweep: sweepAngle,
    stroke: paint.strokeWidth,
  ));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
