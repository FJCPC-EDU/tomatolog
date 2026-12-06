import Flutter
import UIKit
import UserNotifications
import AVFoundation

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let notificationPrefix = "tomatolog.timer."
  private var platformChannel: FlutterMethodChannel?
  private var notificationActionsReady = false
  private var scheduleGeneration = 0
  private let timerStateKey = "native_timer_state"
  private let timerActionsKey = "native_timer_actions"
  private var exportHandler: ((Bool) -> Void)?
  private var exportTempURL: URL?
  private var whiteNoisePlayer: AVAudioPlayer?
  private var nowMillis: Int { Int(Date().timeIntervalSince1970 * 1000) }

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
      // Share notification actions' queue so capture, commit and reads stay serialized.
      DispatchQueue.main.async {
        self?.handlePlatformCall(call, result: result)
      }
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
    case "startWhiteNoise":
      guard let arguments = call.arguments as? [String: Any],
        let data = arguments["bytes"] as? FlutterStandardTypedData
      else {
        result(FlutterError(code: "invalid_audio", message: "白噪音数据无效", details: nil))
        return
      }
      let volume = Float((arguments["volume"] as? NSNumber)?.doubleValue ?? 0.45)
      startWhiteNoise(data.data, volume: volume, result: result)
    case "stopWhiteNoise":
      stopWhiteNoise()
      result(nil)
    case "showGoalReminder":
      let arguments = call.arguments as? [String: Any]
      addNotification(
        identifier: "\(notificationPrefix)goal",
        title: (arguments?["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "番茄日志",
        body: arguments?["body"] as? String ?? "",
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
      endNativeTimer(clearActions: true)
      result(nil)
    case "completeTimer":
      scheduleGeneration += 1 // Invalidate an in-flight show, but retain the final notification.
      endNativeTimer(clearActions: true)
      result(nil)
    case "getTimerActions":
      let readAtMillis = nowMillis
      result(["actions": timerActions(), "readAtMillis": readAtMillis] as [String: Any])
    case "ackTimerActions":
      guard let throughId = call.arguments as? NSNumber,
        ["i", "q"].contains(String(cString: throughId.objCType)), throughId.intValue >= 0 else {
        result(FlutterError(code: "invalid_action_id", message: "动作编号无效", details: nil))
        return
      }
      UserDefaults.standard.set(timerActions().filter {
        integer($0["id"], fallback: 0) > throughId.intValue
      }, forKey: timerActionsKey)
      guard UserDefaults.standard.synchronize() else {
        result(FlutterError(code: "timer_action_ack_failed", message: "动作确认保存失败", details: nil))
        return
      }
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
    case "exportBackupFile":
      guard let arguments = call.arguments as? [String: Any],
        let fileName = arguments["fileName"] as? String, !fileName.isEmpty,
        let typed = arguments["bytes"] as? FlutterStandardTypedData
      else {
        result(FlutterError(code: "invalid_backup", message: "备份文件无效", details: nil))
        return
      }
      exportFile(fileName: fileName, data: typed.data, result: result)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func exportFile(
    fileName: String,
    data: Data,
    result: @escaping FlutterResult
  ) {
    if exportHandler != nil {
      result(FlutterError(code: "picker_busy", message: "文件保存器已打开", details: nil))
      return
    }
    guard let presenter = activeWindow()?.rootViewController else {
      result(false)
      return
    }
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
    do {
      try data.write(to: url, options: .atomic)
    } catch {
      result(
        FlutterError(code: "export_failed", message: error.localizedDescription, details: nil))
      return
    }
    exportTempURL = url
    exportHandler = result
    let picker = UIDocumentPickerViewController(url: url, in: .exportToService)
    picker.delegate = self
    presenter.present(picker, animated: true)
  }

  private func finishExport(_ succeeded: Bool) {
    guard let handler = exportHandler else { return }
    exportHandler = nil
    if let url = exportTempURL {
      try? FileManager.default.removeItem(at: url)
    }
    exportTempURL = nil
    handler(succeeded)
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
    let pause = UNNotificationAction(identifier: "PAUSE_TIMER", title: "暂停", options: [])
    let resume = UNNotificationAction(identifier: "RESUME_TIMER", title: "继续", options: [])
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
    let defaults = UserDefaults.standard
    let current = defaults.dictionary(forKey: timerStateKey)
    let now = nowMillis
    let snapshotAt = integer(arguments["snapshotAtMillis"], fallback: now)
    let sessionId = (arguments["sessionId"] as? String).flatMap { $0.isEmpty ? nil : $0 } ??
      current?["sessionId"] as? String ?? "legacy:\(now)"
    if sessionId == defaults.string(forKey: "native_timer_ended_session") ||
      snapshotAt < defaults.integer(forKey: "native_timer_cancelled_at") { return }
    if let current {
      if snapshotAt < integer(current["snapshotAtMillis"], fallback: 0) { return }
      if current["sessionId"] as? String == sessionId &&
        (timerActions().contains { $0["sessionId"] as? String == sessionId } ||
          snapshotAt <= integer(current["lastActionAtMillis"], fallback: 0)) { return }
    }
    var timer = arguments
    timer.removeValue(forKey: "icon") // UserDefaults stores only the native timer protocol.
    timer["sessionId"] = sessionId
    timer["snapshotAtMillis"] = snapshotAt
    timer["revision"] = max(now, integer(current?["revision"], fallback: 0) + 1)
    let sameSession = current?["sessionId"] as? String == sessionId
    let paused = timer["paused"] as? Bool == true
    let countUp = timer["countUp"] as? Bool == true
    let keepPaused = sameSession && paused && current?["paused"] as? Bool == true
    timer["timeBaseMillis"] = keepPaused ? current?["timeBaseMillis"] :
      integer(arguments["timeBaseMillis"], fallback: snapshotAt +
        (countUp ? -max(0, integer(timer["elapsedSeconds"], fallback: 0)) :
          max(0, integer(timer["remainingSeconds"], fallback: 0))) * 1000)
    timer["pausedAtMillis"] = keepPaused ? current?["pausedAtMillis"] : (paused ? snapshotAt : 0)
    timer["lastActionAtMillis"] = sameSession ? current?["lastActionAtMillis"] : 0
    timer["announceStart"] = current == nil && !paused && !countUp ||
      (current == nil && countUp && integer(timer["elapsedSeconds"], fallback: 0) == 0)
    defaults.set(timer, forKey: timerStateKey)
    replaceTimerSchedule(timer)
  }

  private func replaceTimerSchedule(_ timer: [String: Any], completion: (() -> Void)? = nil) {
    scheduleGeneration += 1
    let generation = scheduleGeneration
    let center = UNUserNotificationCenter.current()
    center.getPendingNotificationRequests { [weak self] requests in
      DispatchQueue.main.async {
        guard let self, generation == self.scheduleGeneration else { completion?(); return }
        center.removePendingNotificationRequests(withIdentifiers: requests.map(\.identifier).filter {
          $0.hasPrefix(self.notificationPrefix)
        })
        center.getDeliveredNotifications { [weak self] notifications in
          DispatchQueue.main.async {
            guard let self, generation == self.scheduleGeneration else { completion?(); return }
            center.removeDeliveredNotifications(withIdentifiers: notifications.map { $0.request.identifier }
              .filter { $0.hasPrefix(self.notificationPrefix) })
            self.addTimerSchedule(timer)
            completion?()
          }
        }
      }
    }
  }

  private func addTimerSchedule(_ arguments: [String: Any]) {
    let now = nowMillis
    guard let timer = advanceTimer(arguments, to: now) else { endNativeTimer(); return }
    let defaults = UserDefaults.standard
    defaults.set(timer, forKey: timerStateKey)
    let category = (timer["category"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "专注"
    let paused = timer["paused"] as? Bool == true
    let countUp = timer["countUp"] as? Bool == true
    let phase = timer["phase"] as? String ?? "running"
    let display = countUp || phase == "running" ? category : (phase == "interval" ? "休息" : "长休息")
    let seconds = integer(timer[countUp ? "elapsedSeconds" : "remainingSeconds"], fallback: 0)
    addNotification(
      identifier: "\(notificationPrefix)started",
      title: "\(display)\(paused ? " · 已暂停" : (countUp ? " · 正计时" : ""))",
      body: "\(countUp ? "已用时" : "剩余") \(timerTime(seconds))\(countUp ? " · 手动结束" : "")",
      delay: nil, announce: timer["announceStart"] as? Bool == true && !paused,
      paused: paused, timer: timer
    )
    defaults.set(true, forKey: "timer_notifications_active")
    defaults.set(countUp, forKey: "timer_notifications_count_up")
    defaults.set(paused, forKey: "timer_notifications_paused")
    defaults.removeObject(forKey: "timer_notifications_expire_at")
    if countUp || paused { return }
    var stage = timer
    // iOS permits 64 pending notifications. Reserve the last slot for completion.
    for index in 1...63 {
      if index == 63 {
        while let next = nextTimerStage(stage) { stage = next }
      }
      let deadline = integer(stage["timeBaseMillis"], fallback: now)
      let next = nextTimerStage(stage)
      let fromPhase = stage["phase"] as? String ?? "running"
      let toPhase = next?["phase"] as? String
      let title: String
      if next == nil { title = fromPhase == "longInterval" ? "长休息结束 · 专注完成" : "专注完成" }
      else if toPhase == "interval" { title = "专注结束 · 短休息开始" }
      else if toPhase == "longInterval" { title = "专注结束 · 长休息开始" }
      else { title = fromPhase == "running" ? "下一轮专注开始" : "休息结束 · 专注开始" }
      addNotification(identifier: "\(notificationPrefix)\(index)", title: title,
        body: "\(category) · 第 \(integer(stage["currentGroup"], fallback: 1)) 组，第 \(integer(stage["currentCycle"], fallback: 1)) 轮",
        delay: TimeInterval(deadline - now) / 1000, timer: timer)
      defaults.set(TimeInterval(deadline) / 1000, forKey: "timer_notifications_expire_at")
      guard let next else { break }
      stage = next
    }
  }

  private func nextTimerStage(_ timer: [String: Any]) -> [String: Any]? {
    if timer["countUp"] as? Bool == true || timer["paused"] as? Bool == true { return nil }
    var next = timer // sessionId remains the same across this entire run.
    let phase = timer["phase"] as? String ?? "running"
    let cycle = max(1, integer(timer["currentCycle"], fallback: 1))
    let cycles = max(1, integer(timer["cycleCount"], fallback: 1))
    let group = max(1, integer(timer["currentGroup"], fallback: 1))
    let groups = max(1, integer(timer["groupCount"], fallback: 1))
    let focus = max(0, integer(timer["focusSeconds"], fallback: 0))
    let shortBreak = max(0, integer(timer["intervalSeconds"], fallback: 0))
    let longBreak = max(0, integer(timer["longIntervalSeconds"], fallback: 0))
    let duration: Int
    if phase == "interval" {
      next["phase"] = "running"; next["currentCycle"] = cycle + 1; duration = focus
    } else if phase == "longInterval" {
      guard group < groups else { return nil }
      next["phase"] = "running"; next["currentGroup"] = group + 1; next["currentCycle"] = 1; duration = focus
    } else if cycle < cycles {
      if shortBreak > 0 { next["phase"] = "interval"; duration = shortBreak }
      else { next["currentCycle"] = cycle + 1; duration = focus }
    } else if groups > 1 && longBreak > 0 {
      next["phase"] = "longInterval"; duration = longBreak
    } else if group < groups {
      next["phase"] = "running"; next["currentGroup"] = group + 1; next["currentCycle"] = 1; duration = focus
    } else { return nil }
    next["remainingSeconds"] = duration
    next["timeBaseMillis"] = integer(timer["timeBaseMillis"], fallback: nowMillis) + duration * 1000
    return next
  }

  private func advanceTimer(_ input: [String: Any], to now: Int) -> [String: Any]? {
    var timer = input
    if timer["paused"] as? Bool == true { return timer }
    if timer["countUp"] as? Bool == true {
      timer["elapsedSeconds"] = max(0, (now - integer(timer["timeBaseMillis"], fallback: now)) / 1000)
      return timer
    }
    while integer(timer["timeBaseMillis"], fallback: now) <= now {
      guard let next = nextTimerStage(timer) else { return nil }
      timer = next
    }
    timer["remainingSeconds"] = max(0, (integer(timer["timeBaseMillis"], fallback: now) - now + 999) / 1000)
    return timer
  }

  private func timerActions() -> [[String: Any]] {
    UserDefaults.standard.array(forKey: timerActionsKey) as? [[String: Any]] ?? []
  }

  private func endNativeTimer(clearActions: Bool = false) {
    let defaults = UserDefaults.standard
    let sessionId = defaults.dictionary(forKey: timerStateKey)?["sessionId"] as? String
    defaults.set(sessionId, forKey: "native_timer_ended_session")
    defaults.set(nowMillis, forKey: "native_timer_cancelled_at")
    defaults.removeObject(forKey: timerStateKey)
    if clearActions { defaults.removeObject(forKey: timerActionsKey) }
    defaults.set(false, forKey: "timer_notifications_active")
    defaults.set(false, forKey: "timer_notifications_count_up")
    defaults.set(false, forKey: "timer_notifications_paused")
    defaults.removeObject(forKey: "timer_notifications_expire_at")
    defaults.synchronize()
  }

  private func applyTimerPause(_ response: UNNotificationResponse, paused: Bool, completion: @escaping () -> Void) {
    let defaults = UserDefaults.standard
    let info = response.notification.request.content.userInfo
    guard let current = defaults.dictionary(forKey: timerStateKey),
      let sessionId = current["sessionId"] as? String,
      info["sessionId"] as? String == sessionId,
      integer(info["revision"], fallback: -1) == integer(current["revision"], fallback: 0),
      (current["paused"] as? Bool == true) != paused else { completion(); return }
    let now = nowMillis
    guard var timer = advanceTimer(current, to: now) else {
      clearTimerNotifications(); endNativeTimer(); completion(); return
    }
    if paused { timer["pausedAtMillis"] = now }
    else {
      timer["timeBaseMillis"] = integer(timer["timeBaseMillis"], fallback: now) +
        max(0, now - integer(timer["pausedAtMillis"], fallback: now))
      timer["pausedAtMillis"] = 0
    }
    timer["paused"] = paused
    timer["revision"] = max(now, integer(current["revision"], fallback: 0) + 1)
    timer["lastActionAtMillis"] = now
    timer["announceStart"] = false
    let id = max(now, defaults.integer(forKey: "native_timer_last_action_id") + 1)
    defaults.set(timer, forKey: timerStateKey)
    defaults.set(timerActions() + [["id": id, "atMillis": now, "paused": paused, "sessionId": sessionId]],
      forKey: timerActionsKey)
    defaults.set(id, forKey: "native_timer_last_action_id")
    guard defaults.synchronize() else { completion(); return }
    replaceTimerSchedule(timer) { [weak self] in
      if let self, self.notificationActionsReady {
        self.platformChannel?.invokeMethod("timerActionsChanged", arguments: nil)
      }
      completion()
    }
  }

  private func integer(_ value: Any?, fallback: Int) -> Int {
    (value as? NSNumber)?.intValue ?? fallback
  }

  private func timerTime(_ seconds: Int) -> String {
    seconds >= 3600
      ? String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
      : String(format: "%02d:%02d", seconds / 60, seconds % 60)
  }

  private func startWhiteNoise(
    _ data: Data, volume: Float, result: @escaping FlutterResult
  ) {
    let clamped = max(0, min(1, volume))
    if let player = whiteNoisePlayer, player.isPlaying {
      player.volume = clamped
      result(nil)
      return
    }
    stopWhiteNoise()
    do {
      let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("tomatolog-white-noise.wav")
      try data.write(to: url, options: .atomic)
      let session = AVAudioSession.sharedInstance()
      // Ambient keeps other audio playing and respects the silent switch.
      try session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
      try session.setActive(true)
      let player = try AVAudioPlayer(contentsOf: url)
      player.numberOfLoops = -1
      player.volume = clamped
      player.play()
      whiteNoisePlayer = player
      result(nil)
    } catch {
      result(
        FlutterError(
          code: "white_noise_failed", message: error.localizedDescription, details: nil))
    }
  }

  private func stopWhiteNoise() {
    whiteNoisePlayer?.stop()
    whiteNoisePlayer = nil
  }

  private func addNotification(
    identifier: String, title: String, body: String, delay: TimeInterval?, announce: Bool = true,
    paused: Bool = false, timer: [String: Any]? = nil
  ) {
    let content = UNMutableNotificationContent()
    content.title = title
    content.body = body
    content.sound = announce ? .default : nil
    content.categoryIdentifier = paused ? "TIMER_PAUSED" : "TIMER"
    if let timer {
      content.userInfo["sessionId"] = timer["sessionId"]
      content.userInfo["revision"] = timer["revision"]
    }
    if !announce {
      content.userInfo["silentTimer"] = true
      if #available(iOS 15.0, *) { content.interruptionLevel = .passive }
    }
    let trigger = delay.map {
      UNTimeIntervalNotificationTrigger(timeInterval: max(0.001, $0), repeats: false)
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
      DispatchQueue.main.async {
        guard let self, generation == self.scheduleGeneration else { return }
        center.removePendingNotificationRequests(
          withIdentifiers: requests.map(\.identifier).filter { $0.hasPrefix(self.notificationPrefix) }
        )
      }
    }
    center.getDeliveredNotifications { [weak self] notifications in
      DispatchQueue.main.async {
        guard let self, generation == self.scheduleGeneration else { return }
        center.removeDeliveredNotifications(
          withIdentifiers: notifications.map { $0.request.identifier }
            .filter { $0.hasPrefix(self.notificationPrefix) }
        )
      }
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
    DispatchQueue.main.async {
      if response.actionIdentifier == "PAUSE_TIMER" || response.actionIdentifier == "RESUME_TIMER" {
        self.applyTimerPause(response, paused: response.actionIdentifier == "PAUSE_TIMER",
          completion: completionHandler)
        return
      }
      let action: String?
      switch response.actionIdentifier {
      case "STOP_TIMER":
        action = "stopTimer"
      case UNNotificationDefaultActionIdentifier
        where response.notification.request.identifier.hasPrefix(self.notificationPrefix):
        action = "openTimer"
      default:
        action = nil
      }
      if let action {
        if self.notificationActionsReady, let platformChannel = self.platformChannel {
          platformChannel.invokeMethod(action, arguments: nil)
        } else {
          UserDefaults.standard.set(action, forKey: "pending_notification_action")
        }
      }
      completionHandler()
    }
  }
}

extension AppDelegate: UIDocumentPickerDelegate {
  func documentPicker(
    _ controller: UIDocumentPickerViewController,
    didPickDocumentsAt urls: [URL]
  ) {
    finishExport(!urls.isEmpty)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    finishExport(false)
  }
}
