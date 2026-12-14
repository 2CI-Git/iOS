import SwiftUI

/// Writes a new post (to the feed or the member's cohort) or edits one.
struct ComposePostView: View {
    enum Destination: Equatable {
        case feed
        case cohort(UUID)

        var cohortID: UUID? {
            if case .cohort(let id) = self { return id }
            return nil
        }
    }

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: AppStore

    private let destination: Destination
    private let editingPost: FeedPost?

    @State private var kind: FeedPostKind
    @State private var title: String
    @State private var bodyText: String
    @State private var isSaving = false
    @State private var errorMessage: String?
    @FocusState private var focusedField: Field?

    private enum Field { case title, body }

    init(destination: Destination) {
        self.destination = destination
        self.editingPost = nil
        _kind = State(initialValue: .update)
        _title = State(initialValue: "")
        _bodyText = State(initialValue: "")
    }

    init(editing post: FeedPost) {
        self.destination = post.cohortID.map(Destination.cohort) ?? .feed
        self.editingPost = post
        _kind = State(initialValue: post.kind)
        _title = State(initialValue: post.title)
        _bodyText = State(initialValue: post.body)
    }

    private var availableKinds: [FeedPostKind] {
        var kinds: [FeedPostKind] = [.update, .prompt, .resource, .milestone]
        if store.can(.feedAnnounce) && destination == .feed {
            kinds.insert(.announcement, at: 0)
        }
        return kinds
    }

    var body: some View {
        NavigationStack {
            Form {
                if editingPost == nil {
                    Section {
                        Picker("Type", selection: $kind) {
                            ForEach(availableKinds, id: \.self) { kind in
                                Text(kind.rawValue).tag(kind)
                            }
                        }
                    } footer: {
                        Text(kindHint)
                            .formFooterStyle()
                    }
                    .listRowBackground(AppTheme.cardBackground)
                }

                Section {
                    TextField("Title", text: $title)
                        .font(.display(.headline, .semibold))
                        .focused($focusedField, equals: .title)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .body }

                    TextField(bodyPlaceholder, text: $bodyText, axis: .vertical)
                        .font(.reading(.body))
                        .lineLimit(6...14)
                        .focused($focusedField, equals: .body)
                }
                .listRowBackground(AppTheme.cardBackground)
            }
            .scrollContentBackground(.hidden)
            .background(AppTheme.pageBackground)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(navigationTitle)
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
                        Button(editingPost == nil ? "Post" : "Save") {
                            Task { await save() }
                        }
                        .fontWeight(.semibold)
                        .disabled(!canSave)
                    }
                }
            }
            .interactiveDismissDisabled(isSaving || hasDraft)
            .saveErrorAlert($errorMessage)
            .onAppear { focusedField = .title }
        }
    }

    /// Posting into the Council's space rather than a cohort's.
    private var isCouncil: Bool {
        guard let id = destination.cohortID else { return false }
        return store.councilSpace?.id == id
    }

    private var navigationTitle: String {
        if editingPost != nil { return "Edit post" }
        if destination == .feed { return "New post" }
        return isCouncil ? "Post to the Council" : "Post to your cohort"
    }

    private var bodyPlaceholder: String {
        if destination == .feed { return "What do you want to share with the network?" }
        return isCouncil ? "Only the Council will see this." : "Only your cohort will see this."
    }

    private var kindHint: String {
        switch kind {
        case .announcement: "Goes to everyone in the network. Use sparingly."
        case .prompt: "A question for the network to answer."
        case .update: "What's happening with you."
        case .resource: "Something worth reading, watching, or using."
        case .milestone: "A win worth marking."
        }
    }

    private var hasDraft: Bool {
        editingPost == nil && !(title.trimmed.isEmpty && bodyText.trimmed.isEmpty)
    }

    private var canSave: Bool {
        guard !title.trimmed.isEmpty, !bodyText.trimmed.isEmpty else { return false }
        if let editingPost {
            return title.trimmed != editingPost.title || bodyText.trimmed != editingPost.body
        }
        return true
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }

        do {
            if let editingPost {
                try await store.editPost(editingPost, title: title.trimmed, body: bodyText.trimmed)
            } else {
                try await store.createPost(kind: kind, title: title.trimmed, body: bodyText.trimmed, cohortID: destination.cohortID)
            }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
