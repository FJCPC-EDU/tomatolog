import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../controllers/app_controller.dart';
import '../services/app_clock.dart';
import '../screens/timer_screen.dart';
import '../screens/today_screen.dart';
import '../services/desktop_platform_service.dart';
import '../services/desktop_ui_scale.dart';
import '../ui/ui_helpers.dart';

class DesktopWorkspace extends StatelessWidget {
  const DesktopWorkspace({
    super.key,
    required this.controller,
    required this.child,
    required this.index,
    required this.onSelect,
  });
  final AppController controller;
  final Widget child;
  final int index;
  final ValueChanged<int> onSelect;

  void _toggle() {
    if (controller.phase == TimerPhase.idle) {
      controller.startTimer();
    } else {
      controller.toggleTimerPause();
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: DesktopPlatformService.compact,
    builder: (context, compact, _) => CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.space): () {
          // Text editing and modal dialogs own their keys.
          if (FocusManager.instance.primaryFocus?.context
                      ?.findAncestorWidgetOfExactType<EditableText>() !=
                  null ||
              ModalRoute.of(context)?.isCurrent == false) {
            return;
          }
          _toggle();
        },
        const SingleActivator(LogicalKeyboardKey.keyN, control: true): () =>
            showPlanDialog(context, controller, appNow()),
        const SingleActivator(LogicalKeyboardKey.keyN, meta: true): () =>
            showPlanDialog(context, controller, appNow()),
      },
      child: Focus(
        autofocus: true,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final windowSize = DesktopUiViewport.windowSizeOf(context);
            return Material(
              child: compact
                  ? _compact(context)
                  : Column(
                      children: [
                        Material(
                          child: Row(
                            children: [
                              const SizedBox(width: 16),
                              const Text('Tomatolog · 番茄日志'),
                              const Spacer(),
                              const Text('空格：开始/暂停　Ctrl/⌘ N：新计划'),
                              IconButton(
                                key: const Key('desktop-compact-toggle'),
                                tooltip: '置顶计时小窗',
                                onPressed: DesktopPlatformService.toggleCompact,
                                icon: const Icon(Icons.picture_in_picture_alt),
                              ),
                            ],
                          ),
                        ),
                        ValueListenableBuilder<String?>(
                          valueListenable: DesktopPlatformService.status,
                          builder: (_, message, _) => message == null
                              ? const SizedBox.shrink()
                              : MaterialBanner(
                                  content: Text(message),
                                  actions: [
                                    TextButton(
                                      onPressed: () =>
                                          DesktopPlatformService.status.value =
                                              null,
                                      child: const Text('知道了'),
                                    ),
                                  ],
                                ),
                        ),
                        Expanded(
                          child: LayoutBuilder(
                            builder: (context, constraints) {
                              if (windowSize.width < 900) return child;
                              return Row(
                                children: [
                                  NavigationRail(
                                    key: const Key('desktop-navigation'),
                                    selectedIndex: index,
                                    labelType: NavigationRailLabelType.all,
                                    onDestinationSelected: onSelect,
                                    destinations: const [
                                      NavigationRailDestination(
                                        icon: Icon(Icons.today_outlined),
                                        label: Text('今天'),
                                      ),
                                      NavigationRailDestination(
                                        icon: Icon(Icons.receipt_long_outlined),
                                        label: Text('日志'),
                                      ),
                                      NavigationRailDestination(
                                        icon: Icon(Icons.timer_outlined),
                                        label: Text('计时'),
                                      ),
                                      NavigationRailDestination(
                                        icon: Icon(Icons.insights_outlined),
                                        label: Text('统计'),
                                      ),
                                      NavigationRailDestination(
                                        icon: Icon(Icons.category_outlined),
                                        label: Text('分类'),
                                      ),
                                    ],
                                  ),
                                  const VerticalDivider(width: 1),
                                  Expanded(child: child),
                                  if (windowSize.width >= 1200) ...[
                                    const VerticalDivider(width: 1),
                                    SizedBox(
                                      width: 360,
                                      child: index == 2
                                          ? TodayScreen(controller: controller)
                                          : TimerScreen(controller: controller),
                                    ),
                                  ],
                                ],
                              );
                            },
                          ),
                        ),
                      ],
                    ),
            );
          },
        ),
      ),
    ),
  );

  Widget _compact(BuildContext context) => Scaffold(
    body: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(controller.selectedCategory?.name ?? '番茄日志'),
              ),
              IconButton(
                tooltip: '恢复主窗口',
                onPressed: DesktopPlatformService.toggleCompact,
                icon: const Icon(Icons.open_in_full),
              ),
            ],
          ),
          ListenableBuilder(
            listenable: controller.timerTicks,
            builder: (_, _) => Text(
              formatClock(controller.timerSeconds),
              style: Theme.of(context).textTheme.displayMedium,
            ),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _toggle,
            child: Text(
              controller.phase == TimerPhase.idle
                  ? '开始'
                  : controller.isPaused
                  ? '继续'
                  : '暂停',
            ),
          ),
        ],
      ),
    ),
  );
}
