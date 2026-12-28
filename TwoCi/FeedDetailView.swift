import SwiftUI
import UIKit

struct FeedDetailView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let postID: UUID

    @State private var replyText = ""
    @State private var isSending = false
    @State private var errorMessage: String?
    @State private var isEditingPost = false
    @State private var isConfirmingDelete = false
    @State private var editingReply: FeedReply?
    @State private var editingReplyText = ""
    @FocusState private var isReplyFocused: Bool

    var body: some View {
        Group {
            if let post = store.post(withID: postID) {
                content(for: post)
            } else {
                EmptyStateView(systemImage: "trash", title: "This post was deleted", message: "Its author or a moderator removed it.")
                    .frame(maxHeight: .infinity)
                    .background(AppTheme.pageBackground)
            }
        }
        .saveErrorAlert($errorMessage)
        .opensLinksInApp()
        .onAppear { store.activity.record(.postOpened) }
    }

    private func content(for post: FeedPost) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 16) {
                    PostAuthorHeader(post: post, avatarSize: 56)

                    if post.kind == .announcement || post.kind == .prompt {
                        LabelChip(text: post.kind.rawValue, isSelected: true)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text(post.title)
                            .font(.display(.title2, .bold))
                            .foregroundStyle(AppTheme.ink)

                        Text(PostLinks.attributed(post.body))
                            .font(.reading(.body))
                            .lineSpacing(3)
                            .foregroundStyle(AppTheme.ink.opacity(0.84))
                            .tint(AppTheme.accent)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if let link = PostLinks.firstURL(in: post.body) {
                        LinkPreviewButton(url: link)
                    }

                    ReactionBar(target: .post(post.id))
                }
                .cardStyle()

                VStack(alignment: .leading, spacing: 12) {
                    Text("Replies")
                        .font(.display(.headline, .semibold))
                        .foregroundStyle(AppTheme.ink)

                    if post.replies.isEmpty {
                        Text("No replies yet. Be the first.")
                            .font(.reading(.subheadline))
                            .foregroundStyle(AppTheme.muted)
                            .padding(.vertical, 8)
                    } else {
                        ForEach(post.replies) { reply in
                            ReplyRow(reply: reply, postID: post.id)
                                .contextMenu { replyMenu(reply, in: post) }
                                .transition(.opacity.combined(with: .move(edge: .bottom)))
                        }
                    }
                }
                .animation(.snappy(duration: 0.3), value: post.replies.map(\.id))
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardStyle()

                if store.can(.feedReply) {
                    replyComposer(for: post)
                }
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await store.refresh() }
        .background(AppTheme.pageBackground)
        .navigationTitle(post.cohortID == nil ? "Post" : post.cohortID == store.councilSpace?.id ? "Council post" : "Cohort post")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    let muted = store.isMuted(post.id)
                    Button {
                        Task {
                            do {
                                try await store.setMuted(!muted, postID: post.id)
                            } catch {
                                errorMessage = error.localizedDescription
                            }
                        }
                    } label: {
                        if muted {
                            Label("Unmute this conversation", systemImage: "bell")
                        } else {
                            Label("Mute this conversation", systemImage: "bell.slash")
                        }
                    }
                    if store.canEdit(post) {
                        Button {
                            isEditingPost = true
                        } label: {
                            Label("Edit post", systemImage: "pencil")
                        }
                    }
                    if store.canDelete(post) {
                        Button(role: .destructive) {
                            isConfirmingDelete = true
                        } label: {
                            Label("Delete post", systemImage: "trash")
                        }
                    }
                } label: {
                    Image(systemName: store.isMuted(post.id) ? "bell.slash.circle" : "ellipsis.circle")
                }
                .accessibilityLabel("Post options")
            }
        }
        .brandSheet(isPresented: $isEditingPost) {
            ComposePostView(editing: post)
        }
        .confirmationDialog("Delete this post?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Delete post", role: .destructive) {
                Task {
                    do {
                        try await store.deletePost(post)
                        dismiss()
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
            }
        } message: {
            Text("This can't be undone.")
        }
        .alert("Edit reply", isPresented: Binding(get: { editingReply != nil }, set: { if !$0 { editingReply = nil } })) {
            TextField("Reply", text: $editingReplyText, axis: .vertical)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                guard let reply = editingReply else { return }
                let text = editingReplyText.trimmed
                guard !text.isEmpty, text != reply.body else { return }
                Task {
                    do {
                        try await store.editReply(reply, in: post, body: text)
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func replyMenu(_ reply: FeedReply, in post: FeedPost) -> some View {
        Button {
            UIPasteboard.general.string = reply.body
        } label: {
            Label("Copy", systemImage: "doc.on.doc")
        }
        if store.canEdit(reply) {
            Button {
                editingReplyText = reply.body
                editingReply = reply
            } label: {
                Label("Edit", systemImage: "pencil")
            }
        }
        if store.canDelete(reply) {
            Button(role: .destructive) {
                Task {
                    do {
                        try await store.deleteReply(reply, from: post)
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    private func replyComposer(for post: FeedPost) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Write a reply", text: $replyText, axis: .vertical)
                .font(.reading(.body))
                .lineLimit(3...8)
                .padding(10)
                .background(AppTheme.field)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(AppTheme.hairline, lineWidth: 1)
                )
                .focused($isReplyFocused)
                .disabled(isSending)

            Button {
                Task { await sendReply(to: post) }
            } label: {
                HStack {
                    if isSending {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "arrow.up.circle.fill")
                    }
                    Text(isSending ? "Posting" : "Post reply")
                }
                .font(.display(.subheadline, .semibold))
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(AppTheme.secondaryFill)
            .disabled(replyText.trimmed.isEmpty || isSending)
        }
        .cardStyle()
    }

    private func sendReply(to post: FeedPost) async {
        let text = replyText.trimmed
        guard !text.isEmpty else { return }

        isSending = true
        defer { isSending = false }

        do {
            try await store.addReply(to: post, body: text)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            replyText = ""
            isReplyFocused = false
        } catch {
            // The draft stays in the box, so nothing typed is lost.
            errorMessage = error.localizedDescription
        }
    }
}

private struct ReplyRow: View {
    let reply: FeedReply
    let postID: UUID

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            AvatarView(member: reply.author, size: 40)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(reply.author.name)
                        .font(.display(.subheadline, .semibold))
                        .foregroundStyle(AppTheme.ink)

                    Text(reply.isEdited ? "\(reply.timestamp) · edited" : reply.timestamp)
                        .font(.display(.caption, .medium))
                        .foregroundStyle(AppTheme.muted)
                }

                Text(PostLinks.attributed(reply.body))
                    .font(.reading(.subheadline))
                    .lineSpacing(2)
                    .foregroundStyle(AppTheme.ink.opacity(0.84))
                    .tint(AppTheme.accent)
                    .fixedSize(horizontal: false, vertical: true)

                ReactionBar(target: .reply(reply.id, inPost: postID), isCompact: true)
                    .padding(.top, 4)
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }
}
