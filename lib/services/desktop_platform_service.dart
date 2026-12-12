import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:window_manager/window_manager.dart';

import 'app_platform_service.dart';
import 'platform_capabilities.dart';

AppPlatformService createAppPlatformService() =>
    PlatformCapabilities.current.desktop
    ? DesktopPlatformService()
    : AppPlatformService();

/// The same controller runs on desktop; only OS effects change.
class DesktopPlatformService extends AppPlatformService {
  static const _desktop = MethodChannel('tomatolog/desktop');
  static final compact = ValueNotifier<bool>(false);
  static final status = ValueNotifier<String?>(null);
  static Rect? _previousBounds;
  static bool _wasMaximized = false;
  static bool _changingWindow = false;

  static Future<void> initialize() async {
    await windowManager.ensureInitialized();
    await windowManager.waitUntilReadyToShow(
      const WindowOptions(
        size: Size(1180, 800),
        minimumSize: Size(720, 600),
        title: 'Tomatolog · 番茄日志',
      ),
      () async {
        await windowManager.show();
        await windowManager.focus();
      },
    );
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
