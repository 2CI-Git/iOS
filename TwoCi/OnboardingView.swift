import SwiftUI
import UserNotifications

/// First sign-in: "here's what we have, fix anything wrong." Opens on the
/// profile Mark pre-seeded, saves each step as the member moves on, and ends by
/// asking to allow notifications.
struct OnboardingView: View {
    @EnvironmentObject private var store: AppStore

    @State private var step: Step = .profile
    @State private var draft: Member?
    @State private var phone = ""
    @State private var hidePhone = false
    @State private var challenges: [AffinityLabel] = []
    @State private var goals: [Goal] = []
    @State private var isSaving = false
    @State private var errorMessage: String?

    enum Step: Int, CaseIterable {
        case profile, challenges, goals, contact, notifications

        var title: String {
            switch self {
            case .profile: "Here's what we have"
            case .challenges: "The hard thing right now"
            case .goals: "What you're working toward"
            case .contact: "How members reach you"
            case .notifications: "Stay in the loop"
            }
        }

        var intro: String {
            switch self {
            case .profile: "Mark filled this in from what he knows. Fix anything that's wrong, and add a photo so people recognize you."
            case .challenges: "Pick up to \(PickLimits.challenges). Members facing the same thing can find you, and you them."
            case .goals: "Pick up to \(PickLimits.goals). Someone who has already done it may be one tap away."
            case .contact: "Your email is visible to members. Add a mobile if you're happy to get a call or a text."
            case .notifications: "2CI only notifies you about things that are about you."
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ProgressView(value: Double(step.rawValue + 1), total: Double(Step.allCases.count))
                .tint(AppTheme.accent)
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .accessibilityLabel("Step \(step.rawValue + 1) of \(Step.allCases.count)")

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(step.title)
                            .font(.display(.title, .bold))
                            .foregroundStyle(AppTheme.ink)
                        Text(step.intro)
                            .font(.reading(.subheadline))
                            .foregroundStyle(AppTheme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    stepContent
                }
                .padding(20)
                .id(step)
                .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
            }
            .scrollDismissesKeyboard(.interactively)

            footer
        }
        .background(AppTheme.pageBackground)
        .saveErrorAlert($errorMessage)
        .onAppear(perform: loadDraft)
    }

    @ViewBuilder
    private var stepContent: some View {
        switch step {
        case .profile:
            if let binding = Binding($draft) {
                VStack(alignment: .leading, spacing: 20) {
                    PhotoPickerRow(member: binding.wrappedValue)
                    ProfileFieldsForm(draft: binding)
                }
            }
        case .challenges:
            PickListView(options: store.challengeOptions, limit: PickLimits.challenges, name: \.name, selection: $challenges)
        case .goals:
            PickListView(options: store.goalOptions, limit: PickLimits.goals, name: \.name, selection: $goals)
        case .contact:
            VStack(alignment: .leading, spacing: 16) {
                if let email = draft?.email {
                    LabeledField("Email") {
                        Text(email)
                            .foregroundStyle(AppTheme.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                PhoneFields(phone: $phone, hidePhone: $hidePhone)
            }
        case .notifications:
            VStack(alignment: .leading, spacing: 12) {
                // The main ones; Settings has every switch.
                ForEach([PushTopic.newPosts, .replies, .cohortPosts, .councilPosts, .announcements, .events, .oneOnOnes]
                    .filter { $0.applies(to: store.currentMember?.role ?? .member) }) { topic in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: icon(for: topic))
                            .font(.headline)
                            .foregroundStyle(AppTheme.accent)
                            .frame(width: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(topic.title)
                                .font(.display(.subheadline, .semibold))
                                .foregroundStyle(AppTheme.ink)
                            Text(topic.detail)
                                .font(.display(.caption, .medium))
                                .foregroundStyle(AppTheme.muted)
                        }
                    }
                }
                Text("You can change these any time in Settings.")
                    .font(.reading(.footnote))
                    .foregroundStyle(AppTheme.muted)
                    .padding(.top, 4)
            }
            .cardStyle()
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if step != .profile {
                Button {
                    move(to: Step(rawValue: step.rawValue - 1))
                } label: {
                    Image(systemName: "chevron.left")
                        .frame(width: 44, height: 22)
                }
                .buttonStyle(.bordered)
                .tint(AppTheme.strong)
                .disabled(isSaving)
                .accessibilityLabel("Back")
            }

            Button {
                Task { await advance() }
            } label: {
                HStack {
                    if isSaving { ProgressView().tint(.white) }
                    Text(primaryLabel)
                }
                .font(.display(.headline, .semibold))
                .frame(maxWidth: .infinity, minHeight: 22)
            }
            .buttonStyle(.borderedProminent)
            .tint(AppTheme.brandFill)
            .disabled(!canContinue || isSaving)
        }
        .padding(20)
        .background(AppTheme.cardBackground.ignoresSafeArea())
    }

    private var primaryLabel: String {
        switch step {
        case .challenges where challenges.isEmpty, .goals where goals.isEmpty: "Skip for now"
        case .notifications: "Turn on notifications"
        default: "Looks right"
        }
    }

    private var canContinue: Bool {
        guard step == .profile else { return true }
        return draft.map(ProfileFieldsForm.isComplete) ?? false
    }

    private func icon(for topic: PushTopic) -> String {
        switch topic {
        case .newPosts: "text.bubble.fill"
        case .replies: "arrowshape.turn.up.left.fill"
        case .reactions: "face.smiling.inverse"
        case .cohortPosts: "lock.fill"
        case .councilPosts: "building.columns.fill"
        case .announcements: "megaphone.fill"
        case .events: "calendar"
        case .eventReminders: "bell.fill"
        case .polls: "checklist"
        case .newMembers: "person.crop.circle.badge.plus"
        case .whatYouMissed: "sparkles"
        case .oneOnOnes: "person.2.wave.2.fill"
        }
    }

    private func loadDraft() {
        guard draft == nil, let me = store.currentMember else { return }
        draft = me
        phone = me.phone ?? ""
        hidePhone = me.hidePhone
        challenges = me.challenges
        goals = me.goals
    }

    private func move(to next: Step?) {
        guard let next else { return }
        withAnimation(.easeInOut(duration: 0.28)) { step = next }
    }

    /// Saves this step, then moves on. Nothing advances until the save lands.
    private func advance() async {
        guard let me = store.currentMember else { return }
        isSaving = true
        defer { isSaving = false }

        do {
            switch step {
            case .profile:
                if let draft { try await store.saveProfile(draft) }
            case .challenges:
                if challenges.map(\.id) != me.challenges.map(\.id) { try await store.saveChallenges(challenges) }
            case .goals:
                if goals.map(\.id) != me.goals.map(\.id) { try await store.saveGoals(goals) }
            case .contact:
                if phone.trimmed != (me.phone ?? "") || hidePhone != me.hidePhone {
                    try await store.savePhone(phone, hidden: hidePhone)
                }
            case .notifications:
                // The member's answer doesn't block entry; they're in either way.
                await PushManager.shared.requestAuthorization()
                try await store.completeOnboarding()
                return
            }
            move(to: Step(rawValue: step.rawValue + 1))
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
