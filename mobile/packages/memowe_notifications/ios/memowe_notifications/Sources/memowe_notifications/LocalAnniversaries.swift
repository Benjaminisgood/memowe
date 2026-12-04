import Flutter
import Foundation
import UserNotifications

final class LocalAnniversaries {
    private static let prefix = "memowe.anniversary."
    private var last: Task<Void, Never>?

    // Serialize updates and clears so an old asynchronous rebuild cannot restore reminders after leaving.
    func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let previous = last
        last = Task { @MainActor in
            await previous?.value
            let center = UNUserNotificationCenter.current()
            do {
                if call.method == "clearAnniversaries" {
                    await clear(center)
                } else {
                    guard let args = call.arguments as? [String: Any],
                          let entries = args["anniversaries"] as? [[String: Any]] else {
                        result(FlutterError(code: "invalid", message: "缺少纪念日列表", details: nil))
                        return
                    }
                    let settings = await center.notificationSettings()
                    var allowed = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
                    if !allowed && settings.authorizationStatus == .notDetermined && args["requestPermission"] as? Bool == true {
                        allowed = try await center.requestAuthorization(options: [.alert, .sound])
                    }
                    if !allowed {
                        result(FlutterError(code: "permission", message: "系统未允许纪念日通知", details: nil))
                        return
                    }
                    let events = AnniversaryDate.upcoming(entries, now: Date(), timeZone: .current, limit: 48)
                    let desired = Set(events.map { Self.prefix + $0.id })
                    let pending = await center.pendingNotificationRequests()
                    center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier)
                        .filter { $0.hasPrefix(Self.prefix) && !desired.contains($0) })
                    let existing = Dictionary(uniqueKeysWithValues: pending.map { ($0.identifier, $0) })
                    for event in events {
                        let identifier = Self.prefix + event.id
                        if let trigger = existing[identifier]?.trigger as? UNCalendarNotificationTrigger,
                           trigger.dateComponents.year == event.components.year,
                           trigger.dateComponents.month == event.components.month,
                           trigger.dateComponents.day == event.components.day,
                           trigger.dateComponents.hour == event.components.hour { continue }
                        let body = UNMutableNotificationContent()
                        body.title = "Memowe"
                        body.body = "今天有你们的纪念日"
                        body.sound = .default
                        let trigger = UNCalendarNotificationTrigger(dateMatching: event.components, repeats: false)
                        try await center.add(UNNotificationRequest(identifier: identifier, content: body, trigger: trigger))
                    }
                }
                result(nil)
            } catch {
                result(FlutterError(code: "schedule", message: error.localizedDescription, details: nil))
            }
        }
    }

    private func clear(_ center: UNUserNotificationCenter) async {
        let waiting = await center.pendingNotificationRequests()
        center.removePendingNotificationRequests(withIdentifiers: waiting.map(\.identifier).filter { $0.hasPrefix(Self.prefix) })
        let delivered = await center.deliveredNotifications()
        center.removeDeliveredNotifications(withIdentifiers: delivered.map(\.request.identifier).filter { $0.hasPrefix(Self.prefix) })
    }
}
