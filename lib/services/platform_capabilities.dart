import 'package:flutter/foundation.dart';

/// System features, not business rules. Android remains the reference platform.
class PlatformCapabilities {
  const PlatformCapabilities(this.platform);
  final TargetPlatform platform;
  static PlatformCapabilities get current =>
      PlatformCapabilities(defaultTargetPlatform);
  bool get desktop =>
      platform == TargetPlatform.windows || platform == TargetPlatform.macOS;
  bool get systemOverlay => platform == TargetPlatform.android;
  bool get compactWindow => desktop;
  bool get homeWidget => platform == TargetPlatform.android;
  String get explanation => switch (platform) {
    TargetPlatform.windows =>
      '桌面置顶小窗替代手机悬浮窗；最小化后继续计时。关闭窗口会退出，重新打开按时间恢复。系统休眠期间提醒可能延后。',
    TargetPlatform.macOS =>
      '桌面置顶小窗替代手机悬浮窗；Dock 保留应用入口。最小化后继续计时，退出后重新打开按时间恢复。系统休眠期间提醒可能延后。',
    TargetPlatform.iOS =>
      'iOS 使用系统计时通知与应用内计时页，不支持跨应用悬浮窗。本版本未接入 Live Activity 或画中画。',
    _ => 'Android 支持原生后台计时通知、悬浮窗和今日计划小部件。',
  };
}
