// 生成推广图用的真实界面截图（Flutter 真实渲染 → golden PNG）。
// 运行： flutter test test/promo_capture_test.dart --update-goldens
// 输出： test/goldens/promo_*.png（物理像素 = 逻辑尺寸 × dpr）
// 只在有中文字体的 Windows 本机能跑；CI 上自动跳过。
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomatolog/controllers/app_controller.dart';
import 'package:tomatolog/main.dart';
import 'package:tomatolog/models/time_log.dart';
import 'package:tomatolog/services/app_platform_service.dart';
import 'package:tomatolog/services/app_storage.dart';
import 'package:tomatolog/services/app_clock.dart';
import 'package:tomatolog/widgets/landscape_timer_mode.dart';

const _cjkFont = 'C:/Windows/Fonts/msyh.ttc';
const _cjkBoldFont = 'C:/Windows/Fonts/msyhbd.ttc';

bool get _skipPromo => !Platform.isWindows || !File(_cjkFont).existsSync();

Future<void> _loadFonts() async {
  final flutterRoot = Platform.environment['FLUTTER_ROOT'] ?? '';
  final iconFont =
      '$flutterRoot/bin/cache/artifacts/material_fonts/materialicons-regular.otf';
  for (final (family, paths) in [
    ('Roboto', [_cjkFont, _cjkBoldFont]),
    if (File(iconFont).existsSync()) ('MaterialIcons', [iconFont]),
  ]) {
    final loader = FontLoader(family);
    for (final path in paths) {
      final bytes = await File(path).readAsBytes();
      loader.addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
    }
    await loader.load();
  }
}

Map<String, Object?> _log({
  required String id,
  required String categoryId,
  required DateTime start,
  required int minutes,
  LogStatus status = LogStatus.completed,
}) => {
  'id': id,
  'categoryId': categoryId,
  'startedAt': start.toIso8601String(),
  'endedAt': start.add(Duration(minutes: minutes)).toIso8601String(),
  'plannedSeconds': minutes * 60,
  'actualSeconds': minutes * 60,
  'status': status.name,
  'kind': 'focus',
  'note': null,
};

Map<String, Object?> _seedData() {
  final today = appNow();
  final day = DateTime(today.year, today.month, today.day);
  final logs = <Map<String, Object?>>[];
  var seq = 0;
  // 最近 7 天，每天 2–4 条，时间分布像真人
  const plan = [
    [
      ['study', 8, 30],
      ['work', 10, 0],
      ['reading', 14, 20],
      ['exercise', 19, 30],
    ],
    [
      ['work', 9, 10],
      ['study', 13, 40],
      ['reading', 20, 10],
    ],
    [
      ['study', 7, 50],
      ['work', 11, 0],
      ['study', 15, 30],
    ],
    [
      ['reading', 9, 0],
      ['work', 14, 0],
      ['exercise', 18, 40],
    ],
    [
      ['work', 8, 40],
      ['study', 10, 30],
      ['reading', 16, 0],
      ['work', 21, 0],
    ],
    [
      ['study', 9, 20],
      ['exercise', 17, 30],
    ],
    [
      ['work', 9, 0],
      ['study', 11, 0],
      ['reading', 15, 10],
      ['study', 20, 30],
    ],
  ];
  const durations = [25, 50, 45, 25, 60, 30, 25];
  for (var d = 0; d < 7; d++) {
    final date = day.subtract(Duration(days: 6 - d));
    final items = plan[d];
    for (var i = 0; i < items.length; i++) {
      final it = items[i];
      seq++;
      logs.add(
        _log(
          id: 'seed-$seq',
          categoryId: it[0] as String,
          start: date.add(Duration(hours: it[1] as int, minutes: it[2] as int)),
          minutes: durations[(seq + i) % durations.length],
        ),
      );
    }
  }
  return {
    'version': 1,
    'categories': [
      {
        'id': 'work',
        'name': '工作',
        'colorValue': 0xFFE85D4A,
        'iconKey': 'work',
        'parentId': null,
        'isArchived': false,
      },
      {
        'id': 'study',
        'name': '学习',
        'colorValue': 0xFF4D7CFE,
        'iconKey': 'study',
        'parentId': null,
        'isArchived': false,
      },
      {
        'id': 'reading',
        'name': '阅读',
        'colorValue': 0xFF8B5CF6,
        'iconKey': 'reading',
        'parentId': null,
        'isArchived': false,
      },
      {
        'id': 'exercise',
        'name': '运动',
        'colorValue': 0xFF19A974,
        'iconKey': 'exercise',
        'parentId': null,
        'isArchived': false,
      },
      {
        'id': 'study-word',
        'name': '背单词',
        'colorValue': 0xFF4D7CFE,
        'iconKey': 'study',
        'parentId': 'study',
        'isArchived': false,
      },
    ],
    'logs': logs,
    'plans': [
      {
        'id': 'p1',
        'startDate': day.toIso8601String(),
        'endDate': day.toIso8601String(),
        'categoryId': 'study',
        'plannedMinutes': 120,
        'completedDates': [],
      },
      {
        'id': 'p2',
        'startDate': day.toIso8601String(),
        'endDate': day.toIso8601String(),
        'categoryId': 'work',
        'plannedMinutes': 90,
        'completedDates': [],
      },
      {
        'id': 'p3',
        'startDate': day.toIso8601String(),
        'endDate': day.toIso8601String(),
        'categoryId': 'reading',
        'plannedMinutes': 60,
        'completedDates': [],
      },
    ],
    'dailyGoalMinutes': 180,
    'weeklyGoalMinutes': 900,
    'plannedMinutes': 25,
    'selectedCategoryId': 'study',
    'themePreference': 'light',
    'accentColorValue': 0xFFE05446,
    'cycleCount': 4,
    'groupCount': 2,
  };
}

Future<AppController> _controller(WidgetTester tester) async {
  final storage = MemoryAppStorage()..value = _seedData();
  final controller = AppController(storage, AppPlatformService());
  await tester.runAsync(controller.load);
  return controller;
}

void _mockPlatform(WidgetTester tester) {
  const channel = MethodChannel('tomatolog/platform');
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
    call,
  ) async {
    if (call.method == 'notificationStatus') {
      return <String, Object?>{
        'granted': true,
        'setupGuideShown': true,
        'batteryUnrestricted': true,
        'channelHigh': true,
        'lockscreenVisible': true,
        'miui': false,
      };
    }
    if (call.method == 'backgroundImagePath') return null;
    return null;
  });
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      null,
    ),
  );
}

void _phone(WidgetTester tester) {
  // Pixel 7 逻辑尺寸 412×915 @3x
  tester.view.physicalSize = const Size(1236, 2745);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
}

Future<void> _shoot(WidgetTester tester, String name) async {
  FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTouch;
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pumpAndSettle();
  await expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('goldens/$name.png'),
  );
}

void _test(String name, WidgetTesterCallback body) => testWidgets(
  name,
  (tester) => runZoned(
    () => body(tester),
    zoneValues: {#tomatologNow: DateTime(2026, 12, 10, 22)},
  ),
  skip: _skipPromo,
);

void main() {
  setUpAll(() async {
    if (_skipPromo) return;
    TestWidgetsFlutterBinding.ensureInitialized();
    // 金色图里不画键盘焦点环
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTouch;
    await _loadFonts();
  });

  _test('promo 计时', (tester) async {
    _mockPlatform(tester);
    _phone(tester);
    final controller = await _controller(tester);
    await tester.pumpWidget(TomatoLogApp(controller: controller));
    await tester.pumpAndSettle();
    // 走一轮真实倒计时（学习 25 分钟）
    controller.startCategoryTimer('study');
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pump(const Duration(seconds: 6));
    await _shoot(tester, 'promo_timer');
    controller.stopTimer(saveInterrupted: false);
    controller.dispose();
  });

  _test('promo 日志', (tester) async {
    _mockPlatform(tester);
    _phone(tester);
    final controller = await _controller(tester);
    await tester.pumpWidget(TomatoLogApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.text('日志'));
    await tester.pumpAndSettle();
    await _shoot(tester, 'promo_logs');
    controller.dispose();
  });

  _test('promo 统计', (tester) async {
    _mockPlatform(tester);
    _phone(tester);
    final controller = await _controller(tester);
    await tester.pumpWidget(TomatoLogApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.text('统计'));
    await tester.pumpAndSettle();
    // 滚过月历，露出本周对比 / 热力图 / 分类占比
    final insightsScroll = find.byType(Scrollable).first;
    await tester.drag(insightsScroll, const Offset(0, -820));
    await tester.pumpAndSettle();
    await tester.drag(insightsScroll, const Offset(0, -240));
    await tester.pumpAndSettle();
    await _shoot(tester, 'promo_stats');
    controller.dispose();
  });

  _test('promo 今天与计划', (tester) async {
    _mockPlatform(tester);
    _phone(tester);
    final controller = await _controller(tester);
    await tester.pumpWidget(TomatoLogApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.text('今天'));
    await tester.pumpAndSettle();
    await _shoot(tester, 'promo_today');
    controller.dispose();
  });

  _test('promo 分类', (tester) async {
    _mockPlatform(tester);
    _phone(tester);
    final controller = await _controller(tester);
    await tester.pumpWidget(TomatoLogApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.text('分类'));
    await tester.pumpAndSettle();
    await _shoot(tester, 'promo_categories');
    controller.dispose();
  });

  _test('promo 横屏时钟', (tester) async {
    _mockPlatform(tester);
    tester.view.physicalSize = const Size(2400, 1080);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final controller = await _controller(tester);
    await tester.runAsync(() async {
      controller.selectCategory('study');
      controller.startTimer();
    });
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFFE05446)),
        ),
        home: Scaffold(
          backgroundColor: Colors.black,
          body: AnimatedBuilder(
            animation: controller,
            builder: (_, _) => LandscapeTimerMode(
              controller: controller,
              displayDuration: const Duration(minutes: 5),
              blackoutDuration: const Duration(minutes: 5),
              child: const SizedBox.shrink(),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 120));
    await _shoot(tester, 'promo_landscape');
    controller.dispose();
  });
}
