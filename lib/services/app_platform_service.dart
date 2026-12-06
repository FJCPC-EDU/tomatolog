import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../ui/ui_helpers.dart';
import 'white_noise.dart';

class AppPlatformService {
  static const _channel = MethodChannel('tomatolog/platform');
  final _iconCache = <String, Uint8List>{};
  final _pendingIcons = <String, Future<Uint8List?>>{};
  int _timerGeneration = 0;
  int _floatingTimerGeneration = 0;

  Future<void> listenForNotificationActions(
    VoidCallback onStop, {
    ValueChanged<String>? onOpenPlan,
    VoidCallback? onPause,
    VoidCallback? onOpenTimer,
    AsyncCallback? onTimerActions,
  }) async {
    void handleTimerAction(String? action) {
      switch (action) {
        case 'stopTimer':
          onStop();
        case 'toggleTimerPause':
          onPause?.call();
        case 'openTimer':
          onOpenTimer?.call();
      }
    }

    _channel.setMethodCallHandler((call) async {
      if (call.method == 'timerActionsChanged') {
        // Invalidate icon work captured before the native action.
        _timerGeneration++;
        _floatingTimerGeneration++;
        await onTimerActions?.call();
        return;
      }
      handleTimerAction(call.method);
      if (call.method == 'openPlanTimer' && call.arguments is String) {
        onOpenPlan?.call(call.arguments as String);
      }
    });
    handleTimerAction(await _invoke<String>('consumeNotificationAction'));
    // Covers actions between the controller's cold pull and native readiness.
    await onTimerActions?.call();
    final planId = await _invoke<String>('consumeWidgetPlanAction');
    if (planId != null && planId.isNotEmpty) onOpenPlan?.call(planId);
  }

  Future<List<Map<String, Object?>>> getTimerActions() async =>
      (await getTimerActionBatch()).actions;

  Future<({List<Map<String, Object?>> actions, int readAtMillis})>
  getTimerActionBatch() async {
    // A legacy response proves nothing after request start, even if delivery is slow.
    final requestedAtMillis = DateTime.now().millisecondsSinceEpoch;
    final batch = await _invoke<Object>('getTimerActions');
    final actions = batch is Map ? batch['actions'] : batch;
    return (
      actions: [
        for (final action in actions is List ? actions : const <Object?>[])
          if (action is Map &&
              action['id'] is int &&
              action['atMillis'] is int &&
              action['paused'] is bool &&
              action['sessionId'] is String)
            {
              'id': action['id'],
              'atMillis': action['atMillis'],
              'paused': action['paused'],
              'sessionId': action['sessionId'],
            },
      ],
      readAtMillis: batch is Map && batch['readAtMillis'] is int
          ? batch['readAtMillis'] as int
          : requestedAtMillis,
    );
  }

  Future<void> ackTimerActions(int throughId) =>
      _invoke<void>('ackTimerActions', throughId);

  Future<void> updateTodayPlanWidget(String json) async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    await _invoke<void>('updateTodayPlanWidget', json);
  }

  Future<bool> requestPinTodayPlanWidget() async =>
      await _invoke<bool>('requestPinTodayPlanWidget') ?? false;

  Future<void> showToast(String message) => _invoke<void>('showToast', message);

  /// Loops a synthesized white-noise buffer natively while the timer runs.
  Future<void> startWhiteNoise({double volume = 0.45}) async {
    await _invoke<void>('startWhiteNoise', {
      'bytes': whiteNoiseWav(),
      'volume': volume,
    });
  }

  Future<void> stopWhiteNoise() => _invoke<void>('stopWhiteNoise');

  Future<void> showGoalReminder({
    required String title,
    required String body,
  }) => _invoke<void>('showGoalReminder', {'title': title, 'body': body});

  Future<int?> getSystemAccentColor() => _invoke<int>('getSystemAccentColor');

  Future<void> requestNotificationPermission() =>
      _invoke<void>('requestNotificationPermission');

  Future<Map<String, bool>> notificationStatus() async {
    final result = await _invoke<Map<Object?, Object?>>('notificationStatus');
    return result?.map(
          (key, value) => MapEntry(key.toString(), value == true),
        ) ??
        const {};
  }

  Future<void> openCompletionNotificationSettings() =>
      _invoke<void>('openCompletionNotificationSettings');

  Future<void> markNotificationSetupGuideShown() =>
      _invoke<void>('markNotificationSetupGuideShown');

  Future<void> markBatteryOptimizationGuideShown() =>
      _invoke<void>('markBatteryOptimizationGuideShown');

  Future<void> showCompletionNotificationTest() =>
      _invoke<void>('showCompletionNotificationTest');

  Future<void> requestBatteryOptimizationExemption() =>
      _invoke<void>('requestBatteryOptimizationExemption');

  Future<bool> floatingTimerPermissionGranted() async =>
      await _invoke<bool>('floatingTimerPermissionGranted') ?? false;

  Future<void> requestFloatingTimerPermission() =>
      _invoke<void>('requestFloatingTimerPermission');

  Future<void> showFloatingTimer({
    required String categoryName,
    required String iconKey,
    required int colorValue,
    required int remainingSeconds,
    bool countUp = false,
    int elapsedSeconds = 0,
    bool paused = false,
    String? sessionId,
    int? timeBaseMillis,
  }) async {
    final generation = ++_floatingTimerGeneration;
    final snapshotAtMillis = DateTime.now().millisecondsSinceEpoch;
    final timeBase =
        timeBaseMillis ??
        snapshotAtMillis +
            (countUp
                    ? -math.max(0, elapsedSeconds)
                    : math.max(0, remainingSeconds)) *
                1000;
    final wait = Stopwatch()..start();
    final icon = await _notificationIcon(iconKey);
    if (generation != _floatingTimerGeneration) return;
    final delaySeconds = paused ? 0 : wait.elapsed.inSeconds;
    final arguments = <String, Object?>{
      'category': categoryName,
      'color': colorValue,
      'remainingSeconds': countUp
          ? 0
          : math.max(0, remainingSeconds - delaySeconds),
      'countUp': countUp,
      'paused': paused,
      'elapsedSeconds': elapsedSeconds + (countUp ? delaySeconds : 0),
      'sessionId': sessionId,
      'timeBaseMillis': timeBase,
      'snapshotAtMillis': snapshotAtMillis,
    };
    await _invoke<void>(
      'showFloatingTimer',
      icon == null ? arguments : {...arguments, 'icon': icon},
    );
  }

  Future<void> hideFloatingTimer() {
    _floatingTimerGeneration++;
    return _invoke<void>('hideFloatingTimer');
  }

  Future<void> setKeepScreenOn(bool enabled) =>
      _invoke<void>('setKeepScreenOn', enabled);

  Future<String?> pickBackgroundImage() =>
      _invoke<String>('pickBackgroundImage');

  Future<String?> saveBackgroundImage(Uint8List bytes) =>
      _invoke<String>('saveBackgroundImage', bytes);

  /// Opens the system save dialog for [bytes]. Used for backup JSON and CSV.
  Future<bool> exportBackupFile({
    required String fileName,
    required Uint8List bytes,
    String mimeType = 'application/json',
  }) async {
    try {
      return await _channel.invokeMethod<bool>('exportBackupFile', {
            'fileName': fileName,
            'bytes': bytes,
            'mimeType': mimeType,
          }) ??
          false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<void> showTimer({
    required String categoryName,
    required String iconKey,
    required int colorValue,
    required int remainingSeconds,
    required String phase,
    required int currentCycle,
    required int cycleCount,
    required int currentGroup,
    required int groupCount,
    required int focusSeconds,
    required int intervalSeconds,
    required int longIntervalSeconds,
    bool countUp = false,
    int elapsedSeconds = 0,
    bool paused = false,
    String? sessionId,
    int? timeBaseMillis,
  }) async {
    final generation = ++_timerGeneration;
    final snapshotAtMillis = DateTime.now().millisecondsSinceEpoch;
    final timeBase =
        timeBaseMillis ??
        snapshotAtMillis +
            (countUp
                    ? -math.max(0, elapsedSeconds)
                    : math.max(0, remainingSeconds)) *
                1000;
    final wait = Stopwatch()..start();
    final onlineIcon = isIconifyIcon(iconKey);
    final icon = onlineIcon
        ? _iconCache[iconKey]
        : await _notificationIcon(iconKey);
    if (generation != _timerGeneration) return;
    final delaySeconds = paused ? 0 : wait.elapsed.inSeconds;
    final arguments = <String, Object?>{
      'category': categoryName,
      'remainingSeconds': countUp
          ? 0
          : math.max(0, remainingSeconds - delaySeconds),
      'countUp': countUp,
      'paused': paused,
      'elapsedSeconds': elapsedSeconds + (countUp ? delaySeconds : 0),
      'color': colorValue,
      'phase': phase,
      'currentCycle': currentCycle,
      'cycleCount': cycleCount,
      'currentGroup': currentGroup,
      'groupCount': groupCount,
      'focusSeconds': focusSeconds,
      'intervalSeconds': intervalSeconds,
      'longIntervalSeconds': longIntervalSeconds,
      'sessionId': sessionId,
      'timeBaseMillis': timeBase,
      'snapshotAtMillis': snapshotAtMillis,
    };
    final showing = _invoke<void>(
      'showTimer',
      icon == null ? arguments : {...arguments, 'icon': icon},
    );
    // Cache for the next snapshot without resending this timer after the fetch.
    if (onlineIcon && icon == null) unawaited(_notificationIcon(iconKey));
    await showing;
  }

  Future<void> cancelTimer() {
    _timerGeneration++;
    _floatingTimerGeneration++;
    return _invoke<void>('cancelTimer');
  }

  Future<void> completeTimer() {
    _timerGeneration++;
    _floatingTimerGeneration++;
    return _invoke<void>('completeTimer');
  }

  Future<T?> _invoke<T>(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      return null;
    } on PlatformException catch (error) {
      if (method == 'getTimerActions' || method == 'ackTimerActions') rethrow;
      debugPrint('Platform call $method failed: $error');
      return null;
    }
  }

  Future<Uint8List?> _notificationIcon(String key) async {
    final cached = _iconCache[key];
    if (cached != null) return cached;
    return _pendingIcons.putIfAbsent(
      key,
      () => _renderNotificationIcon(key).whenComplete(() {
        _pendingIcons.remove(key);
      }),
    );
  }

  Future<Uint8List?> _renderNotificationIcon(String key) async {
    try {
      const size = 96;
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      if (isIconifyIcon(key)) {
        final info = await vg.loadPicture(
          SvgNetworkLoader(
            iconifySvgUrl(key),
            theme: const SvgTheme(currentColor: Colors.white),
          ),
          null,
        );
        final scale = size / info.size.longestSide;
        canvas
          ..translate(
            (size - info.size.width * scale) / 2,
            (size - info.size.height * scale) / 2,
          )
          ..scale(scale)
          ..drawPicture(info.picture);
        info.picture.dispose();
      } else {
        final icon = categoryIcon(key);
        final painter = TextPainter(
          textDirection: TextDirection.ltr,
          text: TextSpan(
            text: String.fromCharCode(icon.codePoint),
            style: TextStyle(
              color: Colors.white,
              fontSize: 72,
              fontFamily: icon.fontFamily,
              package: icon.fontPackage,
            ),
          ),
        )..layout();
        painter.paint(
          canvas,
          Offset((size - painter.width) / 2, (size - painter.height) / 2),
        );
      }
      final image = await recorder.endRecording().toImage(size, size);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (data == null) return null;
      return _iconCache[key] = data.buffer.asUint8List();
    } on Object catch (error) {
      debugPrint('Category notification icon failed: $error');
      return null;
    }
  }
}
