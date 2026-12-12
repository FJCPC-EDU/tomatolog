import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_colorpicker/flutter_colorpicker.dart';

import '../controllers/app_controller.dart';
import '../services/webdav_sync_manager.dart';
import '../services/platform_capabilities.dart';
import '../services/desktop_platform_service.dart';
import '../ui/ui_helpers.dart';
import '../widgets/webdav_settings_section.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen>
    with WidgetsBindingObserver {
  Map<String, bool> _notificationStatus = const {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.controller.addListener(_handleControllerChange);
    _refreshNotificationStatus();
    final webDav = widget.controller.webDav;
    if (webDav?.configured == true) {
      unawaited(webDav!.refreshRemoteState().catchError((Object _) {}));
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_handleControllerChange);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _handleControllerChange() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshNotificationStatus();
  }

  Future<void> _refreshNotificationStatus() async {
    final status = await widget.controller.notificationStatus();
    if (mounted) setState(() => _notificationStatus = status);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final backgroundPath = widget.controller.backgroundImagePath;
    final batteryUnrestricted =
        _notificationStatus['batteryUnrestricted'] == true;
    // Older installs keep a low importance channel whose banner / lock screen
    // toggles are off; the app normalises the channel defaults on launch, so a
    // false here means the user (or the ROM) turned them off afterwards.
    final channelStateKnown = _notificationStatus.containsKey('channelHigh');
    final lockScreenReady =
        _notificationStatus['channelHigh'] == true &&
        _notificationStatus['lockscreenVisible'] == true;
    final miui = _notificationStatus['miui'] == true;

    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        children: [
          const _SectionHeader(
            icon: Icons.palette_outlined,
            title: '外观',
            subtitle: '主题模式和强调色。',
          ),
          SegmentedButton<AppThemePreference>(
            expandedInsets: EdgeInsets.zero,
            segments: const [
              ButtonSegment(
                value: AppThemePreference.system,
                label: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text('跟随系统', maxLines: 1, softWrap: false),
                ),
              ),
              ButtonSegment(
                value: AppThemePreference.light,
                label: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text('浅色', maxLines: 1, softWrap: false),
                ),
              ),
              ButtonSegment(
                value: AppThemePreference.dark,
                label: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text('纯黑', maxLines: 1, softWrap: false),
                ),
              ),
            ],
            selected: {widget.controller.themePreference},
            showSelectedIcon: false,
            onSelectionChanged: (value) {
              widget.controller.setThemePreference(value.first);
              setState(() {});
            },
          ),
          const SizedBox(height: 12),
          Card(
            color: theme.colorScheme.surfaceContainerLowest,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SwitchListTile(
                    key: const Key('settings-system-accent-switch'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('使用系统主题色'),
                    value: widget.controller.useSystemAccentColor,
                    onChanged: (value) async {
                      await widget.controller.setUseSystemAccentColor(value);
                      if (mounted) setState(() {});
                    },
                  ),
                  Padding(
                    padding: const EdgeInsets.only(left: 4, bottom: 10),
                    child: Text(
                      '强调色',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final (value, name) in const [
                        (AppController.defaultAccentColorValue, '番茄红'),
                        (0xFFF59E0B, '橙色'),
                        (0xFF19A974, '绿色'),
                        (0xFF138DAB, '青色'),
                        (0xFF4D7CFE, '蓝色'),
                        (0xFF8B5CF6, '紫色'),
                      ])
                        IconButton.filled(
                          key: Key('settings-accent-$value'),
                          tooltip: name,
                          isSelected:
                              !widget.controller.useSystemAccentColor &&
                              widget.controller.accentColorValue == value,
                          onPressed: () {
                            widget.controller.setAccentColor(value);
                            setState(() {});
                          },
                          style: IconButton.styleFrom(
                            backgroundColor: Color(value),
                            foregroundColor:
                                Color(value).computeLuminance() > 0.4
                                ? Colors.black
                                : Colors.white,
                            shape: const CircleBorder(),
                          ),
                          icon: const SizedBox.square(dimension: 20),
                          selectedIcon: const Icon(
                            Icons.check_rounded,
                            size: 20,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    key: const Key('settings-accent-picker-button'),
                    onPressed: _pickAccentColor,
                    icon: Icon(
                      Icons.colorize_rounded,
                      color: Color(widget.controller.accentColorValue),
                    ),
                    label: const Text('自选颜色'),
                  ),
                ],
              ),
            ),
          ),
          const _SectionHeader(
            icon: Icons.timelapse_rounded,
            title: '专注',
            subtitle: '定一个可达的每日和每周目标。',
          ),
          Card(
            color: theme.colorScheme.surfaceContainerLowest,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Row(
                    children: [
                      const Expanded(child: Text('每日目标')),
                      Text(
                        '${widget.controller.dailyGoalMinutes} 分钟',
                        style: TextStyle(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Slider(
                  key: const Key('settings-daily-goal'),
                  min: 15,
                  max: 480,
                  divisions: 31,
                  value: widget.controller.dailyGoalMinutes
                      .clamp(15, 480)
                      .toDouble(),
                  label: '${widget.controller.dailyGoalMinutes} 分钟',
                  onChanged: (value) =>
                      widget.controller.setDailyGoalMinutes(value.round()),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                  child: Row(
                    children: [
                      const Expanded(child: Text('每周目标')),
                      Text(
                        formatMinutes(widget.controller.weeklyGoalMinutes * 60),
                        style: TextStyle(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Slider(
                  key: const Key('settings-weekly-goal'),
                  min: 60,
                  max: 3360,
                  divisions: 55,
                  value: widget.controller.weeklyGoalMinutes
                      .clamp(60, 3360)
                      .toDouble(),
                  label: formatMinutes(
                    widget.controller.weeklyGoalMinutes * 60,
                  ),
                  onChanged: (value) =>
                      widget.controller.setWeeklyGoalMinutes(value.round()),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  key: const Key('settings-goal-reminder'),
                  title: const Text('周目标达成提醒'),
                  subtitle: const Text('每周最多提醒一次，达成或到周日才推送。'),
                  value: widget.controller.goalReminderEnabled,
                  onChanged: widget.controller.setGoalReminderEnabled,
                ),
              ],
            ),
          ),
          const _SectionHeader(
            icon: Icons.wallpaper_outlined,
            title: '背景',
            subtitle: '选一张图片作为整个 App 的底图。',
          ),
          if (backgroundPath != null)
            ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: Image.file(
                File(backgroundPath),
                height: 150,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: () async {
                    await widget.controller.chooseBackgroundImage();
                    if (mounted) setState(() {});
                  },
                  icon: const Icon(Icons.image_outlined),
                  label: Text(backgroundPath == null ? '选择图片' : '更换图片'),
                ),
              ),
              if (backgroundPath != null) ...[
                const SizedBox(width: 10),
                IconButton.filledTonal(
                  tooltip: '移除背景',
                  onPressed: () {
                    widget.controller.clearBackgroundImage();
                    setState(() {});
                  },
                  icon: const Icon(Icons.delete_outline_rounded),
                ),
              ],
            ],
          ),
          if (PlatformCapabilities.current.desktop ||
              defaultTargetPlatform == TargetPlatform.iOS)
            Card(
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.devices),
                    title: const Text('平台能力'),
                    subtitle: Text(PlatformCapabilities.current.explanation),
                  ),
                  if (PlatformCapabilities.current.desktop)
                    ListTile(
                      title: const Text('测试桌面声音与通知'),
                      trailing: const Icon(Icons.notifications_active_outlined),
                      onTap: () => DesktopPlatformService()
                          .showCompletionNotificationTest(),
                    ),
                ],
              ),
            ),
          if (defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.iOS) ...[
            const _SectionHeader(
              icon: Icons.notifications_active_outlined,
              title: '通知',
              subtitle: '授权后计时结束才能可靠地叫醒你。',
            ),
            Card(
              color: theme.colorScheme.surfaceContainerLowest,
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.notifications_active_outlined),
                    title: const Text('通知权限'),
                    subtitle: Text(
                      defaultTargetPlatform == TargetPlatform.iOS
                          ? '前往系统设置开启横幅、声音和标记'
                          : '前往通知开启实况通知以及横幅、声音和震动',
                    ),
                    trailing: const Icon(Icons.open_in_new_rounded),
                    onTap: widget.controller.openCompletionNotificationSettings,
                  ),
                  if (defaultTargetPlatform == TargetPlatform.android) ...[
                    if (channelStateKnown) ...[
                      const Divider(height: 1),
                      ListTile(
                        key: const Key('settings-lockscreen-banner'),
                        leading: const Icon(Icons.phonelink_lock_outlined),
                        title: const Text('锁屏与横幅'),
                        subtitle: Text(
                          lockScreenReady
                              ? '系统已允许提醒出现在锁屏和横幅上'
                              : '系统关掉了横幅或锁屏显示，点这里去打开',
                          style: TextStyle(
                            color: lockScreenReady
                                ? theme.colorScheme.onSurfaceVariant
                                : theme.colorScheme.error,
                          ),
                        ),
                        trailing: Text(
                          lockScreenReady ? '已开启' : '去开启',
                          style: TextStyle(
                            color: lockScreenReady
                                ? theme.colorScheme.onSurfaceVariant
                                : theme.colorScheme.error,
                          ),
                        ),
                        onTap: () async {
                          await widget.controller
                              .openCompletionNotificationSettings();
                          await _refreshNotificationStatus();
                        },
                      ),
                    ],
                    if (miui) ...[
                      const Divider(height: 1),
                      ListTile(
                        key: const Key('settings-notification-sound-note'),
                        leading: const Icon(Icons.music_note_outlined),
                        title: const Text('提醒音'),
                        subtitle: const Text(
                          '小米系统不提供自定义通知音，声音跟随系统「通知音」设置；'
                          '可以用下面的测试确认。',
                        ),
                      ),
                    ],
                    const Divider(height: 1),
                    ListTile(
                      key: const Key('settings-notification-test'),
                      leading: const Icon(Icons.campaign_outlined),
                      title: const Text('试一下提醒'),
                      subtitle: const Text('发一条测试通知，检查声音、震动和横幅'),
                      trailing: const Icon(Icons.play_arrow_rounded),
                      onTap: widget.controller.showCompletionNotificationTest,
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.battery_saver_outlined),
                      title: const Text('忽略电池优化'),
                      subtitle: Text(
                        batteryUnrestricted
                            ? '系统已允许计时器忽略电池优化'
                            : '减少锁屏后被系统中断的可能',
                      ),
                      trailing: Text(batteryUnrestricted ? '已忽略' : '去设置'),
                      onTap: () async {
                        await widget.controller
                            .requestBatteryOptimizationExemption();
                        await _refreshNotificationStatus();
                      },
                    ),
                  ],
                ],
              ),
            ),
          ],
          if (defaultTargetPlatform == TargetPlatform.android) ...[
            const _SectionHeader(
              icon: Icons.widgets_outlined,
              title: '桌面小部件',
              subtitle: '把今日计划放到桌面上，点一下就开始计时。',
            ),
            Card(
              color: theme.colorScheme.surfaceContainerLowest,
              child: ListTile(
                leading: const Icon(Icons.widgets_outlined),
                title: const Text('添加桌面小部件'),
                subtitle: const Text('查看今日计划，点击计划即可配置计时'),
                trailing: const Icon(Icons.add_rounded),
                onTap: widget.controller.requestPinTodayPlanWidget,
              ),
            ),
          ],
          if (defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.iOS) ...[
            const _SectionHeader(
              icon: Icons.qr_code_2_rounded,
              title: '行测图推',
              subtitle: '微信扫一扫，打开另一个小工具。',
            ),
            Card(
              color: theme.colorScheme.surfaceContainerLowest,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Column(
                  children: [
                    Semantics(
                      label: '行测图推小程序码',
                      child: Image.asset(
                        'assets/mini_program_qr.jpg',
                        width: 240,
                        height: 240,
                        fit: BoxFit.contain,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text('用微信扫一扫，打开「行测图推」', style: theme.textTheme.bodyMedium),
                  ],
                ),
              ),
            ),
          ],
          if (widget.controller.webDav case final webDav?) ...[
            const _SectionHeader(
              icon: Icons.cloud_sync_outlined,
              title: '同步与备份',
              subtitle: '把数据存到自己的 WebDAV，换机不丢。',
            ),
            AnimatedBuilder(
              animation: webDav,
              builder: (context, _) => WebDavSettingsSection(
                serverUrl: webDav.serverUrl,
                username: webDav.username,
                hasSavedPassword: webDav.hasSavedPassword,
                autoSyncEnabled: webDav.syncPreferences.enabled,
                remoteDataUpdatedAt: webDav.remoteDataUpdatedAt,
                lastSyncAt: webDav.syncPreferences.lastSyncedAt,
                autoBackupEnabled: webDav.backupPreferences.enabled,
                backupFrequency: webDav.backupPreferences.frequency,
                lastBackupAt: webDav.backupPreferences.lastBackupAt,
                archives: webDav.backups,
                onSaveConnection: (draft) async {
                  await webDav.saveConnection(
                    url: draft.serverUrl,
                    user: draft.username,
                    password: draft.password,
                  );
                  try {
                    await webDav.refreshRemoteState();
                  } on Object {
                    // Keep the configuration so the user can fix access later.
                  }
                },
                onTestConnection: (draft) => webDav.testConnection(
                  url: draft.serverUrl,
                  user: draft.username,
                  password: draft.password,
                ),
                onSyncNow: () => _syncWebDav(webDav),
                onAutoSyncChanged: webDav.setAutoSync,
                onBackupNow: webDav.createBackup,
                onExportLocalBackup: webDav.exportLocalBackup,
                onAutoBackupChanged: webDav.setAutoBackup,
                onBackupFrequencyChanged: webDav.setBackupFrequency,
                onRestoreArchive: webDav.restoreBackup,
                onDeleteArchive: webDav.deleteBackup,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _pickAccentColor() async {
    var hsv = HSVColor.fromColor(
      Color(widget.controller.accentColorValue),
    ).withAlpha(1);
    final color = await showDialog<int>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setPickerState) => AlertDialog(
          key: const Key('settings-accent-picker-dialog'),
          title: const Text('自选强调色'),
          content: SizedBox.square(
            dimension: 230,
            child: Stack(
              alignment: Alignment.center,
              children: [
                SizedBox.square(
                  dimension: 230,
                  child: ColorPickerHueRing(
                    hsv,
                    (value) => setPickerState(() => hsv = value.withAlpha(1)),
                    strokeWidth: 20,
                  ),
                ),
                SizedBox.square(
                  dimension: 112,
                  child: ColorPickerArea(
                    hsv,
                    (value) => setPickerState(() => hsv = value.withAlpha(1)),
                    PaletteType.hsv,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, hsv.toColor().toARGB32()),
              child: const Text('使用此颜色'),
            ),
          ],
        ),
      ),
    );
    if (color == null || !mounted) return;
    widget.controller.setAccentColor(color);
    setState(() {});
  }

  Future<bool> _syncWebDav(WebDavSyncManager webDav) async {
    try {
      await webDav.syncNow();
      return true;
    } on WebDavInitialSyncRequired {
      if (!mounted) return false;
      final mode = await showDialog<InitialSyncMode>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('云端已有同步数据'),
          content: const Text('这是当前服务器的首次同步，请选择如何处理本机和云端数据。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () =>
                  Navigator.pop(context, InitialSyncMode.useRemote),
              child: const Text('使用云端'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, InitialSyncMode.useLocal),
              child: const Text('使用本机'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, InitialSyncMode.merge),
              child: const Text('合并数据'),
            ),
          ],
        ),
      );
      if (mode == null) return false;
      await webDav.syncNow(initialMode: mode);
      return true;
    }
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.icon,
    required this.title,
    this.subtitle,
  });

  final IconData icon;
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 26, 2, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: theme.colorScheme.primary.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(icon, size: 18, color: theme.colorScheme.primary),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (subtitle != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      subtitle!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
