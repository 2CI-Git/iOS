import SwiftUI

struct FeedView: View {
    @EnvironmentObject private var store: AppStore
    @State private var isShowingComposer = false
    @State private var path: [UUID] = []

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if store.feedPosts.isEmpty {
                        EmptyStateView(
                            systemImage: "text.bubble",
                            title: "The floor is yours",
                            message: "Ask the network a question or share something worth reading. The first post sets the tone.",
                            actionTitle: store.can(.feedPost) ? "Write the first post" : nil,
                            action: { isShowingComposer = true }
                        )
                    }

                    PostList(posts: store.feedPosts)
                }
                .padding(20)
            }
            .refreshable { await store.refresh() }
            .background(AppTheme.pageBackground)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(AppTheme.pageBackground, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Image("NavWordmark")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 94, height: 40)
                        .accessibilityLabel("2CI")
                }

                if store.can(.feedPost) {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            isShowingComposer = true
                        } label: {
                            Image(systemName: "square.and.pencil")
                        }
                        .accessibilityLabel("New post")
                    }
                }
            }
            .navigationDestination(for: UUID.self) { postID in
                FeedDetailView(postID: postID)
            }
            .brandSheet(isPresented: $isShowingComposer) {
                ComposePostView(destination: .feed)
            }
            .opensRequestedPost(on: .feed) { path = [$0] }
        }
        .background(AppTheme.pageBackground.ignoresSafeArea())
    }
}

/// Opens the post a tapped notification asked for, when it belongs to this tab.
/// Checks on appear too, since a tab's view is built the first time it shows.
private struct OpensRequestedPost: ViewModifier {
    @EnvironmentObject private var store: AppStore
    let tab: ContentView.Tab
    let open: (UUID) -> Void

    func body(content: Content) -> some View {
        content
            .onAppear(perform: check)
            .onChange(of: store.requestedPost) { _, _ in check() }
    }

    private func check() {
        guard let request = store.requestedPost, request.tab == tab else { return }
        store.requestedPost = nil
        open(request.id)
    }
}

extension View {
    func opensRequestedPost(on tab: ContentView.Tab, open: @escaping (UUID) -> Void) -> some View {
        modifier(OpensRequestedPost(tab: tab, open: open))
    }
}

/// Post cards with edit and delete on long-press. Used by the feed and the
/// cohort space; the enclosing NavigationStack routes a post id to its detail.
struct PostList: View {
    @EnvironmentObject private var store: AppStore
    let posts: [FeedPost]

    @State private var editingPost: FeedPost?
    @State private var deletingPost: FeedPost?
    @State private var errorMessage: String?

    var body: some View {
        // A VStack, not a bare ForEach: modifiers on a ForEach would attach a
        // sheet and dialog to every row.
        VStack(alignment: .leading, spacing: 16) {
        ForEach(posts) { post in
            NavigationLink(value: post.id) {
                FeedPostCard(post: post)
            }
            .buttonStyle(PressableStyle(scale: 0.98))
            // A new post slides in at the top; a deleted one fades away.
            .transition(.asymmetric(
                insertion: .move(edge: .top).combined(with: .opacity),
                removal: .opacity.combined(with: .scale(scale: 0.96))
            ))
            .contextMenu {
                if store.canEdit(post) {
                    Button {
                        editingPost = post
                    } label: {
                        Label("Edit", systemImage: "pencil")
                    }
                }
                if store.canDelete(post) {
                    Button(role: .destructive) {
                        deletingPost = post
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                }
            }
        }
        }
        .animation(.snappy(duration: 0.3), value: posts.map(\.id))
        .brandSheet(item: $editingPost) { post in
            ComposePostView(editing: post)
        }
        .confirmationDialog(
            "Delete this post?",
            isPresented: Binding(get: { deletingPost != nil }, set: { if !$0 { deletingPost = nil } }),
            titleVisibility: .visible,
            presenting: deletingPost
        ) { post in
            Button("Delete post", role: .destructive) {
                Task {
                    do {
                        try await store.deletePost(post)
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
            }
        } message: { post in
            Text(post.replies.isEmpty ? "This can't be undone." : "Its \(post.replies.count) \(post.replies.count == 1 ? "reply" : "replies") will be deleted too. This can't be undone.")
        }
        .saveErrorAlert($errorMessage)
    }
}

struct FeedPostCard: View {
    let post: FeedPost

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 14) {
                PostAuthorHeader(post: post, avatarSize: 48)

                if post.kind == .announcement || post.kind == .prompt {
                    LabelChip(text: post.kind.rawValue, isSelected: true)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text(post.title)
                        .font(.display(size: 17, .bold, relativeTo: .headline))
                        .foregroundStyle(AppTheme.ink)

                    let shortBody = PostLinks.trimmingTrailingLink(post.body)
                    if !shortBody.isEmpty {
                        Text(shortBody)
                            .font(.reading(.subheadline))
                            .lineSpacing(2)
                            .foregroundStyle(AppTheme.ink.opacity(0.82))
                            .lineLimit(6)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if let link = PostLinks.firstURL(in: post.body) {
                    LinkPreviewCard(url: link)
                }
            }
            .accessibilityElement(children: .combine)

            // Reactions are their own buttons inside the card's link; the
            // rest of the card still opens the post.
            HStack(alignment: .top, spacing: 12) {
                ReactionBar(target: .post(post.id))
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    Image(systemName: "bubble.left.and.bubble.right")
                    Text(replyCountLabel)
                    Image(systemName: "arrow.up.forward")
                        .padding(.leading, 2)
                }
                .font(.display(.subheadline, .semibold))
                .foregroundStyle(AppTheme.strong)
                .frame(height: 30)
                .fixedSize()
                .accessibilityElement(children: .combine)
            }
            .padding(.top, 4)
        }
        .cardStyle()
        .overlay(alignment: .leading) {
            if post.kind == .announcement {
                UnevenRoundedRectangle(topLeadingRadius: 8, bottomLeadingRadius: 8, style: .continuous)
                    .fill(AppTheme.accent)
                    .frame(width: 4)
            }
        }
    }

    private var replyCountLabel: String {
        switch post.replies.count {
        case 0: "Reply"
        case 1: "1 reply"
        default: "\(post.replies.count) replies"
        }
    }
}

struct PostAuthorHeader: View {
    let post: FeedPost
    var avatarSize: CGFloat = 48

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            AvatarView(member: post.author, size: avatarSize)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(post.author.name)
                        .font(.display(.subheadline, .semibold))
                        .foregroundStyle(AppTheme.ink)

                    if post.author.role != .member {
                        RoleBadge(role: post.author.role)
                    }
                }

                Text(subtitle)
                    .font(.display(.caption, .medium))
                    .foregroundStyle(AppTheme.muted)
                    .lineLimit(1)
            }
        }
    }

    private var subtitle: String {
        var parts = [post.timestamp]
        if !post.author.titleLine.isEmpty { parts.insert(post.author.titleLine, at: 0) }
        if post.isEdited { parts.append("edited") }
        return parts.joined(separator: " · ")
    }
}
