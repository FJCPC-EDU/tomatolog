import Cocoa
import FlutterMacOS
import UserNotifications

class MainFlutterWindow: NSWindow, UNUserNotificationCenterDelegate {
  private var desktopChannel: FlutterMethodChannel?
  private var awakeActivity: NSObjectProtocol?

  override func awakeFromNib() {
    let controller = FlutterViewController()
    let windowFrame = frame
    contentViewController = controller
    setFrame(windowFrame, display: true)
    RegisterGeneratedPlugins(registry: controller)
    UNUserNotificationCenter.current().delegate = self
    desktopChannel = FlutterMethodChannel(name: "tomatolog/desktop", binaryMessenger: controller.engine.binaryMessenger)
    desktopChannel?.setMethodCallHandler { [weak self] call, result in
      if call.method == "setKeepScreenOn" {
        if let activity = self?.awakeActivity { ProcessInfo.processInfo.endActivity(activity) }
        self?.awakeActivity = (call.arguments as? Bool == true) ? ProcessInfo.processInfo.beginActivity(options: [.idleSystemSleepDisabled, .idleDisplaySleepDisabled], reason: "Focus timer") : nil
        result(nil)
        return
      }
      guard call.method == "notify", let args = call.arguments as? [String: String] else {
        result(FlutterMethodNotImplemented)
        return
      }
      let center = UNUserNotificationCenter.current()
      center.requestAuthorization(options: [.alert, .sound, .badge]) { allowed, error in
        guard allowed, error == nil else {
          DispatchQueue.main.async { NSSound.beep(); result(false) }
          return
        }
        let content = UNMutableNotificationContent()
        content.title = args["title"] ?? "Tomatolog"
        content.body = args["body"] ?? ""
        content.sound = .default
        center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)) { error in
          DispatchQueue.main.async { result(error == nil) }
        }
      }
    }
    super.awakeFromNib()
  }

  func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
    if #available(macOS 11.0, *) {
      completionHandler([.banner, .sound])
    } else {
      completionHandler([.alert, .sound])
    }
  }
}
