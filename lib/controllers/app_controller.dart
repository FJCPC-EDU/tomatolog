import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../models/daily_plan.dart';
import '../models/focus_category.dart';
import '../models/time_log.dart';
import '../services/app_platform_service.dart';
import '../services/app_storage.dart';
import '../services/app_clock.dart';
import '../services/platform_capabilities.dart';
import '../services/sync_backup_models.dart';
import '../services/webdav_sync_manager.dart';

enum TimerPhase { idle, running, interval, longInterval }

enum AppThemePreference { system, light, dark }

class TimerPreset {
  const TimerPreset({
    required this.name,
    required this.minutes,
    this.groupCount = 1,
    this.cycleCount = 4,
    this.intervalMinutes = 5,
    this.longIntervalMinutes = 0,
    this.recordIntervals = false,
    this.countUp = false,
  });

  final String name;
  final int minutes;
  final int groupCount;
  final int cycleCount;
  final int intervalMinutes;
  final int longIntervalMinutes;
  final bool recordIntervals;
  final bool countUp;

  TimerPreset copyWith({
    String? name,
    int? minutes,
    int? groupCount,
    int? cycleCount,
    int? intervalMinutes,
    int? longIntervalMinutes,
    bool? recordIntervals,
    bool? countUp,
  }) => TimerPreset(
    name: name ?? this.name,
    minutes: minutes ?? this.minutes,
    groupCount: groupCount ?? this.groupCount,
    cycleCount: cycleCount ?? this.cycleCount,
    intervalMinutes: intervalMinutes ?? this.intervalMinutes,
    longIntervalMinutes: longIntervalMinutes ?? this.longIntervalMinutes,
    recordIntervals: recordIntervals ?? this.recordIntervals,
    countUp: countUp ?? this.countUp,
  );

  Map<String, Object?> toJson() => {
    'name': name,
    'minutes': minutes,
    'groupCount': groupCount,
    'cycleCount': cycleCount,
    'intervalMinutes': intervalMinutes,
    'longIntervalMinutes': longIntervalMinutes,
    'recordIntervals': recordIntervals,
    'countUp': countUp,
  };
}

class AppController extends ChangeNotifier {
  AppController(this._storage, [this._platform, this.webDav]) {
    webDav?.attach(
      exportData: exportPortableData,
      importData: importPortableData,
      importDataGuarded: (data, guard) =>
          importPortableData(data, beforeReplace: guard),
      localRevision: () => _dataRevision,
      canApplyRemote: () => _loaded && phase == TimerPhase.idle,
    );
  }

  static const maxCategoryNameLength = 12;
  static const maxMinutes = 1440;
  static const timerDialMinutes = 60;
  // Goal sliders in settings are the only editor, so the stored value must
  // stay inside the slider domain or the slider assertion trips.
  static const dailyGoalMinMinutes = 15;
  static const dailyGoalMaxMinutes = 480;
  static const weeklyGoalMinMinutes = 60;
  static const weeklyGoalMaxMinutes = 3360;
  static const maxCycleCount = 10;
  static const maxGroupCount = 10;
  static const maxIntervalMinutes = 60;
  static const defaultAccentColorValue = 0xFFE05446;
  static const maxTrashSize = 100;

  final AppStorage _storage;
  final AppPlatformService? _platform;
  final WebDavSyncManager? webDav;
  final List<FocusCategory> _categories = [];
  final List<TimeLog> _logs = [];
  final List<TimeLog> _trash = [];
  final List<DailyPlan> _plans = [];
  final List<TimerPreset> _timerPresets = [];
  late final List<FocusCategory> _categoriesView = UnmodifiableListView(
    _categories,
  );
  late final List<TimeLog> _logsView = UnmodifiableListView(_logs);
  late final List<TimeLog> _trashView = UnmodifiableListView(_trash);
  late final List<DailyPlan> _plansView = UnmodifiableListView(_plans);
  late final List<TimerPreset> _timerPresetsView = UnmodifiableListView(
    _timerPresets,
  );
  final _timerTicks = ValueNotifier<int>(0);
  Listenable get timerTicks => _timerTicks;
  Timer? _ticker;
  Timer? _midnightRefresh;
  Future<void> _pendingPersist = Future.value();
  Future<void> _pendingNativeActions = Future.value();
  int _lastNativeActionId = 0;
  String? _timerSessionId;
  int _lastGeneratedId = 0;
  int _dataRevision = 0;

  TimerPhase _phase = TimerPhase.idle;
  String? _selectedCategoryId;
  int _plannedMinutes = 25;
  int _remainingSeconds = 25 * 60;
  int _cycleCount = 4;
  int _groupCount = 1;
  int _intervalMinutes = 5;
  int _longIntervalMinutes = 0;
  bool _recordIntervals = false;
  bool _countUp = false;
  int? _activeTimerPresetIndex;
  int _currentCycle = 1;
  int _currentGroup = 1;
  DateTime? _sessionStartedAt;
  DateTime? _targetEndAt;
  DateTime? _pausedAt;
  Duration _pausedDuration = Duration.zero;
  AppThemePreference _themePreference = AppThemePreference.system;
  int _accentColorValue = defaultAccentColorValue;
  bool _useSystemAccentColor = false;
  int? _systemAccentColorValue;
  String? _backgroundImagePath;
  bool _floatingTimerEnabled = false;
  int _dailyGoalMinutes = 120;
  int _weeklyGoalMinutes = 600;
  bool _goalReminderEnabled = false;
  String? _lastGoalReminderWeek;
  bool _sendingGoalReminder = false;
  bool _appInForeground = true;
  bool _disposed = false;
  bool _loaded = false;
  bool _nativeCompletionPending = false;
  int _widgetTimerNavigationRevision = 0;

  int get widgetTimerNavigationRevision => _widgetTimerNavigationRevision;

  TimerPhase get phase => _phase;

  String? get selectedCategoryId => _selectedCategoryId;

  int get plannedMinutes => _plannedMinutes;

  int get remainingSeconds => _remainingSeconds;

  int get cycleCount => _cycleCount;

  int get groupCount => _groupCount;

  int get intervalMinutes => _intervalMinutes;

  int get longIntervalMinutes => _longIntervalMinutes;

  bool get recordIntervals => _recordIntervals;

  bool get countUp => _countUp;

  bool get isPaused => _pausedAt != null;

  int? get activeTimerPresetIndex => _activeTimerPresetIndex;

  int get currentCycle => _currentCycle;

  int get currentGroup => _currentGroup;

  bool get isBreak =>
      phase == TimerPhase.interval || phase == TimerPhase.longInterval;

  AppThemePreference get themePreference => _themePreference;

  bool get useSystemAccentColor => _useSystemAccentColor;

  int get accentColorValue => useSystemAccentColor
      ? _systemAccentColorValue ?? defaultAccentColorValue
      : _accentColorValue;

  String? get backgroundImagePath => _backgroundImagePath;

  bool get floatingTimerEnabled => _floatingTimerEnabled;

  int get dailyGoalMinutes => _dailyGoalMinutes;

  int get weeklyGoalMinutes => _weeklyGoalMinutes;

  bool get goalReminderEnabled => _goalReminderEnabled;

  List<TimeLog> get trashedLogs => _trashView;

  void setDailyGoalMinutes(int minutes) {
    final next = minutes
        .clamp(dailyGoalMinMinutes, dailyGoalMaxMinutes)
        .toInt();
    if (_dailyGoalMinutes == next) return;
    _dailyGoalMinutes = next;
    notifyListeners();
    _schedulePersist();
  }

  void setWeeklyGoalMinutes(int minutes) {
    final next = minutes
        .clamp(weeklyGoalMinMinutes, weeklyGoalMaxMinutes)
        .toInt();
    if (_weeklyGoalMinutes == next) return;
    _weeklyGoalMinutes = next;
    notifyListeners();
    _schedulePersist();
  }

  Future<void> setGoalReminderEnabled(bool enabled) async {
    if (_goalReminderEnabled == enabled) return;
    _goalReminderEnabled = enabled;
    notifyListeners();
    _schedulePersist();
    if (enabled) await checkGoalReminder(force: true);
  }

  /// Focus seconds logged on [day] (takes a local date).
  int focusSecondsOn(DateTime day) {
    var total = 0;
    for (final log in _logs) {
      if (log.kind != LogKind.focus) continue;
      total += log.secondsOnDay(day);
    }
    return total;
  }

  int get todayFocusSeconds => focusSecondsOn(appNow());

  /// Focus seconds inside the Monday-based week that contains [anchor].
  int focusSecondsInWeek(DateTime anchor) {
    final local = anchor.toLocal();
    final start = _monday(local);
    final end = DateTime(start.year, start.month, start.day + 7);
    var total = 0;
    for (final log in _logs) {
      if (log.kind != LogKind.focus) continue;
      total += log.secondsInRange(start, end);
    }
    return total;
  }

  int get weekFocusSeconds => focusSecondsInWeek(appNow());

  static DateTime _monday(DateTime day) =>
      DateTime(day.year, day.month, day.day - day.weekday + 1);

  int get lastWeekFocusSeconds {
    final now = appNow();
    return focusSecondsInWeek(DateTime(now.year, now.month, now.day - 7));
  }

  double get dailyGoalProgress =>
      _goalRatio(todayFocusSeconds, _dailyGoalMinutes);

  double get weeklyGoalProgress =>
      _goalRatio(weekFocusSeconds, _weeklyGoalMinutes);

  static double _goalRatio(int seconds, int goalMinutes) {
    final goal = goalMinutes * 60;
    if (goal <= 0) return 0;
    return (seconds / goal).clamp(0.0, 1.0).toDouble();
  }

  /// Consecutive days ending today (or yesterday when today is still empty).
  int get currentStreakDays {
    var day = appNow();
    if (focusSecondsOn(day) == 0) {
      day = DateTime(day.year, day.month, day.day - 1);
    }
    var streak = 0;
    while (focusSecondsOn(day) > 0) {
      streak += 1;
      day = DateTime(day.year, day.month, day.day - 1);
      if (streak > 4000) break;
    }
    return streak;
  }

  /// Notifies at most once per week about the weekly goal.
  Future<void> checkGoalReminder({bool force = false}) async {
    final platform = _platform;
    if (platform == null || !_loaded || !_goalReminderEnabled) return;
    final now = appNow();
    final weekStart = _monday(now);
    final key = DailyPlan.dayKey(weekStart);
    // Once per week, whatever the caller asks for; force only skips the
    // "wait until Sunday" gate below.
    if (_sendingGoalReminder || _lastGoalReminderWeek == key) return;
    final goal = _weeklyGoalMinutes * 60;
    if (goal <= 0) return;
    final seconds = focusSecondsInWeek(now);
    final reached = seconds >= goal;
    if (!reached && !force && now.weekday != DateTime.sunday) return;
    final percent = (seconds * 100 / goal).round();
    final body = reached
        ? '本周已专注 ${_durationLabel(seconds)}，达成目标的 $percent%。'
        : '本周专注 ${_durationLabel(seconds)}，达成 $percent%，还差 '
              '${_durationLabel(goal - seconds)}。';
    _sendingGoalReminder = true;
    try {
      final sent = await platform.showGoalReminder(
        title: reached ? '周目标已达成' : '周目标冲刺',
        body: body,
      );
      if (!sent || _disposed) return;
    } finally {
      _sendingGoalReminder = false;
    }
    // Recorded only after the notification really went out, otherwise a failed
    // send burns this week's single reminder slot.
    _lastGoalReminderWeek = key;
    _schedulePersist();
    notifyListeners();
  }

  /// Fire-and-forget reminder for lifecycle hooks: a failed reminder must not
  /// surface as an unhandled async error.
  void _checkGoalReminderQuietly() {
    unawaited(checkGoalReminder().catchError((Object _) {}));
  }

  static String _durationLabel(int seconds) {
    final minutes = (seconds / 60).round();
    if (minutes < 60) return '$minutes 分钟';
    final hours = minutes ~/ 60;
    final rest = minutes % 60;
    return rest == 0 ? '$hours 小时' : '$hours 小时 $rest 分钟';
  }

  Future<void> setKeepScreenOn(bool enabled) async {
    await _platform?.setKeepScreenOn(enabled);
  }

  List<FocusCategory> get categories => _categoriesView;

  List<FocusCategory> get activeCategories =>
      List<FocusCategory>.unmodifiable(_orderedCategories(archived: false));

  List<FocusCategory> get archivedCategories =>
      List<FocusCategory>.unmodifiable(_orderedCategories(archived: true));

  /// Active logs ordered by start time, newest first.
  List<TimeLog> get logs => _logsView;

  List<DailyPlan> get plans => _plansView;

  List<TimerPreset> get timerPresets => _timerPresetsView;

  FocusCategory? get selectedCategory => categoryById(selectedCategoryId ?? '');

  /// Categories used most recently, newest first, at most [limit] of them.
  List<FocusCategory> recentCategories([int limit = 3]) {
    final seen = <String>{};
    final result = <FocusCategory>[];
    for (final log in _logs) {
      if (result.length >= limit) break;
      if (!seen.add(log.categoryId)) continue;
      final category = categoryById(log.categoryId);
      if (category == null || category.isArchived) continue;
      result.add(category);
    }
    return result;
  }

  int get currentPhaseSeconds => countUp
      ? 0
      : switch (phase) {
              TimerPhase.interval => intervalMinutes,
              TimerPhase.longInterval => longIntervalMinutes,
              _ => plannedMinutes,
            } *
            60;

  int get elapsedSeconds {
    if (!countUp) return currentPhaseSeconds - remainingSeconds;
    final startedAt = _sessionStartedAt;
    if (startedAt == null) return 0;
    final seconds =
        ((_pausedAt ?? appNow()).difference(startedAt) - _pausedDuration)
            .inSeconds;
    return seconds < 0 ? 0 : seconds;
  }

  int get timerSeconds => countUp ? elapsedSeconds : remainingSeconds;

  // 超过 60 分钟的倒计时以本次总时长为满环，正计时仍按 60 分钟累计。
  double get progress {
    final totalSeconds = countUp
        ? timerDialMinutes * 60
        : math.max(timerDialMinutes * 60, currentPhaseSeconds);
    return (timerSeconds / totalSeconds).clamp(0.0, 1.0).toDouble();
  }

  Future<void> load() async {
    _loaded = false;
    _ticker?.cancel();
    _midnightRefresh?.cancel();
    final data = await _storage.read();
    final nativeActions = await _getNativeTimerActions();
    if (data == null) {
      _loadDefaults();
      _loaded = true;
      await _applyNativeTimerActions(
        nativeActions.actions,
        nativeActions.readUntil,
      );
      await _persist();
      _scheduleMidnightRefresh();
      notifyListeners();
      return;
    }

    _applyStoredData(data);
    _loaded = true;
    await _applyNativeTimerActions(
      nativeActions.actions,
      nativeActions.readUntil,
    );
    _updateRemaining();
    _startTicker();
    _showTimerNotification();
    _checkGoalReminderQuietly();
    if (_syncPlanCompletions(appNow())) await _persist();
    await refreshSystemAccentColor();
    unawaited(_updateTodayPlanWidget());
    _scheduleMidnightRefresh();
    notifyListeners();
  }

  void _applyStoredData(Map<String, Object?> data) {
    _activeTimerPresetIndex = null;
    _categories.clear();
    _logs.clear();
    _trash.clear();
    _plans.clear();
    final categoryData = (data['categories'] as List<Object?>?) ?? [];
    _categories.addAll(
      categoryData.map(
        (item) => FocusCategory.fromJson((item as Map).cast<String, Object?>()),
      ),
    );
    final logData = (data['logs'] as List<Object?>?) ?? [];
    for (final item in logData) {
      if (item is! Map) continue;
      try {
        _logs.add(TimeLog.fromJson(item.cast<String, Object?>()));
      } on Object catch (error) {
        debugPrint('Skipped invalid log: $error');
      }
    }
    final planData = (data['plans'] as List<Object?>?) ?? [];
    for (final item in planData) {
      if (item is! Map) continue;
      try {
        _plans.add(DailyPlan.fromJson(item.cast<String, Object?>()));
      } on Object catch (error) {
        debugPrint('Skipped invalid plan: $error');
      }
    }
    if (_categories.isEmpty) _categories.addAll(_defaultCategories);
    _repairCategoryParents();
    final categoryIds = _categories.map((category) => category.id).toSet();
    _logs.removeWhere((log) => !categoryIds.contains(log.categoryId));
    _plans.removeWhere((plan) => !categoryIds.contains(plan.categoryId));
    _logs.sort((a, b) => b.startedAt.compareTo(a.startedAt));
    _plans.sort((a, b) => a.startDate.compareTo(b.startDate));

    final timerData = (data['timer'] as Map?)?.cast<String, Object?>();
    _timerPresets
      ..clear()
      ..addAll(_parseTimerPresets(data['timerPresets']));
    _plannedMinutes = _validPlannedMinutes(data['plannedMinutes']);
    final storedSelection = data['selectedCategoryId'];
    _selectedCategoryId = storedSelection is String ? storedSelection : null;
    _themePreference = _parseThemePreference(data['themePreference']);
    final storedAccent = data['accentColorValue'];
    _accentColorValue = storedAccent is int
        ? storedAccent
        : defaultAccentColorValue;
    _useSystemAccentColor = data['useSystemAccentColor'] == true;
    final storedBackground = data['backgroundImagePath'];
    _backgroundImagePath = storedBackground is String ? storedBackground : null;
    _floatingTimerEnabled = data['floatingTimerEnabled'] == true;
    _dailyGoalMinutes = _validGoalMinutes(
      data['dailyGoalMinutes'],
      120,
      dailyGoalMinMinutes,
      dailyGoalMaxMinutes,
    );
    _weeklyGoalMinutes = _validGoalMinutes(
      data['weeklyGoalMinutes'],
      600,
      weeklyGoalMinMinutes,
      weeklyGoalMaxMinutes,
    );
    _goalReminderEnabled = data['goalReminderEnabled'] == true;
    final storedReminderWeek = data['lastGoalReminderWeek'];
    _lastGoalReminderWeek = storedReminderWeek is String
        ? storedReminderWeek
        : null;
    _parseTrash(data['trash']);
    _rememberExistingIds();
    _cycleCount = _validCycleCount(data['cycleCount']);
    _groupCount = _validGroupCount(data['groupCount']);
    _intervalMinutes = cycleCount == 1
        ? 0
        : _validIntervalMinutes(data['intervalMinutes']);
    _longIntervalMinutes = groupCount == 1
        ? 0
        : _validLongIntervalMinutes(data['longIntervalMinutes']);
    _recordIntervals = data['recordIntervals'] == true;
    _countUp = data['countUp'] == true;
    _ensureSelectedCategory();
    _restoreTimer(timerData);
  }

  FocusCategory? categoryById(String id) {
    for (final category in _categories) {
      if (category.id == id) return category;
    }
    return null;
  }

  String categoryPath(FocusCategory category) {
    final names = <String>[];
    final visited = <String>{};
    FocusCategory? current = category;
    while (current != null && visited.add(current.id)) {
      names.add(current.name);
      current = current.parentId == null
          ? null
          : categoryById(current.parentId!);
    }
    return names.reversed.join(' / ');
  }

  int categoryDepth(FocusCategory category) {
    var depth = 0;
    final visited = <String>{category.id};
    var parentId = category.parentId;
    while (parentId != null && visited.add(parentId)) {
      final parent = categoryById(parentId);
      if (parent == null) break;
      depth++;
      parentId = parent.parentId;
    }
    return depth;
  }

  bool isDescendantOf(String categoryId, String ancestorId) {
    final visited = <String>{};
    var current = categoryById(categoryId);
    while (current?.parentId != null && visited.add(current!.id)) {
      if (current.parentId == ancestorId) return true;
      current = categoryById(current.parentId!);
    }
    return false;
  }

  void selectCategory(String id) {
    final category = categoryById(id);
    if (phase != TimerPhase.idle ||
        category == null ||
        category.isArchived ||
        selectedCategoryId == id) {
      return;
    }
    _selectedCategoryId = id;
    notifyListeners();
    _schedulePersist();
  }

  void setPlannedMinutes(int minutes) {
    if (phase != TimerPhase.idle ||
        minutes <= 0 ||
        minutes > maxMinutes ||
        plannedMinutes == minutes) {
      return;
    }
    _plannedMinutes = minutes;
    _remainingSeconds = currentPhaseSeconds;
    _syncActiveTimerPreset();
    notifyListeners();
    _schedulePersist();
  }

  bool preparePlanTimer(String planId) {
    if (phase != TimerPhase.idle) return false;
    final index = _plans.indexWhere((plan) => plan.id == planId);
    if (index == -1) return false;
    final plan = _plans[index];
    final category = categoryById(plan.categoryId);
    if (!plan.occursOn(appNow()) || category == null || category.isArchived) {
      return false;
    }
    _selectedCategoryId = plan.categoryId;
    _plannedMinutes = plan.plannedMinutes;
    _countUp = false;
    _activeTimerPresetIndex = null;
    _cycleCount = 1;
    _groupCount = 1;
    _intervalMinutes = 0;
    _longIntervalMinutes = 0;
    _recordIntervals = false;
    _remainingSeconds = currentPhaseSeconds;
    notifyListeners();
    _schedulePersist();
    return true;
  }

  void openPlanTimer(String planId) {
    if (phase != TimerPhase.idle) {
      unawaited(_platform?.showToast('正在计时，先完成或结束当前计时'));
    } else if (!preparePlanTimer(planId)) {
      unawaited(_platform?.showToast('该计划已失效，请刷新桌面小部件'));
      unawaited(_updateTodayPlanWidget());
      return;
    }
    openTimer();
  }

  void openTimer() {
    _widgetTimerNavigationRevision++;
    notifyListeners();
  }

  Future<bool> requestPinTodayPlanWidget() async =>
      await _platform?.requestPinTodayPlanWidget() ?? false;

  void selectTimerPreset(int index) {
    if (phase != TimerPhase.idle || index < 0 || index >= timerPresets.length) {
      return;
    }
    final preset = timerPresets[index];
    _activeTimerPresetIndex = index;
    _plannedMinutes = preset.minutes;
    _groupCount = preset.groupCount;
    _cycleCount = preset.cycleCount;
    _intervalMinutes = preset.cycleCount == 1 ? 0 : preset.intervalMinutes;
    _longIntervalMinutes = preset.groupCount == 1
        ? 0
        : preset.longIntervalMinutes;
    _recordIntervals = preset.recordIntervals;
    _countUp = preset.countUp;
    _remainingSeconds = currentPhaseSeconds;
    notifyListeners();
    _schedulePersist();
  }

  void renameTimerPreset(int index, String value) {
    final name = value.trim();
    if (phase != TimerPhase.idle ||
        index < 0 ||
        index >= timerPresets.length ||
        name.isEmpty ||
        name.length > 8 ||
        timerPresets[index].name == name) {
      return;
    }
    _timerPresets[index] = timerPresets[index].copyWith(name: name);
    notifyListeners();
    _schedulePersist();
  }

  void setCycleCount(int count) {
    if (phase != TimerPhase.idle ||
        count <= 0 ||
        count > maxCycleCount ||
        cycleCount == count) {
      return;
    }
    _cycleCount = count;
    if (count == 1) {
      _intervalMinutes = 0;
    } else if (intervalMinutes == 0) {
      _intervalMinutes = 5;
    }
    _syncActiveTimerPreset();
    notifyListeners();
    _schedulePersist();
  }

  void setGroupCount(int count) {
    if (phase != TimerPhase.idle ||
        count <= 0 ||
        count > maxGroupCount ||
        groupCount == count) {
      return;
    }
    _groupCount = count;
    if (count == 1) {
      _longIntervalMinutes = 0;
    } else if (longIntervalMinutes == 0) {
      _longIntervalMinutes = 15;
    }
    _syncActiveTimerPreset();
    notifyListeners();
    _schedulePersist();
  }

  void setIntervalMinutes(int minutes) {
    if (phase != TimerPhase.idle ||
        cycleCount == 1 ||
        minutes <= 0 ||
        minutes > maxIntervalMinutes ||
        intervalMinutes == minutes) {
      return;
    }
    _intervalMinutes = minutes;
    _syncActiveTimerPreset();
    notifyListeners();
    _schedulePersist();
  }

  void setLongIntervalMinutes(int minutes) {
    if (phase != TimerPhase.idle ||
        groupCount == 1 ||
        minutes <= 0 ||
        minutes > maxIntervalMinutes ||
        longIntervalMinutes == minutes) {
      return;
    }
    _longIntervalMinutes = minutes;
    _syncActiveTimerPreset();
    notifyListeners();
    _schedulePersist();
  }

  void setRecordIntervals(bool value) {
    if (phase != TimerPhase.idle || recordIntervals == value) return;
    _recordIntervals = value;
    _syncActiveTimerPreset();
    notifyListeners();
    _schedulePersist();
  }

  void setCountUp(bool value) {
    if (phase != TimerPhase.idle || countUp == value) return;
    _countUp = value;
    _resetTimer();
    _syncActiveTimerPreset();
    notifyListeners();
    _schedulePersist();
  }

  void _syncActiveTimerPreset() {
    final index = _activeTimerPresetIndex;
    if (index == null || index < 0 || index >= _timerPresets.length) return;
    _timerPresets[index] = _timerPresets[index].copyWith(
      minutes: plannedMinutes,
      groupCount: groupCount,
      cycleCount: cycleCount,
      intervalMinutes: intervalMinutes,
      longIntervalMinutes: longIntervalMinutes,
      recordIntervals: recordIntervals,
      countUp: countUp,
    );
  }

  /// Planned minutes of the newest focus log in [categoryId], if any.
  int lastPlannedMinutesFor(String categoryId) {
    for (final log in _logs) {
      if (log.categoryId != categoryId || log.kind != LogKind.focus) continue;
      final minutes = (log.plannedSeconds / 60).round();
      if (minutes >= 1 && minutes <= maxMinutes) return minutes;
    }
    return _plannedMinutes;
  }

  /// Long-press shortcut: pick [categoryId], reuse its last duration, start.
  void startCategoryTimer(String categoryId) {
    if (phase != TimerPhase.idle) return;
    final category = categoryById(categoryId);
    if (category == null || category.isArchived) return;
    selectCategory(categoryId);
    setPlannedMinutes(lastPlannedMinutesFor(categoryId));
    startTimer();
  }

  void startTimer() {
    if (phase != TimerPhase.idle || selectedCategory == null) return;
    _currentCycle = 1;
    _currentGroup = 1;
    _nativeCompletionPending = false;
    _timerSessionId = _newId();
    _lastNativeActionId = 0;
    _beginTimerPhase(TimerPhase.running, appNow());

    notifyListeners();
    _schedulePersist();
  }

  void toggleTimerPause() {
    if (phase == TimerPhase.idle) return;
    _updateRemaining();
    if (!isPaused && !countUp && remainingSeconds <= 0) {
      _completeTimer();
      return;
    }
    _setTimerPaused(!isPaused, appNow());
    _startTicker();
    _showTimerNotification();

    notifyListeners();
    _schedulePersist();
  }

  void _setTimerPaused(bool paused, DateTime at) {
    if (paused == isPaused) return;
    if (paused) {
      _pausedAt = at;
      _ticker?.cancel();
    } else {
      final pausedFor = at.difference(_pausedAt!);
      if (!pausedFor.isNegative) {
        _pausedDuration += pausedFor;
        _targetEndAt = _targetEndAt?.add(pausedFor);
      }
      _pausedAt = null;
    }
    _updateRemaining(at);
  }

  Future<void> refreshNativeTimerActions() {
    if (!_loaded || _disposed) return Future.value();
    return _pendingNativeActions = _pendingNativeActions
        .catchError((Object _) {})
        .then((_) async {
          if (_disposed || !_loaded) return;
          _ticker?.cancel();
          try {
            final batch = await _getNativeTimerActions();
            if (_disposed || !_loaded) return;
            await _applyNativeTimerActions(batch.actions, batch.readUntil);
          } finally {
            if (!_disposed && _loaded) {
              _updateRemaining();
              _startTicker();
              notifyListeners();
            }
          }
          if (!_disposed && _loaded) _showTimerNotification();
        });
  }

  Future<({List<Map<String, Object?>> actions, DateTime readUntil})>
  _getNativeTimerActions() async {
    final requestedAt = appNow();
    final batch = await _platform?.getTimerActionBatch();
    final actions = (batch?.actions ?? <Map<String, Object?>>[]).toList();
    actions.sort((a, b) => _nativeActionId(a).compareTo(_nativeActionId(b)));
    return (
      actions: actions,
      readUntil: batch == null
          ? requestedAt
          : DateTime.fromMillisecondsSinceEpoch(batch.readAtMillis),
    );
  }

  static int _nativeActionId(Map<String, Object?> action) {
    final id = action['id'];
    return id is int && id > 0 ? id : 0;
  }

  static DateTime? _nativeActionTime(Map<String, Object?> action) {
    final millis = action['atMillis'];
    final session = action['sessionId'];
    if (_nativeActionId(action) == 0 ||
        millis is! int ||
        millis < -8640000000000000 ||
        millis > 8640000000000000 ||
        action['paused'] is! bool ||
        session is! String ||
        session.isEmpty) {
      return null;
    }
    return DateTime.fromMillisecondsSinceEpoch(millis);
  }

  Future<void> _applyNativeTimerActions(
    List<Map<String, Object?>> actions,
    DateTime readUntil,
  ) async {
    final wasActive = phase != TimerPhase.idle;
    var changed = false;
    var throughId = _lastNativeActionId;
    for (final action in actions) {
      final id = _nativeActionId(action);
      if (id <= throughId) continue;
      final at = _nativeActionTime(action);
      if (at != null &&
          action['sessionId'] == _timerSessionId &&
          _sessionStartedAt != null &&
          !at.isBefore(_sessionStartedAt!)) {
        changed = _advanceTimerUntil(at) || changed;
        if (phase != TimerPhase.idle && action['paused'] != isPaused) {
          _setTimerPaused(action['paused']! as bool, at);
          changed = true;
        }
      }
      throughId = id;
    }
    // Native actions appended after this read must precede later phase changes.
    changed = _advanceTimerUntil(readUntil) || changed;
    _lastNativeActionId = throughId;
    _nativeCompletionPending =
        _nativeCompletionPending || (wasActive && phase == TimerPhase.idle);
    if (changed || actions.isNotEmpty || _nativeCompletionPending) {
      _schedulePersist();
      await _pendingPersist;
      if (throughId > 0) await _platform?.ackTimerActions(throughId);
      if (_nativeCompletionPending && phase == TimerPhase.idle) {
        await _platform?.completeTimer();
        _nativeCompletionPending = false;
      }
    }
  }

  void stopTimer({bool saveInterrupted = true}) {
    if (phase == TimerPhase.idle) return;
    _updateRemaining();
    _ticker?.cancel();
    final actual = math.min(elapsedSeconds, maxMinutes * 60);
    if (saveInterrupted &&
        actual > 0 &&
        _sessionStartedAt != null &&
        (phase == TimerPhase.running || recordIntervals)) {
      final now = appNow();
      final log = TimeLog(
        id: _newId(),
        categoryId: selectedCategoryId!,
        startedAt: _sessionStartedAt!,
        endedAt: now,
        plannedSeconds: currentPhaseSeconds,
        actualSeconds: actual,
        status: countUp ? LogStatus.completed : LogStatus.interrupted,
        kind: isBreak ? LogKind.interval : LogKind.focus,
        note: countUp ? '正计时' : _breakLogNote(phase),
      );
      _insertLog(log);
      _syncPlanCompletionsFor(log);
    }
    _resetTimer();
    unawaited(_platform?.cancelTimer());
    notifyListeners();
    _schedulePersist();
  }

  void addCategory({
    required String name,
    required int colorValue,
    required String iconKey,
    String? parentId,
  }) {
    final trimmedName = name.trim();
    final parent = parentId == null ? null : categoryById(parentId);
    if (trimmedName.isEmpty ||
        trimmedName.length > maxCategoryNameLength ||
        (parentId != null && (parent == null || parent.isArchived))) {
      return;
    }
    final category = FocusCategory(
      id: _newId(),
      name: trimmedName,
      colorValue: colorValue,
      iconKey: iconKey,
      parentId: parentId,
    );
    _categories.add(category);
    _selectedCategoryId ??= category.id;
    notifyListeners();
    _schedulePersist();
  }

  void updateCategory(
    FocusCategory category, {
    required String name,
    required int colorValue,
    required String iconKey,
    required String? parentId,
  }) {
    final trimmedName = name.trim();
    final parent = parentId == null ? null : categoryById(parentId);
    if (trimmedName.isEmpty ||
        trimmedName.length > maxCategoryNameLength ||
        parentId == category.id ||
        (parentId != null && parent == null) ||
        (parent != null && !category.isArchived && parent.isArchived) ||
        (parentId != null && isDescendantOf(parentId, category.id))) {
      return;
    }
    final index = _categories.indexWhere((item) => item.id == category.id);
    if (index == -1) return;
    _categories[index] = _categories[index].copyWith(
      name: trimmedName,
      colorValue: colorValue,
      iconKey: iconKey,
      parentId: parentId,
      clearParent: parentId == null,
    );
    if (category.id == selectedCategoryId && phase != TimerPhase.idle) {
      _showTimerNotification();
    }
    notifyListeners();
    _schedulePersist();
  }

  bool setCategoryArchived(FocusCategory category, bool archived) {
    final index = _categories.indexWhere((item) => item.id == category.id);
    if (index == -1) return false;
    final current = _categories[index];
    if (current.isArchived == archived) return false;
    final affectedIds = _subtreeIds(category.id);
    if (archived) {
      final remaining = activeCategories.where(
        (item) => !affectedIds.contains(item.id),
      );
      if (remaining.isEmpty ||
          (phase != TimerPhase.idle &&
              affectedIds.contains(selectedCategoryId))) {
        return false;
      }
    } else {
      var parentId = current.parentId;
      while (parentId != null) {
        affectedIds.add(parentId);
        parentId = categoryById(parentId)?.parentId;
      }
    }
    for (var i = 0; i < _categories.length; i++) {
      if (affectedIds.contains(_categories[i].id)) {
        _categories[i] = _categories[i].copyWith(isArchived: archived);
      }
    }
    _ensureSelectedCategory();
    notifyListeners();
    _schedulePersist();
    return true;
  }

  bool deleteCategory(FocusCategory category) {
    if (categoryById(category.id) == null) return false;
    final affectedIds = _subtreeIds(category.id);
    if ((phase != TimerPhase.idle &&
            affectedIds.contains(selectedCategoryId)) ||
        activeCategories.every((item) => affectedIds.contains(item.id))) {
      return false;
    }
    _categories.removeWhere((item) => affectedIds.contains(item.id));
    _logs.removeWhere((log) => affectedIds.contains(log.categoryId));
    _plans.removeWhere((plan) => affectedIds.contains(plan.categoryId));
    // Trashed logs of these categories could never be restored, so drop them
    // here instead of leaving dead rows in the bin.
    _trash.removeWhere((log) => affectedIds.contains(log.categoryId));
    _ensureSelectedCategory();
    notifyListeners();
    _schedulePersist();
    return true;
  }

  /// Adds focus ending at [endedAt] (now by default); rejects invalid input.
  bool addManualLog({
    required String categoryId,
    required int minutes,
    String? note,
    DateTime? endedAt,
  }) {
    final category = categoryById(categoryId);
    if (category == null ||
        category.isArchived ||
        minutes <= 0 ||
        minutes > maxMinutes) {
      return false;
    }
    final now = appNow();
    final end = endedAt?.toLocal() ?? now;
    if (end.isAfter(now)) return false;
    final log = TimeLog(
      id: _newId(),
      categoryId: categoryId,
      startedAt: end.subtract(Duration(minutes: minutes)),
      endedAt: end,
      plannedSeconds: minutes * 60,
      actualSeconds: minutes * 60,
      status: LogStatus.manuallyAdded,
      note: note?.trim().isEmpty == true ? null : note?.trim(),
    );
    _insertLog(log);
    _syncPlanCompletionsFor(log);
    notifyListeners();
    _schedulePersist();
    return true;
  }

  void _insertLog(TimeLog log) {
    var low = 0;
    var high = _logs.length;
    while (low < high) {
      final middle = low + (high - low) ~/ 2;
      if (_logs[middle].startedAt.isAfter(log.startedAt)) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    _logs.insert(low, log);
  }

  void deleteLog(String id) {
    final index = _logs.indexWhere((log) => log.id == id);
    if (index == -1) return;
    final log = _logs.removeAt(index);
    _trash.insert(0, log);
    if (_trash.length > maxTrashSize) {
      _trash.removeRange(maxTrashSize, _trash.length);
    }
    _syncPlanCompletionsFor(log);
    notifyListeners();
    _schedulePersist();
  }

  void restoreLog(String id) {
    final index = _trash.indexWhere((log) => log.id == id);
    if (index == -1) return;
    final log = _trash[index];
    if (_logs.any((existing) => existing.id == log.id) ||
        !_categories.any((category) => category.id == log.categoryId)) {
      // Already restored elsewhere, or its category is gone: the bin row is
      // dead weight either way.
      _trash.removeAt(index);
      notifyListeners();
      _schedulePersist();
      return;
    }
    _trash.removeAt(index);
    _insertLog(log);
    _syncPlanCompletionsFor(log);
    notifyListeners();
    _schedulePersist();
  }

  void purgeTrashedLog(String id) {
    final previousLength = _trash.length;
    _trash.removeWhere((log) => log.id == id);
    if (_trash.length == previousLength) return;
    notifyListeners();
    _schedulePersist();
  }

  void clearTrash() {
    if (_trash.isEmpty) return;
    _trash.clear();
    notifyListeners();
    _schedulePersist();
  }

  void addPlan({
    required DateTime startDate,
    required DateTime endDate,
    required String categoryId,
    required int plannedMinutes,
  }) {
    final category = categoryById(categoryId);
    if (category == null ||
        category.isArchived ||
        endDate.isBefore(startDate) ||
        plannedMinutes <= 0 ||
        plannedMinutes > maxMinutes) {
      return;
    }
    _plans.add(
      DailyPlan(
        id: _newId(),
        startDate: DateTime(startDate.year, startDate.month, startDate.day),
        endDate: DateTime(endDate.year, endDate.month, endDate.day),
        categoryId: categoryId,
        plannedMinutes: plannedMinutes,
      ),
    );
    _syncPlanCompletions(appNow());
    _plans.sort((a, b) => a.startDate.compareTo(b.startDate));
    notifyListeners();
    _schedulePersist();
  }

  void setPlanCompleted(String id, DateTime date, bool completed) {
    final index = _plans.indexWhere((plan) => plan.id == id);
    if (index == -1 ||
        !_plans[index].occursOn(date) ||
        _plans[index].isCompletedOn(date) == completed) {
      return;
    }
    final plan = _plans[index];
    _plans[index] = plan.withCompletion(date, completed);
    if (completed) {
      final startedAt = DateTime(date.year, date.month, date.day);
      final dayKey = DailyPlan.dayKey(date);
      final logged = _logs
          .where(
            (log) =>
                log.categoryId == plan.categoryId &&
                log.kind == LogKind.focus &&
                !log.id.startsWith('plan:'),
          )
          .fold<int>(0, (total, log) => total + log.secondsOnDay(date));
      final planned = plan.plannedMinutes * 60;
      // Only top up what the real sessions did not already cover, otherwise
      // ticking a plan inflates today's focus time by the whole target.
      final shortfall = planned - logged;
      if (shortfall > 0) {
        _insertLog(
          TimeLog(
            id: 'plan:${plan.id}:$dayKey',
            categoryId: plan.categoryId,
            startedAt: startedAt,
            endedAt: startedAt.add(Duration(seconds: shortfall)),
            plannedSeconds: planned,
            actualSeconds: shortfall,
            status: LogStatus.completed,
            note: '每日计划完成',
          ),
        );
      }
    } else {
      final generatedId = 'plan:${plan.id}:${DailyPlan.dayKey(date)}';
      final previousLength = _logs.length;
      _logs.removeWhere((log) => log.id == generatedId);
      if (_logs.length == previousLength) {
        final legacyIndex = _logs.indexWhere(
          (log) =>
              log.categoryId == plan.categoryId &&
              DailyPlan.dayKey(log.startedAt) == DailyPlan.dayKey(date) &&
              log.actualSeconds == plan.plannedMinutes * 60 &&
              !log.id.startsWith('plan:') &&
              log.note == '每日计划完成',
        );
        if (legacyIndex != -1) _logs.removeAt(legacyIndex);
      }
    }
    _syncPlanCompletions(date);
    notifyListeners();
    _schedulePersist();
  }

  void deletePlan(String id) {
    final previousLength = _plans.length;
    _plans.removeWhere((plan) => plan.id == id);
    if (_plans.length == previousLength) return;
    final deletedDates = <DateTime>{};
    _logs.removeWhere((log) {
      if (log.id != 'plan:$id:${DailyPlan.dayKey(log.startedAt)}') return false;
      deletedDates.add(
        DateTime(log.startedAt.year, log.startedAt.month, log.startedAt.day),
      );
      return true;
    });
    for (final date in deletedDates) {
      _syncPlanCompletions(date);
    }
    notifyListeners();
    _schedulePersist();
  }

  void setThemePreference(AppThemePreference preference) {
    if (_themePreference == preference) return;
    _themePreference = preference;
    notifyListeners();
    _schedulePersist();
  }

  void setAccentColor(int colorValue) {
    if (_accentColorValue == colorValue && !useSystemAccentColor) return;
    _accentColorValue = colorValue;
    _useSystemAccentColor = false;
    notifyListeners();
    _schedulePersist();
  }

  Future<void> setUseSystemAccentColor(bool value) async {
    if (useSystemAccentColor == value) return;
    _useSystemAccentColor = value;
    notifyListeners();
    _schedulePersist();
    if (value) await refreshSystemAccentColor();
  }

  Future<void> refreshSystemAccentColor() async {
    if (!useSystemAccentColor) return;
    final color = await _platform?.getSystemAccentColor();
    if (!useSystemAccentColor ||
        color == null ||
        color < 0 ||
        color > 0xFFFFFFFF ||
        _systemAccentColorValue == color) {
      return;
    }
    _systemAccentColorValue = color;
    notifyListeners();
    unawaited(_updateTodayPlanWidget());
  }

  Future<void> chooseBackgroundImage() async {
    final String? path;
    try {
      path = await _platform?.pickBackgroundImage();
    } on Object {
      // Platforms without the handler simply have no custom backgrounds.
      return;
    }
    if (path == null || path.isEmpty) return;
    _backgroundImagePath = path;
    notifyListeners();
    _schedulePersist();
  }

  void clearBackgroundImage() {
    if (_backgroundImagePath == null) return;
    _backgroundImagePath = null;
    notifyListeners();
    _schedulePersist();
  }

  Future<void> requestNotificationPermission() async {
    await _platform?.requestNotificationPermission();
    if (countUp) _showTimerNotification();
  }

  Future<Map<String, bool>> notificationStatus() async {
    return await _platform?.notificationStatus() ?? const {};
  }

  Future<void> openCompletionNotificationSettings() async {
    await _platform?.openCompletionNotificationSettings();
  }

  Future<void> markNotificationSetupGuideShown() async {
    await _platform?.markNotificationSetupGuideShown();
  }

  Future<void> markBatteryOptimizationGuideShown() async {
    await _platform?.markBatteryOptimizationGuideShown();
  }

  Future<void> showCompletionNotificationTest() async {
    await _platform?.showCompletionNotificationTest();
  }

  Future<void> requestBatteryOptimizationExemption() async {
    await _platform?.requestBatteryOptimizationExemption();
  }

  Future<void> setFloatingTimerEnabled(bool enabled) async {
    if (floatingTimerEnabled == enabled) return;
    _floatingTimerEnabled = enabled;
    notifyListeners();
    _schedulePersist();
    if (!enabled) {
      await _platform?.hideFloatingTimer();
      return;
    }
    if (!await (_platform?.floatingTimerPermissionGranted() ??
        Future.value(false))) {
      await _platform?.requestFloatingTimerPermission();
    }
    _showFloatingTimer();
  }

  void setAppInForeground(bool foreground) {
    if (_disposed) return;
    if (foreground) {
      unawaited(refreshSystemAccentColor());
      unawaited(refreshNativeTimerActions().catchError((Object _) {}));
    }
    if (_appInForeground == foreground) return;
    _appInForeground = foreground;
    if (foreground) {
      unawaited(_platform?.hideFloatingTimer());
      unawaited(checkGoalReminder().catchError((Object _) {}));
    } else {
      _ticker?.cancel();
      _updateRemaining();
      if (PlatformCapabilities.current.desktop) _startTicker();
      _showFloatingTimer();
    }
  }

  void _startTicker() {
    _ticker?.cancel();
    if (phase == TimerPhase.idle ||
        isPaused ||
        (!_appInForeground && !PlatformCapabilities.current.desktop)) {
      return;
    }
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      _updateRemaining();
      if (!countUp && remainingSeconds <= 0) {
        _completeTimer();
      } else {
        _timerTicks.value++;
      }
    });
  }

  void _updateRemaining([DateTime? at]) {
    final target = _targetEndAt;
    if (target == null) return;
    final milliseconds = target
        .difference(_pausedAt ?? at ?? appNow())
        .inMilliseconds;
    _remainingSeconds = milliseconds <= 0 ? 0 : (milliseconds / 1000).ceil();
  }

  void _completeTimer({bool forTesting = false}) {
    if (countUp || isPaused) return;
    if (_platform != null && !forTesting) {
      unawaited(refreshNativeTimerActions().catchError((Object _) {}));
      return;
    }
    _ticker?.cancel();
    final endedAt = _targetEndAt ?? appNow();
    final finished = _advanceTimerPhase(endedAt);
    if (finished) {
      unawaited(_platform?.completeTimer());
    } else {
      _startTicker();
      _showTimerNotification();
    }
    notifyListeners();
    _schedulePersist();
  }

  bool _advanceTimerPhase(DateTime endedAt) {
    final completedPhase = phase;
    final start =
        _sessionStartedAt ??
        endedAt.subtract(Duration(seconds: currentPhaseSeconds));
    if (completedPhase == TimerPhase.running || recordIntervals) {
      final log = TimeLog(
        id: _newId(),
        categoryId: selectedCategoryId!,
        startedAt: start,
        endedAt: endedAt,
        plannedSeconds: currentPhaseSeconds,
        actualSeconds: currentPhaseSeconds,
        status: LogStatus.completed,
        kind: completedPhase == TimerPhase.running
            ? LogKind.focus
            : LogKind.interval,
        note: _breakLogNote(completedPhase),
      );
      _insertLog(log);
      _syncPlanCompletionsFor(log);
    }
    if (completedPhase == TimerPhase.running && currentCycle < cycleCount) {
      _setTimerPhase(TimerPhase.interval, endedAt);
    } else if (completedPhase == TimerPhase.running && groupCount > 1) {
      _setTimerPhase(TimerPhase.longInterval, endedAt);
    } else if (completedPhase == TimerPhase.running) {
      _resetTimer();
      return true;
    } else if (completedPhase == TimerPhase.interval) {
      _currentCycle++;
      _setTimerPhase(TimerPhase.running, endedAt);
    } else if (completedPhase == TimerPhase.longInterval) {
      if (currentGroup < groupCount) {
        _currentGroup++;
        _currentCycle = 1;
        _setTimerPhase(TimerPhase.running, endedAt);
      } else {
        _resetTimer();
        return true;
      }
    } else {
      _resetTimer();
      return true;
    }
    return false;
  }

  void _beginTimerPhase(TimerPhase nextPhase, DateTime startedAt) {
    _setTimerPhase(nextPhase, startedAt);
    _startTicker();
    _showTimerNotification();
  }

  void _setTimerPhase(TimerPhase nextPhase, DateTime startedAt) {
    _phase = nextPhase;
    _remainingSeconds = currentPhaseSeconds;
    _sessionStartedAt = startedAt;
    _pausedAt = null;
    _pausedDuration = Duration.zero;
    _targetEndAt = countUp
        ? null
        : startedAt.add(Duration(seconds: remainingSeconds));
  }

  @visibleForTesting
  void completeCurrentPhaseForTesting() {
    if (phase != TimerPhase.idle) _completeTimer(forTesting: true);
  }

  void _resetTimer() {
    _phase = TimerPhase.idle;
    _remainingSeconds = currentPhaseSeconds;
    _sessionStartedAt = null;
    _timerSessionId = null;
    _targetEndAt = null;
    _pausedAt = null;
    _pausedDuration = Duration.zero;
    _currentCycle = 1;
    _currentGroup = 1;
  }

  void _restoreTimer(Map<String, Object?>? timerData) {
    _remainingSeconds = currentPhaseSeconds;
    if (timerData == null) {
      _resetTimer();
      return;
    }

    _phase = _parseTimerPhase(timerData['phase']);
    _currentCycle = (timerData['currentCycle'] as int? ?? 1)
        .clamp(1, cycleCount)
        .toInt();
    _currentGroup = (timerData['currentGroup'] as int? ?? 1)
        .clamp(1, groupCount)
        .toInt();
    if ((phase == TimerPhase.interval && cycleCount == 1) ||
        (phase == TimerPhase.longInterval && groupCount == 1)) {
      _resetTimer();
      return;
    }
    _remainingSeconds =
        (timerData['remainingSeconds'] as int? ?? currentPhaseSeconds)
            .clamp(0, currentPhaseSeconds)
            .toInt();
    final start = timerData['sessionStartedAt'] as String?;
    final target = timerData['targetEndAt'] as String?;
    _sessionStartedAt = start == null
        ? null
        : DateTime.tryParse(start)?.toLocal();
    _timerSessionId = timerData['sessionId'] as String? ?? start;
    final lastActionId = timerData['lastNativeActionId'];
    _lastNativeActionId = lastActionId is int && lastActionId > 0
        ? lastActionId
        : 0;
    _targetEndAt = target == null ? null : DateTime.tryParse(target)?.toLocal();
    final pausedAt = timerData['pausedAt'] as String?;
    _pausedAt = pausedAt == null
        ? null
        : DateTime.tryParse(pausedAt)?.toLocal();

    if (phase == TimerPhase.idle ||
        _sessionStartedAt == null ||
        (countUp && phase != TimerPhase.running) ||
        (_pausedAt?.isBefore(_sessionStartedAt!) ?? false)) {
      _resetTimer();
      return;
    }
    final span = (_pausedAt ?? appNow())
        .difference(_sessionStartedAt!)
        .inMilliseconds;
    _pausedDuration = Duration(
      milliseconds: (timerData['pausedMilliseconds'] as int? ?? 0)
          .clamp(0, span < 0 ? 0 : span)
          .toInt(),
    );
    if (countUp) {
      _currentCycle = 1;
      _currentGroup = 1;
      _targetEndAt = null;
    } else if (_targetEndAt == null) {
      if (phase != TimerPhase.running) {
        _resetTimer();
        return;
      }
      // Older versions could persist a paused timer without a deadline.
      _targetEndAt = (_pausedAt ?? appNow()).add(
        Duration(seconds: remainingSeconds),
      );
    }
  }

  bool _advanceTimerUntil(DateTime at) {
    if (countUp || isPaused) return false;
    var changed = false;
    while (phase != TimerPhase.idle &&
        _targetEndAt != null &&
        !_targetEndAt!.isAfter(at)) {
      changed = true;
      if (_advanceTimerPhase(_targetEndAt!)) break;
    }
    return changed;
  }

  List<FocusCategory> _orderedCategories({required bool archived}) {
    final matches = _categories
        .where((category) => category.isArchived == archived)
        .toList();
    final ids = matches.map((category) => category.id).toSet();
    final children = <String?, List<FocusCategory>>{};
    for (final category in matches) {
      final parent = ids.contains(category.parentId) ? category.parentId : null;
      (children[parent] ??= []).add(category);
    }
    final result = <FocusCategory>[];
    final pending = <FocusCategory>[...?children[null]?.reversed];
    while (pending.isNotEmpty) {
      final category = pending.removeLast();
      result.add(category);
      final branch = children.remove(category.id);
      if (branch != null) pending.addAll(branch.reversed);
    }
    return result;
  }

  Set<String> _subtreeIds(String categoryId) {
    final children = <String, List<String>>{};
    for (final category in _categories) {
      final parent = category.parentId;
      if (parent != null) (children[parent] ??= []).add(category.id);
    }
    final ids = <String>{};
    final pending = [categoryId];
    while (pending.isNotEmpty) {
      final id = pending.removeLast();
      if (!ids.add(id)) continue;
      final branch = children[id];
      if (branch != null) pending.addAll(branch);
    }
    return ids;
  }

  void _repairCategoryParents() {
    final indices = {
      for (var index = 0; index < _categories.length; index++)
        _categories[index].id: index,
    };
    final checked = <String>{};
    for (final category in _categories) {
      final branch = <String>{};
      var current = category;
      while (!checked.contains(current.id) && branch.add(current.id)) {
        final parentId = current.parentId;
        if (parentId == null) break;
        final parentIndex = indices[parentId];
        if (parentIndex == null || branch.contains(parentId)) {
          _categories[indices[current.id]!] = current.copyWith(
            clearParent: true,
          );
          break;
        }
        current = _categories[parentIndex];
      }
      checked.addAll(branch);
    }
  }

  void _ensureSelectedCategory() {
    final selected = categoryById(selectedCategoryId ?? '');
    if (selected == null || selected.isArchived) {
      _selectedCategoryId = activeCategories.isEmpty
          ? null
          : activeCategories.first.id;
    }
  }

  bool _syncPlanCompletions(DateTime date) {
    final secondsByCategory = <String, int>{};
    for (final log in _logs) {
      if (log.kind == LogKind.interval) continue;
      final seconds = log.secondsOnDay(date);
      if (seconds <= 0) continue;
      secondsByCategory.update(
        log.categoryId,
        (total) => total + seconds,
        ifAbsent: () => seconds,
      );
    }
    var changed = false;
    for (var index = 0; index < _plans.length; index++) {
      final plan = _plans[index];
      if (!plan.occursOn(date)) continue;
      final completed =
          (secondsByCategory[plan.categoryId] ?? 0) >= plan.plannedMinutes * 60;
      if (plan.isCompletedOn(date) == completed) continue;
      _plans[index] = plan.withCompletion(date, completed);
      changed = true;
    }
    return changed;
  }

  /// Re-checks every day [log] touches, so a session running past midnight
  /// updates both days it lands on.
  bool _syncPlanCompletionsFor(TimeLog log) {
    var changed = false;
    for (final day in log.spannedDays) {
      if (_syncPlanCompletions(day)) changed = true;
    }
    return changed;
  }

  void _scheduleMidnightRefresh() {
    _midnightRefresh?.cancel();
    final now = appNow();
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    _midnightRefresh = Timer(tomorrow.difference(now), () {
      final changed = _syncPlanCompletions(appNow());
      notifyListeners();
      if (changed) _schedulePersist();
      _scheduleMidnightRefresh();
    });
  }

  Map<String, Object?> _dataSnapshot() => {
    'categories': _categories.map((item) => item.toJson()).toList(),
    'logs': _logs.map((item) => item.toJson()).toList(),
    'trash': _trash.map((item) => item.toJson()).toList(),
    'plans': _plans.map((item) => item.toJson()).toList(),
    'selectedCategoryId': selectedCategoryId,
    'plannedMinutes': plannedMinutes,
    'timerPresets': timerPresets.map((preset) => preset.toJson()).toList(),
    'themePreference': themePreference.name,
    'accentColorValue': _accentColorValue,
    'useSystemAccentColor': useSystemAccentColor,
    'backgroundImagePath': backgroundImagePath,
    'floatingTimerEnabled': floatingTimerEnabled,
    'dailyGoalMinutes': dailyGoalMinutes,
    'weeklyGoalMinutes': weeklyGoalMinutes,
    'goalReminderEnabled': goalReminderEnabled,
    'lastGoalReminderWeek': _lastGoalReminderWeek,
    'cycleCount': cycleCount,
    'groupCount': groupCount,
    'intervalMinutes': intervalMinutes,
    'longIntervalMinutes': longIntervalMinutes,
    'recordIntervals': recordIntervals,
    'countUp': countUp,
    'timer': {
      'phase': phase.name,
      'remainingSeconds': remainingSeconds,
      'sessionStartedAt': _sessionStartedAt?.toUtc().toIso8601String(),
      'sessionId': _timerSessionId,
      'lastNativeActionId': _lastNativeActionId,
      'targetEndAt': _targetEndAt?.toUtc().toIso8601String(),
      'pausedAt': _pausedAt?.toUtc().toIso8601String(),
      'pausedMilliseconds': _pausedDuration.inMilliseconds,
      'currentCycle': currentCycle,
      'currentGroup': currentGroup,
    },
  };

  Future<void> _persist() async {
    await _storage.write(_dataSnapshot());
    unawaited(_updateTodayPlanWidget());
  }

  Future<void> _updateTodayPlanWidget() async {
    await _platform?.updateTodayPlanWidget(
      jsonEncode({
        'plans': _plans.map((plan) => plan.toJson()).toList(),
        'categories': _categories.map((category) => category.toJson()).toList(),
        'themePreference': themePreference.name,
        'accentColorValue': accentColorValue,
      }),
    );
  }

  Future<Map<String, Object?>> exportPortableData() async {
    await _pendingPersist;
    final data = _dataSnapshot();
    data['timer'] = {
      'phase': TimerPhase.idle.name,
      'remainingSeconds': 25 * 60,
      'sessionStartedAt': null,
      'sessionId': null,
      'lastNativeActionId': 0,
      'targetEndAt': null,
      'pausedAt': null,
      'pausedMilliseconds': 0,
      'currentCycle': 1,
      'currentGroup': 1,
    };
    final backgroundPath = _backgroundImagePath;
    data.remove('backgroundImagePath');
    if (backgroundPath != null) {
      try {
        final bytes = await File(backgroundPath).readAsBytes();
        data['backgroundImage'] = {
          'encoding': 'base64',
          'bytes': base64Encode(bytes),
        };
      } on FileSystemException catch (error) {
        throw StateError('无法读取自定义背景图片：${error.message}');
      }
    }
    return data;
  }

  Future<void> importPortableData(
    Map<String, Object?> source, {
    VoidCallback? beforeReplace,
  }) async {
    final data = (jsonDecode(jsonEncode(source)) as Map)
        .cast<String, Object?>();
    validatePortableAppData(data);
    final background = (data.remove('backgroundImage') as Map?)
        ?.cast<String, Object?>();
    String? restoredBackgroundPath;
    if (background?['encoding'] == 'base64' && background?['bytes'] is String) {
      final platform = _platform;
      if (platform != null) {
        // A device that cannot persist images still gets the rest of the data;
        // losing the wallpaper must not abort the whole restore.
        try {
          restoredBackgroundPath = await platform.saveBackgroundImage(
            base64Decode(background!['bytes']! as String),
          );
        } on Object catch (error) {
          debugPrint('Background image not restored: $error');
        }
      }
    }
    data['backgroundImagePath'] = restoredBackgroundPath;
    data['timer'] = {
      'phase': TimerPhase.idle.name,
      'remainingSeconds': 25 * 60,
      'sessionStartedAt': null,
      'sessionId': null,
      'lastNativeActionId': 0,
      'targetEndAt': null,
      'pausedAt': null,
      'pausedMilliseconds': 0,
      'currentCycle': 1,
      'currentGroup': 1,
    };
    final replace = _pendingPersist.catchError((Object _) {}).then((_) async {
      beforeReplace?.call();
      await _storage.write(data);
      try {
        beforeReplace?.call();
      } catch (_) {
        await _storage.write(_dataSnapshot());
        rethrow;
      }
      final wasTiming = phase != TimerPhase.idle;
      _ticker?.cancel();
      _applyStoredData(data);
      final plansChanged = _syncPlanCompletions(appNow());
      _scheduleMidnightRefresh();
      if (wasTiming) unawaited(_platform?.cancelTimer());
      notifyListeners();
      if (plansChanged) {
        await _persist();
      } else {
        unawaited(_updateTodayPlanWidget());
      }
    });
    _pendingPersist = replace.catchError((Object _) {});
    await replace;
  }

  void _schedulePersist() {
    _dataRevision++;
    _pendingPersist = _pendingPersist.catchError((Object _) {}).then((_) async {
      await _persist();
      webDav?.markLocalChanged();
    });
    unawaited(_pendingPersist.catchError((Object _) {}));
  }

  String _newId() {
    final timestamp = appNow().microsecondsSinceEpoch;
    _lastGeneratedId = timestamp > _lastGeneratedId
        ? timestamp
        : _lastGeneratedId + 1;
    return _lastGeneratedId.toString();
  }

  void _rememberExistingIds() {
    final ids = [
      ..._categories.map((category) => category.id),
      ..._logs.map((log) => log.id),
      ..._trash.map((log) => log.id),
      ..._plans.map((plan) => plan.id),
    ];
    for (final id in ids) {
      final value = int.tryParse(id);
      if (value != null && value > _lastGeneratedId) {
        _lastGeneratedId = value;
      }
    }
  }

  void _loadDefaults() {
    _ticker?.cancel();
    _categories
      ..clear()
      ..addAll(_defaultCategories);
    _logs.clear();
    _plans.clear();
    _phase = TimerPhase.idle;
    _lastNativeActionId = 0;
    _countUp = false;
    _plannedMinutes = 25;
    _timerPresets
      ..clear()
      ..addAll(_defaultTimerPresets);
    _remainingSeconds = currentPhaseSeconds;
    _cycleCount = 4;
    _groupCount = 1;
    _intervalMinutes = 5;
    _longIntervalMinutes = 0;
    _recordIntervals = false;
    _activeTimerPresetIndex = null;
    _currentCycle = 1;
    _currentGroup = 1;
    _selectedCategoryId = _categories.first.id;
    _sessionStartedAt = null;
    _timerSessionId = null;
    _targetEndAt = null;
    _pausedAt = null;
    _pausedDuration = Duration.zero;
    _themePreference = AppThemePreference.system;
    _accentColorValue = defaultAccentColorValue;
    _useSystemAccentColor = false;
    _systemAccentColorValue = null;
    _backgroundImagePath = null;
    _floatingTimerEnabled = false;
  }

  static int _validPlannedMinutes(Object? value) {
    return value is int && value > 0 && value <= maxMinutes ? value : 25;
  }

  static int _validGoalMinutes(Object? value, int fallback, int min, int max) {
    if (value is! int || value <= 0) return fallback;
    return value.clamp(min, max).toInt();
  }

  void _parseTrash(Object? value) {
    if (value is! List || value.isEmpty) return;
    final categoryIds = _categories.map((category) => category.id).toSet();
    final knownIds = _logs.map((log) => log.id).toSet();
    for (final item in value) {
      if (item is! Map) continue;
      try {
        final log = TimeLog.fromJson(item.cast<String, Object?>());
        if (!categoryIds.contains(log.categoryId)) continue;
        if (!knownIds.add(log.id)) continue;
        _trash.add(log);
      } on Object catch (error) {
        debugPrint('Skipped invalid trashed log: $error');
      }
      if (_trash.length >= maxTrashSize) break;
    }
    _trash.sort((a, b) => b.startedAt.compareTo(a.startedAt));
  }

  static List<TimerPreset> _parseTimerPresets(Object? value) {
    if (value is! List || value.length != 3) return _defaultTimerPresets;
    final presets = <TimerPreset>[];
    for (final item in value) {
      if (item is! Map) return _defaultTimerPresets;
      final name = item['name'];
      final minutes = item['minutes'];
      if (name is! String ||
          name.trim().isEmpty ||
          name.trim().length > 8 ||
          minutes is! int ||
          minutes <= 0 ||
          minutes > maxMinutes) {
        return _defaultTimerPresets;
      }
      final cycleCount = _validCycleCount(item['cycleCount']);
      final groupCount = _validGroupCount(item['groupCount']);
      presets.add(
        TimerPreset(
          name: name.trim(),
          minutes: minutes,
          groupCount: groupCount,
          cycleCount: cycleCount,
          intervalMinutes: cycleCount == 1
              ? 0
              : _validIntervalMinutes(item['intervalMinutes']),
          longIntervalMinutes: groupCount == 1
              ? 0
              : _validLongIntervalMinutes(item['longIntervalMinutes']),
          recordIntervals: item['recordIntervals'] == true,
          countUp: item['countUp'] == true,
        ),
      );
    }
    return presets;
  }

  static const _defaultTimerPresets = [
    TimerPreset(name: '短时', minutes: 15),
    TimerPreset(name: '标准', minutes: 25),
    TimerPreset(name: '长时', minutes: 45),
  ];

  static int _validCycleCount(Object? value) {
    return value is int && value > 0 && value <= maxCycleCount ? value : 4;
  }

  static int _validGroupCount(Object? value) {
    return value is int && value > 0 && value <= maxGroupCount ? value : 1;
  }

  static int _validIntervalMinutes(Object? value) {
    return value is int && value > 0 && value <= maxIntervalMinutes ? value : 5;
  }

  static int _validLongIntervalMinutes(Object? value) {
    return value is int && value > 0 && value <= maxIntervalMinutes
        ? value
        : 15;
  }

  static TimerPhase _parseTimerPhase(Object? value) => value == 'paused'
      ? TimerPhase.running
      : TimerPhase.values.asNameMap()[value] ?? TimerPhase.idle;

  static String? _breakLogNote(TimerPhase phase) => switch (phase) {
    TimerPhase.interval => '组内休息',
    TimerPhase.longInterval => '长休息',
    _ => null,
  };

  static AppThemePreference _parseThemePreference(Object? value) =>
      AppThemePreference.values.asNameMap()[value] ?? AppThemePreference.system;

  int? get _timerTimeBaseMillis {
    if (isPaused) {
      final frozen = countUp
          ? _pausedAt!.difference(_sessionStartedAt!) - _pausedDuration
          : _targetEndAt!.difference(_pausedAt!);
      return appNow().millisecondsSinceEpoch +
          (countUp ? -1 : 1) * (frozen.isNegative ? 0 : frozen.inMilliseconds);
    }
    return countUp
        ? _sessionStartedAt?.add(_pausedDuration).millisecondsSinceEpoch
        : _targetEndAt?.millisecondsSinceEpoch;
  }

  void _showTimerNotification() {
    final category = selectedCategory;
    if (category == null || phase == TimerPhase.idle) return;
    unawaited(
      _platform?.showTimer(
        categoryName: categoryPath(category),
        iconKey: category.iconKey,
        colorValue: category.colorValue,
        remainingSeconds: remainingSeconds,
        countUp: countUp,
        elapsedSeconds: elapsedSeconds,
        paused: isPaused,
        sessionId: _timerSessionId,
        timeBaseMillis: _timerTimeBaseMillis,
        phase: phase.name,
        currentCycle: currentCycle,
        cycleCount: cycleCount,
        currentGroup: currentGroup,
        groupCount: groupCount,
        focusSeconds: plannedMinutes * 60,
        intervalSeconds: intervalMinutes * 60,
        longIntervalSeconds: longIntervalMinutes * 60,
      ),
    );
    _showFloatingTimer();
  }

  void _showFloatingTimer() {
    final category = selectedCategory;
    if (_appInForeground ||
        !floatingTimerEnabled ||
        category == null ||
        phase == TimerPhase.idle) {
      return;
    }
    unawaited(
      _platform?.showFloatingTimer(
        categoryName: switch (phase) {
          TimerPhase.interval => '休息',
          TimerPhase.longInterval => '长休息',
          _ => categoryPath(category),
        },
        iconKey: category.iconKey,
        colorValue: category.colorValue,
        remainingSeconds: remainingSeconds,
        countUp: countUp,
        elapsedSeconds: elapsedSeconds,
        paused: isPaused,
        sessionId: _timerSessionId,
        timeBaseMillis: _timerTimeBaseMillis,
      ),
    );
  }

  static const _defaultCategories = [
    FocusCategory(
      id: 'work',
      name: '工作',
      colorValue: 0xFFE85D4A,
      iconKey: 'work',
    ),
    FocusCategory(
      id: 'study',
      name: '学习',
      colorValue: 0xFF4D7CFE,
      iconKey: 'study',
    ),
    FocusCategory(
      id: 'reading',
      name: '阅读',
      colorValue: 0xFF8B5CF6,
      iconKey: 'reading',
    ),
    FocusCategory(
      id: 'exercise',
      name: '运动',
      colorValue: 0xFF19A974,
      iconKey: 'exercise',
    ),
  ];

  @override
  void dispose() {
    _disposed = true;
    _ticker?.cancel();
    _midnightRefresh?.cancel();
    _timerTicks.dispose();
    webDav?.dispose();
    super.dispose();
  }
}
