import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var authManager: AuthManager
    @StateObject private var store: AppStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab: Tab = .feed
    @State private var bookingPage: WebPage?
    @State private var isReferring = false
    /// A member opened from a "joined 2CI" notification.
    @State private var notifiedMember: Member?
    @AppStorage(Appearance.storageKey) private var appearance: Appearance = .system
    @ObservedObject private var push = PushManager.shared

    /// The four tabs. The title doubles as the screen name sent with feedback.
    enum Tab: String {
        case feed = "Feed", events = "Events", directory = "Directory", cohort = "Cohort", you = "You"
    }

    #if DEBUG
    @State private var screenshotSheet: ScreenshotMode.Sheet?
    #endif

    init(auth: AuthManager) {
        #if DEBUG
        // CI simulators run on UTC; show times the way a member in the US sees them.
        if ScreenshotMode.isActive, let eastern = TimeZone(identifier: "America/New_York") {
            NSTimeZone.default = eastern
        }
        #endif
        _store = StateObject(wrappedValue: AppStore(auth: auth))
        #if DEBUG
        if ScreenshotMode.isActive { _tab = State(initialValue: ScreenshotMode.initialTab) }
        #endif
    }

    var body: some View {
        Group {
            switch store.loadState {
            case .loading where store.currentMember == nil:
                LoadingView()
            case .noProfile:
                NoProfileView()
            case .failed(let reason) where store.currentMember == nil:
                LoadFailedView(reason: reason) {
                    Task { await store.load() }
                }
            default:
                if store.needsOnboarding {
                    OnboardingView()
                        .transition(.opacity)
                } else {
                    mainApp
                        .transition(.opacity)
                }
            }
        }
        .animation(.easeOut(duration: 0.25), value: store.needsOnboarding)
        .preferredColorScheme(appearance.colorScheme)
        .onAppear { appearance.applyToWindows() }
        .onChange(of: appearance) { _, new in new.applyToWindows() }
        .environmentObject(store)
        .task {
            await store.load()
        }
        .onChange(of: scenePhase, initial: true) { old, phase in
            switch phase {
            case .active:
                store.activity.appBecameActive()
                // The first .active is launch, which load() already covers.
                if old != phase {
                    Task { await store.refresh() }
                }
            case .background:
                store.activity.appLeft()
            default:
                break
            }
        }
    }

    private var mainApp: some View {
        TabView(selection: $tab) {
            FeedView()
                .tabItem { Label(Tab.feed.rawValue, systemImage: "house.fill") }
                .tag(Tab.feed)

            EventsView()
                .tabItem { Label(Tab.events.rawValue, systemImage: "calendar") }
                .tag(Tab.events)

            DirectoryView()
                .tabItem { Label(Tab.directory.rawValue, systemImage: "person.2.fill") }
                .tag(Tab.directory)

            CohortView()
                .tabItem { Label(Tab.cohort.rawValue, systemImage: "circle.hexagongrid.fill") }
                .tag(Tab.cohort)

            ProfileView()
                .tabItem { Label(Tab.you.rawValue, systemImage: "person.crop.circle.fill") }
                .tag(Tab.you)
        }
        .tint(AppTheme.strong)
        .shakeToReport(screen: tab.rawValue)
        .task { await push.registerIfAllowed() }
        .task(id: push.deviceToken) {
            if let token = push.deviceToken { await store.registerDevice(token: token) }
        }
        .task(id: push.pendingPostID) {
            guard let id = push.pendingPostID else { return }
            push.pendingPostID = nil
            await store.openPostFromNotification(id)
        }
        .onChange(of: store.requestedPost) { _, request in
            if let request { tab = request.tab }
        }
        .task(id: push.pendingEventID) {
            guard let id = push.pendingEventID else { return }
            push.pendingEventID = nil
            await store.openEventFromNotification(id)
        }
        .task(id: push.pendingPollID) {
            guard let id = push.pendingPollID else { return }
            push.pendingPollID = nil
            await store.openPollFromNotification(id)
        }
        .task(id: push.pendingMemberID) {
            guard let id = push.pendingMemberID else { return }
            push.pendingMemberID = nil
            if store.members.first(where: { $0.id == id }) == nil { await store.refresh() }
            if let member = store.members.first(where: { $0.id == id }) {
                notifiedMember = member
            } else {
                tab = .directory
            }
        }
        .brandSheet(item: $notifiedMember) { member in
            NavigationStack { MemberDetailView(member: member) }
        }
        .onChange(of: push.rsvpsChanged) { _, _ in
            Task { await store.reloadEvents() }
        }
        .task(id: push.pendingURL) {
            // The 1:1 nudge: open Mark's Calendly, filled in.
            guard let url = push.pendingURL else { return }
            push.pendingURL = nil
            tab = .events
            bookingPage = store.bookingLink(base: url).map { WebPage(url: $0) }
        }
        .brandSheet(item: $bookingPage, onDismiss: {
            Task { await store.afterBooking() }
        }) { page in
            SafariView(url: page.url).ignoresSafeArea()
        }
        .onChange(of: store.requestedTab) { _, requested in
            if let requested { tab = requested; store.requestedTab = nil }
        }
        .overlay(alignment: .bottom) {
            if let moment = store.referralMoment {
                ReferralMomentCard(moment: moment) {
                    store.referralMoment = nil
                    isReferring = true
                } onClose: {
                    store.referralMoment = nil
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 58)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: store.referralMoment)
        .onChange(of: tab) { _, _ in store.referralMoment = nil }
        .brandSheet(isPresented: $isReferring) {
            ReferSheet()
        }
        #if DEBUG
        .overlay(alignment: .top) {
            if store.loadState == .demo && !ScreenshotMode.isActive {
                DemoBanner()
            }
        }
        .task {
            guard ScreenshotMode.is("refer-moment") else { return }
            try? await Task.sleep(for: .seconds(1))
            store.referralMoment = .going
        }
        .task {
            guard let sheet = ScreenshotMode.sheet else { return }
            try? await Task.sleep(for: .seconds(1))
            screenshotSheet = sheet
        }
        .brandSheet(item: $screenshotSheet) { sheet in
            screenshotScreen(sheet)
        }
        #endif
    }
}

#if DEBUG
extension ContentView {
    @ViewBuilder
    fileprivate func screenshotScreen(_ sheet: ScreenshotMode.Sheet) -> some View {
        switch sheet {
        case .post:
            if let post = store.feedPosts.first {
                NavigationStack { FeedDetailView(postID: post.id) }
            }
        case .postLink:
            if let post = store.feedPosts.first(where: { PostLinks.firstURL(in: $0.body) != nil }) {
                NavigationStack { FeedDetailView(postID: post.id) }
            }
        case .member:
            if let member = store.members.first(where: { $0.id != store.currentMember?.id }) {
                NavigationStack { MemberDetailView(member: member) }
            }
        case .settings:
            SettingsView()
        case .edit:
            ProfileEditView()
        case .compose:
            ComposePostView(destination: .feed)
        case .feedback:
            FeedbackView(screen: "Feed", source: .menu)
        case .refer:
            ReferSheet()
        case .reactions:
            if let post = store.feedPosts.first(where: { $0.reactions.people.count > 2 }) {
                ReactionsSheet(target: .post(post.id))
            }
        }
    }
}
#endif

private struct LoadingView: View {
    var body: some View {
        ZStack {
            AppTheme.pageBackground.ignoresSafeArea()
            ProgressView()
                .tint(AppTheme.strong)
        }
    }
}

/// Signed in with an email that has no pre-seeded profile.
private struct NoProfileView: View {
    @EnvironmentObject private var authManager: AuthManager

    var body: some View {
        MessageScreen(
            systemImage: "envelope.badge",
            title: "We couldn't find your invite",
            message: "This email isn't linked to a 2CI profile yet. Sign in with the address your invite went to, or ask Mark to check your invite.",
            actionTitle: "Use a different email"
        ) {
            authManager.signOut()
        }
    }
}

private struct LoadFailedView: View {
    let reason: String
    let retry: () -> Void

    var body: some View {
        MessageScreen(
            systemImage: "wifi.exclamationmark",
            title: "2CI didn't load",
            message: reason,
            actionTitle: "Try again",
            action: retry
        )
    }
}

private struct MessageScreen: View {
    let systemImage: String
    let title: String
    let message: String
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        ZStack {
            AppTheme.pageBackground.ignoresSafeArea()

            VStack(spacing: 16) {
                Image(systemName: systemImage)
                    .font(.system(size: 40, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)

                Text(title)
                    .font(.display(.title3, .bold))
                    .foregroundStyle(AppTheme.ink)

                Text(message)
                    .font(.reading(.callout))
                    .foregroundStyle(AppTheme.muted)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                Button(action: action) {
                    Text(actionTitle)
                        .font(.display(.headline, .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(AppTheme.brandFill)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .padding(.top, 8)
            }
            .padding(32)
            .frame(maxWidth: 420)
        }
    }
}

#if DEBUG
/// Shown only in debug builds, so demo content is never mistaken for live.
private struct DemoBanner: View {
    var body: some View {
        Text("Demo data · nothing is saved")
            .font(.display(.caption2, .semibold))
            .foregroundStyle(AppTheme.muted)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(AppTheme.hairline, in: Capsule())
            .padding(.top, 4)
            .allowsHitTesting(false)
    }
}
#endif
