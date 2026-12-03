import Foundation

/// What the app reports for the portal's metrics (database migration 0006).
///
/// Only the kind of activity is sent. Never which post was opened or whose
/// profile was viewed: the database stores a count per kind per day.
enum ActivityKind: String {
    case visit
    case postOpened = "post_opened"
    case profileViewed = "profile_viewed"
    case profileEdited = "profile_edited"
}

/// Decides when a stretch of using the app counts as a real visit.
///
/// A visit starts when the app comes to the foreground. Coming back within 30
/// minutes continues the same visit. It counts, once, when the member opens a
/// post or a profile, does anything (posts, replies, edits, sends feedback),
/// or keeps the app open for 30 seconds. Opening and leaving right away
/// doesn't count.
@MainActor
final class VisitTracker {
    static let sameVisitWindow: TimeInterval = 30 * 60
    static let dwell: TimeInterval = 30

    /// Sends one event; returns whether it was sent (false before the app has
    /// loaded live data, or in demo mode).
    private let send: (ActivityKind) async -> Bool

    private var visitStartedAt: Date?
    private var leftAt: Date?
    private var counted = false
    private var dwellTimer: Task<Void, Never>?

    init(send: @escaping (ActivityKind) async -> Bool) {
        self.send = send
    }

    func appBecameActive(now: Date = Date()) {
        if visitStartedAt == nil || leftAt.map({ now.timeIntervalSince($0) > Self.sameVisitWindow }) ?? false {
            visitStartedAt = now
            counted = false
        }
        leftAt = nil
        startDwellTimer()
    }

    func appLeft(now: Date = Date()) {
        leftAt = now
        dwellTimer?.cancel()
        dwellTimer = nil
    }

    /// Something the database counts (a post or profile opened, a profile edit).
    func record(_ kind: ActivityKind) {
        Task {
            _ = await send(kind)
            await qualify()
        }
    }

    /// Something already stored elsewhere (a post, a reply, feedback). Makes
    /// the visit count without sending anything else.
    func didAct() {
        Task { await qualify() }
    }

    private func startDwellTimer() {
        dwellTimer?.cancel()
        guard !counted else { return }
        dwellTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.dwell))
            guard !Task.isCancelled else { return }
            await self?.qualify()
        }
    }

    private func qualify() async {
        guard !counted, visitStartedAt != nil else { return }
        counted = true
        let sent = await send(.visit)
        if !sent {
            // Not live yet (still loading, or signed out): try again on the
            // next thing the member does.
            counted = false
        }
    }
}
