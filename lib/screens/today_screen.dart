import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../controllers/app_controller.dart';
import '../services/app_clock.dart';
import '../models/daily_plan.dart';
import '../models/focus_category.dart';
import '../ui/ui_helpers.dart';
import 'settings_screen.dart';

class TodayScreen extends StatelessWidget {
  const TodayScreen({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final now = appNow();
    final (:logCount, :secondsByCategory, :focusSecondsByCategory) =
        dailyFocusTotals(controller.logs, now);
    final todayPlans = controller.plans
        .where((plan) => plan.occursOn(now))
        .toList();
    final total = secondsByCategory.values.fold(0, (sum, value) => sum + value);
    final focusTotal = focusSecondsByCategory.values.fold(
      0,
      (sum, value) => sum + value,
    );
    final goalProgress = (focusTotal / (controller.dailyGoalMinutes * 60))
        .clamp(0.0, 1.0);
    final completedPlans = todayPlans
        .where((plan) => plan.isCompletedOn(now))
        .length;
    final usedCategories = controller.categories
        .where((category) => secondsByCategory.containsKey(category.id))
        .toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
      children: [
        PageHeader(
          title: '今天',
          subtitle: '${now.month}月${now.day}日，把时间花在重要的事上。',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton.filledTonal(
                tooltip: '添加每日计划',
                onPressed: () => showPlanDialog(context, controller, now),
                icon: const Icon(Icons.add_task_rounded),
              ),
              const SizedBox(width: 8),
              IconButton.filledTonal(
                tooltip: '设置',
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => SettingsScreen(controller: controller),
                  ),
                ),
                icon: const Icon(Icons.settings_outlined),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [theme.colorScheme.primary, const Color(0xFFFF8A65)],
            ),
            borderRadius: BorderRadius.circular(28),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '今日专注',
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: Colors.white.withValues(alpha: 0.88),
                          ),
                        ),
                        const SizedBox(height: 8),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: AlignmentDirectional.centerStart,
                          child: Text(
                            formatMinutes(focusTotal),
                            key: const Key('today-focus-total'),
                            style: theme.textTheme.displaySmall?.copyWith(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '日目标 ${formatMinutes(controller.dailyGoalMinutes * 60)}',
                          key: const Key('today-goal-label'),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: Colors.white.withValues(alpha: 0.85),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  _GoalRing(
                    progress: goalProgress,
                    label: goalProgress >= 1
                        ? '已达成'
                        : '${(goalProgress * 100).round()}%',
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: _HeroStat(value: '$logCount', label: '条记录'),
                  ),
                  Container(
                    width: 1,
                    height: 32,
                    color: Colors.white.withValues(alpha: 0.3),
                  ),
                  Expanded(
                    child: _HeroStat(
                      value: '$completedPlans/${todayPlans.length}',
                      label: '项计划',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        Row(
          children: [
            Expanded(child: Text('今日计划', style: theme.textTheme.titleLarge)),
            if (todayPlans.isNotEmpty)
              Text(
                '已完成 $completedPlans/${todayPlans.length}',
                style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
              ),
          ],
        ),
        const SizedBox(height: 10),
        if (todayPlans.isEmpty)
          const EmptyStateCard(
            icon: Icons.event_note_rounded,
            title: '还没有计划',
            description: '点击右上角添加每日循环计划',
          )
        else
          ...todayPlans.map(
            (plan) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: PlanTile(
                plan: plan,
                controller: controller,
                date: now,
                focusSeconds: focusSecondsByCategory[plan.categoryId] ?? 0,
              ),
            ),
          ),
        const SizedBox(height: 16),
        Text('分类用时', style: theme.textTheme.titleLarge),
        const SizedBox(height: 10),
        if (usedCategories.isEmpty)
          const EmptyStateCard(
            icon: Icons.hourglass_empty_rounded,
            title: '今天还没有时间记录',
            description: '完成一次计时后，这里会显示各分类的用时',
          )
        else
          Card(
            color: theme.colorScheme.surfaceContainerLowest,
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final (index, category) in usedCategories.indexed) ...[
                  if (index > 0)
                    Divider(
                      height: 1,
                      thickness: 1,
                      indent: 78,
                      endIndent: 16,
                      color: theme.colorScheme.outlineVariant.withValues(
                        alpha: 0.5,
                      ),
                    ),
                  _UsageRow(
                    category: category,
                    path: controller.categoryPath(category),
                    seconds: secondsByCategory[category.id]!,
                    total: total,
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

class _UsageRow extends StatelessWidget {
  const _UsageRow({
    required this.category,
    required this.path,
    required this.seconds,
    required this.total,
  });

  final FocusCategory category;
  final String path;
  final int seconds;
  final int total;

  @override
  Widget build(BuildContext context) {
    final color = Color(category.colorValue);
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          CategoryAvatar(category: category),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: Text(path)),
                    Text(
                      formatMinutes(seconds),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                LinearProgressIndicator(
                  value: total == 0 ? 0 : seconds / total,
                  minHeight: 7,
                  color: color,
                  backgroundColor: color.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class PlanTile extends StatelessWidget {
  const PlanTile({
    super.key,
    required this.plan,
    required this.controller,
    required this.date,
    required this.focusSeconds,
  });

  final DailyPlan plan;
  final AppController controller;
  final DateTime date;
  final int focusSeconds;

  @override
  Widget build(BuildContext context) {
    final category = controller.categoryById(plan.categoryId);
    if (category == null) return const SizedBox.shrink();
    final completed = plan.isCompletedOn(date);
    final progressLabel =
        '已专注 ${formatMinutes(focusSeconds)} / 目标 ${plan.plannedMinutes} 分钟';
    final timerUnavailable = !DateUtils.isSameDay(date, appNow())
        ? '仅支持今日计划计时'
        : completed
        ? '今日已完成'
        : category.isArchived
        ? '分类已归档'
        : controller.phase != TimerPhase.idle
        ? '计时进行中'
        : null;
    return Card(
      color: Theme.of(context).colorScheme.surfaceContainerLowest,
      child: Column(
        children: [
          ListTile(
            onTap: () => controller.setPlanCompleted(plan.id, date, !completed),
            leading: CategoryAvatar(category: category, size: 38),
            title: Text(
              controller.categoryPath(category),
              style: TextStyle(
                decoration: completed ? TextDecoration.lineThrough : null,
              ),
            ),
            subtitle: Text('每日 ${plan.plannedMinutes} 分钟'),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Checkbox(
                  value: completed,
                  onChanged: (value) => controller.setPlanCompleted(
                    plan.id,
                    date,
                    value ?? false,
                  ),
                ),
                IconButton(
                  tooltip: '删除计划',
                  onPressed: () => _confirmDelete(context),
                  icon: const Icon(Icons.delete_outline_rounded),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 8, 12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        progressLabel,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 6),
                      LinearProgressIndicator(
                        key: ValueKey('plan-progress-${plan.id}'),
                        value: (focusSeconds / (plan.plannedMinutes * 60))
                            .clamp(0.0, 1.0),
                        semanticsLabel: '计划专注进度，$progressLabel',
                        borderRadius: BorderRadius.circular(8),
                        color: Color(category.colorValue),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  key: ValueKey('plan-timer-${plan.id}'),
                  tooltip: timerUnavailable ?? '按计划计时',
                  onPressed: timerUnavailable == null
                      ? () => controller.openPlanTimer(plan.id)
                      : null,
                  icon: const Icon(Icons.play_arrow_rounded),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context) async {
    final shouldDelete = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除这项循环计划？'),
        content: const Text('整个日期范围内的计划和完成记录都会被删除。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (shouldDelete == true) controller.deletePlan(plan.id);
  }
}

class _GoalRing extends StatelessWidget {
  const _GoalRing({required this.progress, required this.label});

  final double progress;
  final String label;

  @override
  Widget build(BuildContext context) {
    final value = progress.isFinite ? progress.clamp(0.0, 1.0) : 0.0;
    return SizedBox.square(
      dimension: 78,
      child: Stack(
        alignment: Alignment.center,
        children: [
          SizedBox.square(
            dimension: 78,
            child: CircularProgressIndicator(
              key: const Key('today-goal-ring'),
              value: value,
              strokeWidth: 7,
              strokeCap: StrokeCap.round,
              color: Colors.white,
              backgroundColor: Colors.white.withValues(alpha: 0.28),
            ),
          ),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w700,
              fontSize: 14,
            ),
          ),
        ],
      ),
    );
  }
}

class _HeroStat extends StatelessWidget {
  const _HeroStat({required this.value, required this.label});

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 22,
            fontWeight: FontWeight.w700,
            height: 1.1,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: TextStyle(color: Colors.white.withValues(alpha: 0.85)),
        ),
      ],
    );
  }
}

Future<void> showPlanDialog(
  BuildContext context,
  AppController controller,
  DateTime initialDate,
) async {
  final activeCategories = controller.activeCategories;
  if (activeCategories.isEmpty) {
    // Nothing to plan against; without a category the dialog cannot be saved.
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('先创建一个分类，再来添加计划')));
    return;
  }
  var startDate = DateTime(
    initialDate.year,
    initialDate.month,
    initialDate.day,
  );
  final lastDate = lastCalendarDate();
  final defaultEndDate = DateTime(
    startDate.year,
    startDate.month,
    startDate.day + 29,
  );
  var endDate = defaultEndDate.isAfter(lastDate) ? lastDate : defaultEndDate;
  final minutesController = TextEditingController(text: '25');
  var categoryId = controller.selectedCategoryId ?? activeCategories.first.id;

  final shouldSave = await showDialog<bool>(
    context: context,
    builder: (context) => ControllerOwner(
      controllers: [minutesController],
      child: StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('添加每日循环计划'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: categoryId,
                  decoration: const InputDecoration(labelText: '分类'),
                  items: controller.activeCategories
                      .map(
                        (category) => DropdownMenuItem(
                          value: category.id,
                          child: Text(controller.categoryPath(category)),
                        ),
                      )
                      .toList(),
                  onChanged: (value) {
                    if (value != null) setState(() => categoryId = value);
                  },
                ),
                const SizedBox(height: 8),
                _DateTile(
                  label: '开始日期',
                  date: startDate,
                  onTap: () async {
                    final selected = await _pickDate(context, startDate);
                    if (selected == null || !context.mounted) return;
                    setState(() {
                      startDate = selected;
                      if (endDate.isBefore(startDate)) endDate = startDate;
                    });
                  },
                ),
                _DateTile(
                  label: '结束日期',
                  date: endDate,
                  onTap: () async {
                    final selected = await _pickDate(context, endDate);
                    if (selected != null && context.mounted) {
                      setState(() => endDate = selected);
                    }
                  },
                ),
                TextField(
                  controller: minutesController,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(
                    labelText: '每日目标',
                    suffixText: '分钟',
                  ),
                ),
                const SizedBox(height: 12),
                const Align(
                  alignment: Alignment.centerLeft,
                  child: Text('计划会在所选日期范围内每天出现。'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                final invalidDates = endDate.isBefore(startDate);
                final minutes = int.tryParse(minutesController.text);
                if (invalidDates ||
                    minutes == null ||
                    minutes <= 0 ||
                    minutes > AppController.maxMinutes) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        invalidDates ? '结束日期需与开始日期相同或更晚' : '请输入 1–1440 分钟的每日目标',
                      ),
                    ),
                  );
                  return;
                }
                Navigator.pop(context, true);
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    ),
  );

  if (shouldSave == true) {
    final minutes = int.parse(minutesController.text);
    controller.addPlan(
      startDate: startDate,
      endDate: endDate,
      categoryId: categoryId,
      plannedMinutes: minutes,
    );
  }
}

class _DateTile extends StatelessWidget {
  const _DateTile({
    required this.label,
    required this.date,
    required this.onTap,
  });

  final String label;
  final DateTime date;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(label),
      subtitle: Text('${date.year}-${date.month}-${date.day}'),
      trailing: const Icon(Icons.calendar_month_rounded),
      onTap: onTap,
    );
  }
}

Future<DateTime?> _pickDate(BuildContext context, DateTime initialDate) {
  return showDatePicker(
    context: context,
    initialDate: initialDate,
    firstDate: DateTime(2020),
    lastDate: lastCalendarDate(),
  );
}
