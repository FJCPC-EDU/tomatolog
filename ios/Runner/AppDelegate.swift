import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let notificationPrefix = "tomatolog.timer."
  private var platformChannel: FlutterMethodChannel?
  private var notificationActionsReady = false
  private var scheduleGeneration = 0

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    UNUserNotificationCenter.current().delegate = self
    registerNotificationCategory()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let channel = FlutterMethodChannel(
      name: "tomatolog/platform",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    platformChannel = channel
    notificationActionsReady = false
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handlePlatformCall(call, result: result)
    }
  }

  private func handlePlatformCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "requestNotificationPermission":
      requestNotificationPermission(result)
    case "notificationStatus":
      notificationStatus(result)
    case "openCompletionNotificationSettings":
      openNotificationSettings()
      result(nil)
    case "markNotificationSetupGuideShown":
      result(nil)
    case "showCompletionNotificationTest":
      addNotification(
        identifier: "\(notificationPrefix)test",
        title: "番茄日志",
        body: "通知、声音与震动已开启",
        delay: nil
      )
      result(nil)
    case "showTimer":
      guard let arguments = call.arguments as? [String: Any] else {
        result(FlutterError(code: "invalid_timer", message: "计时参数无效", details: nil))
        return
      }
      scheduleTimerNotifications(arguments)
      result(nil)
    case "cancelTimer":
      clearTimerNotifications()
      UserDefaults.standard.set(false, forKey: "timer_notifications_active")
      UserDefaults.standard.set(false, forKey: "timer_notifications_count_up")
      UserDefaults.standard.set(false, forKey: "timer_notifications_paused")
      UserDefaults.standard.removeObject(forKey: "timer_notifications_expire_at")
      result(nil)
    case "completeTimer":
      UserDefaults.standard.set(false, forKey: "timer_notifications_active")
      UserDefaults.standard.set(false, forKey: "timer_notifications_count_up")
      UserDefaults.standard.set(false, forKey: "timer_notifications_paused")
      result(nil)
    case "consumeNotificationAction":
      notificationActionsReady = true
      let action = UserDefaults.standard.string(forKey: "pending_notification_action")
      UserDefaults.standard.removeObject(forKey: "pending_notification_action")
      result(action)
    case "getSystemAccentColor":
      result(systemAccentColor())
    case "setKeepScreenOn":
      let active = call.arguments as? Bool ?? false
      UIApplication.shared.isIdleTimerDisabled = active
      landscapeViewController()?.setLandscapeTimerActive(active)
      result(nil)
    case "markBatteryOptimizationGuideShown", "requestBatteryOptimizationExemption":
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func requestNotificationPermission(_ result: @escaping FlutterResult) {
    UserDefaults.standard.set(true, forKey: "notification_requested")
    let center = UNUserNotificationCenter.current()
    center.getNotificationSettings { [weak self] settings in
      if settings.authorizationStatus == .denied {
        DispatchQueue.main.async {
          self?.openNotificationSettings()
          result(nil)
        }
        return
      }
      center.requestAuthorization(options: [.alert, .sound, .badge]) {
        _, _ in DispatchQueue.main.async { result(nil) }
      }
    }
  }

  private func notificationStatus(_ result: @escaping FlutterResult) {
    UNUserNotificationCenter.current().getNotificationSettings { settings in
      let granted: Bool
      if #available(iOS 14.0, *) {
        granted = settings.authorizationStatus == .authorized ||
          settings.authorizationStatus == .provisional ||
          settings.authorizationStatus == .ephemeral
      } else {
        granted = settings.authorizationStatus == .authorized ||
          settings.authorizationStatus == .provisional
      }
      DispatchQueue.main.async {
        result([
          "granted": granted,
          "requested": UserDefaults.standard.bool(forKey: "notification_requested"),
          "setupGuideShown": true,
          "batteryGuideShown": true,
          "batteryUnrestricted": true,
        ])
      }
    }
  }

  private func openNotificationSettings() {
    let url: URL?
    if #available(iOS 16.0, *) {
      url = URL(string: UIApplication.openNotificationSettingsURLString)
    } else {
      url = URL(string: UIApplication.openSettingsURLString)
    }
    if let url = url { UIApplication.shared.open(url) }
  }

  private func activeWindow() -> UIWindow? {
    UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap(\.windows)
      .first(where: \.isKeyWindow) ?? window
  }

  private func landscapeViewController() -> TimerFlutterViewController? {
    activeWindow()?.rootViewController as? TimerFlutterViewController
  }

  private func systemAccentColor() -> Int? {
    let window = activeWindow()
    let tint = (window?.tintColor ?? .systemBlue).resolvedColor(
      with: window?.traitCollection ?? UITraitCollection.current
    )
    var red: CGFloat = 0
    var green: CGFloat = 0
    var blue: CGFloat = 0
    var alpha: CGFloat = 0
    guard tint.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return nil }
    func byte(_ value: CGFloat) -> UInt32 {
      UInt32((min(1, max(0, value)) * 255).rounded())
    }
    return Int(byte(alpha) << 24 | byte(red) << 16 | byte(green) << 8 | byte(blue))
  }

  private func registerNotificationCategory() {
    let stop = UNNotificationAction(
      identifier: "STOP_TIMER",
      title: "结束计时",
      options: [.destructive, .foreground]
    )
    let pause = UNNotificationAction(identifier: "PAUSE_TIMER", title: "暂停", options: [.foreground])
    let resume = UNNotificationAction(identifier: "PAUSE_TIMER", title: "继续", options: [.foreground])
    UNUserNotificationCenter.current().setNotificationCategories([
      UNNotificationCategory(
        identifier: "TIMER", actions: [pause, stop], intentIdentifiers: [], options: []
      ),
      UNNotificationCategory(
        identifier: "TIMER_PAUSED", actions: [resume, stop], intentIdentifiers: [], options: []
      ),
    ])
  }

  private func scheduleTimerNotifications(_ arguments: [String: Any]) {
    scheduleGeneration += 1
    let generation = scheduleGeneration
    let center = UNUserNotificationCenter.current()
    center.getPendingNotificationRequests { [weak self] requests in
      guard let self, generation == self.scheduleGeneration else { return }
      let keepStarted = arguments["countUp"] as? Bool == true &&
        arguments["paused"] as? Bool != true &&
        !UserDefaults.standard.bool(forKey: "timer_notifications_paused") &&
        UserDefaults.standard.bool(forKey: "timer_notifications_active") &&
        UserDefaults.standard.bool(forKey: "timer_notifications_count_up")
      center.removePendingNotificationRequests(
        withIdentifiers: requests.map(\.identifier).filter {
          $0.hasPrefix(self.notificationPrefix) &&
            (!keepStarted || $0 != "\(self.notificationPrefix)started")
        }
      )
      self.addTimerSchedule(arguments)
    }
  }

  private func addTimerSchedule(_ arguments: [String: Any]) {
    let category = (arguments["category"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "专注"
    let wasPaused = UserDefaults.standard.bool(forKey: "timer_notifications_paused")
    let paused = arguments["paused"] as? Bool == true
    UserDefaults.standard.set(paused, forKey: "timer_notifications_paused")
    if paused {
      let countUp = arguments["countUp"] as? Bool == true
      let seconds = max(0, integer(arguments[countUp ? "elapsedSeconds" : "remainingSeconds"], fallback: 0))
      addNotification(
        identifier: "\(notificationPrefix)started",
        title: "\(category) · 已暂停",
        body: "\(countUp ? "已用时" : "剩余") \(timerTime(seconds))",
        delay: nil,
        announce: false,
        paused: true
      )
      UserDefaults.standard.set(true, forKey: "timer_notifications_active")
      UserDefaults.standard.set(countUp, forKey: "timer_notifications_count_up")
      UserDefaults.standard.removeObject(forKey: "timer_notifications_expire_at")
      return
    }
    if arguments["countUp"] as? Bool == true {
      let elapsed = max(0, integer(arguments["elapsedSeconds"], fallback: 0))
      let notificationsActive = UserDefaults.standard.bool(forKey: "timer_notifications_active") &&
        UserDefaults.standard.bool(forKey: "timer_notifications_count_up")
      let time = timerTime(elapsed)
      addNotification(
        identifier: "\(notificationPrefix)started",
        title: elapsed == 0 ? "\(category) · 正计时开始" : "\(category) · 正计时",
        body: "已用时 \(time) · 手动结束",
        delay: nil,
        announce: elapsed == 0 && !notificationsActive && !wasPaused
      )
      UserDefaults.standard.set(true, forKey: "timer_notifications_active")
      UserDefaults.standard.set(true, forKey: "timer_notifications_count_up")
      UserDefaults.standard.removeObject(forKey: "timer_notifications_expire_at")
      return
    }
    UserDefaults.standard.set(false, forKey: "timer_notifications_count_up")
    var phase = arguments["phase"] as? String ?? "running"
    var cycle = integer(arguments["currentCycle"], fallback: 1)
    let cycles = max(1, integer(arguments["cycleCount"], fallback: 1))
    var group = integer(arguments["currentGroup"], fallback: 1)
    let groups = max(1, integer(arguments["groupCount"], fallback: 1))
    let focus = max(0, integer(arguments["focusSeconds"], fallback: 0))
    let shortBreak = max(0, integer(arguments["intervalSeconds"], fallback: 0))
    let longBreak = max(0, integer(arguments["longIntervalSeconds"], fallback: 0))
    var duration = max(0, integer(arguments["remainingSeconds"], fallback: 0))
    var delay = 0
    var index = 0

    let expiresAt = UserDefaults.standard.double(forKey: "timer_notifications_expire_at")
    let notificationsActive = UserDefaults.standard.bool(forKey: "timer_notifications_active") &&
      expiresAt > Date().timeIntervalSince1970
    if !notificationsActive || wasPaused {
      addNotification(
        identifier: "\(notificationPrefix)started",
        title: wasPaused ? "计时已继续" : "\(category)开始",
        body: wasPaused ? "剩余 \(timerTime(duration))" : "第 \(group) 组，第 \(cycle)/\(cycles) 轮专注",
        delay: nil,
        announce: !wasPaused
      )
      UserDefaults.standard.set(true, forKey: "timer_notifications_active")
    }

    while index < 63 {
      delay += duration
      guard delay > 0 else { break }
      index += 1
      let title: String
      let body: String

      if phase == "running" {
        if cycle < cycles && shortBreak > 0 {
          title = "专注结束 · 短休息开始"
          body = "\(category)已完成第 \(cycle)/\(cycles) 轮"
          phase = "interval"
          duration = shortBreak
        } else if cycle < cycles {
          cycle += 1
          title = "专注结束 · 下一轮专注开始"
          body = "\(category)第 \(cycle)/\(cycles) 轮"
          duration = focus
        } else if longBreak > 0 {
          title = "专注结束 · 长休息开始"
          body = "\(category)第 \(group)/\(groups) 组专注已完成"
          phase = "longInterval"
          duration = longBreak
        } else if group < groups {
          group += 1
          cycle = 1
          title = "本组结束 · 下一组专注开始"
          body = "\(category)第 \(group)/\(groups) 组"
          duration = focus
        } else {
          title = "专注结束"
          body = "\(category)番茄钟已完成"
          addNotification(identifier: "\(notificationPrefix)\(index)", title: title, body: body, delay: delay)
          break
        }
      } else if phase == "interval" {
        cycle += 1
        title = "短休息结束 · 专注开始"
        body = "\(category)第 \(cycle)/\(cycles) 轮"
        phase = "running"
        duration = focus
      } else {
        if group < groups {
          group += 1
          cycle = 1
          title = "长休息结束 · 专注开始"
          body = "\(category)第 \(group)/\(groups) 组"
          phase = "running"
          duration = focus
        } else {
          title = "长休息结束"
          body = "\(category)番茄钟已完成"
          addNotification(identifier: "\(notificationPrefix)\(index)", title: title, body: body, delay: delay)
          break
        }
      }
      addNotification(identifier: "\(notificationPrefix)\(index)", title: title, body: body, delay: delay)
    }
    UserDefaults.standard.set(
      Date().addingTimeInterval(TimeInterval(delay)).timeIntervalSince1970,
      forKey: "timer_notifications_expire_at"
    )
  }

  private func integer(_ value: Any?, fallback: Int) -> Int {
    (value as? NSNumber)?.intValue ?? fallback
  }

  private func timerTime(_ seconds: Int) -> String {
    seconds >= 3600
      ? String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
      : String(format: "%02d:%02d", seconds / 60, seconds % 60)
  }

  private func addNotification(
    identifier: String, title: String, body: String, delay: Int?, announce: Bool = true,
    paused: Bool = false
  ) {
    let content = UNMutableNotificationContent()
    content.title = title
    content.body = body
    content.sound = announce ? .default : nil
    content.categoryIdentifier = paused ? "TIMER_PAUSED" : "TIMER"
    if !announce {
      content.userInfo["silentTimer"] = true
      if #available(iOS 15.0, *) { content.interruptionLevel = .passive }
    }
    let trigger = delay.map {
      UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(max(1, $0)), repeats: false)
    }
    UNUserNotificationCenter.current().add(
      UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
    )
  }

  private func clearTimerNotifications() {
    scheduleGeneration += 1
    let generation = scheduleGeneration
    let center = UNUserNotificationCenter.current()
    center.getPendingNotificationRequests { [weak self] requests in
      guard let self, generation == self.scheduleGeneration else { return }
      center.removePendingNotificationRequests(
        withIdentifiers: requests.map(\.identifier).filter { $0.hasPrefix(self.notificationPrefix) }
      )
    }
    center.getDeliveredNotifications { [weak self] notifications in
      guard let self, generation == self.scheduleGeneration else { return }
      center.removeDeliveredNotifications(
        withIdentifiers: notifications.map { $0.request.identifier }
          .filter { $0.hasPrefix(self.notificationPrefix) }
      )
    }
  }

  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    if notification.request.content.userInfo["silentTimer"] as? Bool == true {
      if #available(iOS 14.0, *) {
        completionHandler([.list])
      } else {
        completionHandler([])
      }
      return
    }
    if #available(iOS 14.0, *) {
      completionHandler([.banner, .sound])
    } else {
      completionHandler([.alert, .sound])
    }
  }

  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    let action: String?
    switch response.actionIdentifier {
    case "STOP_TIMER":
      action = "stopTimer"
    case "PAUSE_TIMER":
      action = "toggleTimerPause"
    case UNNotificationDefaultActionIdentifier
      where response.notification.request.identifier.hasPrefix(notificationPrefix):
      action = "openTimer"
    default:
      action = nil
    }
    if let action {
      if notificationActionsReady, let platformChannel {
        platformChannel.invokeMethod(action, arguments: nil)
      } else {
        UserDefaults.standard.set(action, forKey: "pending_notification_action")
      }
    }
    completionHandler()
  }
}
