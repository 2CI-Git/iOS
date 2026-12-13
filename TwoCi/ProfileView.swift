import PhotosUI
import SwiftUI
import UIKit
import UserNotifications

struct ProfileView: View {
    @EnvironmentObject private var store: AppStore
    @State private var isEditing = false
    @State private var isShowingSettings = false
    @State private var isReferring = false

    var body: some View {
        NavigationStack {
            Group {
                if let member = store.currentMember {
                    MemberDetailView(member: member, onRefer: { isReferring = true })
                } else {
                    ProgressView()
                }
            }
            .toolbar {
                if store.can(.profileEdit) {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Edit") { isEditing = true }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        isShowingSettings = true
                    } label: {
                        Image(systemName: "gearshape.fill")
                    }
                    .accessibilityLabel("Settings")
                }
            }
            .brandSheet(isPresented: $isEditing) {
                ProfileEditView()
            }
            .brandSheet(isPresented: $isShowingSettings) {
                SettingsView()
            }
            .brandSheet(isPresented: $isReferring) {
                ReferSheet()
            }
        }
        .background(AppTheme.navy.ignoresSafeArea())
    }
}

struct ProfileEditView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: AppStore

    @State private var draft: Member?
    @State private var phone = ""
    @State private var hidePhone = false
    @State private var challenges: [AffinityLabel] = []
    @State private var goals: [Goal] = []
    @State private var isSaving = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                if let binding = Binding($draft) {
                    VStack(alignment: .leading, spacing: 24) {
                        PhotoPickerRow(member: binding.wrappedValue)

                        ProfileFieldsForm(draft: binding)

                        EditSection(title: "Contact") {
                            PhoneFields(phone: $phone, hidePhone: $hidePhone)
                        }

                        EditSection(title: "The hard thing right now", subtitle: "Pick up to \(PickLimits.challenges).") {
                            PickListView(options: store.challengeOptions, limit: PickLimits.challenges, name: \.name, selection: $challenges)
                        }

                        EditSection(title: "What you're working toward", subtitle: "Pick up to \(PickLimits.goals).") {
                            PickListView(options: store.goalOptions, limit: PickLimits.goals, name: \.name, selection: $goals)
                        }
                    }
                    .padding(20)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .background(AppTheme.pageBackground)
            .navigationTitle("Edit profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                    } else {
                        Button("Save") { Task { await save() } }
                            .fontWeight(.semibold)
                            .disabled(draft.map { !ProfileFieldsForm.isComplete($0) } ?? true)
                    }
                }
            }
            .interactiveDismissDisabled(isSaving)
            .saveErrorAlert($errorMessage)
            .onAppear(perform: loadDraft)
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

    private func save() async {
        guard let draft, let me = store.currentMember else { return }
        isSaving = true
        defer { isSaving = false }

        do {
            try await store.saveProfile(draft)
            if phone.trimmed != (me.phone ?? "") || hidePhone != me.hidePhone {
                try await store.savePhone(phone, hidden: hidePhone)
            }
            if challenges.map(\.id) != me.challenges.map(\.id) {
                try await store.saveChallenges(challenges)
            }
            if goals.map(\.id) != me.goals.map(\.id) {
                try await store.saveGoals(goals)
            }
            store.activity.record(.profileEdited)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct EditSection<Content: View>: View {
    let title: String
    var subtitle: String?
    let content: Content

    init(title: String, subtitle: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.display(.headline, .semibold))
                    .foregroundStyle(AppTheme.ink)
                if let subtitle {
                    Text(subtitle)
                        .font(.reading(.footnote))
                        .foregroundStyle(AppTheme.muted)
                }
            }
            content
        }
    }
}

/// Shows the member's photo and uploads a new one as soon as it's picked.
struct PhotoPickerRow: View {
    @EnvironmentObject private var store: AppStore
    let member: Member
    @State private var selection: PhotosPickerItem?
    @State private var isUploading = false
    @State private var errorMessage: String?

    var body: some View {
        HStack(spacing: 16) {
            AvatarView(member: store.currentMember ?? member, size: 76)
                .overlay {
                    if isUploading {
                        Circle().fill(.black.opacity(0.35))
                        ProgressView().tint(.white)
                    }
                }

            VStack(alignment: .leading, spacing: 10) {
                PhotosPicker(selection: $selection, matching: .images, photoLibrary: .shared()) {
                    Label(member.avatarURL.isEmpty ? "Add a photo" : "Change photo", systemImage: "photo.on.rectangle")
                        .font(.display(.subheadline, .semibold))
                }
                .disabled(isUploading)

                LinkedInPhotoButton(isWorking: $isUploading, errorMessage: $errorMessage)
            }

            Spacer()
        }
        .onChange(of: selection) { _, item in
            guard let item else { return }
            Task { await upload(item) }
        }
        .saveErrorAlert($errorMessage)
    }

    private func upload(_ item: PhotosPickerItem) async {
        isUploading = true
        defer {
            isUploading = false
            selection = nil
        }

        do {
            guard
                let data = try await item.loadTransferable(type: Data.self),
                let image = UIImage(data: data),
                let jpeg = image.resizedForAvatar().jpegData(compressionQuality: 0.85)
            else {
                errorMessage = "That photo couldn't be read. Try a different one."
                return
            }
            try await store.uploadAvatar(jpegData: jpeg)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private extension UIImage {
    /// A square-ish 800px image: sharp on any screen, small to upload.
    func resizedForAvatar(maxSide: CGFloat = 800) -> UIImage {
        let scale = min(1, maxSide / max(size.width, size.height))
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: target))
        }
    }
}

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var authManager: AuthManager
    @EnvironmentObject private var store: AppStore
    @State private var errorMessage: String?
    @State private var isSendingFeedback = false
    @State private var isConfirmingDeletion = false
    @State private var deletionRequested = false
    @State private var notificationStatus: UNAuthorizationStatus?
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(Appearance.storageKey) private var appearance: Appearance = .system

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        isSendingFeedback = true
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Send feedback")
                                    .font(.display(.subheadline, .semibold))
                                    .foregroundStyle(AppTheme.ink)
                                Text("Tell Mark what's working and what isn't.")
                                    .font(.display(.caption, .medium))
                                    .foregroundStyle(AppTheme.muted)
                            }
                        } icon: {
                            Image(systemName: "bubble.left.and.text.bubble.right.fill")
                                .foregroundStyle(AppTheme.accent)
                        }
                    }
                } footer: {
                    Text("Or shake your phone on any tab.")
                        .formFooterStyle()
                }
                .listRowBackground(AppTheme.cardBackground)

                Section {
                    Picker("Appearance", selection: $appearance) {
                        ForEach(Appearance.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.vertical, 4)
                } header: {
                    Text("Appearance")
                        .formHeaderStyle()
                } footer: {
                    Text("Match phone switches between light and dark with your iPhone.")
                        .formFooterStyle()
                }
                .listRowBackground(AppTheme.cardBackground)

                ForEach(PushTopic.Group.allCases) { group in
                    Section {
                        ForEach(store.preferences.filter { $0.topic.group == group }) { preference in
                            preferenceToggle(preference)
                            if preference.topic == .newPosts && preference.isEnabled {
                                postDeliveryRows
                            }
                        }
                    } header: {
                        if group == PushTopic.Group.allCases.first {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Push notifications")
                                    .font(.display(.subheadline, .bold))
                                    .foregroundStyle(AppTheme.ink)
                                    .textCase(nil)
                                    .padding(.bottom, 6)
                                Text(group.rawValue)
                                    .formHeaderStyle()
                            }
                        } else {
                            Text(group.rawValue)
                                .formHeaderStyle()
                        }
                    } footer: {
                        if group == PushTopic.Group.allCases.last {
                            systemNotificationNote
                        }
                    }
                    .listRowBackground(AppTheme.cardBackground)
                }

                Section {
                    Text("Admins can see whether you've been in the app recently and how often you post or reply. Nobody can see what you read or whose profile you opened.")
                        .font(.reading(.footnote))
                        .foregroundStyle(AppTheme.ink.opacity(0.82))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 2)
                    Link(destination: URL(string: "https://admin.the2ci.com/privacy")!) {
                        Label("Privacy policy", systemImage: "hand.raised")
                    }
                    Link(destination: URL(string: "https://admin.the2ci.com/support")!) {
                        Label("Help and support", systemImage: "questionmark.circle")
                    }
                } header: {
                    Text("Privacy")
                        .formHeaderStyle()
                }
                .listRowBackground(AppTheme.cardBackground)

                EmailsSection()

                Section {
                    Button(role: .destructive) {
                        Task {
                            await store.unregisterDevice()
                            authManager.signOut()
                            dismiss()
                        }
                    } label: {
                        Label("Sign out", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                }
                .listRowBackground(AppTheme.cardBackground)

                Section {
                    Button(role: .destructive) {
                        isConfirmingDeletion = true
                    } label: {
                        Label(deletionRequested ? "Deletion requested" : "Ask to delete my account", systemImage: "person.crop.circle.badge.xmark")
                    }
                    .disabled(deletionRequested)
                } footer: {
                    Text(deletionRequested
                         ? "We'll remove your profile, posts, and replies within 7 days and email you when it's done."
                         : "Removes your profile, posts, and replies from 2CI.")
                        .formFooterStyle()
                }
                .listRowBackground(AppTheme.cardBackground)
            }
            .scrollContentBackground(.hidden)
            .background(AppTheme.pageBackground)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .saveErrorAlert($errorMessage)
            .task(id: scenePhase) { await loadNotificationStatus() }
            .brandSheet(isPresented: $isSendingFeedback) {
                FeedbackView(screen: "Settings", source: .menu)
            }
            .confirmationDialog("Delete your 2CI account?", isPresented: $isConfirmingDeletion, titleVisibility: .visible) {
                Button("Ask to delete my account", role: .destructive) {
                    Task {
                        do {
                            try await store.requestAccountDeletion()
                            deletionRequested = true
                        } catch {
                            errorMessage = error.localizedDescription
                        }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Your profile, posts, and replies will be removed within 7 days, and we'll email you when it's done. You can keep using the app until then.")
            }
        }
    }

    private func preferenceToggle(_ preference: NotificationPreference) -> some View {
        Toggle(isOn: Binding(
            get: { preference.isEnabled },
            set: { enabled in
                Task {
                    do {
                        try await store.setPreference(preference.topic, enabled: enabled)
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
            }
        )) {
            VStack(alignment: .leading, spacing: 3) {
                Text(preference.topic.title)
                    .font(.display(.subheadline, .semibold))
                Text(preference.topic.detail)
                    .font(.display(.caption, .medium))
                    .foregroundStyle(AppTheme.muted)
            }
        }
        .tint(AppTheme.accent)
    }

    /// Every post as it happens, or one quiet summary a day at a set time.
    @ViewBuilder
    private var postDeliveryRows: some View {
        Picker("New posts", selection: Binding(
            get: { store.postDelivery },
            set: { delivery in savePostDelivery(delivery, minutes: store.summaryMinutes) }
        )) {
            ForEach(PostDelivery.allCases) { option in
                Text(option.title).tag(option)
            }
        }
        .pickerStyle(.segmented)
        .padding(.vertical, 4)
        if store.postDelivery == .summary {
            DatePicker("Summary arrives at", selection: Binding(
                get: {
                    Calendar.current.date(bySettingHour: store.summaryMinutes / 60, minute: store.summaryMinutes % 60, second: 0, of: .now) ?? .now
                },
                set: { date in
                    let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                    savePostDelivery(.summary, minutes: (parts.hour ?? 8) * 60 + (parts.minute ?? 0))
                }
            ), displayedComponents: .hourAndMinute)
            .font(.reading(.subheadline))
            .tint(AppTheme.accent)
        }
    }

    private func savePostDelivery(_ delivery: PostDelivery, minutes: Int) {
        Task {
            do {
                try await store.setPostDelivery(delivery, minutes: minutes)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    /// The switches above only matter if iOS lets 2CI notify at all.
    @ViewBuilder
    private var systemNotificationNote: some View {
        switch notificationStatus {
        case .denied:
            VStack(alignment: .leading, spacing: 6) {
                Text("Notifications are off for 2CI in your iPhone's settings, so none of these will arrive.")
                    .formFooterStyle()
                Button("Open iPhone Settings") {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .font(.display(.footnote, .semibold))
                .tint(AppTheme.accent)
            }
        case .notDetermined:
            VStack(alignment: .leading, spacing: 6) {
                Text("2CI hasn't asked to send notifications yet.")
                    .formFooterStyle()
                Button("Turn on notifications") {
                    Task {
                        await PushManager.shared.requestAuthorization()
                        await loadNotificationStatus()
                    }
                }
                .font(.display(.footnote, .semibold))
                .tint(AppTheme.accent)
            }
        default:
            EmptyView()
        }
    }

    private func loadNotificationStatus() async {
        notificationStatus = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }
}
