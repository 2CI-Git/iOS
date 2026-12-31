import Foundation
import SwiftUI

/// Everything the signed-in member sees, and every change they make.
///
/// Views read from here and call its methods; they never talk to Supabase
/// directly. Each write goes to the database first and updates the screen
/// only once the database has accepted it, so what a member sees is what was
/// saved. In demo mode (debug builds only) writes stay on the device.
@MainActor
final class AppStore: ObservableObject {
    enum LoadState: Equatable {
        case loading
        case live
        case demo
        /// Signed in, but no member profile is linked to this email.
        case noProfile
        case failed(String)
    }

    @Published private(set) var loadState: LoadState = .loading
    @Published private(set) var currentMember: Member?
    @Published private(set) var members: [Member] = []
    @Published private(set) var feedPosts: [FeedPost] = []
    /// Every cohort post the viewer can read: their own cohort's, or every
    /// cohort's for admins.
    @Published private(set) var allCohortPosts: [FeedPost] = []
    /// The cohort space on screen: the member's own, or the one an admin picked.
    @Published private(set) var cohort: CohortSummary?

    var cohortPosts: [FeedPost] {
        allCohortPosts.filter { $0.cohortID != nil && $0.cohortID == cohort?.id }
    }

    /// The cohort spaces the viewer can open: every cohort for admins, or
    /// each of their own. Newest cohort first.
    var viewableCohorts: [CohortSummary] {
        let pool = permissions.contains(.cohortReadAll)
            ? members.flatMap(\.allCohorts)
            : currentMember?.allCohorts ?? []
        var spaces = Set(pool).sorted { $0.number > $1.number }
        // The Council's space comes last: for Council members, and for
        // admins looking in.
        if let councilSpace, permissions.contains(.cohortReadAll) || currentMember?.role == .council {
            spaces.append(councilSpace)
        }
        return spaces
    }

    /// The Council's private space, or nil on a database without migration 0023.
    @Published private(set) var councilSpace: CohortSummary?

    func viewCohort(_ summary: CohortSummary) {
        guard viewableCohorts.contains(summary) else { return }
        cohort = summary
    }
    @Published private(set) var challengeOptions: [AffinityLabel] = []
    @Published private(set) var goalOptions: [Goal] = []
    @Published private(set) var preferences: [NotificationPreference] = PushTopic.allCases.map { NotificationPreference(topic: $0, isEnabled: true) }
    @Published private(set) var permissions: Set<Permission> = []

    /// A post to open on a given tab, set when a notification is tapped.
    @Published var requestedPost: PostRequest?

    // Events (Events.swift).
    @Published var events: [NetworkEvent] = []
    @Published var oneOnOnes: [OneOnOne] = []
    /// The member's go.the2ci.com name, once they've opened Refer a friend.
    @Published var referralSlug: String?
    /// A good moment to suggest a referral (see Referrals.swift).
    @Published var referralMoment: ReferralMoment?
    /// Mark's Calendly page for 1:1s, from the portal's settings. Council
    /// members get a different page (a meeting) from everyone else (coaching).
    @Published var bookingURL: URL?
    /// An event to open, set when a notification is tapped.
    @Published var requestedEvent: UUID?
    /// Find a time polls the member is asked in (TimePolls.swift).
    @Published var timePolls: [TimePoll] = []
    /// A poll to open, set when a notification is tapped.
    @Published var requestedPoll: UUID?
    /// A tab to switch to, set when a notification is tapped.
    @Published var requestedTab: ContentView.Tab?
    /// Extra emails (ExtraEmails.swift).
    @Published var extraEmails: [ExtraEmail] = []
    /// Main-feed posts as they happen, or one summary a day (Push.swift).
    @Published var postDelivery: PostDelivery = .live
    /// When the daily summary arrives, in minutes after midnight, phone time.
    @Published var summaryMinutes = 8 * 60
    /// Conversations the member muted (Push.swift).
    @Published var mutedPosts: Set<UUID> = []
    /// A member's profile to open, set when a notification is tapped.
    @Published var requestedMember: UUID?

    struct PostRequest: Equatable {
        let id: UUID
        let tab: ContentView.Tab
    }

    /// The device token last saved, so each launch saves it only once.
    private var registeredToken: String?

    private let auth: AuthManager
    var client: SupabaseClient { SupabaseClient(auth: auth) }
    var isDemo: Bool { loadState == .demo }

    /// Real visits and the other activity counts for the portal's metrics.
    private(set) lazy var activity = VisitTracker { [weak self] kind in
        guard let self else { return false }
        return await self.recordActivity(kind)
    }

    init(auth: AuthManager) {
        self.auth = auth
    }

    func can(_ permission: Permission) -> Bool {
        permissions.contains(permission)
    }

    var needsOnboarding: Bool {
        #if DEBUG
        if ScreenshotMode.is("onboarding") { return currentMember != nil }
        #endif
        guard let currentMember, loadState == .live else { return false }
        return currentMember.onboardingCompletedAt == nil
    }

    // MARK: - Loading

    func load() async {
        if auth.isDemo {
            loadDemo()
            return
        }

        if currentMember == nil { loadState = .loading }

        do {
            // Links this login to its pre-seeded profile on first sign-in.
            let profileID = try await client.rpc("claim_my_profile", as: UUID?.self)
            guard let profileID else {
                loadState = .noProfile
                return
            }

            try await reload(profileID: profileID)
            loadState = .live
            await loadEvents(profileID: profileID)
            await loadExtraEmails()
            await loadPushSettings()
        } catch AuthError.sessionExpired {
            // AuthManager has already signed out and explained why.
        } catch {
            if currentMember == nil {
                loadState = .failed(error.localizedDescription)
            }
            print("[2CI] Load failed: \(error)")
        }
    }

    /// Pull-to-refresh. Keeps what is on screen if the refresh fails.
    func refresh() async {
        guard !isDemo, let id = currentMember?.id else { return }
        do {
            try await reload(profileID: id)
            await loadEvents(profileID: id)
            await loadExtraEmails()
            await loadPushSettings()
        } catch {
            print("[2CI] Refresh failed: \(error)")
        }
    }

    /// Sends one activity count. Returns false when there is nothing live to
    /// count against (still loading, demo mode, or signed out).
    private func recordActivity(_ kind: ActivityKind) async -> Bool {
        guard loadState == .live, currentMember != nil else { return false }
        do {
            try await client.rpc("record_activity", params: ["p_kind": .string(kind.rawValue)])
            return true
        } catch {
            print("[2CI] Activity not recorded: \(error)")
            return false
        }
    }

    /// Profiles with every cohort each member is in. Falls back to one cohort
    /// each on a database without migration 0014.
    private func selectProfiles() async throws -> [ProfileRow] {
        let cohortColumns = "id,number,name,city,starts_on,ends_on,status,emoji"
        let base = "id,user_id,role,name,title,company,city,state,county,area,latitude,longitude,function,profile_headline,linkedin_url,avatar_url,email,onboarding_completed_at,cohorts(\(cohortColumns)),member_affinity_labels(affinity_labels(id,name,family,sort_order)),member_goals(goals(id,name,sort_order))"
        let query = ["is_active": "eq.true", "order": "name.asc"]
        do {
            return try await client.select([ProfileRow].self, from: "member_profiles", query: query.merging(["select": base + ",member_cohorts(cohorts(\(cohortColumns)))"]) { $1 })
        } catch {
            print("[2CI] Loading profiles without member_cohorts: \(error)")
            return try await client.select([ProfileRow].self, from: "member_profiles", query: query.merging(["select": base]) { $1 })
        }
    }

    /// Posts with their replies and reactions. Before the reactions table
    /// exists on the server (migration 0024), loads them without.
    private func selectPosts() async throws -> [PostRow] {
        func query(_ reactions: String) -> [String: String] {
            [
                "select": "id,author_profile_id,type,title,body,cohort_id,created_at,updated_at\(reactions),feed_replies(id,author_profile_id,body,created_at,updated_at\(reactions))",
                "order": "created_at.desc",
                "feed_replies.order": "created_at.asc",
                "limit": "200"
            ]
        }
        do {
            return try await client.select([PostRow].self, from: "feed_posts", query: query(",feed_reactions(kind,member_profile_id,created_at)"))
        } catch {
            print("[2CI] Loading posts without reactions: \(error)")
            return try await client.select([PostRow].self, from: "feed_posts", query: query(""))
        }
    }

    private func reload(profileID: UUID) async throws {
        async let profileRows = selectProfiles()
        async let phoneRows = client.select([PhoneRow].self, from: "member_phones", query: [
            "select": "member_profile_id,phone_number,hide_phone"
        ])
        async let postRows = selectPosts()
        async let labelRows = client.select([LabelRow].self, from: "affinity_labels", query: [
            "select": "id,name,family,sort_order",
            "is_active": "eq.true",
            "family": "eq.challenge",
            "order": "sort_order.asc"
        ])
        async let goalRows = client.select([GoalRow].self, from: "goals", query: [
            "select": "id,name,sort_order",
            "is_active": "eq.true",
            "order": "sort_order.asc"
        ])
        async let preferenceRows = client.select([PreferenceRow].self, from: "notification_preferences", query: [
            "select": "type,push_enabled",
            "member_profile_id": "eq.\(profileID.uuidString.lowercased())"
        ])
        async let permissionRows = client.rpc("my_permissions", as: [String].self)
        async let council = loadCouncilSpace()

        let phones = Dictionary(uniqueKeysWithValues: try await phoneRows.map { ($0.memberProfileId, $0) })
        let loadedMembers = try await profileRows.map { Member(row: $0, phone: phones[$0.id]) }
        guard let me = loadedMembers.first(where: { $0.id == profileID }) else {
            throw StoreError.profileMissing
        }

        let memberByID = Dictionary(uniqueKeysWithValues: loadedMembers.map { ($0.id, $0) })
        let posts = try await postRows.compactMap { FeedPost(row: $0, members: memberByID) }

        let savedPreferences = Dictionary(uniqueKeysWithValues: try await preferenceRows.compactMap { row in
            PushTopic(rawValue: row.type).map { ($0, row.pushEnabled) }
        })

        members = loadedMembers
        currentMember = me
        permissions = Set(try await permissionRows.compactMap(Permission.init(rawValue:)))
        councilSpace = await council
        feedPosts = posts.filter { $0.cohortID == nil }
        allCohortPosts = posts.filter { $0.cohortID != nil }
        // Stay on the cohort they were looking at across refreshes. Otherwise
        // open their newest cohort, or an admin's newest overall.
        if let current = cohort, let same = viewableCohorts.first(where: { $0.id == current.id }) {
            cohort = same
        } else {
            cohort = viewableCohorts.first(where: me.isIn) ?? me.cohort ?? viewableCohorts.first
        }
        challengeOptions = try await labelRows.map { AffinityLabel(id: $0.id, name: $0.name, sortOrder: $0.sortOrder) }
        goalOptions = try await goalRows.map { Goal(id: $0.id, name: $0.name, sortOrder: $0.sortOrder) }
        preferences = PushTopic.allCases.filter { $0.applies(to: me.role) }
            .map { NotificationPreference(topic: $0, isEnabled: savedPreferences[$0] ?? true) }
    }

    /// The Council's space (migration 0023). Members can read the row; the
    /// sample network has none. nil if it isn't there or the column isn't.
    private func loadCouncilSpace() async -> CohortSummary? {
        do {
            let rows = try await client.select([CouncilRow].self, from: "cohorts", query: [
                "select": "id,emoji",
                "kind": "eq.council",
                "limit": "1"
            ])
            return rows.first.map { CohortSummary.council(id: $0.id, emoji: $0.emoji ?? "") }
        } catch {
            print("[2CI] No Council space: \(error)")
            return nil
        }
    }

    // MARK: - Posts

    /// Posts to the main feed (`cohortID` nil) or a cohort's private space.
    func createPost(kind: FeedPostKind, title: String, body: String, cohortID: UUID?) async throws {
        guard let me = currentMember else { return }

        let post: FeedPost
        if isDemo {
            post = FeedPost(id: UUID(), author: me, kind: kind, title: title, body: body, cohortID: cohortID, createdAt: Date(), replies: [])
        } else {
            let row = try await client.insert(into: "feed_posts", values: [
                "author_profile_id": .uuid(me.id),
                "type": .string(kind.databaseValue),
                "title": .string(title),
                "body": .string(body),
                "cohort_id": .optionalUUID(cohortID)
            ], returning: "id,author_profile_id,type,title,body,cohort_id,created_at,updated_at", as: PostRow.self)
            guard let saved = FeedPost(row: row, members: [me.id: me]) else { throw StoreError.profileMissing }
            post = saved
        }

        activity.didAct()
        if cohortID == nil {
            feedPosts.insert(post, at: 0)
        } else {
            allCohortPosts.insert(post, at: 0)
        }
        offerReferral(.posted)
    }

    func editPost(_ post: FeedPost, title: String, body: String) async throws {
        if !isDemo {
            try await client.update("feed_posts", filter: ["id": "eq.\(post.id.uuidString.lowercased())"], values: [
                "title": .string(title),
                "body": .string(body)
            ])
        }
        mutatePost(post.id) {
            $0.title = title
            $0.body = body
            $0.isEdited = true
        }
    }

    func deletePost(_ post: FeedPost) async throws {
        if !isDemo {
            try await client.delete(from: "feed_posts", filter: ["id": "eq.\(post.id.uuidString.lowercased())"])
        }
        feedPosts.removeAll { $0.id == post.id }
        allCohortPosts.removeAll { $0.id == post.id }
    }

    func canEdit(_ post: FeedPost) -> Bool {
        post.author.id == currentMember?.id
    }

    func canDelete(_ post: FeedPost) -> Bool {
        canEdit(post) || can(.feedModerate)
    }

    func post(withID id: UUID) -> FeedPost? {
        feedPosts.first { $0.id == id } ?? allCohortPosts.first { $0.id == id }
    }

    // MARK: - Replies

    func addReply(to post: FeedPost, body: String) async throws {
        guard let me = currentMember else { return }

        let reply: FeedReply
        if isDemo {
            reply = FeedReply(id: UUID(), author: me, body: body, createdAt: Date())
        } else {
            let row = try await client.insert(into: "feed_replies", values: [
                "post_id": .uuid(post.id),
                "author_profile_id": .uuid(me.id),
                "body": .string(body)
            ], returning: "id,author_profile_id,body,created_at,updated_at", as: ReplyRow.self)
            reply = FeedReply(id: row.id, author: me, body: row.body, createdAt: row.createdAt)
        }

        activity.didAct()
        mutatePost(post.id) { $0.replies.append(reply) }
    }

    func editReply(_ reply: FeedReply, in post: FeedPost, body: String) async throws {
        if !isDemo {
            try await client.update("feed_replies", filter: ["id": "eq.\(reply.id.uuidString.lowercased())"], values: [
                "body": .string(body)
            ])
        }
        mutatePost(post.id) { post in
            if let index = post.replies.firstIndex(where: { $0.id == reply.id }) {
                post.replies[index].body = body
                post.replies[index].isEdited = true
            }
        }
    }

    func deleteReply(_ reply: FeedReply, from post: FeedPost) async throws {
        if !isDemo {
            try await client.delete(from: "feed_replies", filter: ["id": "eq.\(reply.id.uuidString.lowercased())"])
        }
        mutatePost(post.id) { $0.replies.removeAll { $0.id == reply.id } }
    }

    func canEdit(_ reply: FeedReply) -> Bool {
        reply.author.id == currentMember?.id
    }

    func canDelete(_ reply: FeedReply) -> Bool {
        canEdit(reply) || can(.feedModerate)
    }

    func mutatePost(_ id: UUID, _ change: (inout FeedPost) -> Void) {
        if let index = feedPosts.firstIndex(where: { $0.id == id }) {
            change(&feedPosts[index])
        }
        if let index = allCohortPosts.firstIndex(where: { $0.id == id }) {
            change(&allCohortPosts[index])
        }
    }

    // MARK: - Profile

    /// Saves the editable profile fields. Email, role, and cohort are set by Mark.
    func saveProfile(_ draft: Member) async throws {
        guard let me = currentMember else { return }

        if !isDemo {
            try await client.update("member_profiles", filter: ["id": "eq.\(me.id.uuidString.lowercased())"], values: [
                "name": .string(draft.name.trimmed),
                "title": .string(draft.title.trimmed),
                "company": .string(draft.company.trimmed),
                "function": .string(draft.function.trimmed),
                "profile_headline": .string(draft.headline.trimmed),
                "linkedin_url": .string(ProfileFieldsForm.normalizedLinkedIn(draft.linkedinURL)),
                "city": .string(draft.city),
                "state": .string(draft.state),
                "county": .string(draft.county),
                "latitude": .optionalNumber(draft.latitude),
                "longitude": .optionalNumber(draft.longitude)
            ])
        }

        var updated = me
        updated.name = draft.name.trimmed
        updated.title = draft.title.trimmed
        updated.company = draft.company.trimmed
        updated.function = draft.function.trimmed
        updated.headline = draft.headline.trimmed
        updated.linkedinURL = ProfileFieldsForm.normalizedLinkedIn(draft.linkedinURL)
        updated.city = draft.city
        updated.state = draft.state
        updated.county = draft.county
        updated.latitude = draft.latitude
        updated.longitude = draft.longitude
        replaceCurrentMember(updated)
    }

    // MARK: Push

    /// Saves this phone's push token so the server can reach this member.
    func registerDevice(token: String) async {
        guard loadState == .live, token != registeredToken else { return }
        do {
            try await client.rpc("register_device", params: [
                "p_token": .string(token),
                "p_environment": .string(PushManager.environment)
            ])
            registeredToken = token
        } catch {
            print("[2CI] Could not save push token: \(error.localizedDescription)")
        }
    }

    /// On sign-out: this phone stops getting this member's notifications.
    func unregisterDevice() async {
        guard loadState == .live, let token = PushManager.shared.deviceToken else { return }
        try? await client.rpc("unregister_device", params: ["p_token": .string(token)])
        registeredToken = nil
    }

    /// Opens a post from a tapped notification: refreshes so a brand-new post
    /// is there, then picks the tab it lives on.
    func openPostFromNotification(_ id: UUID) async {
        if post(withID: id) == nil { await refresh() }
        let cohortPost = allCohortPosts.first { $0.id == id }
        if let cohortID = cohortPost?.cohortID, let space = viewableCohorts.first(where: { $0.id == cohortID }) {
            cohort = space
        }
        let tab: ContentView.Tab = cohortPost != nil ? .cohort : .feed
        requestedPost = PostRequest(id: id, tab: tab)
    }

    /// Sends a note to Mark, named and with the screen and build it came from.
    func sendFeedback(_ body: String, screen: String, source: FeedbackSource) async throws {
        let body = body.trimmed
        guard !body.isEmpty, currentMember != nil else { return }
        guard !isDemo else { return }

        _ = try await client.insert(into: "member_feedback", values: [
            "body": .string(body),
            "source": .string(source.rawValue),
            "screen": .string(screen),
            "app_version": .string(FeedbackContext.appVersion),
            "os_version": .string(FeedbackContext.osVersion),
            "device": .string(FeedbackContext.device)
        ], returning: "id", as: FeedbackReceipt.self)
        activity.didAct()
    }

    /// Sends a deletion request to the portal's Feedback page. An admin
    /// removes the account by hand, as the confirmation promises.
    func requestAccountDeletion() async throws {
        try await sendFeedback("Please delete my account.", screen: "Settings", source: .accountDeletion)
    }

    func savePhone(_ phone: String, hidden: Bool) async throws {
        guard let me = currentMember else { return }
        let cleaned = phone.trimmed

        if !isDemo {
            try await client.upsert(into: "member_phones", values: [
                "member_profile_id": .uuid(me.id),
                "phone_number": .string(cleaned),
                "hide_phone": .bool(hidden)
            ], onConflict: "member_profile_id")
        }

        var updated = me
        updated.phone = cleaned.isEmpty ? nil : cleaned
        updated.hidePhone = hidden
        replaceCurrentMember(updated)
    }

    /// Replaces the member's challenge picks with `picks` (at most 2).
    func saveChallenges(_ picks: [AffinityLabel]) async throws {
        guard let me = currentMember else { return }
        let picks = Array(picks.prefix(PickLimits.challenges))

        if !isDemo {
            let keep = Set(picks.map(\.id))
            let remove = me.challenges.filter { !keep.contains($0.id) }
            let add = picks.filter { pick in !me.challenges.contains { $0.id == pick.id } }

            // Remove first so the database's limit counts the new set only.
            for label in remove {
                try await client.delete(from: "member_affinity_labels", filter: [
                    "member_profile_id": "eq.\(me.id.uuidString.lowercased())",
                    "affinity_label_id": "eq.\(label.id.uuidString.lowercased())"
                ], allowNone: true)
            }
            try await client.insertIgnoringDuplicates(into: "member_affinity_labels", rows: add.map {
                ["member_profile_id": .uuid(me.id), "affinity_label_id": .uuid($0.id)]
            })
        }

        var updated = me
        updated.challenges = picks.sorted { $0.sortOrder < $1.sortOrder }
        replaceCurrentMember(updated)
    }

    /// Replaces the member's goals with `picks` (at most 3).
    func saveGoals(_ picks: [Goal]) async throws {
        guard let me = currentMember else { return }
        let picks = Array(picks.prefix(PickLimits.goals))

        if !isDemo {
            let keep = Set(picks.map(\.id))
            let remove = me.goals.filter { !keep.contains($0.id) }
            let add = picks.filter { pick in !me.goals.contains { $0.id == pick.id } }

            for goal in remove {
                try await client.delete(from: "member_goals", filter: [
                    "member_profile_id": "eq.\(me.id.uuidString.lowercased())",
                    "goal_id": "eq.\(goal.id.uuidString.lowercased())"
                ], allowNone: true)
            }
            try await client.insertIgnoringDuplicates(into: "member_goals", rows: add.map {
                ["member_profile_id": .uuid(me.id), "goal_id": .uuid($0.id)]
            })
        }

        var updated = me
        updated.goals = picks.sorted { $0.sortOrder < $1.sortOrder }
        replaceCurrentMember(updated)
    }

    func uploadAvatar(jpegData: Data) async throws {
        guard let me = currentMember else { return }

        if isDemo { return }

        let path = "\(me.id.uuidString.lowercased())/avatar.jpg"
        let url = try await client.upload(bucket: "avatars", path: path, data: jpegData, contentType: "image/jpeg")
        // A version stamp, so phones that cached the old photo fetch the new one.
        let versioned = "\(url.absoluteString)?v=\(Int(Date().timeIntervalSince1970))"

        try await client.update("member_profiles", filter: ["id": "eq.\(me.id.uuidString.lowercased())"], values: [
            "avatar_url": .string(versioned)
        ])

        var updated = me
        updated.avatarURL = versioned
        replaceCurrentMember(updated)
    }

    func completeOnboarding() async throws {
        guard let me = currentMember else { return }
        let now = Date()

        if !isDemo {
            try await client.update("member_profiles", filter: ["id": "eq.\(me.id.uuidString.lowercased())"], values: [
                "onboarding_completed_at": .date(now)
            ])
        }

        var updated = me
        updated.onboardingCompletedAt = now
        replaceCurrentMember(updated)
    }

    private func replaceCurrentMember(_ member: Member) {
        currentMember = member
        if let index = members.firstIndex(where: { $0.id == member.id }) {
            members[index] = member
        }
        // Keep the author shown on the member's own posts and replies current.
        func refreshAuthor(_ posts: inout [FeedPost]) {
            posts = posts.map { post in
                var post = post
                if post.author.id == member.id { post = post.withAuthor(member) }
                post.replies = post.replies.map { $0.author.id == member.id ? $0.withAuthor(member) : $0 }
                return post
            }
        }
        refreshAuthor(&feedPosts)
        refreshAuthor(&allCohortPosts)
    }

    // MARK: - Notifications

    func setPreference(_ topic: PushTopic, enabled: Bool) async throws {
        guard let me = currentMember else { return }

        if !isDemo {
            try await client.upsert(into: "notification_preferences", values: [
                "member_profile_id": .uuid(me.id),
                "type": .string(topic.rawValue),
                "push_enabled": .bool(enabled)
            ], onConflict: "member_profile_id,type")
        }

        if let index = preferences.firstIndex(where: { $0.topic == topic }) {
            preferences[index].isEnabled = enabled
        }
    }

    // MARK: - Directory

    /// Challenges shared by at least three members. Only these appear as
    /// directory filters and on other members' cards, so nobody is singled out
    /// by a label only they carry.
    var sharedChallenges: [AffinityLabel] {
        let counts = Dictionary(grouping: members.flatMap(\.challenges), by: \.id).mapValues(\.count)
        return challengeOptions.filter { (counts[$0.id] ?? 0) >= 3 }
    }

    // MARK: - Demo

    private func loadDemo() {
        let demo = MockDataStore()
        let roster = demo.members()
        let me = roster[1]
        members = roster
        currentMember = me
        cohort = me.cohort
        feedPosts = demo.posts()
        allCohortPosts = demo.cohortPosts()
        challengeOptions = demo.challenges
        goalOptions = demo.goals
        permissions = Set(Permission.allCases).subtracting([.feedAnnounce, .feedModerate, .cohortReadAll, .cohortPostAll])
        events = demo.events(me: me, roster: roster)
        timePolls = demo.timePolls(me: me, roster: roster)
        extraEmails = [
            ExtraEmail(id: UUID(), memberID: me.id, email: "me@personal.example", isConfirmed: true),
            ExtraEmail(id: UUID(), memberID: me.id, email: "me@newjob.example", isConfirmed: false),
        ]
        bookingURL = URL(string: "https://calendly.com/mark-zvgg/2ci-coaching-session")
        #if DEBUG
        if ScreenshotMode.hasNoPosts {
            feedPosts = []
            allCohortPosts = []
        }
        if ScreenshotMode.hasNoCohort { cohort = nil }
        if ScreenshotMode.is("council") {
            // Nora (Council) looking at the Council's space.
            members = roster + [demo.councilGuest()]
            currentMember = roster[4]
            councilSpace = MockDataStore.council
            cohort = MockDataStore.council
            allCohortPosts += demo.councilPosts()
        }
        if ScreenshotMode.is("events-council") {
            members = roster
            currentMember = roster[4]
            bookingURL = URL(string: "https://calendly.com/mark-zvgg/introduction")
        }
        if ScreenshotMode.is("events-booked") {
            let start = Calendar.current.date(byAdding: .day, value: 6, to: .now).map { Calendar.current.date(bySettingHour: 14, minute: 0, second: 0, of: $0)! } ?? .now
            oneOnOnes = [OneOnOne(id: "demo", startsAt: start, endsAt: start.addingTimeInterval(3_600), joinURL: URL(string: "https://zoom.us/j/1"), rescheduleURL: URL(string: "https://calendly.com/reschedulings/demo"))]
        }
        #endif
        loadState = .demo
    }
}

enum StoreError: LocalizedError {
    case profileMissing

    var errorDescription: String? {
        "Your profile couldn't be loaded. Pull down to try again."
    }
}

// MARK: - Rows

private struct FeedbackReceipt: Decodable {
    let id: UUID
}

private struct ProfileRow: Decodable {
    let id: UUID
    let userId: UUID?
    let role: String
    let name: String
    let title: String
    let company: String
    let city: String
    let state: String
    let county: String
    let area: String
    let latitude: Double?
    let longitude: Double?
    let function: String
    let profileHeadline: String
    let linkedinUrl: String
    let avatarUrl: String
    let email: String
    let onboardingCompletedAt: Date?
    let cohorts: CohortRow?
    let memberCohorts: [CohortLink]?
    let memberAffinityLabels: [LabelLink]
    let memberGoals: [GoalLink]

    struct CohortLink: Decodable { let cohorts: CohortRow? }
    struct LabelLink: Decodable { let affinityLabels: LabelRow? }
    struct GoalLink: Decodable { let goals: GoalRow? }
}

private struct CouncilRow: Decodable {
    let id: UUID
    let emoji: String?
}

private struct CohortRow: Decodable {
    let id: UUID
    let number: Int
    let name: String
    let city: String?
    let startsOn: Date?
    let endsOn: Date?
    let status: String
    let emoji: String?

    var summary: CohortSummary {
        CohortSummary(id: id, number: number, name: name, city: city ?? "", startsOn: startsOn, endsOn: endsOn, status: status, emoji: emoji ?? "")
    }
}

private struct LabelRow: Decodable {
    let id: UUID
    let name: String
    let family: String
    let sortOrder: Int
}

private struct GoalRow: Decodable {
    let id: UUID
    let name: String
    let sortOrder: Int
}

private struct PhoneRow: Decodable {
    let memberProfileId: UUID
    let phoneNumber: String
    let hidePhone: Bool
}

private struct PostRow: Decodable {
    let id: UUID
    let authorProfileId: UUID
    let type: String
    let title: String
    let body: String
    let cohortId: UUID?
    let createdAt: Date
    let updatedAt: Date
    let feedReplies: [ReplyRow]?
    let feedReactions: [ReactionRow]?
}

private struct ReactionRow: Decodable {
    let kind: String
    let memberProfileId: UUID
    let createdAt: Date
}

private extension Array where Element == ReactionRow {
    /// Only reactions from members on screen, so every count has names.
    func reactions(members: [UUID: Member]) -> [FeedReaction] {
        compactMap { row in
            guard let kind = ReactionKind(rawValue: row.kind), members[row.memberProfileId] != nil else { return nil }
            return FeedReaction(kind: kind, memberID: row.memberProfileId, createdAt: row.createdAt)
        }
    }
}

private struct ReplyRow: Decodable {
    let id: UUID
    let authorProfileId: UUID
    let body: String
    let createdAt: Date
    let updatedAt: Date
    let feedReactions: [ReactionRow]?
}

private struct PreferenceRow: Decodable {
    let type: String
    let pushEnabled: Bool
}

private extension Member {
    init(row: ProfileRow, phone: PhoneRow?) {
        self.init(
            id: row.id,
            name: row.name,
            role: MemberRole(databaseValue: row.role),
            title: row.title,
            company: row.company,
            city: row.city,
            state: row.state,
            county: row.county,
            area: row.area,
            latitude: row.latitude,
            longitude: row.longitude,
            cohort: row.cohorts?.summary,
            cohorts: (row.memberCohorts ?? []).compactMap { $0.cohorts?.summary }.sorted { $0.number < $1.number },
            function: row.function,
            headline: row.profileHeadline,
            linkedinURL: row.linkedinUrl,
            avatarURL: row.avatarUrl,
            challenges: row.memberAffinityLabels
                .compactMap(\.affinityLabels)
                .filter { $0.family == "challenge" }
                .map { AffinityLabel(id: $0.id, name: $0.name, sortOrder: $0.sortOrder) }
                .sorted { $0.sortOrder < $1.sortOrder },
            goals: row.memberGoals
                .compactMap(\.goals)
                .map { Goal(id: $0.id, name: $0.name, sortOrder: $0.sortOrder) }
                .sorted { $0.sortOrder < $1.sortOrder },
            email: row.email,
            phone: phone.flatMap { $0.phoneNumber.isEmpty ? nil : $0.phoneNumber },
            hidePhone: phone?.hidePhone ?? false,
            onboardingCompletedAt: row.onboardingCompletedAt
        )
    }
}

private extension FeedPost {
    init?(row: PostRow, members: [UUID: Member]) {
        guard let author = members[row.authorProfileId] else { return nil }
        self.init(
            id: row.id,
            author: author,
            kind: FeedPostKind(databaseValue: row.type),
            title: row.title,
            body: row.body,
            cohortID: row.cohortId,
            createdAt: row.createdAt,
            isEdited: row.updatedAt.timeIntervalSince(row.createdAt) > 5,
            replies: (row.feedReplies ?? []).compactMap { reply in
                guard let replyAuthor = members[reply.authorProfileId] else { return nil }
                return FeedReply(
                    id: reply.id,
                    author: replyAuthor,
                    body: reply.body,
                    createdAt: reply.createdAt,
                    isEdited: reply.updatedAt.timeIntervalSince(reply.createdAt) > 5,
                    reactions: (reply.feedReactions ?? []).reactions(members: members)
                )
            },
            reactions: (row.feedReactions ?? []).reactions(members: members)
        )
    }
}

extension FeedPost {
    func withAuthor(_ author: Member) -> FeedPost {
        FeedPost(id: id, author: author, kind: kind, title: title, body: body, cohortID: cohortID, createdAt: createdAt, isEdited: isEdited, replies: replies, reactions: reactions)
    }
}

extension FeedReply {
    func withAuthor(_ author: Member) -> FeedReply {
        FeedReply(id: id, author: author, body: body, createdAt: createdAt, isEdited: isEdited, reactions: reactions)
    }
}

extension String {
    var trimmed: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
