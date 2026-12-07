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
    /// A member's profile to open (a new member joined).
    @Published var pendingMemberID: UUID?
    /// Bumped after an RSVP made from a notification's buttons, so the
    /// Events tab reloads.
    @Published var rsvpsChanged = 0

    /// The signed-in session, when the app's screens are up. Buttons pressed
    /// on a notification while 2CI isn't running restore it from the Keychain.
    weak var auth: AuthManager?

    // Notification buttons (categories the server names in each push).
    nonisolated static let rsvpCategory = "event_rsvp"
    nonisolated static let joinCategory = "event_join"
    nonisolated static let goingAction = "GOING"
    nonisolated static let notGoingAction = "NOT_GOING"
    nonisolated static let joinAction = "JOIN"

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
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        // Going and Can't make it answer without opening the app (after Face
        // ID if the phone is locked). Join opens the video call.
        let going = UNNotificationAction(identifier: Self.goingAction, title: "Going", options: [.authenticationRequired])
        let notGoing = UNNotificationAction(identifier: Self.notGoingAction, title: "Can't make it", options: [.authenticationRequired])
        let join = UNNotificationAction(identifier: Self.joinAction, title: "Join", options: [.foreground])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.rsvpCategory, actions: [going, notGoing], intentIdentifiers: []),
            UNNotificationCategory(identifier: Self.joinCategory, actions: [join], intentIdentifiers: [])
        ])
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

    fileprivate func handleTap(postID raw: String?, pollID: String?, eventID: String?, url: String?, memberID: String?) {
        if let memberID, let id = UUID(uuidString: memberID) {
            pendingMemberID = id
        } else if let raw, let id = UUID(uuidString: raw) {
            pendingPostID = id
        } else if let pollID, let id = UUID(uuidString: pollID) {
            pendingPollID = id
        } else if let eventID, let id = UUID(uuidString: eventID) {
            pendingEventID = id
        } else if let url, let link = URL(string: url), link.scheme == "https" {
            pendingURL = link
        }
    }

    /// A client for work done straight from a notification.
    private var client: SupabaseClient { SupabaseClient(auth: auth ?? AuthManager()) }

    /// Going or Can't make it, pressed on an event notification.
    fileprivate func respond(eventID: UUID, going: Bool) async {
        do {
            let client = client
            let me = try await client.rpc("current_profile_id", as: UUID?.self)
            guard let me else { return }
            try await client.upsert(into: "event_rsvps", values: [
                "event_id": .uuid(eventID),
                "member_profile_id": .uuid(me),
                "response": .string(going ? "going" : "not_going")
            ], onConflict: "event_id,member_profile_id")
            rsvpsChanged += 1
        } catch {
            print("[2CI] RSVP from notification failed: \(error.localizedDescription)")
        }
    }

    /// Counts that a push was opened, by type only. Nobody is recorded.
    fileprivate func countOpen(topic: String?) async {
        guard let topic else { return }
        try? await client.rpc("record_push_open", params: ["p_topic": .string(topic)])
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
        let memberID = info["member_id"] as? String
        let topic = info["topic"] as? String
        let action = response.actionIdentifier

        switch action {
        case PushManager.goingAction, PushManager.notGoingAction:
            guard let eventID, let id = UUID(uuidString: eventID) else { return }
            await PushManager.shared.respond(eventID: id, going: action == PushManager.goingAction)
            await PushManager.shared.countOpen(topic: topic)
        case PushManager.joinAction:
            if let url, let link = URL(string: url), link.scheme == "https" {
                await MainActor.run { UIApplication.shared.open(link) }
            }
            await PushManager.shared.countOpen(topic: topic)
        case UNNotificationDefaultActionIdentifier:
            await MainActor.run {
                PushManager.shared.handleTap(postID: postID, pollID: pollID, eventID: eventID, url: url, memberID: memberID)
            }
            await PushManager.shared.countOpen(topic: topic)
        default:
            break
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

// MARK: - Push settings in the store

extension AppStore {
    /// The phone's time zone, the member's choice for main-feed posts, and the
    /// conversations they muted. Quiet if the server isn't ready for them yet.
    func loadPushSettings() async {
        guard !isDemo else { return }
        try? await client.rpc("set_my_time_zone", params: ["p_time_zone": .string(TimeZone.current.identifier)])
        do {
            let rows = try await client.select([PushSettingsRow].self, from: "member_push_settings", query: [
                "select": "post_delivery,summary_time"
            ])
            if let row = rows.first {
                postDelivery = PostDelivery(rawValue: row.postDelivery) ?? .live
                let parts = row.summaryTime.split(separator: ":").compactMap { Int($0) }
                if parts.count >= 2 { summaryMinutes = parts[0] * 60 + parts[1] }
            }
            let mutes = try await client.select([MuteRow].self, from: "conversation_mutes", query: ["select": "post_id"])
            mutedPosts = Set(mutes.map(\.postId))
        } catch {
            print("[2CI] Push settings not loaded: \(error)")
        }
    }

    func setPostDelivery(_ delivery: PostDelivery, minutes: Int) async throws {
        let previous = (postDelivery, summaryMinutes)
        postDelivery = delivery
        summaryMinutes = minutes
        guard !isDemo else { return }
        do {
            try await client.rpc("set_my_post_delivery", params: [
                "p_delivery": .string(delivery.rawValue),
                "p_time": .string(String(format: "%02d:%02d", minutes / 60, minutes % 60))
            ])
        } catch {
            (postDelivery, summaryMinutes) = previous
            throw error
        }
    }

    func isMuted(_ postID: UUID) -> Bool { mutedPosts.contains(postID) }

    /// Mutes or unmutes replies in one conversation.
    func setMuted(_ muted: Bool, postID: UUID) async throws {
        guard let me = currentMember else { return }
        if !isDemo {
            if muted {
                try await client.insertIgnoringDuplicates(into: "conversation_mutes", rows: [[
                    "member_profile_id": .uuid(me.id),
                    "post_id": .uuid(postID)
                ]])
            } else {
                try await client.delete(from: "conversation_mutes", filter: [
                    "member_profile_id": "eq.\(me.id.uuidString.lowercased())",
                    "post_id": "eq.\(postID.uuidString.lowercased())"
                ], allowNone: true)
            }
        }
        if muted { mutedPosts.insert(postID) } else { mutedPosts.remove(postID) }
    }

    /// After Going or Can't make it on a notification: show the new answer.
    func reloadEvents() async {
        guard !isDemo, let id = currentMember?.id else { return }
        await loadEvents(profileID: id)
    }
}

private struct PushSettingsRow: Decodable {
    let postDelivery: String
    let summaryTime: String
}

private struct MuteRow: Decodable {
    let postId: UUID
}
