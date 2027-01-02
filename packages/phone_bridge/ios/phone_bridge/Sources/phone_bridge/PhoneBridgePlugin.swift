import Flutter
import UIKit
import UserNotifications

/// Local reminders and region formats. The phone holds the reminders, so
/// they fire with the app closed and after a restart. Nothing leaves the
/// phone: there is no push token and no server.
public class PhoneBridgePlugin: NSObject, FlutterPlugin, UNUserNotificationCenterDelegate {
  /// One instance from launch on: iOS hands over the tap that opened the app
  /// before Flutter has started.
  private static let shared = PhoneBridgePlugin()

  private var channel: FlutterMethodChannel?
  private var launchTap: String?
  private var dartIsListening = false
  private var center: UNUserNotificationCenter { UNUserNotificationCenter.current() }

  /// Call first thing in didFinishLaunching.
  public static func prepare() {
    UNUserNotificationCenter.current().delegate = shared
  }

  public static func register(with registrar: FlutterPluginRegistrar) {
    let c = FlutterMethodChannel(name: "widdle/phone_bridge", binaryMessenger: registrar.messenger())
    shared.channel = c
    shared.dartIsListening = false
    registrar.addMethodCallDelegate(shared, channel: c)
    let n = NotificationCenter.default
    for name in [NSLocale.currentLocaleDidChangeNotification, NSNotification.Name.NSSystemTimeZoneDidChange] {
      n.removeObserver(shared, name: name, object: nil)
      n.addObserver(shared, selector: #selector(phoneChanged), name: name, object: nil)
    }
  }

  @objc private func phoneChanged() {
    DispatchQueue.main.async { self.channel?.invokeMethod("phoneChanged", arguments: nil) }
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    func done(_ v: Any?) { DispatchQueue.main.async { result(v) } }
    switch call.method {
    case "permission":
      permission(done)
    case "askPermission":
      center.requestAuthorization(options: [.alert, .sound]) { _, _ in self.permission(done) }
    case "replaceAll":
      replaceAll(call.arguments as? [String: Any] ?? [:], result)
    case "pending":
      center.getPendingNotificationRequests { all in
        var out: [String: Int64] = [:]
        for r in all {
          // A time that has gone by has no next date and will never show.
          if let at = (r.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() {
            out[r.identifier] = Int64((at.timeIntervalSince1970 * 1000).rounded())
          }
        }
        done(out)
      }
    case "delivered":
      center.getDeliveredNotifications { all in done(all.map { $0.request.identifier }) }
    case "openSettings":
      // Straight to this app's notifications page where iOS has a way there.
      var page = UIApplication.openSettingsURLString
      if #available(iOS 16.0, *) { page = UIApplication.openNotificationSettingsURLString }
      if let url = URL(string: page) { UIApplication.shared.open(url) }
      result(nil)
    case "launchTap":
      dartIsListening = true
      let t = launchTap
      launchTap = nil
      result(t)
    case "region":
      result(region())
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func permission(_ done: @escaping (Any?) -> Void) {
    center.getNotificationSettings { s in
      switch s.authorizationStatus {
      case .notDetermined: done("notAsked")
      case .denied: done("denied")
      default: done("allowed")
      }
    }
  }

  private func replaceAll(_ args: [String: Any], _ result: @escaping FlutterResult) {
    let plan = args["plan"] as? [[String: Any]] ?? []
    let keep = Set(args["keep"] as? [String] ?? [])
    let wanted = Set(plan.compactMap { $0["id"] as? String })
    let center = self.center
    center.getPendingNotificationRequests { old in
      center.removePendingNotificationRequests(withIdentifiers: old.map { $0.identifier }.filter { !wanted.contains($0) })
      center.getDeliveredNotifications { shown in
        center.removeDeliveredNotifications(
          withIdentifiers: shown.map { $0.request.identifier }.filter { !keep.contains($0) })
        let group = DispatchGroup()
        let lock = NSLock()
        var firstError: Error?
        for r in plan {
          guard let id = r["id"] as? String else { continue }
          let c = UNMutableNotificationContent()
          c.title = r["title"] as? String ?? ""
          c.body = r["body"] as? String ?? ""
          c.sound = .default
          c.userInfo = ["open": r["open"] as? String ?? ""]
          var when = DateComponents()
          if let ms = (r["atMs"] as? NSNumber)?.doubleValue {
            // A moment: pinned in UTC, so a trip or a clock change can't move it.
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = TimeZone(identifier: "UTC")!
            when = utc.dateComponents([.year, .month, .day, .hour, .minute, .second], from: Date(timeIntervalSince1970: ms / 1000))
            when.timeZone = utc.timeZone
            when.calendar = utc
          } else {
            // A wall-clock time: no zone, so it follows the phone. A calendar
            // carries a zone of its own, so one is set only when the phone
            // counts years another way (Buddhist, Japanese).
            if Calendar.current.identifier != .gregorian {
              var g = Calendar(identifier: .gregorian)
              g.timeZone = TimeZone.autoupdatingCurrent
              when.calendar = g
            }
            when.year = (r["y"] as? NSNumber)?.intValue
            when.month = (r["mo"] as? NSNumber)?.intValue
            when.day = (r["d"] as? NSNumber)?.intValue
            when.hour = (r["h"] as? NSNumber)?.intValue
            when.minute = (r["mi"] as? NSNumber)?.intValue
          }
          group.enter()
          // The same id replaces the one waiting, so an edit never doubles.
          center.add(UNNotificationRequest(identifier: id, content: c, trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false))) { e in
            if let e = e { lock.lock(); firstError = firstError ?? e; lock.unlock() }
            group.leave()
          }
        }
        group.notify(queue: .main) {
          if let e = firstError {
            result(FlutterError(code: "schedule", message: e.localizedDescription, details: nil))
          } else {
            result(nil)
          }
        }
      }
    }
  }

  private func region() -> [String: Any] {
    let here = Locale.autoupdatingCurrent
    let short = DateFormatter()
    short.locale = here
    short.dateStyle = .short
    short.timeStyle = .none
    let clock = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: here) ?? "h a"
    return [
      "date": short.dateFormat ?? "M/d/yy",
      "monthDay": DateFormatter.dateFormat(fromTemplate: "MMMd", options: 0, locale: here) ?? "MMM d",
      "use24h": !clock.contains("a"),
      "firstWeekday": Calendar.autoupdatingCurrent.firstWeekday,
    ]
  }

  // MARK: UNUserNotificationCenterDelegate

  /// With the app open, a reminder still shows as a banner.
  public func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    if #available(iOS 14.0, *) { done([.banner, .list, .sound]) } else { done([.alert, .sound]) }
  }

  public func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
    withCompletionHandler done: @escaping () -> Void
  ) {
    let open = response.notification.request.content.userInfo["open"] as? String ?? ""
    DispatchQueue.main.async {
      if self.dartIsListening, let c = self.channel {
        c.invokeMethod("tapped", arguments: open)
      } else {
        self.launchTap = open
      }
      done()
    }
  }
}
