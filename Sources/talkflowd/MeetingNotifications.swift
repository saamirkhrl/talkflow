import AppKit
import UserNotifications

/// A real macOS notification at the meeting reminder, in addition to the panel at the top right, so it
/// shows in Notification Center and follows Focus. Join and Notes only are buttons on the notification.
///
/// This is the notification center's only delegate (setUp, at launch). UpdateNotice also posts through the
/// center, so this hands notifications whose identifier starts with "talkflow-update-" on to it. StarNotice
/// does too, for "talkflow-star-".
final class MeetingNotifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = MeetingNotifier()
    private static let updatePrefix = "talkflow-update-"

    /// Title and link of the meeting the user chose to join.
    var onJoin: ((String, URL?) -> Void)?
    var onNotes: ((String) -> Void)?
    var onOpen: (() -> Void)?

    /// UNUserNotificationCenter raises an exception outside an app bundle (the self-tests run from .build),
    /// so every use goes through this.
    static var available: Bool {
        Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app" && !PreviewSandbox.active
    }

    /// At launch: takes the delegate and registers the buttons. Asks for nothing.
    func setUp() {
        guard Self.available else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let join = UNNotificationCategory(identifier: "meeting.join", actions: [
            UNNotificationAction(identifier: "join", title: "Join and take notes", options: [.foreground]),
            UNNotificationAction(identifier: "notes", title: "Notes only", options: [.foreground]),
        ], intentIdentifiers: [], options: [])
        let notes = UNNotificationCategory(identifier: "meeting.notes", actions: [
            UNNotificationAction(identifier: "notes", title: "Take notes", options: [.foreground]),
        ], intentIdentifiers: [], options: [])
        center.setNotificationCategories([join, notes])
    }

    /// Asks macOS once, when the user has turned meeting reminders on.
    func requestPermission() {
        guard Self.available else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
            print("talkflowd: meeting notifications \(granted ? "allowed" : "not allowed")")
        }
    }

    func post(_ meeting: UpcomingMeeting, now: Date = Date()) {
        guard Self.available else { return }
        let center = UNUserNotificationCenter.current()
        let made = Self.content(for: meeting, now: now)
        let content = UNMutableNotificationContent()
        content.title = made.title
        content.body = made.body
        content.categoryIdentifier = made.category
        content.userInfo = made.userInfo
        content.sound = .default
        center.add(UNNotificationRequest(identifier: meeting.id, content: content, trigger: nil)) { error in
            if let error { print("talkflowd: meeting notification failed: \(error.localizedDescription)") }
        }
    }

    func remove(_ id: String) {
        guard Self.available else { return }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [id])
    }

    struct Content: Equatable {
        let title: String
        let body: String
        let category: String
        let userInfo: [String: String]
    }

    /// Pure, for the self-test.
    static func content(for meeting: UpcomingMeeting, now: Date) -> Content {
        let when = CalendarLogic.when(meeting.start, now: now)
        var info = ["id": meeting.id, "title": meeting.displayTitle]
        if let link = meeting.link { info["url"] = link.url.absoluteString }
        return Content(title: meeting.displayTitle,
                       body: meeting.link.map { "\(when) · \($0.service)" } ?? when,
                       category: meeting.link != nil ? "meeting.join" : "meeting.notes",
                       userInfo: info)
    }

    // MARK: UNUserNotificationCenterDelegate

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        if notification.request.identifier.hasPrefix(Self.updatePrefix) {
            UpdateNotice.shared.userNotificationCenter(center, willPresent: notification, withCompletionHandler: completionHandler)
            return
        }
        if notification.request.identifier.hasPrefix(StarNotice.identifierPrefix) {
            StarNotice.shared.userNotificationCenter(center, willPresent: notification, withCompletionHandler: completionHandler)
            return
        }
        completionHandler([.banner, .list, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        if response.notification.request.identifier.hasPrefix(Self.updatePrefix) {
            UpdateNotice.shared.userNotificationCenter(center, didReceive: response, withCompletionHandler: completionHandler)
            return
        }
        if response.notification.request.identifier.hasPrefix(StarNotice.identifierPrefix) {
            StarNotice.shared.userNotificationCenter(center, didReceive: response, withCompletionHandler: completionHandler)
            return
        }
        let info = response.notification.request.content.userInfo
        let title = info["title"] as? String ?? ""
        let url = (info["url"] as? String).flatMap { URL(string: $0) }
        switch response.actionIdentifier {
        case "join": DispatchQueue.main.async { self.onJoin?(title, url) }
        case "notes": DispatchQueue.main.async { self.onNotes?(title) }
        case UNNotificationDefaultActionIdentifier: DispatchQueue.main.async { self.onOpen?() }
        default: break
        }
        completionHandler()
    }
}
