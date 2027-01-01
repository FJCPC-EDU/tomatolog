import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../controllers/app_controller.dart';
import '../services/app_clock.dart';
import '../models/daily_plan.dart';
import '../models/time_log.dart';
import '../ui/ui_helpers.dart';
import 'today_screen.dart';

enum _StatsPeriod { day, week, month }

class InsightsScreen extends StatefulWidget {
  const InsightsScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<InsightsScreen> createState() => _InsightsScreenState();
}

class _InsightsScreenState extends State<InsightsScreen> {
  DateTime _selectedDate = DateUtils.dateOnly(appNow());
  late DateTime _displayedMonth = DateTime(
    _selectedDate.year,
    _selectedDate.month,
  );
  final DateTime _firstDate = DateTime(2020);
  final DateTime _lastDate = lastCalendarDate();
  _StatsPeriod _period = _StatsPeriod.day;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final range = _dateRange(_selectedDate, _period);
    final monthEnd = DateTime(_displayedMonth.year, _displayedMonth.month + 1);
    final rangeSeconds = <String, int>{};
    final monthSeconds = <DateTime, Map<String, int>>{};
    final planFocusSeconds = <String, int>{};
    var logCount = 0;
    for (final log in widget.controller.logs) {
      if (log.kind == LogKind.focus) {
        final seconds = log.secondsOnDay(_selectedDate);
        if (seconds > 0) {
          _addLogSeconds(planFocusSeconds, log, seconds: seconds);
        }
      }
      final inRange = log.secondsInRange(range.$1, range.$2);
      if (inRange > 0) {
        logCount++;
        _addLogSeconds(rangeSeconds, log, seconds: inRange);
      }
      for (final day in log.spannedDays) {
        if (day.isBefore(_displayedMonth) || !day.isBefore(monthEnd)) continue;
        final share = log.secondsOnDay(day);
        if (share <= 0) continue;
        _addLogSeconds(monthSeconds[day] ??= {}, log, seconds: share);
      }
    }
    final selectedPlans = widget.controller.plans
        .where((plan) => plan.occursOn(_selectedDate))
        .toList();
    final planStats = _planOccurrenceStats(widget.controller, range);
    final categorySeconds = _sortedCategorySeconds(rangeSeconds);
    final total = categorySeconds.fold(0, (sum, entry) => sum + entry.seconds);
    final slices = _slices(categorySeconds);
    final dailySeconds = monthSeconds.map(
      (date, seconds) => MapEntry(date, _sortedCategorySeconds(seconds)),
    );

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
      children: [
        const PageHeader(title: '日历与统计', subtitle: '查看计划完成情况和专注时间。'),
        const SizedBox(height: 16),
        _buildCalendar(context, dailySeconds),
        const SizedBox(height: 20),
        Row(
          children: [
            Expanded(
              child: Text(
                '${_chineseDate(_selectedDate)}计划',
                style: theme.textTheme.titleLarge,
              ),
            ),
            IconButton.filledTonal(
              tooltip: '添加计划',
              onPressed: () =>
                  showPlanDialog(context, widget.controller, _selectedDate),
              icon: const Icon(Icons.add_rounded),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (selectedPlans.isEmpty)
          const EmptyStateCard(
            icon: Icons.event_note_rounded,
            title: '当天没有计划',
            description: '点右上角为这一天添加循环计划',
          )
        else
          ...selectedPlans.map(
            (plan) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: PlanTile(
                plan: plan,
                controller: widget.controller,
                date: _selectedDate,
                focusSeconds: planFocusSeconds[plan.categoryId] ?? 0,
              ),
            ),
          ),
        const SizedBox(height: 24),
        Text('专注统计', style: theme.textTheme.titleLarge),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: SegmentedButton<_StatsPeriod>(
            segments: const [
              ButtonSegment(value: _StatsPeriod.day, label: Text('日')),
              ButtonSegment(value: _StatsPeriod.week, label: Text('周')),
              ButtonSegment(value: _StatsPeriod.month, label: Text('月')),
            ],
            selected: {_period},
            showSelectedIcon: false,
            onSelectionChanged: (value) =>
                setState(() => _period = value.first),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          color: theme.colorScheme.primaryContainer,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _rangeLabel(range),
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: theme.colorScheme.onPrimaryContainer,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  formatMinutes(total),
                  style: theme.textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: theme.colorScheme.onPrimaryContainer,
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: _SummaryStat(value: '$logCount', label: '条记录'),
                    ),
                    Container(
                      width: 1,
                      height: 32,
                      color: theme.colorScheme.onPrimaryContainer.withValues(
                        alpha: 0.2,
                      ),
                    ),
                    Expanded(
                      child: _SummaryStat(
                        value: '${planStats.completed}/${planStats.total}',
                        label: '项计划完成',
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
        _WeekCompare(controller: widget.controller),
        const SizedBox(height: 20),
        _FocusHeatmap(logs: widget.controller.logs),
        const SizedBox(height: 20),
        Text('分类统计', style: theme.textTheme.titleLarge),
        const SizedBox(height: 10),
        if (categorySeconds.isEmpty)
          const EmptyStateCard(
            icon: Icons.hourglass_empty_rounded,
            title: '这个周期还没有专注记录',
            description: '换一个日期或周期看看',
          )
        else ...[
          Semantics(
            label: '分类专注时间占比环形图，${_percentageLabel(categorySeconds)}',
            child: Center(
              child: SizedBox.square(
                dimension: 180,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    // A soft track under the donut makes a single-slice ring read as
                    // a chart instead of a plain coloured circle.
                    Container(
                      width: 180,
                      height: 180,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: theme.colorScheme.onSurface.withValues(
                            alpha: 0.06,
                          ),
                          width: 180 * 0.16,
                        ),
                      ),
                    ),
                    CustomPaint(
                      key: const Key('insights-category-ring'),
                      size: const Size.square(180),
                      painter: _DonutChartPainter(slices),
                    ),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('总计', style: theme.textTheme.labelLarge),
                        Text(
                          formatMinutes(total),
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          ...categorySeconds.map((entry) {
            final category = widget.controller.categoryById(entry.categoryId);
            final color = _categoryColor(entry.categoryId);
            final percentage = entry.seconds * 100 / total;
            return Card(
              color: theme.colorScheme.surfaceContainerLowest,
              child: ListTile(
                key: ValueKey('insights-category-${entry.categoryId}'),
                leading: category == null
                    ? CircleAvatar(
                        backgroundColor: color.withValues(alpha: 0.14),
                        child: Icon(Icons.help_outline_rounded, color: color),
                      )
                    : CategoryAvatar(category: category),
                title: Text(_categoryLabel(entry.categoryId)),
                subtitle: LinearProgressIndicator(
                  value: entry.seconds / total,
                  color: color,
                ),
                trailing: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '${percentage.toStringAsFixed(1)}%',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      formatMinutes(entry.seconds),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }),
        ],
      ],
    );
  }

  Widget _buildCalendar(
    BuildContext context,
    Map<DateTime, List<({String categoryId, int seconds})>> dailySeconds,
  ) {
    final theme = Theme.of(context);
    final previous = DateTime(_displayedMonth.year, _displayedMonth.month - 1);
    final next = DateTime(_displayedMonth.year, _displayedMonth.month + 1);
    final offset = _displayedMonth.weekday - DateTime.monday;
    final days = DateUtils.getDaysInMonth(
      _displayedMonth.year,
      _displayedMonth.month,
    );
    const weekdays = ['一', '二', '三', '四', '五', '六', '日'];

    return Card(
      key: const Key('insights-calendar'),
      color: theme.colorScheme.surfaceContainerLowest,
      child: LayoutBuilder(
        builder: (context, constraints) => Padding(
          padding: const EdgeInsets.all(8),
          child: Column(
            children: [
              Row(
                children: [
                  IconButton(
                    tooltip: '上一月',
                    constraints: const BoxConstraints.tightFor(
                      width: 48,
                      height: 48,
                    ),
                    onPressed: previous.isBefore(_firstDate)
                        ? null
                        : () => setState(() => _displayedMonth = previous),
                    icon: const Icon(Icons.chevron_left_rounded),
                  ),
                  Expanded(
                    child: Tooltip(
                      message: '选择年月与日期',
                      child: TextButton(
                        key: const Key('insights-month-picker'),
                        style: TextButton.styleFrom(
                          minimumSize: const Size(48, 48),
                        ),
                        onPressed: _pickCalendarDate,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                '${_displayedMonth.year}年${_displayedMonth.month}月',
                              ),
                            ),
                            const Icon(Icons.arrow_drop_down_rounded, size: 20),
                          ],
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '下一月',
                    constraints: const BoxConstraints.tightFor(
                      width: 48,
                      height: 48,
                    ),
                    onPressed: next.isAfter(_lastDate)
                        ? null
                        : () => setState(() => _displayedMonth = next),
                    icon: const Icon(Icons.chevron_right_rounded),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    onPressed: () => _selectDate(appNow()),
                    child: const Text('今天'),
                  ),
                ],
              ),
              Table(
                children: [
                  TableRow(
                    children: weekdays
                        .map(
                          (day) => Semantics(
                            label: '星期$day',
                            excludeSemantics: true,
                            child: SizedBox(
                              height: 32,
                              child: Center(child: Text(day)),
                            ),
                          ),
                        )
                        .toList(),
                  ),
                  for (var row = 0; row < (offset + days + 6) ~/ 7; row++)
                    TableRow(
                      children: List.generate(7, (column) {
                        final day = row * 7 + column - offset + 1;
                        if (day < 1 || day > days) {
                          return const SizedBox(height: 48);
                        }
                        final date = DateTime(
                          _displayedMonth.year,
                          _displayedMonth.month,
                          day,
                        );
                        return _buildCalendarDay(
                          date,
                          dailySeconds[date] ?? const [],
                          math.min(40.0, (constraints.maxWidth - 16) / 7),
                        );
                      }),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCalendarDay(
    DateTime date,
    List<({String categoryId, int seconds})> seconds,
    double diameter,
  ) {
    final theme = Theme.of(context);
    final selected = DateUtils.isSameDay(date, _selectedDate);
    final today = DateUtils.isSameDay(date, appNow());
    final dayKey = DailyPlan.dayKey(date);
    return Semantics(
      key: ValueKey('insights-day-$dayKey'),
      label:
          '${_chineseDate(date)}${today ? '，今天' : ''}，'
          '${seconds.isEmpty ? '无用时记录' : _percentageLabel(seconds)}',
      button: true,
      selected: selected,
      onTap: () => _selectDate(date),
      child: ExcludeSemantics(
        child: InkWell(
          borderRadius: BorderRadius.circular(24),
          onTap: () => _selectDate(date),
          child: SizedBox(
            height: 48,
            child: Center(
              child: SizedBox.square(
                dimension: diameter,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    if (seconds.isNotEmpty)
                      CustomPaint(
                        key: ValueKey('insights-ring-$dayKey'),
                        size: Size.square(diameter),
                        painter: _DonutChartPainter(_slices(seconds)),
                      )
                    else
                      // A faint track keeps empty days reading as the same
                      // shape as days with data, instead of blank gaps.
                      Container(
                        width: diameter,
                        height: diameter,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: theme.colorScheme.onSurface.withValues(
                              alpha: 0.07,
                            ),
                            width: diameter * 0.16,
                          ),
                        ),
                      ),
                    Container(
                      width: diameter * 0.65,
                      height: diameter * 0.65,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: selected ? theme.colorScheme.primary : null,
                        border: today
                            ? Border.all(color: theme.colorScheme.primary)
                            : null,
                      ),
                      child: FittedBox(
                        child: Text(
                          '${date.day}',
                          style: TextStyle(
                            color: selected
                                ? theme.colorScheme.onPrimary
                                : null,
                            fontWeight: selected || today
                                ? FontWeight.w700
                                : null,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _selectDate(DateTime date) => setState(() {
    _selectedDate = DateUtils.dateOnly(date);
    _displayedMonth = DateTime(date.year, date.month);
  });

  Future<void> _pickCalendarDate() async {
    final date = await showDatePicker(
      context: context,
      initialDate: DateTime(
        _displayedMonth.year,
        _displayedMonth.month,
        math.min(
          _selectedDate.day,
          DateUtils.getDaysInMonth(_displayedMonth.year, _displayedMonth.month),
        ),
      ),
      firstDate: _firstDate,
      lastDate: _lastDate,
      locale: const Locale('zh', 'CN'),
      initialDatePickerMode: DatePickerMode.year,
      helpText: '选择年月与日期',
    );
    if (mounted && date != null) _selectDate(date);
  }

  Color _categoryColor(String id) =>
      Color(widget.controller.categoryById(id)?.colorValue ?? 0xFF757575);

  String _categoryLabel(String id) {
    final category = widget.controller.categoryById(id);
    return category == null
        ? '未知分类（$id）'
        : widget.controller.categoryPath(category);
  }

  List<({int seconds, Color color})> _slices(
    List<({String categoryId, int seconds})> entries,
  ) => entries
      .map(
        (entry) =>
            (seconds: entry.seconds, color: _categoryColor(entry.categoryId)),
      )
      .toList();

  String _percentageLabel(List<({String categoryId, int seconds})> entries) {
    final total = entries.fold(0, (sum, entry) => sum + entry.seconds);
    return entries
        .map(
          (entry) =>
              '${_categoryLabel(entry.categoryId)}占比百分之'
              '${(entry.seconds * 100 / total).toStringAsFixed(1)}',
        )
        .join('，');
  }
}

@visibleForTesting
Map<DateTime, List<({String categoryId, int seconds})>>
insightsDailyCategorySeconds(Iterable<TimeLog> logs) {
  final days = <DateTime, Map<String, int>>{};
  for (final log in logs) {
    for (final day in log.spannedDays) {
      _addLogSeconds(days[day] ??= {}, log, seconds: log.secondsOnDay(day));
    }
  }
  return days.map(
    (date, seconds) => MapEntry(date, _sortedCategorySeconds(seconds)),
  );
}

/// Adds [log] to [values]; [seconds] defaults to the whole session, so a
/// session split across midnight contributes only the day's share when given.
void _addLogSeconds(Map<String, int> values, TimeLog log, {int? seconds}) {
  final value = seconds ?? log.actualSeconds;
  if (value <= 0) return;
  values[log.categoryId] = (values[log.categoryId] ?? 0) + value;
}

List<({String categoryId, int seconds})> _sortedCategorySeconds(
  Map<String, int> seconds,
) {
  return [
    for (final entry in seconds.entries)
      if (entry.value > 0) (categoryId: entry.key, seconds: entry.value),
  ]..sort((a, b) {
    final order = b.seconds.compareTo(a.seconds);
    return order == 0 ? a.categoryId.compareTo(b.categoryId) : order;
  });
}

String _chineseDate(DateTime date) => '${date.year}年${date.month}月${date.day}日';

class _WeekCompare extends StatelessWidget {
  const _WeekCompare({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final thisWeek = controller.weekFocusSeconds;
    final lastWeek = controller.lastWeekFocusSeconds;
    final peak = math.max(thisWeek, lastWeek);
    final ratio = lastWeek == 0 ? null : (thisWeek - lastWeek) / lastWeek;
    final deltaLabel = ratio == null
        ? (thisWeek == 0 ? '—' : '新增')
        : '${ratio >= 0 ? '+' : '−'}${(ratio.abs() * 100).round()}%';
    final deltaColor = ratio == null
        ? theme.colorScheme.onSurfaceVariant
        : (ratio >= 0 ? theme.colorScheme.primary : theme.colorScheme.error);
    final goal = controller.weeklyGoalMinutes * 60;

    return Card(
      key: const Key('insights-week-compare'),
      color: theme.colorScheme.surfaceContainerLowest,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text('本周 vs 上周', style: theme.textTheme.titleMedium),
                ),
                Text(
                  deltaLabel,
                  key: const Key('insights-week-delta'),
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: deltaColor,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            _WeekBar(
              label: '本周',
              seconds: thisWeek,
              peak: peak,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(height: 10),
            _WeekBar(
              label: '上周',
              seconds: lastWeek,
              peak: peak,
              color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.45),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Icon(
                  Icons.local_fire_department_rounded,
                  size: 16,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    '连续专注 ${controller.currentStreakDays} 天',
                    key: const Key('insights-streak'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    '周目标 ${(controller.weeklyGoalProgress * 100).round()}%',
                    key: const Key('insights-week-goal'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
            if (goal > 0) ...[
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: controller.weeklyGoalProgress.clamp(0.0, 1.0),
                  minHeight: 6,
                  backgroundColor: theme.colorScheme.surfaceContainerHighest,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _WeekBar extends StatelessWidget {
  const _WeekBar({
    required this.label,
    required this.seconds,
    required this.peak,
    required this.color,
  });

  final String label;
  final int seconds;
  final int peak;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fraction = peak == 0 ? 0.0 : (seconds / peak).clamp(0.0, 1.0);
    return Row(
      children: [
        SizedBox(
          width: 40,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall,
          ),
        ),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: Stack(
              children: [
                Container(
                  height: 10,
                  color: theme.colorScheme.surfaceContainerHighest,
                ),
                FractionallySizedBox(
                  widthFactor: fraction == 0 ? 0.02 : fraction,
                  child: Container(height: 10, color: color),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 10),
        SizedBox(
          width: 92,
          child: Text(
            formatMinutes(seconds),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.right,
            style: theme.textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}

class _FocusHeatmap extends StatelessWidget {
  const _FocusHeatmap({required this.logs});

  final List<TimeLog> logs;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final seconds = List.generate(7, (_) => List.filled(24, 0));
    for (final log in logs) {
      final from = log.startedAt.toLocal();
      final to = log.endedAt.toLocal();
      var cursor = from;
      while (cursor.isBefore(to)) {
        final hour = DateTime(
          cursor.year,
          cursor.month,
          cursor.day,
          cursor.hour,
        );
        final nextHour = DateTime(
          cursor.year,
          cursor.month,
          cursor.day,
          cursor.hour + 1,
        );
        final share = log.secondsInRange(hour, nextHour);
        seconds[hour.weekday - 1][hour.hour] += share;
        cursor = nextHour;
      }
    }
    final peak = seconds.fold<int>(0, (max, row) => row.fold(max, math.max));
    final total = seconds.fold<int>(
      0,
      (sum, row) => row.fold(sum, (a, b) => a + b),
    );

    return Card(
      key: const Key('insights-heatmap'),
      color: theme.colorScheme.surfaceContainerLowest,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('时段热力图', style: theme.textTheme.titleMedium),
            const SizedBox(height: 2),
            Text(
              total == 0 ? '还没有记录' : '颜色越深，那一小时专注越多',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            for (var day = 0; day < 7; day++) ...[
              Row(
                children: [
                  SizedBox(
                    width: 18,
                    child: Text(
                      '一二三四五六日'[day],
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  for (var hour = 0; hour < 24; hour++)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.all(1),
                        child: Container(
                          height: 14,
                          decoration: BoxDecoration(
                            color: _cellColor(theme, seconds[day][hour], peak),
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
            Row(
              children: [
                const SizedBox(width: 18),
                // One label per six columns: a single column is only ~13px
                // wide, so a label inside one wraps into stacked digits.
                for (var hour = 0; hour < 24; hour += 6)
                  Expanded(
                    child: Text(
                      '$hour时',
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.clip,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Text(
                  '少',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 6),
                for (var step = 0; step <= 4; step++)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 1),
                    child: Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: _cellColor(theme, step, 4),
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                  ),
                const SizedBox(width: 6),
                Text(
                  '多',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            if (peak > 0) ...[
              const SizedBox(height: 10),
              Text(
                _peakLabel(seconds, peak),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Color _cellColor(ThemeData theme, int value, int peak) {
    if (value == 0 || peak == 0) {
      return theme.colorScheme.onSurface.withValues(alpha: 0.05);
    }
    final ratio = value / peak;
    return Color.lerp(
      theme.colorScheme.primary.withValues(alpha: 0.18),
      theme.colorScheme.primary,
      ratio,
    )!;
  }

  String _peakLabel(List<List<int>> seconds, int peak) {
    for (var day = 0; day < 7; day++) {
      for (var hour = 0; hour < 24; hour++) {
        if (seconds[day][hour] == peak) {
          return '最专注的时段：周${'一二三四五六日'[day]} '
              '${twoDigits(hour)}:00–${twoDigits(hour)}:59，'
              '共 ${formatMinutes(peak)}';
        }
      }
    }
    return '';
  }
}

class _SummaryStat extends StatelessWidget {
  const _SummaryStat({required this.value, required this.label});

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w700,
            color: theme.colorScheme.onPrimaryContainer,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: TextStyle(color: theme.colorScheme.onPrimaryContainer),
        ),
      ],
    );
  }
}

({int total, int completed}) _planOccurrenceStats(
  AppController controller,
  (DateTime, DateTime) range,
) {
  var total = 0;
  var completed = 0;
  for (final plan in controller.plans) {
    final start = plan.startDate.isAfter(range.$1) ? plan.startDate : range.$1;
    final last = DateTime(range.$2.year, range.$2.month, range.$2.day - 1);
    final end = plan.endDate.isBefore(last) ? plan.endDate : last;
    if (start.isAfter(end)) continue;
    total +=
        DateTime.utc(
          end.year,
          end.month,
          end.day,
        ).difference(DateTime.utc(start.year, start.month, start.day)).inDays +
        1;
    if (plan.completedDates.isEmpty) continue;
    for (
      var date = start;
      !date.isAfter(end);
      date = DateTime(date.year, date.month, date.day + 1)
    ) {
      if (plan.isCompletedOn(date)) completed++;
    }
  }
  return (total: total, completed: completed);
}

class _DonutChartPainter extends CustomPainter {
  const _DonutChartPainter(this.slices);

  final List<({int seconds, Color color})> slices;

  @override
  void paint(Canvas canvas, Size size) {
    final total = slices.fold<int>(0, (sum, slice) => sum + slice.seconds);
    if (total == 0) return;
    final strokeWidth = size.shortestSide * 0.16;
    final rect = Offset.zero & size;
    final arcRect = rect.deflate(strokeWidth / 2);
    final gap = slices.length > 1 ? 0.025 : 0.0;
    var start = -math.pi / 2;
    for (final slice in slices) {
      final sweep = slice.seconds / total * math.pi * 2;
      canvas.drawArc(
        arcRect,
        start + gap / 2,
        math.max(0, sweep - gap),
        false,
        Paint()
          ..color = slice.color
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth
          ..strokeCap = StrokeCap.round,
      );
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(_DonutChartPainter oldDelegate) =>
      !listEquals(slices, oldDelegate.slices);
}

(DateTime, DateTime) _dateRange(DateTime date, _StatsPeriod period) {
  final day = DateTime(date.year, date.month, date.day);
  final start = switch (period) {
    _StatsPeriod.day => day,
    _StatsPeriod.week => DateTime(
      day.year,
      day.month,
      day.day - day.weekday + 1,
    ),
    _StatsPeriod.month => DateTime(day.year, day.month),
  };
  final end = switch (period) {
    _StatsPeriod.day => DateTime(day.year, day.month, day.day + 1),
    _StatsPeriod.week => DateTime(start.year, start.month, start.day + 7),
    _StatsPeriod.month => DateTime(day.year, day.month + 1),
  };
  return (start, end);
}

String _rangeLabel((DateTime, DateTime) range) {
  final end = DateTime(range.$2.year, range.$2.month, range.$2.day - 1);
  if (DateUtils.isSameDay(range.$1, end)) return _chineseDate(range.$1);
  return '${_chineseDate(range.$1)} – ${_chineseDate(end)}';
}
