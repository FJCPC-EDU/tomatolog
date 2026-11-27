import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_colorpicker/flutter_colorpicker.dart';

import '../controllers/app_controller.dart';
import '../services/webdav_sync_manager.dart';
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
    _refreshNotificationStatus();
    final webDav = widget.controller.webDav;
    if (webDav?.configured == true) {
      unawaited(webDav!.refreshRemoteState().catchError((Object _) {}));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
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

    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        children: [
          Text('主题', style: theme.textTheme.titleLarge),
          const SizedBox(height: 10),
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
          const SizedBox(height: 20),
          Text('强调色', style: theme.textTheme.titleMedium),
          const SizedBox(height: 10),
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
                    foregroundColor: Color(value).computeLuminance() > 0.4
                        ? Colors.black
                        : Colors.white,
                    shape: const CircleBorder(),
                  ),
                  icon: const SizedBox.square(dimension: 20),
                  selectedIcon: const Icon(Icons.check_rounded, size: 20),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              key: const Key('settings-accent-picker-button'),
              onPressed: _pickAccentColor,
              icon: Icon(
                Icons.colorize_rounded,
                color: Color(widget.controller.accentColorValue),
              ),
              label: const Text('自选颜色'),
            ),
          ),
          const SizedBox(height: 28),
          Text('自定义背景', style: theme.textTheme.titleLarge),
          const SizedBox(height: 10),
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
          if (defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.iOS) ...[
            const SizedBox(height: 28),
            Text('通知', style: theme.textTheme.titleLarge),
            const SizedBox(height: 10),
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
            const SizedBox(height: 28),
            Text('桌面小部件', style: theme.textTheme.titleLarge),
            const SizedBox(height: 10),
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
            const SizedBox(height: 28),
            Text('行测图推', style: theme.textTheme.titleLarge),
            const SizedBox(height: 10),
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
                    Text(
                      '用微信扫一扫，打开「行测图推」',
                      style: theme.textTheme.bodyMedium,
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (widget.controller.webDav case final webDav?) ...[
            const SizedBox(height: 28),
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
