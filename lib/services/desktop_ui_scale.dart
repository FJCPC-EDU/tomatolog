import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'desktop_platform_service.dart';

/// One scale for every painted desktop primitive, not only the timer digits.
double desktopUiScaleFor(Size windowSize, {bool compact = false}) {
  final base = compact ? const Size(360, 260) : const Size(1180, 800);
  final width = windowSize.width.isFinite && windowSize.width > 0
      ? windowSize.width
      : base.width;
  final height = windowSize.height.isFinite && windowSize.height > 0
      ? windowSize.height
      : base.height;
  return math.max(math.min(width / base.width, height / base.height), 0.7);
}

/// Above Navigator so pushed settings, dialogs and overlays share the same
/// transform as the workspace. Insets are expressed in the virtual coordinates
/// too, preserving SafeArea and keyboard avoidance after the paint transform.
class DesktopUiViewport extends StatelessWidget {
  const DesktopUiViewport({super.key, required this.child});

  final Widget child;

  static Size windowSizeOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_WindowMetrics>()
          ?.windowSize ??
      MediaQuery.sizeOf(context);

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: DesktopPlatformService.compact,
    builder: (context, compact, _) => LayoutBuilder(
      builder: (context, constraints) {
        final media = MediaQuery.of(context);
        final size = Size(
          constraints.maxWidth.isFinite
              ? constraints.maxWidth
              : media.size.width,
          constraints.maxHeight.isFinite
              ? constraints.maxHeight
              : media.size.height,
        );
        final scale = desktopUiScaleFor(size, compact: compact);
        final virtualSize = Size(size.width / scale, size.height / scale);
        return FittedBox(
          alignment: Alignment.topLeft,
          fit: BoxFit.fill,
          child: SizedBox.fromSize(
            size: virtualSize,
            child: MediaQuery(
              data: media.copyWith(
                size: virtualSize,
                padding: media.padding / scale,
                viewPadding: media.viewPadding / scale,
                viewInsets: media.viewInsets / scale,
                systemGestureInsets: media.systemGestureInsets / scale,
              ),
              child: _WindowMetrics(windowSize: size, child: child),
            ),
          ),
        );
      },
    ),
  );
}

class _WindowMetrics extends InheritedWidget {
  const _WindowMetrics({required this.windowSize, required super.child});

  final Size windowSize;

  @override
  bool updateShouldNotify(_WindowMetrics oldWidget) =>
      windowSize != oldWidget.windowSize;
}
