import Foundation

enum MemberRole: String, CaseIterable, Identifiable {
    case member = "Member"
    case council = "Council"
    case admin = "Admin"

    var id: String { rawValue }

    init(databaseValue: String) {
        switch databaseValue {
        case "admin": self = .admin
        case "council": self = .council
        default: self = .member
        }
    }
}

/// One permission per action, mirroring `public.role_permissions` in the
/// backend. Views ask `store.can(.feedPost)`, never `role == .admin`, so
/// Council can diverge from Member later by changing database rows only.
enum Permission: String, CaseIterable {
    case directoryRead = "directory.read"
    case feedRead = "feed.read"
    case feedPost = "feed.post"
    case feedReply = "feed.reply"
    case feedAnnounce = "feed.announce"
    case feedModerate = "feed.moderate"
    case cohortRead = "cohort.read"
    case cohortPost = "cohort.post"
    case cohortReadAll = "cohort.read_all"
    case cohortPostAll = "cohort.post_all"
    case profileEdit = "profile.edit"
}

/// Pick limits Mark set on 3 December 2026. The database enforces the same
/// numbers in `enforce_pick_limits()`.
enum PickLimits {
    static let challenges = 2
    static let goals = 3
}

/// A challenge ("the hard thing right now"), stored as an affinity label.
struct AffinityLabel: Identifiable, Hashable {
    let id: UUID
    let name: String
    var sortOrder: Int = 0
}

struct Goal: Identifiable, Hashable {
    let id: UUID
    let name: String
    var sortOrder: Int = 0
}

struct CohortSummary: Identifiable, Hashable {
    let id: UUID
    let number: Int
    let name: String
    let city: String
    let startsOn: Date?
    let endsOn: Date?
    let status: String
    /// Set by admins in the portal, or blank.
    var emoji: String = ""
    /// The Council's private space (migration 0023): not a cohort, has no
    /// number or dates, and is for everyone whose role is Council.
    var isCouncil = false

    /// The Council's space. `number` is 0 so it sorts after every cohort.
    static func council(id: UUID, emoji: String = "") -> CohortSummary {
        CohortSummary(id: id, number: 0, name: "Council", city: "", startsOn: nil, endsOn: nil,
                      status: "active", emoji: emoji, isCouncil: true)
    }

    /// "🌵 Scottsdale", or just the city when the cohort has no emoji.
    /// "The Council" for the Council.
    var cityLabel: String {
        let place = isCouncil ? "The Council" : city
        return emoji.isEmpty ? place : "\(emoji) \(place)"
    }

    /// "Cohort 2 · 🌵 Scottsdale", or "The Council".
    var shortLabel: String { isCouncil ? cityLabel : "Cohort \(number) · \(cityLabel)" }

    /// "Cohort 2" or "the Council", for running text.
    var spaceName: String { isCouncil ? "the Council" : "Cohort \(number)" }

    /// "2–4 Feb 2027", or nil when dates are not set yet.
    ///
    /// A cohort that has already happened shows only its month: "Feb 2026".
    /// Upcoming and running cohorts keep their real dates, so members can
    /// point a friend at them.
    var dateRange: String? {
        guard let startsOn else { return nil }
        return hasHappened ? CohortDates.monthYear(startsOn) : CohortDates.format(start: startsOn, end: endsOn)
    }

    /// Over, by its status or by its last day being before today.
    var hasHappened: Bool {
        if status == "completed" { return true }
        guard let last = endsOn ?? startsOn else { return false }
        return CohortDates.isBeforeToday(last)
    }
}

struct Member: Identifiable, Hashable {
    let id: UUID
    var name: String
    let role: MemberRole
    var title: String
    var company: String
    var city: String
    var state: String = ""
    var county: String = ""
    /// Metro area, derived by the database from the city. Never typed.
    var area: String = ""
    var latitude: Double?
    var longitude: Double?
    /// Their first (lowest-numbered) cohort.
    var cohort: CohortSummary?
    /// Every cohort they're in, lowest number first. Some Council members
    /// are in several. Empty when the database only gave `cohort`.
    var cohorts: [CohortSummary] = []
    var function: String
    var headline: String = ""
    var linkedinURL: String = ""
    var avatarURL: String = ""
    var challenges: [AffinityLabel]
    var goals: [Goal] = []
    var email: String
    /// nil when hidden by its owner (the database withholds the row).
    var phone: String?
    var hidePhone = false
    var onboardingCompletedAt: Date?

    var allCohorts: [CohortSummary] { cohorts.isEmpty ? [cohort].compactMap { $0 } : cohorts }

    func isIn(_ cohort: CohortSummary) -> Bool {
        cohort.isCouncil ? role == .council : allCohorts.contains { $0.id == cohort.id }
    }

    /// "Cohort 2 · 🌵 Scottsdale", or "Cohorts 2 and 4" for several.
    var cohortLabel: String {
        let all = allCohorts
        switch all.count {
        case 0: return role == .council ? "Council" : ""
        case 1: return all[0].shortLabel
        default:
            let numbers = all.map { String($0.number) }
            let list = numbers.count == 2
                ? numbers.joined(separator: " and ")
                : numbers.dropLast().joined(separator: ", ") + ", and " + numbers.last!
            return "Cohorts \(list)"
        }
    }

    /// "Seattle, WA"
    var place: String {
        [city, state].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// Area when the database has derived one, otherwise the city.
    var areaOrCity: String { area.isEmpty ? place : area }

    var titleLine: String {
        [title, company].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

enum FeedPostKind: String, CaseIterable {
    case prompt = "Prompt"
    case update = "Update"
    case resource = "Resource"
    case milestone = "Milestone"
    case announcement = "Announcement"

    var databaseValue: String { rawValue.lowercased() }

    init(databaseValue: String) {
        self = FeedPostKind(rawValue: databaseValue.capitalized) ?? .update
    }
}

struct FeedReply: Identifiable, Hashable {
    let id: UUID
    let author: Member
    var body: String
    let createdAt: Date
    var isEdited = false
    var reactions: [FeedReaction] = []

    var timestamp: String { RelativeTime.label(for: createdAt) }
}

struct FeedPost: Identifiable, Hashable {
    let id: UUID
    let author: Member
    var kind: FeedPostKind
    var title: String
    var body: String
    /// nil for the main feed; set for a cohort's private posts.
    let cohortID: UUID?
    let createdAt: Date
    var isEdited = false
    var replies: [FeedReply]
    var reactions: [FeedReaction] = []

    var timestamp: String { RelativeTime.label(for: createdAt) }
}

/// The push types. No database row means on. Listed in the order Settings
/// shows them, grouped by `group`.
enum PushTopic: String, CaseIterable, Identifiable {
    case newPosts = "new_posts"
    case replies
    case reactions
    case cohortPosts = "cohort_posts"
    case councilPosts = "council_posts"
    case announcements
    case events
    case eventReminders = "event_reminders"
    case polls
    case newMembers = "new_members"
    case whatYouMissed = "what_you_missed"
    case oneOnOnes = "one_on_ones"

    var id: String { rawValue }

    enum Group: String, CaseIterable, Identifiable {
        case conversation = "Conversation"
        case fromMark = "From Mark"
        case events = "Events"
        case network = "Network"

        var id: String { rawValue }
    }

    var group: Group {
        switch self {
        case .newPosts, .replies, .reactions, .cohortPosts, .councilPosts: .conversation
        case .announcements: .fromMark
        case .events, .eventReminders, .polls: .events
        case .newMembers, .whatYouMissed, .oneOnOnes: .network
        }
    }

    /// Whether this switch applies to someone with this role. Council posts
    /// only reach the Council.
    func applies(to role: MemberRole) -> Bool {
        self != .councilPosts || role == .council
    }

    var title: String {
        switch self {
        case .newPosts: "New posts"
        case .replies: "Replies"
        case .reactions: "Reactions"
        case .cohortPosts: "Cohort posts"
        case .councilPosts: "Council posts"
        case .announcements: "Announcements"
        case .events: "Events"
        case .eventReminders: "Event reminders"
        case .polls: "Polls"
        case .newMembers: "New members"
        case .whatYouMissed: "What you missed"
        case .oneOnOnes: "1:1 reminders"
        }
    }

    var detail: String {
        switch self {
        case .newPosts: "Posts in the main feed."
        case .replies: "Replies to your posts and to conversations you've joined."
        case .reactions: "When people react to your posts and replies. Bundled into one, a few times a day at most."
        case .cohortPosts: "Posts in your cohort's private space."
        case .councilPosts: "Posts in the Council's private space."
        case .announcements: "Network-wide news. Rare, and worth knowing."
        case .events: "New events for you, and changes to them."
        case .eventReminders: "A nudge to RSVP, then a reminder the day before and an hour before."
        case .polls: "Find a time polls you're asked to answer."
        case .newMembers: "When someone new joins 2CI."
        case .whatYouMissed: "One catch-up if you haven't been in for a couple of weeks."
        case .oneOnOnes: "An occasional nudge when it's been a while since your last 1:1 with Mark."
        }
    }
}

/// Main-feed posts: as they happen, or one summary a day.
enum PostDelivery: String, CaseIterable, Identifiable {
    case live
    case summary

    var id: String { rawValue }

    var title: String {
        switch self {
        case .live: "As they happen"
        case .summary: "Daily summary"
        }
    }
}

struct NotificationPreference: Identifiable, Hashable {
    let topic: PushTopic
    var isEnabled: Bool

    var id: String { topic.rawValue }
}

enum RelativeTime {
    static func label(for date: Date) -> String {
        if abs(date.timeIntervalSinceNow) < 60 { return "Just now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}

enum CohortDates {
    /// "Feb 2026". Dates are stored as UTC midnights.
    static func monthYear(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM yyyy"
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.string(from: date)
    }

    /// True when the date's day is before the member's today.
    static func isBeforeToday(_ date: Date, now: Date = .now) -> Bool {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let day = utc.dateComponents([.year, .month, .day], from: date)
        let today = Calendar.current.dateComponents([.year, .month, .day], from: now)
        return (day.year!, day.month!, day.day!) < (today.year!, today.month!, today.day!)
    }

    static func format(start: Date, end: Date?) -> String {
        let calendar = Calendar(identifier: .gregorian)
        let day = DateFormatter()
        day.dateFormat = "d"
        let dayMonthYear = DateFormatter()
        dayMonthYear.dateFormat = "d MMM yyyy"
        let dayMonth = DateFormatter()
        dayMonth.dateFormat = "d MMM"
        for formatter in [day, dayMonthYear, dayMonth] {
            formatter.timeZone = TimeZone(identifier: "UTC")
            formatter.locale = Locale(identifier: "en_US_POSIX")
        }

        guard let end, end != start else { return dayMonthYear.string(from: start) }

        var utc = calendar
        utc.timeZone = TimeZone(identifier: "UTC")!
        let sameMonth = utc.isDate(start, equalTo: end, toGranularity: .month)
        let sameYear = utc.isDate(start, equalTo: end, toGranularity: .year)

        if sameMonth {
            return "\(day.string(from: start))–\(dayMonthYear.string(from: end))"
        } else if sameYear {
            return "\(dayMonth.string(from: start)) – \(dayMonthYear.string(from: end))"
        }
        return "\(dayMonthYear.string(from: start)) – \(dayMonthYear.string(from: end))"
    }
}
