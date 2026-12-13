import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'controllers/app_controller.dart';
import 'screens/home_shell.dart';
import 'screens/timer_screen.dart';
import 'services/desktop_platform_service.dart';
import 'services/desktop_ui_scale.dart';
import 'services/platform_capabilities.dart';
import 'services/app_storage.dart';
import 'services/webdav_sync_manager.dart';

Future<void> main() async {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  if (PlatformCapabilities.current.desktop) {
    await DesktopPlatformService.initialize();
  }
  final platform = createAppPlatformService();
  final webDav = WebDavSyncManager(
    localBackupExporter: (name, bytes) =>
        platform.exportBackupFile(fileName: name, bytes: bytes),
  );
  final controller = AppController(
    SharedPreferencesAppStorage(),
    platform,
    webDav,
  );
  final navigatorKey = GlobalKey<NavigatorState>();
  controller.setAppInForeground(
    binding.lifecycleState == null ||
        binding.lifecycleState == AppLifecycleState.resumed,
  );
  try {
    await webDav.load();
    await controller.load();
  } catch (_) {
    controller.dispose();
    runApp(const _StartupError());
    return;
  }
  await platform.listenForNotificationActions(
    () {
      unawaited(
        controller.refreshNativeTimerActions().then((_) {
          controller.openTimer();
          WidgetsBinding.instance.addPostFrameCallback((_) async {
            final context = navigatorKey.currentContext;
            if (context != null) await showTimerEndDialog(context, controller);
          });
        }),
      );
    },
    onOpenPlan: controller.openPlanTimer,
    onOpenTimer: controller.openTimer,
    onPause: controller.toggleTimerPause,
    onTimerActions: controller.refreshNativeTimerActions,
  );
  runApp(TomatoLogApp(controller: controller, navigatorKey: navigatorKey));
  unawaited(webDav.runAutomaticTasks());
}

/// Neutralises MaterialApp's fallback text style (`_errorTextStyle`, a yellow
/// double underline) that Fab paint for any [Text] rendered without a [Material]
/// ancestor. Wrapping the whole app in this baseline removes that underline
/// everywhere, including the timer page's side rail.
const kAppTextBaseline = TextStyle(decoration: TextDecoration.none);

class _StartupError extends StatefulWidget {
  const _StartupError();

  @override
  State<_StartupError> createState() => _StartupErrorState();
}

class _StartupErrorState extends State<_StartupError> {
  bool _retrying = false;

  @override
  Widget build(BuildContext context) => MaterialApp(
    builder: (context, child) => DefaultTextStyle.merge(
      style: kAppTextBaseline,
      child: child ?? const SizedBox.shrink(),
    ),
    home: Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('暂时读取不到本机数据'),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _retrying
                  ? null
                  : () async {
                      setState(() => _retrying = true);
                      try {
                        await main();
                      } finally {
                        if (mounted) setState(() => _retrying = false);
                      }
                    },
              child: const Text('重试'),
            ),
          ],
        ),
      ),
    ),
  );
}

class TomatoLogApp extends StatefulWidget {
  const TomatoLogApp({super.key, required this.controller, this.navigatorKey});

  final AppController controller;
  final GlobalKey<NavigatorState>? navigatorKey;

  @override
  State<TomatoLogApp> createState() => _TomatoLogAppState();
}

class _TomatoLogAppState extends State<TomatoLogApp> {
  late AppThemePreference _preference = widget.controller.themePreference;
  late int _accentColorValue = widget.controller.accentColorValue;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_handleSettingsChange);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_handleSettingsChange);
    super.dispose();
  }

  void _handleSettingsChange() {
    final preference = widget.controller.themePreference;
    final accentColorValue = widget.controller.accentColorValue;
    if (preference != _preference || accentColorValue != _accentColorValue) {
      setState(() {
        _preference = preference;
        _accentColorValue = accentColorValue;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: widget.navigatorKey,
      debugShowCheckedModeBanner: false,
      builder: (context, child) => DefaultTextStyle.merge(
        style: kAppTextBaseline,
        child: PlatformCapabilities.current.desktop
            ? DesktopUiViewport(child: child ?? const SizedBox.shrink())
            : child ?? const SizedBox.shrink(),
      ),
      title: '番茄日志',
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      themeMode: switch (_preference) {
        AppThemePreference.system => ThemeMode.system,
        AppThemePreference.light => ThemeMode.light,
        AppThemePreference.dark => ThemeMode.dark,
      },
      theme: _theme(Brightness.light, Color(_accentColorValue)),
      darkTheme: _theme(Brightness.dark, Color(_accentColorValue)),
      home: HomeShell(controller: widget.controller),
    );
  }
}

ThemeData _theme(Brightness brightness, Color accentColor) {
  final isDark = brightness == Brightness.dark;
  final surface = isDark ? Colors.black : const Color(0xFFF7F7F7);
  final scheme = ColorScheme.fromSeed(
    seedColor: accentColor,
    brightness: brightness,
  ).copyWith(surface: surface);
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: surface,
    canvasColor: surface,
    dialogTheme: DialogThemeData(backgroundColor: surface),
    cardTheme: const CardThemeData(
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(18)),
      ),
    ),
    inputDecorationTheme: const InputDecorationTheme(
      border: OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(16)),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(backgroundColor: surface),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      elevation: 0,
      focusElevation: 0,
      hoverElevation: 0,
      highlightElevation: 0,
    ),
  );
}
