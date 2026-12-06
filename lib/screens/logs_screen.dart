import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../controllers/app_controller.dart';
import '../models/time_log.dart';
import '../services/app_platform_service.dart';
import '../services/log_csv.dart';
import '../ui/ui_helpers.dart';

class LogsScreen extends StatelessWidget {
  const LogsScreen({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final logs = [...controller.logs]
      ..sort((a, b) => b.startedAt.compareTo(a.startedAt));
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
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 16),
            sliver: SliverToBoxAdapter(
              child: PageHeader(
                title: '时间日志',
                subtitle: '每一次投入，都值得被看见。',
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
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
                      tooltip: '导出 CSV',
                      onPressed: logs.isEmpty
                          ? null
                          : () => _exportCsv(context),
                      icon: const Icon(Icons.ios_share_rounded),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (logs.isEmpty)
            const SliverPadding(
              padding: EdgeInsets.symmetric(horizontal: 20),
              sliver: SliverToBoxAdapter(
                child: EmptyStateCard(
                  icon: Icons.receipt_long_outlined,
                  title: '暂无时间记录',
                  description: '完成一次计时，或点右下角手动补记',
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 100),
              sliver: SliverList.separated(
                itemCount: logs.length,
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (context, index) {
                  final log = logs[index];
                  final category = controller.categoryById(log.categoryId);
                  if (category == null) return const SizedBox.shrink();
                  final startedAt = log.startedAt.toLocal();
                  final previous = index == 0 ? null : logs[index - 1];
                  final newDay =
                      previous == null ||
                      !DateUtils.isSameDay(
                        previous.startedAt.toLocal(),
                        startedAt,
                      );
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (newDay) ...[
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10, top: 4),
                          child: Text(
                            _dayLabel(startedAt),
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                      Card(
                        color: theme.colorScheme.surfaceContainerLowest,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(24),
                          onLongPress: () => _confirmDelete(context, log),
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                CategoryAvatar(category: category),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              controller.categoryPath(category),
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                          Text(
                                            formatMinutes(log.actualSeconds),
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w700,
                                            ),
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
                                              formatDate(startedAt),
                                              style: theme.textTheme.bodySmall
                                                  ?.copyWith(
                                                    color: theme
                                                        .colorScheme
                                                        .onSurfaceVariant,
                                                  ),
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
                      ),
                    ],
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  String _dayLabel(DateTime date) {
    final now = DateTime.now();
    final prefix = DateUtils.isSameDay(date, now)
        ? '今天 · '
        : DateUtils.isSameDay(date, now.subtract(const Duration(days: 1)))
        ? '昨天 · '
        : '';
    return '$prefix${date.year}年${date.month}月${date.day}日';
  }

  Future<void> _exportCsv(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final csv = buildLogsCsv(controller.logs, (log) {
      final category = controller.categoryById(log.categoryId);
      return category == null ? '未知分类' : controller.categoryPath(category);
    });
    final now = DateTime.now();
    final exported = await AppPlatformService().exportBackupFile(
      fileName:
          'tomatolog-${now.year}${twoDigits(now.month)}${twoDigits(now.day)}.csv',
      bytes: Uint8List.fromList(utf8.encode(csv)),
      mimeType: 'text/csv',
    );
    if (!context.mounted) return;
    messenger.showSnackBar(
      SnackBar(
        content: Text(exported ? '已导出 ${controller.logs.length} 条记录' : '导出已取消'),
      ),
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
    final minutesController = TextEditingController(text: '25');
    final noteController = TextEditingController();
    var categoryId =
        controller.selectedCategoryId ?? controller.activeCategories.first.id;

    final shouldSave = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            title: const Text('补记时间'),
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
                      if (value != null) {
                        setDialogState(() => categoryId = value);
                      }
                    },
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: minutesController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: '时长（分钟）'),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: noteController,
                    maxLength: 80,
                    decoration: const InputDecoration(labelText: '备注（可选）'),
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
                  final minutes = int.tryParse(minutesController.text);
                  if (minutes == null ||
                      minutes <= 0 ||
                      minutes > AppController.maxMinutes) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('请输入 1–1440 分钟')),
                    );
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
    );

    if (shouldSave == true) {
      controller.addManualLog(
        categoryId: categoryId,
        minutes: int.parse(minutesController.text),
        note: noteController.text,
      );
    }
    minutesController.dispose();
    noteController.dispose();
  }

  Future<void> _confirmDelete(BuildContext context, TimeLog log) async {
    final shouldDelete = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除这条记录？'),
        content: const Text('删除后无法恢复。'),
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
