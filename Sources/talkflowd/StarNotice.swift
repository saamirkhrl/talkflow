import AppKit
import UserNotifications

/// One macOS notification, once ever per Mac, asking for a star on GitHub.
///
/// It is posted 4 seconds after a dictation finishes (StatsStore.recordSession), and only once the user has
/// finished at least 20 dictations on at least 3 different days. Permission is asked at that moment, not at
/// launch, and the question is remembered first so it is never asked again whatever the answer. If it is
/// refused, nothing else happens. Clicking the notification opens the repo page in the default browser (GitHub
/// has no link that stars a repo in one click).
///
/// MeetingNotifier is the notification center's only delegate (set at launch) and hands notifications whose
/// identifier starts with "talkflow-star-" to the delegate methods below. This class registers no
/// notification categories.
final class StarNotice: NSObject, UNUserNotificationCenterDelegate {
    static let shared = StarNotice()
    private static let askedKey = "starPromptAsked"
    static let identifierPrefix = "talkflow-star-"
    static let minSessions = 20
    static let minDays = 3

    /// UNUserNotificationCenter raises an exception in a process that is not
    /// running from an app bundle (`swift run`, the self-tests), so there is
    /// no notification there.
    private var center: UNUserNotificationCenter? {
        guard Bundle.main.bundleIdentifier != nil, Bundle.main.bundleURL.pathExtension == "app" else { return nil }
        return .current()
    }

    /// Pure, for the self-test.
    static func shouldAsk(totalSessions: Int, daysUsed: Int, alreadyAsked: Bool) -> Bool {
        !alreadyAsked && totalSessions >= minSessions && daysUsed >= minDays
    }

    /// Main thread. Remembers that it asked first, so it is asked once whatever the user answers.
    func maybeAsk(totalSessions: Int, daysUsed: Int) {
        guard Self.shouldAsk(totalSessions: totalSessions, daysUsed: daysUsed,
                             alreadyAsked: UserDefaults.standard.bool(forKey: Self.askedKey)),
              let center else { return }
        UserDefaults.standard.set(true, forKey: Self.askedKey)
        center.requestAuthorization(options: [.alert]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = "Like talkflow?"
            content.body = "A star on GitHub helps other people find it. Click to open the repo."
            let request = UNNotificationRequest(identifier: Self.identifierPrefix + "1", content: content, trigger: nil)
            center.add(request) { error in
                if let error { print("talkflowd: star notification failed: \(error.localizedDescription)") }
            }
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        if response.notification.request.identifier.hasPrefix(Self.identifierPrefix) {
            DispatchQueue.main.async { NSWorkspace.shared.open(URL(string: "https://github.com/\(Updater.repository)")!) }
        }
        completionHandler()
    }

    /// Shown even while talkflow is the active app.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner])
    }
}
