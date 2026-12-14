import SwiftUI

/// The member's cohort: who was in the room, and a private space only that
/// cohort (and admins) can read and post to. Council members also get the
/// Council's space here, picked from the same switcher.
struct CohortView: View {
    @EnvironmentObject private var store: AppStore
    @State private var isShowingComposer = false
    @State private var path = NavigationPath()

    private var roster: [Member] {
        guard let cohort = store.cohort else { return [] }
        return store.members.filter { $0.isIn(cohort) }
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let cohort = store.cohort {
                        header(cohort)
                        ForEach(store.openTimePolls.filter { $0.cohortID == cohort.id }) { poll in
                            NavigationLink(value: PollRoute(id: poll.id)) {
                                TimePollCard(poll: poll)
                            }
                            .buttonStyle(PressableStyle(scale: 0.98))
                        }
                        privateSpace(cohort)
                        rosterSection
                    } else {
                        EmptyStateView(
                            systemImage: "circle.hexagongrid",
                            title: "No cohort yet",
                            message: "Once Mark places you in a cohort, its private space shows up here."
                        )
                    }
                }
                .padding(20)
            }
            .refreshable { await store.refresh() }
            .background(AppTheme.pageBackground)
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: UUID.self) { postID in
                FeedDetailView(postID: postID)
            }
            .navigationDestination(for: PollRoute.self) { route in
                TimePollView(pollID: route.id)
            }
            .navigationDestination(for: Member.self) { member in
                MemberDetailView(member: member)
            }
            .brandSheet(isPresented: $isShowingComposer) {
                if let cohort = store.cohort {
                    ComposePostView(destination: .cohort(cohort.id))
                }
            }
            .opensRequestedPost(on: .cohort) { id in
                path = NavigationPath()
                path.append(id)
            }
        }
        .background(AppTheme.navy.ignoresSafeArea())
    }

    private func header(_ cohort: CohortSummary) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if store.viewableCohorts.count > 1 {
                Menu {
                    Picker("Cohort", selection: Binding(
                        get: { cohort.id },
                        set: { id in
                            if let option = store.viewableCohorts.first(where: { $0.id == id }) { store.viewCohort(option) }
                        }
                    )) {
                        ForEach(store.viewableCohorts) { option in
                            VStack {
                                Text(option.shortLabel)
                                if let dates = option.dateRange { Text(dates) }
                            }
                            .tag(option.id)
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        cohortEyebrow(cohort)
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(AppTheme.accent)
                    }
                }
                .accessibilityLabel(cohort.isCouncil ? "The Council. Switch space" : "Cohort \(cohort.number). Switch cohort")
            } else {
                cohortEyebrow(cohort)
            }

            Text(cohort.cityLabel)
                .font(.display(.largeTitle, .bold))
                .foregroundStyle(AppTheme.ink)

            if cohort.isCouncil {
                Label(roster.count == 1 ? "1 member" : "\(roster.count) members", systemImage: "person.2")
                    .font(.display(.subheadline, .semibold))
                    .foregroundStyle(AppTheme.muted)
            } else {
                HStack(spacing: 8) {
                    if let dates = cohort.dateRange {
                        Label(dates, systemImage: "calendar")
                    }
                    Spacer()
                    Text(statusLabel(cohort.status))
                        .font(.display(.caption, .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(cohort.status == "completed" ? AppTheme.quietFill : AppTheme.brandFill)
                        .clipShape(Capsule())
                }
                .font(.display(.subheadline, .semibold))
                .foregroundStyle(AppTheme.muted)
            }
        }
        // Full width even when nothing in the card pushes it out (the
        // Council's header has no dates row).
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    /// An admin looking in on a cohort they aren't part of.
    private var isVisiting: Bool {
        guard let cohort = store.cohort, let me = store.currentMember else { return false }
        return !me.isIn(cohort)
    }

    private func cohortEyebrow(_ cohort: CohortSummary) -> some View {
        Text(cohort.isCouncil ? "Council" : "Cohort \(cohort.number)")
            .font(.display(.caption, .bold))
            .textCase(.uppercase)
            .tracking(1.2)
            .foregroundStyle(AppTheme.accent)
    }

    private func privateSpace(_ cohort: CohortSummary) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(spaceTitle(cohort))
                        .font(.display(.headline, .semibold))
                        .foregroundStyle(AppTheme.ink)
                    Label(privacyLine(cohort), systemImage: "lock.fill")
                        .font(.display(.caption, .medium))
                        .foregroundStyle(AppTheme.muted)
                }
                Spacer()
                if store.can(.cohortPost) {
                    Button {
                        isShowingComposer = true
                    } label: {
                        Image(systemName: "square.and.pencil")
                            .font(.headline)
                    }
                    .accessibilityLabel(cohort.isCouncil ? "Post to the Council" : isVisiting ? "Post to Cohort \(cohort.number)" : "Post to your cohort")
                }
            }

            if store.cohortPosts.isEmpty {
                EmptyStateView(
                    systemImage: "lock.rectangle.stack",
                    title: "Quiet so far",
                    message: cohort.isCouncil
                        ? (isVisiting ? "Nothing posted in the Council's space yet." : "Share what you're seeing across the network, or ask the others what they think.")
                        : isVisiting
                        ? "Nothing posted in Cohort \(cohort.number)'s space yet."
                        : "Follow up on something from \(cohort.city), or check in on someone you met there.",
                    actionTitle: store.can(.cohortPost) ? "Start the conversation" : nil,
                    action: { isShowingComposer = true }
                )
            } else {
                PostList(posts: store.cohortPosts)
            }
        }
        .padding(.top, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var rosterSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("\(store.cohort?.isCouncil == true ? "On the Council" : "In the room") · \(roster.count)")
                .font(.display(.headline, .semibold))
                .foregroundStyle(AppTheme.ink)
                .padding(.top, 8)

            ForEach(roster) { member in
                NavigationLink(value: member) {
                    MemberCard(member: member, showsChallenges: false)
                }
                .buttonStyle(PressableStyle(scale: 0.98))
            }
        }
    }

    private func spaceTitle(_ cohort: CohortSummary) -> String {
        if cohort.isCouncil { return isVisiting ? "The Council's space" : "Just the Council" }
        return isVisiting ? "Cohort \(cohort.number)'s space" : "Just your cohort"
    }

    private func privacyLine(_ cohort: CohortSummary) -> String {
        if cohort.isCouncil { return "Only the Council and 2CI admins can see this." }
        return isVisiting ? "Only this cohort and 2CI admins can see this." : "Only your cohort and 2CI admins can see this."
    }

    private func statusLabel(_ status: String) -> String {
        switch status {
        case "completed": "Alumni"
        case "upcoming": "Upcoming"
        case "active": "In session"
        default: status.capitalized
        }
    }
}
