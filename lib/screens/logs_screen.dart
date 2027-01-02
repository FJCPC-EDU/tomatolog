import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../controllers/app_controller.dart';
import '../services/app_clock.dart';
import '../models/time_log.dart';
import '../services/desktop_platform_service.dart';
import '../services/log_csv.dart';
import '../ui/ui_helpers.dart';

class LogsScreen extends StatefulWidget {
  const LogsScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<LogsScreen> createState() => _LogsScreenState();
}

class _LogsScreenState extends State<LogsScreen> {
  final _search = TextEditingController();
  DateTimeRange? _dateRange;
  AppController get controller => widget.controller;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  String _categoryName(TimeLog log) {
    final category = controller.categoryById(log.categoryId);
    return category == null ? '未知分类' : controller.categoryPath(category);
  }

  Future<void> _pickDateRange() async {
    final today = DateUtils.dateOnly(appNow().toLocal());
    var firstDay = today;
    var lastDay = today;
    final logs = controller.logs;
    if (logs.isNotEmpty) {
      final oldest = DateUtils.dateOnly(logs.last.startedAt.toLocal());
      final newest = DateUtils.dateOnly(logs.first.startedAt.toLocal());
      if (oldest.isBefore(firstDay)) firstDay = oldest;
      if (newest.isAfter(lastDay)) lastDay = newest;
    }
    final current = _dateRange;
    final range = await showDateRangePicker(
      context: context,
      firstDate: firstDay,
      lastDate: lastDay,
      currentDate: today,
      initialDateRange:
          current != null &&
              !current.start.isBefore(firstDay) &&
              !current.end.isAfter(lastDay)
          ? current
          : null,
      helpText: '筛选日志日期',
      saveText: '应用',
      confirmText: '应用',
    );
    if (!mounted || range == null) return;
    setState(() => _dateRange = range);
  }

  @override
  Widget build(BuildContext context) {
    final logs = controller.logs;
    final range = _dateRange;
    final until = range == null ? null : DateUtils.addDaysToDate(range.end, 1);
    final keyword = _search.text.trim().toLowerCase();
    final filtering = range != null || keyword.isNotEmpty;
    final categoryNames = <String, String>{};
    final visible = filtering ? <TimeLog>[] : logs;
    var totalSeconds = 0;
    final groups = <({DateTime day, List<TimeLog> logs})>[];
    for (final log in logs) {
      final started = log.startedAt.toLocal();
      if (range != null && started.isBefore(range.start)) break;
      if (until != null && !started.isBefore(until)) continue;
      if (keyword.isNotEmpty &&
          !(log.note?.toLowerCase().contains(keyword) ?? false) &&
          !categoryNames
              .putIfAbsent(
                log.categoryId,
                () => _categoryName(log).toLowerCase(),
              )
              .contains(keyword)) {
        continue;
      }
      if (filtering) {
        visible.add(log);
        totalSeconds += log.actualSeconds;
      }
      if (groups.isNotEmpty && DateUtils.isSameDay(groups.last.day, started)) {
        groups.last.logs.add(log);
      } else {
        groups.add((day: DateUtils.dateOnly(started), logs: <TimeLog>[log]));
      }
    }
    final localizations = MaterialLocalizations.of(context);
    final filterBar = Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _search,
              onChanged: (_) => setState(() {}),
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: '搜索分类或备注',
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                prefixIcon: const Icon(Icons.search_rounded, size: 20),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(20),
                  borderSide: BorderSide.none,
                ),
                filled: true,
              ),
            ),
          ),
          const SizedBox(width: 8),
          IconButton.filledTonal(
            key: const Key('logs-filter-date'),
            tooltip: '筛选日期',
            onPressed: logs.isEmpty ? null : _pickDateRange,
            icon: const Icon(Icons.date_range_rounded),
          ),
          const SizedBox(width: 8),
          IconButton.filledTonal(
            key: const Key('logs-trash'),
            tooltip: '回收站',
            onPressed: () => _showTrashSheet(context),
            icon: Badge(
              isLabelVisible: controller.trashedLogs.isNotEmpty,
              label: Text('${controller.trashedLogs.length}'),
              child: const Icon(Icons.delete_outline_rounded),
            ),
          ),
          const SizedBox(width: 8),
          IconButton.filledTonal(
            key: const Key('logs-export-csv'),
            tooltip: filtering ? '导出筛选结果 CSV' : '导出 CSV',
            onPressed: visible.isEmpty
                ? null
                : () => _exportCsv(context, visible),
            icon: const Icon(Icons.ios_share_rounded),
          ),
        ],
      ),
    );
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'add_log',
        onPressed: () => _showManualLogDialog(context),
        icon: const Icon(Icons.add_rounded),
        label: const Text('补记'),
      ),
      body: CustomScrollView(
        slivers: [
          const SliverPadding(
            padding: EdgeInsets.fromLTRB(20, 24, 20, 16),
            sliver: SliverToBoxAdapter(
              child: PageHeader(title: '时间日志', subtitle: '每一次投入，都值得被看见。'),
            ),
          ),
          SliverToBoxAdapter(child: filterBar),
          if (range != null)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              sliver: SliverToBoxAdapter(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: InputChip(
                    label: Text(
                      '${localizations.formatCompactDate(range.start)} – '
                      '${localizations.formatCompactDate(range.end)}',
                    ),
                    onPressed: _pickDateRange,
                    deleteButtonTooltipMessage: '清除日期筛选',
                    onDeleted: () => setState(() => _dateRange = null),
                  ),
                ),
              ),
            ),
          if (filtering)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${visible.length} 条 · ${groups.length} 天 · ${formatMinutes(totalSeconds)}',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                    TextButton(
                      onPressed: () => setState(() {
                        _search.clear();
                        _dateRange = null;
                      }),
                      child: const Text('清空筛选'),
                    ),
                  ],
                ),
              ),
            ),
          if (visible.isEmpty)
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              sliver: SliverToBoxAdapter(
                child: logs.isEmpty
                    ? const EmptyStateCard(
                        icon: Icons.receipt_long_outlined,
                        title: '暂无时间记录',
                        description: '完成一次计时，或点右下角手动补记',
                      )
                    : const EmptyStateCard(
                        icon: Icons.search_off_rounded,
                        title: '没有匹配的记录',
                        description: '试试更换关键词或日期范围',
                      ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 100),
              sliver: SliverList.separated(
                itemCount: groups.length,
                separatorBuilder: (_, _) => const SizedBox(height: 18),
                itemBuilder: (context, index) =>
                    _buildDayGroup(context, groups[index]),
              ),
            ),
        ],
      ),
    );
  }

  /// One day's logs share a single card, so a long list reads as a timeline
  /// instead of a stack of unrelated tiles.
  Widget _buildDayGroup(
    BuildContext context,
    ({DateTime day, List<TimeLog> logs}) group,
  ) {
    final theme = Theme.of(context);
    final dayTotal = group.logs.fold<int>(
      0,
      (sum, log) => sum + log.actualSeconds,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: 10, top: 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  _dayLabel(group.day),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '合计 ${formatMinutes(dayTotal)}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        Card(
          color: theme.colorScheme.surfaceContainerLowest,
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (var i = 0; i < group.logs.length; i++) ...[
                if (i > 0)
                  Divider(
                    height: 1,
                    thickness: 1,
                    indent: 74,
                    endIndent: 16,
                    color: theme.colorScheme.outlineVariant.withValues(
                      alpha: 0.5,
                    ),
                  ),
                _buildRow(context, group.logs[i]),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildRow(BuildContext context, TimeLog log) {
    final theme = Theme.of(context);
    final category = controller.categoryById(log.categoryId);
    final startedAt = log.startedAt.toLocal();
    final endedAt = log.endedAt.toLocal();
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Dismissible(
      key: ValueKey('log-${log.id}'),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        color: theme.colorScheme.errorContainer,
        child: Icon(
          Icons.delete_outline_rounded,
          color: theme.colorScheme.onErrorContainer,
        ),
      ),
      onDismissed: (_) {
        final messenger = ScaffoldMessenger.of(context);
        controller.deleteLog(log.id);
        messenger.showSnackBar(
          SnackBar(
            content: const Text('已移入回收站'),
            action: SnackBarAction(
              label: '撤销',
              onPressed: () => controller.restoreLog(log.id),
            ),
          ),
        );
      },
      child: InkWell(
        onLongPress: () => _confirmDelete(context, log),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              category == null
                  ? CircleAvatar(
                      backgroundColor:
                          theme.colorScheme.surfaceContainerHighest,
                      child: Icon(
                        Icons.help_outline_rounded,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    )
                  : CategoryAvatar(category: category),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            category == null
                                ? '未知分类'
                                : controller.categoryPath(category),
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                        Text(
                          formatMinutes(log.actualSeconds),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        StatusBadge(status: log.status),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '${twoDigits(startedAt.hour)}:'
                            '${twoDigits(startedAt.minute)}–'
                            '${DateUtils.isSameDay(startedAt, endedAt) ? '' : '${endedAt.year}/${endedAt.month}/${endedAt.day} '}'
                            '${twoDigits(endedAt.hour)}:'
                            '${twoDigits(endedAt.minute)}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: muted,
                          ),
                        ),
                      ],
                    ),
                    if (log.note != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        log.note!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _dayLabel(DateTime date) {
    final now = appNow();
    final prefix = DateUtils.isSameDay(date, now)
        ? '今天 · '
        : DateUtils.isSameDay(date, DateUtils.addDaysToDate(now, -1))
        ? '昨天 · '
        : '';
    return '$prefix${date.year}年${date.month}月${date.day}日';
  }

  Future<void> _exportCsv(BuildContext context, List<TimeLog> logs) async {
    final messenger = ScaffoldMessenger.of(context);
    final csv = buildLogsCsv(logs, _categoryName);
    final count = logs.length;
    final now = appNow();
    final exported = await createAppPlatformService().exportBackupFile(
      fileName:
          'tomatolog-${now.year}${twoDigits(now.month)}${twoDigits(now.day)}.csv',
      bytes: Uint8List.fromList(utf8.encode(csv)),
      mimeType: 'text/csv',
    );
    if (!context.mounted) return;
    messenger.showSnackBar(
      SnackBar(content: Text(exported ? '已导出 $count 条记录' : '导出已取消')),
    );
  }

  /// Deleted logs land here first so a mis-tap is never final.
  Future<void> _showTrashSheet(BuildContext context) {
    final theme = Theme.of(context);
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => AnimatedBuilder(
        animation: controller,
        builder: (context, _) {
          final trashed = controller.trashedLogs;
          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.7,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 12, 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '回收站（${trashed.length}）',
                            style: theme.textTheme.titleLarge,
                          ),
                        ),
                        if (trashed.isNotEmpty)
                          TextButton(
                            key: const Key('trash-clear'),
                            onPressed: () async {
                              final confirmed = await showDialog<bool>(
                                context: context,
                                builder: (dialogContext) => AlertDialog(
                                  title: const Text('清空回收站？'),
                                  content: const Text('这些记录会被永久删除，无法恢复。'),
                                  actions: [
                                    TextButton(
                                      onPressed: () =>
                                          Navigator.pop(dialogContext, false),
                                      child: const Text('取消'),
                                    ),
                                    FilledButton(
                                      onPressed: () =>
                                          Navigator.pop(dialogContext, true),
                                      child: const Text('永久删除'),
                                    ),
                                  ],
                                ),
                              );
                              if (confirmed == true) controller.clearTrash();
                            },
                            child: const Text('清空'),
                          ),
                      ],
                    ),
                  ),
                  if (trashed.isEmpty)
                    const Padding(
                      padding: EdgeInsets.fromLTRB(20, 8, 20, 28),
                      child: Text('回收站是空的。删除的记录会先放到这里。'),
                    )
                  else
                    Flexible(
                      child: ListView.separated(
                        shrinkWrap: true,
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                        itemCount: trashed.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, index) {
                          final log = trashed[index];
                          final category = controller.categoryById(
                            log.categoryId,
                          );
                          return Card(
                            key: ValueKey('trash-${log.id}'),
                            color: theme.colorScheme.surfaceContainerLowest,
                            child: ListTile(
                              leading: category == null
                                  ? const Icon(Icons.help_outline_rounded)
                                  : CategoryAvatar(category: category),
                              title: Text(
                                category == null
                                    ? '未知分类'
                                    : controller.categoryPath(category),
                              ),
                              subtitle: Text(
                                '${formatDate(log.startedAt.toLocal())} · '
                                '${formatMinutes(log.actualSeconds)}',
                              ),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    tooltip: '恢复',
                                    onPressed: () {
                                      controller.restoreLog(log.id);
                                      ScaffoldMessenger.of(
                                        context,
                                      ).showSnackBar(
                                        const SnackBar(content: Text('已恢复')),
                                      );
                                    },
                                    icon: const Icon(Icons.restore_rounded),
                                  ),
                                  IconButton(
                                    tooltip: '永久删除',
                                    onPressed: () =>
                                        controller.purgeTrashedLog(log.id),
                                    icon: const Icon(
                                      Icons.delete_forever_rounded,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _showManualLogDialog(BuildContext context) async {
    final activeCategories = controller.activeCategories;
    if (activeCategories.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('先创建一个分类，再来补记时间')));
      return;
    }
    final minutesController = TextEditingController(text: '25');
    final noteController = TextEditingController();
    final formKey = GlobalKey<FormState>();
    var categoryId = controller.selectedCategoryId ?? activeCategories.first.id;
    var endedAt = appNow().toLocal();
    String? error;

    final shouldSave = await showDialog<bool>(
      context: context,
      builder: (context) => ControllerOwner(
        controllers: [minutesController, noteController],
        child: StatefulBuilder(
          builder: (context, setDialogState) {
            final localizations = MaterialLocalizations.of(context);
            final minutes = int.tryParse(minutesController.text.trim());
            final startedAt =
                minutes != null &&
                    minutes > 0 &&
                    minutes <= AppController.maxMinutes
                ? endedAt.subtract(Duration(minutes: minutes))
                : null;
            return AlertDialog(
              title: const Text('补记时间'),
              content: SingleChildScrollView(
                child: Form(
                  key: formKey,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      DropdownButtonFormField<String>(
                        initialValue: categoryId,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: '分类'),
                        items: activeCategories
                            .map(
                              (category) => DropdownMenuItem(
                                value: category.id,
                                child: Text(
                                  controller.categoryPath(category),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: (value) {
                          if (value != null) {
                            setDialogState(() {
                              categoryId = value;
                              error = null;
                            });
                          }
                        },
                      ),
                      const SizedBox(height: 14),
                      TextFormField(
                        key: const Key('manual-log-minutes'),
                        controller: minutesController,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: '时长（分钟）'),
                        onChanged: (_) => setDialogState(() {}),
                        validator: (value) {
                          final minutes = int.tryParse(value?.trim() ?? '');
                          return minutes == null ||
                                  minutes <= 0 ||
                                  minutes > AppController.maxMinutes
                              ? '请输入 1–1440 分钟'
                              : null;
                        },
                      ),
                      ListTile(
                        key: const Key('manual-log-date'),
                        contentPadding: EdgeInsets.zero,
                        title: const Text('结束日期'),
                        subtitle: Text(
                          localizations.formatCompactDate(endedAt),
                        ),
                        trailing: const Icon(Icons.calendar_today_rounded),
                        onTap: () async {
                          final now = appNow().toLocal();
                          final date = await showDatePicker(
                            context: context,
                            initialDate: endedAt.isAfter(now) ? now : endedAt,
                            firstDate: DateTime(1970),
                            lastDate: now,
                            currentDate: now,
                            helpText: '选择结束日期',
                          );
                          if (!context.mounted || date == null) return;
                          setDialogState(() {
                            endedAt = DateTime(
                              date.year,
                              date.month,
                              date.day,
                              endedAt.hour,
                              endedAt.minute,
                            );
                            error = null;
                          });
                        },
                      ),
                      ListTile(
                        key: const Key('manual-log-time'),
                        contentPadding: EdgeInsets.zero,
                        title: const Text('结束时间'),
                        subtitle: Text(
                          '${twoDigits(endedAt.hour)}:${twoDigits(endedAt.minute)}',
                        ),
                        trailing: const Icon(Icons.schedule_rounded),
                        onTap: () async {
                          final time = await showTimePicker(
                            context: context,
                            initialTime: TimeOfDay.fromDateTime(endedAt),
                            helpText: '选择结束时间',
                          );
                          if (!context.mounted || time == null) return;
                          setDialogState(() {
                            endedAt = DateTime(
                              endedAt.year,
                              endedAt.month,
                              endedAt.day,
                              time.hour,
                              time.minute,
                            );
                            error = null;
                          });
                        },
                      ),
                      if (startedAt != null)
                        Text(
                          '记录时段：${localizations.formatCompactDate(startedAt)} '
                          '${twoDigits(startedAt.hour)}:${twoDigits(startedAt.minute)} – '
                          '${localizations.formatCompactDate(endedAt)} '
                          '${twoDigits(endedAt.hour)}:${twoDigits(endedAt.minute)}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      const SizedBox(height: 14),
                      TextField(
                        controller: noteController,
                        maxLength: 80,
                        decoration: const InputDecoration(labelText: '备注（可选）'),
                      ),
                      if (error != null)
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            error!,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: () {
                    if (!formKey.currentState!.validate()) return;
                    if (endedAt.isAfter(appNow())) {
                      setDialogState(() => error = '结束时间不能晚于当前时间');
                      return;
                    }
                    if (!controller.addManualLog(
                      categoryId: categoryId,
                      minutes: int.parse(minutesController.text.trim()),
                      note: noteController.text,
                      endedAt: endedAt,
                    )) {
                      setDialogState(() => error = '分类已归档或删除，请取消后重新选择');
                      return;
                    }
                    Navigator.pop(context, true);
                  },
                  child: const Text('保存'),
                ),
              ],
            );
          },
        ),
      ),
    );

    if (shouldSave == true && context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已补记，可在对应日期查看记录')));
    }
  }

  Future<void> _confirmDelete(BuildContext context, TimeLog log) async {
    final shouldDelete = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除这条记录？'),
        content: const Text('此记录会移入回收站，可在回收站恢复。'),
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
    if (shouldDelete == true) controller.deleteLog(log.id);
  }
}
