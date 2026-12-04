import SwiftUI
import UIKit
import UserNotifications

/// Push notifications: registers this phone with Apple, hands the token to
/// the store to save, and turns a tapped notification into "open this post".
///
/// The server decides who gets what (the database queues a push per
/// recipient, respecting each member's switches in Settings); the app only
/// registers, shows, and routes.
@MainActor
final class PushManager: NSObject, ObservableObject {
    static let shared = PushManager()

    /// Hex device token from Apple, once registered.
    @Published private(set) var deviceToken: String?

    /// A post the member tapped a notification for, waiting to be opened.
    @Published var pendingPostID: UUID?
    /// A Find a time poll the member tapped a notification for.
    @Published var pendingPollID: UUID?
    /// An event the member tapped a notification for.
    @Published var pendingEventID: UUID?
    /// A page to open from a notification (the 1:1 nudge opens Calendly).
    @Published var pendingURL: URL?

    /// Sandbox for builds run from Xcode; production for TestFlight and the
    /// App Store. Must match the aps-environment the build was signed with.
    static var environment: String {
        #if DEBUG
        "sandbox"
        #else
        "production"
        #endif
    }

    func configure() {
        UNUserNotificationCenter.current().delegate = self
    }

    /// Asks once (the system remembers the answer), then registers. Returns
    /// whether notifications are allowed.
    @discardableResult
    func requestAuthorization() async -> Bool {
        let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])) ?? false
        if granted { UIApplication.shared.registerForRemoteNotifications() }
        return granted
    }

    /// Re-registers on each launch when already allowed: Apple can change a
    /// phone's token, and this keeps the saved one current.
    func registerIfAllowed() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            UIApplication.shared.registerForRemoteNotifications()
        default:
            break
        }
    }

    fileprivate func didRegister(_ token: Data) {
        deviceToken = token.map { String(format: "%02x", $0) }.joined()
    }

    fileprivate func handleTap(postID raw: String?, pollID: String?, eventID: String?, url: String?) {
        if let raw, let id = UUID(uuidString: raw) {
            pendingPostID = id
        } else if let pollID, let id = UUID(uuidString: pollID) {
            pendingPollID = id
        } else if let eventID, let id = UUID(uuidString: eventID) {
            pendingEventID = id
        } else if let url, let link = URL(string: url), link.scheme == "https" {
            pendingURL = link
        }
    }
}

extension PushManager: UNUserNotificationCenterDelegate {
    /// Show notifications even while 2CI is open.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let info = response.notification.request.content.userInfo
        let postID = info["post_id"] as? String
        let pollID = info["poll_id"] as? String
        let eventID = info["event_id"] as? String
        let url = info["url"] as? String
        await MainActor.run {
            PushManager.shared.handleTap(postID: postID, pollID: pollID, eventID: eventID, url: url)
        }
    }
}

/// UIKit hooks SwiftUI doesn't offer: the device token callbacks.
@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        PushManager.shared.configure()
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        PushManager.shared.didRegister(deviceToken)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        print("[2CI] Push registration failed: \(error.localizedDescription)")
    }
}
