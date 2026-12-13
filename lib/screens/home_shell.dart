import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../controllers/app_controller.dart';
import '../widgets/landscape_timer_mode.dart';
import '../widgets/desktop_workspace.dart';
import '../services/desktop_ui_scale.dart';
import '../services/platform_capabilities.dart';
import 'categories_screen.dart';
import 'insights_screen.dart';
import 'logs_screen.dart';
import 'timer_screen.dart';
import 'today_screen.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.controller});

  final AppController controller;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  int _index = 2;
  bool _showNotificationGuide = false;
  bool _showNotificationSetupGuide = false;
  bool _showBatteryOptimizationGuide = false;
  bool _requestingNotificationPermission = false;
  bool _notificationGranted = false;
  bool _testNotificationOnResume = false;
  late int _widgetTimerNavigationRevision;

  @override
  void initState() {
    super.initState();
    _widgetTimerNavigationRevision =
        widget.controller.widgetTimerNavigationRevision;
    widget.controller.addListener(_handleWidgetTimerNavigation);
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final state = WidgetsBinding.instance.lifecycleState;
      widget.controller.setAppInForeground(
        state == null || state == AppLifecycleState.resumed,
      );
      _refreshNotificationStatus(requestOnFirstOpen: true);
    });
  }

  @override
  void dispose() {
    widget.controller.removeListener(_handleWidgetTimerNavigation);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _handleWidgetTimerNavigation() {
    final revision = widget.controller.widgetTimerNavigationRevision;
    if (revision == _widgetTimerNavigationRevision) return;
    _widgetTimerNavigationRevision = revision;
    Navigator.of(context).popUntil((route) => route.isFirst);
    setState(() => _index = 2);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      widget.controller.setAppInForeground(true);
      _handleAppResumed();
    } else {
      widget.controller.setAppInForeground(false);
    }
  }

  Future<void> _handleAppResumed() async {
    await _refreshNotificationStatus();
    if (!_testNotificationOnResume || !_notificationGranted) return;
    _testNotificationOnResume = false;
    await widget.controller.showCompletionNotificationTest();
  }

  Future<void> _refreshNotificationStatus({
    bool requestOnFirstOpen = false,
  }) async {
    if (defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.iOS) {
      return;
    }
    final status = await widget.controller.notificationStatus();
    if (!mounted) return;
    // An empty response means the native bridge is unavailable (for example,
    // a widget test), not that the user denied notification access.
    if (status.isEmpty) return;
    final granted = status['granted'] == true;
    setState(() {
      _notificationGranted = granted;
      _showNotificationGuide = !granted;
      _showNotificationSetupGuide =
          granted && status['setupGuideShown'] != true;
      _showBatteryOptimizationGuide =
          granted &&
          status['setupGuideShown'] == true &&
          status['batteryUnrestricted'] != true &&
          status['batteryGuideShown'] != true;
    });
    if (requestOnFirstOpen && !granted && status['requested'] != true) {
      await _requestNotificationPermission();
    }
  }

  Future<void> _requestNotificationPermission() async {
    if (_requestingNotificationPermission) return;
    _requestingNotificationPermission = true;
    try {
      await widget.controller.requestNotificationPermission();
      await _refreshNotificationStatus();
    } finally {
      _requestingNotificationPermission = false;
    }
  }

  Future<void> _dismissNotificationSetupGuide() async {
    await widget.controller.markNotificationSetupGuideShown();
    await _refreshNotificationStatus();
  }

  Future<void> _openNotificationSetup() async {
    await widget.controller.markNotificationSetupGuideShown();
    if (!mounted) return;
    setState(() {
      _showNotificationSetupGuide = false;
      _testNotificationOnResume = true;
    });
    await widget.controller.openCompletionNotificationSettings();
  }

  Future<void> _dismissBatteryOptimizationGuide() async {
    await widget.controller.markBatteryOptimizationGuideShown();
    if (mounted) setState(() => _showBatteryOptimizationGuide = false);
  }

  Future<void> _openBatteryOptimizationSetup() async {
    await widget.controller.markBatteryOptimizationGuideShown();
    if (!mounted) return;
    setState(() => _showBatteryOptimizationGuide = false);
    await widget.controller.requestBatteryOptimizationExemption();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final backgroundPath = widget.controller.backgroundImagePath;
        final content = PopScope(
          canPop:
              !_showNotificationGuide &&
              !_showNotificationSetupGuide &&
              !_showBatteryOptimizationGuide,
          child: Stack(
            children: [
              Scaffold(
                backgroundColor: Colors.transparent,
                body: Stack(
                  fit: StackFit.expand,
                  children: [
                    ColoredBox(
                      color: Theme.of(context).scaffoldBackgroundColor,
                    ),
                    if (backgroundPath != null)
                      Image.file(
                        File(backgroundPath),
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => const SizedBox.shrink(),
                      ),
                    if (backgroundPath != null)
                      ColoredBox(
                        color: Theme.of(context).colorScheme.surface.withValues(
                          alpha: Theme.of(context).brightness == Brightness.dark
                              ? 0.72
                              : 0.82,
                        ),
                      ),
                    SafeArea(
                      bottom: false,
                      child: IndexedStack(
                        index: _index,
                        children: [
                          TodayScreen(controller: widget.controller),
                          LogsScreen(controller: widget.controller),
                          TimerScreen(controller: widget.controller),
                          InsightsScreen(controller: widget.controller),
                          CategoriesScreen(controller: widget.controller),
                        ],
                      ),
                    ),
                  ],
                ),
                bottomNavigationBar:
                    PlatformCapabilities.current.desktop &&
                        DesktopUiViewport.windowSizeOf(context).width >= 900
                    ? null
                    : NavigationBar(
                        selectedIndex: _index,
                        onDestinationSelected: (index) =>
                            setState(() => _index = index),
                        destinations: const [
                          NavigationDestination(
                            icon: Icon(Icons.today_outlined),
                            selectedIcon: Icon(Icons.today_rounded),
                            label: '今天',
                          ),
                          NavigationDestination(
                            icon: Icon(Icons.receipt_long_outlined),
                            selectedIcon: Icon(Icons.receipt_long_rounded),
                            label: '日志',
                          ),
                          NavigationDestination(
                            icon: Icon(Icons.timer_outlined),
                            selectedIcon: Icon(Icons.timer_rounded),
                            label: '计时',
                          ),
                          NavigationDestination(
                            icon: Icon(Icons.insights_outlined),
                            selectedIcon: Icon(Icons.insights_rounded),
                            label: '统计',
                          ),
                          NavigationDestination(
                            icon: Icon(Icons.category_outlined),
                            selectedIcon: Icon(Icons.category_rounded),
                            label: '分类',
                          ),
                        ],
                      ),
              ),
              if (_showNotificationGuide)
                Positioned.fill(
                  child: Material(
                    color: Colors.black54,
                    child: SafeArea(
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Card(
                            key: const Key('notification-permission-guide'),
                            color: Theme.of(
                              context,
                            ).colorScheme.secondaryContainer,
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: _requestNotificationPermission,
                              child: Padding(
                                padding: const EdgeInsets.all(24),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.notifications_active_rounded,
                                      size: 40,
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.onSecondaryContainer,
                                    ),
                                    const SizedBox(height: 16),
                                    Text(
                                      '开启通知提醒',
                                      style: Theme.of(
                                        context,
                                      ).textTheme.titleLarge,
                                    ),
                                    const SizedBox(height: 8),
                                    const Text(
                                      '允许通知、声音与震动，确保计时完成时及时提醒',
                                      textAlign: TextAlign.center,
                                    ),
                                    const SizedBox(height: 16),
                                    FilledButton.icon(
                                      onPressed: _requestNotificationPermission,
                                      icon: const Icon(Icons.settings_rounded),
                                      label: const Text('去开启'),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              if (_showNotificationSetupGuide)
                _SettingsGuide(
                  cardKey: const Key('notification-setup-guide'),
                  icon: Icons.notifications_active_rounded,
                  title: '检查铃声、震动和横幅',
                  message:
                      '部分手机（如 ColorOS、小米）允许通知后，仍会关掉「锁屏」和「横幅」，'
                      '需要在系统通知设置里手动打开，提醒才叫得醒你。',
                  actionLabel: '去检查',
                  actionIcon: Icons.settings_rounded,
                  onDismiss: _dismissNotificationSetupGuide,
                  onAction: _openNotificationSetup,
                ),
              if (_showBatteryOptimizationGuide)
                _SettingsGuide(
                  cardKey: const Key('battery-optimization-guide'),
                  icon: Icons.battery_saver_rounded,
                  title: '允许后台完成提醒',
                  message: '请允许番茄日志忽略电池优化，减少锁屏或离开应用后计时完成提醒被系统延迟的可能。',
                  actionLabel: '去设置',
                  actionIcon: Icons.battery_saver_rounded,
                  onDismiss: _dismissBatteryOptimizationGuide,
                  onAction: _openBatteryOptimizationSetup,
                ),
            ],
          ),
        );
        if (PlatformCapabilities.current.desktop) {
          return DesktopWorkspace(
            controller: widget.controller,
            index: _index,
            onSelect: (index) => setState(() => _index = index),
            child: content,
          );
        }
        return LandscapeTimerMode(
          controller: widget.controller,
          child: content,
        );
      },
    );
  }
}

class _SettingsGuide extends StatelessWidget {
  const _SettingsGuide({
    required this.cardKey,
    required this.icon,
    required this.title,
    required this.message,
    required this.actionLabel,
    required this.actionIcon,
    required this.onDismiss,
    required this.onAction,
  });

  final Key cardKey;
  final IconData icon;
  final String title;
  final String message;
  final String actionLabel;
  final IconData actionIcon;
  final VoidCallback onDismiss;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Positioned.fill(
      child: Material(
        color: Colors.black54,
        child: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Card(
                key: cardKey,
                color: theme.colorScheme.secondaryContainer,
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        icon,
                        size: 40,
                        color: theme.colorScheme.onSecondaryContainer,
                      ),
                      const SizedBox(height: 16),
                      Text(title, style: theme.textTheme.titleLarge),
                      const SizedBox(height: 8),
                      Text(message, textAlign: TextAlign.center),
                      const SizedBox(height: 16),
                      Align(
                        alignment: Alignment.centerRight,
                        child: Wrap(
                          spacing: 8,
                          children: [
                            TextButton(
                              onPressed: onDismiss,
                              child: const Text('稍后'),
                            ),
                            FilledButton.icon(
                              onPressed: onAction,
                              icon: Icon(actionIcon),
                              label: Text(actionLabel),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
