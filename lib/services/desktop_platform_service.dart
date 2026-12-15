import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

import 'app_platform_service.dart';
import 'platform_capabilities.dart';

AppPlatformService createAppPlatformService() =>
    PlatformCapabilities.current.desktop
    ? DesktopPlatformService()
    : AppPlatformService();

/// Persists the last normal window rectangle so relaunching reopens where the
/// user left off. Maximized state is tracked separately and reapplied after the
/// restored rectangle, so the next unmaximize returns to the remembered bounds.
class _DesktopWindowListener with WindowListener {
  _DesktopWindowListener._();

  static final _DesktopWindowListener instance = _DesktopWindowListener._();

  @override
  void onWindowClose() async {
    await DesktopPlatformService.saveWindowState();
    await windowManager.destroy();
  }
}

/// The same controller runs on desktop; only OS effects change.
class DesktopPlatformService extends AppPlatformService {
  static const _desktop = MethodChannel('tomatolog/desktop');
  static final compact = ValueNotifier<bool>(false);
  static final status = ValueNotifier<String?>(null);
  static Rect? _previousBounds;
  static bool _wasMaximized = false;
  static bool _changingWindow = false;

  // SharedPreferences keys for the remembered window placement.
  static const _wsX = 'desktop.window.x';
  static const _wsY = 'desktop.window.y';
  static const _wsWidth = 'desktop.window.width';
  static const _wsHeight = 'desktop.window.height';
  static const _wsMaximized = 'desktop.window.maximized';

  static Future<void> initialize() async {
    await windowManager.ensureInitialized();
    await windowManager.waitUntilReadyToShow(
      const WindowOptions(
        size: Size(1180, 800),
        minimumSize: Size(720, 600),
        title: 'Tomatolog · 番茄日志',
      ),
      () async {
        // Restore the remembered rectangle first; only fall back to
        // work-area centering on a first run or when the saved rectangle
        // is no longer usable (e.g. the monitor it lived on is gone).
        final restored = await _restoreWindowState();
        if (!restored && defaultTargetPlatform == TargetPlatform.windows) {
          await _centerWindowsWindow();
        }
        await windowManager.show();
        await windowManager.focus();
      },
    );
    await windowManager.setPreventClose(true);
    windowManager.addListener(_DesktopWindowListener.instance);
  }

  @visibleForTesting
  static Future<bool> restoreWindowState() => _restoreWindowState();

  @visibleForTesting
  static Future<void> saveWindowState() => _saveWindowState();

  /// Reads the remembered rectangle and applies it. Returns whether a usable
  /// saved state existed. A rectangle is considered usable only when it is
  /// finite, at least the minimum window size, and within a sane screen range
  /// so a monitor that no longer exists cannot strand the window off-screen.
  static Future<bool> _restoreWindowState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final x = prefs.getDouble(_wsX);
      final y = prefs.getDouble(_wsY);
      final width = prefs.getDouble(_wsWidth);
      final height = prefs.getDouble(_wsHeight);
      if (x == null || y == null || width == null || height == null) {
        return false;
      }
      if (!x.isFinite || !y.isFinite || !width.isFinite || !height.isFinite) {
        return false;
      }
      if (width < 320 || height < 220 || width > 20000 || height > 20000) {
        return false;
      }
      if (x < -30000 || y < -30000 || x > 30000 || y > 30000) {
        return false;
      }
      await windowManager.setBounds(Rect.fromLTWH(x, y, width, height));
      if (prefs.getBool(_wsMaximized) ?? false) {
        await windowManager.maximize();
      }
      return true;
    } on Object catch (error) {
      debugPrint('[Tomatolog.Window] restore failed: $error');
      return false;
    }
  }

  /// Stores the current normal rectangle and maximized flag for the next launch.
  static Future<void> _saveWindowState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      // Compact mode temporarily replaces the normal bounds. Persist the
      // pre-compact rectangle instead, and preserve whether it was maximized.
      final maximized = compact.value
          ? _wasMaximized
          : await windowManager.isMaximized();
      await prefs.setBool(_wsMaximized, maximized);
      // When maximized, keep the previous normal rectangle so the next
      // unmaximize restores a sensible size instead of the full-screen rect.
      if (maximized) return;
      final bounds = compact.value
          ? _previousBounds
          : await windowManager.getBounds();
      if (bounds == null) return;
      await prefs.setDouble(_wsX, bounds.left);
      await prefs.setDouble(_wsY, bounds.top);
      await prefs.setDouble(_wsWidth, bounds.width);
      await prefs.setDouble(_wsHeight, bounds.height);
    } on Object catch (error) {
      debugPrint('[Tomatolog.Window] save failed: $error');
    }
  }

  static Future<void> _centerWindowsWindow() async {
    try {
      final metrics = await _desktop.invokeMapMethod<String, Object?>(
        'centerOnWorkArea',
      );
      if (metrics == null) return;
      final workArea = metrics['workArea'] as List<Object?>;
      final windowBounds = metrics['windowBounds'] as List<Object?>;
      final centerDelta = metrics['centerDeltaHalfPx'] as List<Object?>;
      final line =
          '${DateTime.now().toIso8601String()} '
          'workArea=$workArea windowBounds=$windowBounds '
          'centerDeltaHalfPx=$centerDelta';
      final logFile = File(
        '${(await getApplicationSupportDirectory()).path}'
        '${Platform.pathSeparator}window-placement.log',
      );
      await logFile.parent.create(recursive: true);
      await logFile.writeAsString(
        '$line\n',
        mode: FileMode.append,
        flush: true,
      );
      debugPrint('[Tomatolog.Center] $line');
    } on Object catch (error) {
      debugPrint('[Tomatolog.Center] verification log failed: $error');
    }
  }

  static Future<void> toggleCompact() async {
    if (_changingWindow) return;
    _changingWindow = true;
    try {
      final next = !compact.value;
      if (next) {
        _wasMaximized = await windowManager.isMaximized();
        if (_wasMaximized) await windowManager.unmaximize();
        _previousBounds = await windowManager.getBounds();
      }
      await windowManager.setMinimumSize(
        next ? const Size(320, 220) : const Size(720, 600),
      );
      await windowManager.setAlwaysOnTop(next);
      if (next) {
        await windowManager.setSize(const Size(360, 260));
      } else if (_previousBounds case final bounds?) {
        await windowManager.setBounds(bounds);
        if (_wasMaximized) await windowManager.maximize();
      }
      compact.value = next;
    } on Object catch (_) {
      status.value = '窗口切换失败，请使用主窗口计时。';
    } finally {
      _changingWindow = false;
    }
  }

  Future<bool> _notify(String title, String body) async {
    try {
      final sent =
          await _desktop.invokeMethod<bool>('notify', {
            'title': title,
            'body': body,
          }) ??
          false;
      if (!sent) status.value = '系统通知未获准；请保持应用打开，并检查系统通知设置。';
      return sent;
    } on Object catch (_) {
      status.value = '系统通知暂不可用；请保持应用打开查看计时。';
      await SystemSound.play(SystemSoundType.alert);
      return false;
    }
  }

  @override
  Future<void> setKeepScreenOn(bool enabled) async {
    try {
      await _desktop.invokeMethod<void>('setKeepScreenOn', enabled);
    } on Object catch (_) {
      status.value = '保持屏幕常亮暂不可用；请检查系统电源设置。';
    }
  }

  @override
  Future<bool> showGoalReminder({
    required String title,
    required String body,
  }) => _notify(title, body);
  @override
  Future<void> completeTimer() async {
    await _notify('番茄日志', '当前计时已结束');
  }

  @override
  Future<void> showCompletionNotificationTest() async {
    await _notify('番茄日志', '测试提醒：检查系统声音与通知');
  }

  @override
  Future<void> requestNotificationPermission() async {
    await _notify('番茄日志', '通知已就绪');
  }

  @override
  Future<String?> pickBackgroundImage() async {
    final image = await openFile(
      acceptedTypeGroups: [
        const XTypeGroup(
          label: '图片',
          extensions: ['png', 'jpg', 'jpeg', 'webp'],
        ),
      ],
    );
    return image == null
        ? null
        : saveBackgroundImage(await image.readAsBytes());
  }

  @override
  Future<String?> saveBackgroundImage(Uint8List bytes) async {
    final directory = await getApplicationSupportDirectory();
    await directory.create(recursive: true);
    final file = File(
      '${directory.path}/background-${DateTime.now().microsecondsSinceEpoch}.img',
    );
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  @override
  Future<bool> exportBackupFile({
    required String fileName,
    required Uint8List bytes,
    String mimeType = 'application/json',
  }) async {
    final location = await getSaveLocation(suggestedName: fileName);
    if (location == null) return false;
    await XFile.fromData(
      bytes,
      mimeType: mimeType,
      name: fileName,
    ).saveTo(location.path);
    return true;
  }
}
