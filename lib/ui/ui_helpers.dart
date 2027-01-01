import 'package:flutter/material.dart';

import '../services/app_clock.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../models/focus_category.dart';
import '../models/time_log.dart';

IconData categoryIcon(String key) {
  return switch (key) {
    'study' => Icons.school_rounded,
    'reading' => Icons.auto_stories_rounded,
    'exercise' => Icons.directions_run_rounded,
    'creative' => Icons.palette_rounded,
    'life' => Icons.home_rounded,
    'code' => Icons.code_rounded,
    'meeting' => Icons.groups_rounded,
    'music' => Icons.music_note_rounded,
    'travel' => Icons.flight_rounded,
    'finance' => Icons.account_balance_wallet_rounded,
    'health' => Icons.favorite_rounded,
    'food' => Icons.restaurant_rounded,
    'chores' => Icons.cleaning_services_rounded,
    'mindfulness' => Icons.self_improvement_rounded,
    'social' => Icons.forum_rounded,
    'project' => Icons.rocket_launch_rounded,
    'idea' => Icons.lightbulb_rounded,
    _ => Icons.work_rounded,
  };
}

bool isIconifyIcon(String key) => key.contains(':');

String iconifySvgUrl(String key) {
  final parts = key.split(':');
  return 'https://api.iconify.design/${parts.first}/${parts.last}.svg';
}

Widget categoryIconWidget(String key, {required Color color, double? size}) {
  if (!isIconifyIcon(key)) {
    return Icon(categoryIcon(key), color: color, size: size);
  }
  return SvgPicture.network(
    iconifySvgUrl(key),
    width: size,
    height: size,
    colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
    placeholderBuilder: (_) =>
        Icon(Icons.hourglass_empty_rounded, color: color, size: size),
    errorBuilder: (_, _, _) =>
        Icon(Icons.broken_image_outlined, color: color, size: size),
  );
}

double categoryIndent(int depth) => 18.0 * depth.clamp(0, 3);

({
  int logCount,
  Map<String, int> secondsByCategory,
  Map<String, int> focusSecondsByCategory,
})
dailyFocusTotals(Iterable<TimeLog> logs, DateTime date) {
  var logCount = 0;
  final secondsByCategory = <String, int>{};
  final focusSecondsByCategory = <String, int>{};
  for (final log in logs) {
    final seconds = log.secondsOnDay(date);
    if (seconds <= 0) continue;
    logCount++;
    secondsByCategory.update(
      log.categoryId,
      (total) => total + seconds,
      ifAbsent: () => seconds,
    );
    if (log.kind == LogKind.focus) {
      focusSecondsByCategory.update(
        log.categoryId,
        (total) => total + seconds,
        ifAbsent: () => seconds,
      );
    }
  }
  return (
    logCount: logCount,
    secondsByCategory: secondsByCategory,
    focusSecondsByCategory: focusSecondsByCategory,
  );
}

DateTime lastCalendarDate() => DateTime(appNow().year + 5, 12, 31);

String twoDigits(int value) => value.toString().padLeft(2, '0');

String formatClock(int seconds) {
  final minutes = seconds ~/ 60;
  return '${twoDigits(minutes)}:${twoDigits(seconds % 60)}';
}

String formatMinutes(int seconds) {
  if (seconds < 60) return '$seconds 秒';
  final hours = seconds ~/ 3600;
  final minutes = (seconds % 3600) ~/ 60;
  if (hours == 0) return '$minutes 分钟';
  return minutes == 0 ? '$hours 小时' : '$hours 小时 $minutes 分钟';
}

String formatDate(DateTime date) =>
    '${date.month}月${date.day}日  ${twoDigits(date.hour)}:${twoDigits(date.minute)}';

String logStatusLabel(LogStatus status) => switch (status) {
  LogStatus.completed => '已完成',
  LogStatus.interrupted => '已中断',
  LogStatus.manuallyAdded => '手动补记',
};

class CategoryAvatar extends StatelessWidget {
  const CategoryAvatar({super.key, required this.category, this.size = 44});

  final FocusCategory category;
  final double size;

  @override
  Widget build(BuildContext context) {
    final color = Color(category.colorValue);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(size * 0.32),
      ),
      child: Center(
        child: categoryIconWidget(
          category.iconKey,
          color: color,
          size: size * 0.5,
        ),
      ),
    );
  }
}

/// 五个标签页共用的页头：一行标题（右侧可放操作）+ 一句说明。
class PageHeader extends StatelessWidget {
  const PageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            ?trailing,
          ],
        ),
        if (subtitle case final subtitle?) ...[
          const SizedBox(height: 4),
          Text(
            subtitle,
            style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
      ],
    );
  }
}

/// 列表为空时的占位卡片：图标 + 一句话（可再带一句补充说明）。
class EmptyStateCard extends StatelessWidget {
  const EmptyStateCard({
    super.key,
    required this.icon,
    required this.title,
    this.description,
  });

  final IconData icon;
  final String title;
  final String? description;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      color: theme.colorScheme.surfaceContainerLowest,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 36, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(height: 10),
            Text(
              title,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleSmall,
            ),
            if (description case final description?) ...[
              const SizedBox(height: 4),
              Text(
                description,
                textAlign: TextAlign.center,
                style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 记录状态的小色块：已完成 / 已中断 / 手动补记一眼可分。
class StatusBadge extends StatelessWidget {
  const StatusBadge({super.key, required this.status});

  final LogStatus status;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (background, foreground) = switch (status) {
      LogStatus.completed => (
        scheme.tertiaryContainer,
        scheme.onTertiaryContainer,
      ),
      LogStatus.interrupted => (scheme.errorContainer, scheme.onErrorContainer),
      LogStatus.manuallyAdded => (
        scheme.secondaryContainer,
        scheme.onSecondaryContainer,
      ),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        logStatusLabel(status),
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: foreground,
        ),
      ),
    );
  }
}

/// Owns [controllers] for a dialog: they are disposed only once the dialog
/// subtree is gone, so a route that is still animating out never touches a
/// disposed controller.
class ControllerOwner extends StatefulWidget {
  const ControllerOwner({
    super.key,
    required this.controllers,
    required this.child,
  });

  final List<TextEditingController> controllers;
  final Widget child;

  @override
  State<ControllerOwner> createState() => _ControllerOwnerState();
}

class _ControllerOwnerState extends State<ControllerOwner> {
  @override
  void dispose() {
    for (final controller in widget.controllers) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
