import SwiftUI

// Reactions on posts and replies (backend migration 0024).
//
// Mark's calls (20 Dec 2026): a fixed set of five, names shown rather than
// bare counts (with ~30 members, who reacted is the point), on posts and
// replies alike. Authors hear about them in one bundled push, set up on the
// server.

/// The five reactions, in the order they're shown everywhere.
enum ReactionKind: String, CaseIterable, Identifiable, Hashable {
    case clap, idea, raise, heart, laugh

    var id: String { rawValue }

    var emoji: String {
        switch self {
        case .clap: "👏"
        case .idea: "💡"
        case .raise: "🙌"
        case .heart: "❤️"
        case .laugh: "😂"
        }
    }

    /// For VoiceOver and the who-reacted sheet.
    var label: String {
        switch self {
        case .clap: "Applause"
        case .idea: "Insight"
        case .raise: "Support"
        case .heart: "Love"
        case .laugh: "Funny"
        }
    }
}

struct FeedReaction: Hashable {
    let kind: ReactionKind
    let memberID: UUID
    let createdAt: Date
}

/// What a reaction is on: a post, or a reply inside a post.
enum ReactionTarget: Hashable {
    case post(UUID)
    case reply(UUID, inPost: UUID)

    var postID: UUID {
        switch self {
        case .post(let id): id
        case .reply(_, let post): post
        }
    }
}

/// One kind of reaction on a post or reply, and who gave it, earliest first.
struct ReactionGroup: Identifiable, Hashable {
    let kind: ReactionKind
    let memberIDs: [UUID]

    var id: ReactionKind { kind }
}

extension Array where Element == FeedReaction {
    /// The kinds present, in the fixed order, each with its people.
    var groups: [ReactionGroup] {
        let ordered = sorted { $0.createdAt < $1.createdAt }
        return ReactionKind.allCases.compactMap { kind in
            let ids = ordered.filter { $0.kind == kind }.map(\.memberID)
            return ids.isEmpty ? nil : ReactionGroup(kind: kind, memberIDs: ids)
        }
    }

    /// Everyone who reacted, once each, in the order they first did.
    var people: [UUID] {
        var seen = Set<UUID>()
        return sorted { $0.createdAt < $1.createdAt }
            .map(\.memberID)
            .filter { seen.insert($0).inserted }
    }
}

// MARK: - Store

extension AppStore {
    func reactions(on target: ReactionTarget) -> [FeedReaction] {
        guard let post = post(withID: target.postID) else { return [] }
        switch target {
        case .post:
            return post.reactions
        case .reply(let id, _):
            return post.replies.first { $0.id == id }?.reactions ?? []
        }
    }

    func hasReacted(_ kind: ReactionKind, on target: ReactionTarget) -> Bool {
        guard let me = currentMember?.id else { return false }
        return reactions(on: target).contains { $0.kind == kind && $0.memberID == me }
    }

    /// Adds the member's reaction, or takes it back if it's there. Unlike
    /// other writes, the screen changes first and goes back if the save
    /// fails: a reaction has to feel instant.
    func toggleReaction(_ kind: ReactionKind, on target: ReactionTarget) async throws {
        guard let me = currentMember?.id else { return }
        let adding = !hasReacted(kind, on: target)
        applyReaction(kind, adding: adding, on: target, by: me)
        if adding { activity.didAct() }
        guard !isDemo else { return }

        var postParam: JSONValue = .null
        var replyParam: JSONValue = .null
        switch target {
        case .post(let id): postParam = .uuid(id)
        case .reply(let id, _): replyParam = .uuid(id)
        }
        do {
            try await client.rpc("set_reaction", params: [
                "p_post": postParam,
                "p_reply": replyParam,
                "p_kind": .string(kind.rawValue),
                "p_on": .bool(adding)
            ])
        } catch {
            applyReaction(kind, adding: !adding, on: target, by: me)
            throw error
        }
    }

    private func applyReaction(_ kind: ReactionKind, adding: Bool, on target: ReactionTarget, by member: UUID) {
        func change(_ list: inout [FeedReaction]) {
            list.removeAll { $0.kind == kind && $0.memberID == member }
            if adding { list.append(FeedReaction(kind: kind, memberID: member, createdAt: Date())) }
        }
        mutatePost(target.postID) { post in
            switch target {
            case .post:
                change(&post.reactions)
            case .reply(let id, _):
                if let index = post.replies.firstIndex(where: { $0.id == id }) {
                    change(&post.replies[index].reactions)
                }
            }
        }
    }

    /// "You, Dana Smith, and 2 others", the way the push names people.
    func reactorNames(_ reactions: [FeedReaction]) -> String {
        let names = reactions.people.compactMap { id -> String? in
            if id == currentMember?.id { return "You" }
            return members.first { $0.id == id }?.name
        }
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        case 2: return "\(names[0]) and \(names[1])"
        case 3: return "\(names[0]), \(names[1]), and \(names[2])"
        default: return "\(names[0]), \(names[1]), and \(names.count - 2) others"
        }
    }
}

// MARK: - Reaction bar

/// The reactions on a post or reply: a chip per kind (tap to add or take
/// back yours), a button for the rest, and who reacted (tap for the list).
struct ReactionBar: View {
    @EnvironmentObject private var store: AppStore
    let target: ReactionTarget
    /// Replies get a smaller, quieter bar.
    var isCompact = false

    @State private var isPicking = false
    @State private var isShowingWho = false
    @State private var errorMessage: String?
    @State private var taps = 0

    private var reactions: [FeedReaction] { store.reactions(on: target) }

    var body: some View {
        let groups = reactions.groups
        VStack(alignment: .leading, spacing: 8) {
            ReactionFlow(spacing: 6) {
                ForEach(groups) { group in
                    ReactionChip(
                        group: group,
                        isMine: store.currentMember.map { group.memberIDs.contains($0.id) } ?? false,
                        isCompact: isCompact
                    ) {
                        toggle(group.kind)
                    }
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
                if store.can(.feedReply) {
                    addButton
                }
            }
            .animation(.spring(response: 0.3, dampingFraction: 0.72), value: groups)

            if !groups.isEmpty {
                Button {
                    isShowingWho = true
                } label: {
                    Text(store.reactorNames(reactions))
                        .font(.display(isCompact ? .caption2 : .caption, .medium))
                        .foregroundStyle(AppTheme.muted)
                        .lineLimit(1)
                        .contentTransition(.opacity)
                }
                .buttonStyle(PressableStyle(scale: 0.98))
                .accessibilityLabel("Reacted: \(store.reactorNames(reactions))")
                .accessibilityHint("Shows everyone who reacted")
            }
        }
        .sensoryFeedback(.selection, trigger: taps)
        .brandSheet(isPresented: $isShowingWho) {
            ReactionsSheet(target: target)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .saveErrorAlert($errorMessage)
    }

    private var addButton: some View {
        Button {
            isPicking = true
        } label: {
            HStack(spacing: 1) {
                Image(systemName: "face.smiling")
                    .font(.system(size: isCompact ? 13 : 15, weight: .medium))
                Image(systemName: "plus")
                    .font(.system(size: isCompact ? 7 : 8, weight: .heavy))
                    .offset(y: isCompact ? -4 : -5)
            }
            .foregroundStyle(AppTheme.muted)
            .padding(.horizontal, isCompact ? 8 : 10)
            .frame(height: isCompact ? 26 : 30)
            .background(Capsule().stroke(AppTheme.hairline, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle(scale: 0.9))
        .accessibilityLabel("Add a reaction")
        .popover(isPresented: $isPicking, arrowEdge: .bottom) {
            ReactionPicker(target: target) { kind in
                isPicking = false
                toggle(kind)
            }
            .presentationCompactAdaptation(.popover)
        }
    }

    private func toggle(_ kind: ReactionKind) {
        taps += 1
        Task {
            do {
                try await store.toggleReaction(kind, on: target)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

private struct ReactionChip: View {
    let group: ReactionGroup
    let isMine: Bool
    let isCompact: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(group.kind.emoji)
                    .font(.system(size: isCompact ? 13 : 15))
                Text("\(group.memberIDs.count)")
                    .font(.display(isCompact ? .caption2 : .caption, .bold))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(group.memberIDs.count)))
            }
            .foregroundStyle(isMine ? AppTheme.accent : AppTheme.strong)
            .padding(.horizontal, isCompact ? 8 : 10)
            .frame(height: isCompact ? 26 : 30)
            .background(Capsule().fill(isMine ? AppTheme.accent.opacity(0.12) : AppTheme.chipFill))
            .overlay(Capsule().stroke(isMine ? AppTheme.accent.opacity(0.6) : .clear, lineWidth: 1))
            .animation(.snappy(duration: 0.2), value: group.memberIDs.count)
        }
        .buttonStyle(PressableStyle(scale: 0.88))
        .accessibilityLabel("\(group.kind.label), \(group.memberIDs.count)")
        .accessibilityValue(isMine ? "Includes yours" : "")
        .accessibilityHint(isMine ? "Takes back your reaction" : "Adds yours")
    }
}

/// The five, in a bubble over the add button. Ones the member already gave
/// are ringed; tapping one takes it back.
private struct ReactionPicker: View {
    @EnvironmentObject private var store: AppStore
    let target: ReactionTarget
    let pick: (ReactionKind) -> Void

    @State private var isShown = false

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(ReactionKind.allCases.enumerated()), id: \.element) { index, kind in
                let mine = store.hasReacted(kind, on: target)
                Button {
                    pick(kind)
                } label: {
                    Text(kind.emoji)
                        .font(.system(size: 28))
                        .frame(width: 46, height: 46)
                        .background(Circle().fill(mine ? AppTheme.accent.opacity(0.14) : .clear))
                        .overlay(Circle().stroke(mine ? AppTheme.accent.opacity(0.6) : .clear, lineWidth: 1.5))
                }
                .buttonStyle(PressableStyle(scale: 0.8))
                .scaleEffect(isShown ? 1 : 0.4)
                .opacity(isShown ? 1 : 0)
                .animation(.spring(response: 0.32, dampingFraction: 0.62).delay(Double(index) * 0.03), value: isShown)
                .accessibilityLabel(kind.label)
                .accessibilityValue(mine ? "Selected" : "")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .onAppear { isShown = true }
    }
}

// MARK: - Who reacted

/// Everyone who reacted, filterable by kind. Tapping someone opens their
/// profile.
struct ReactionsSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let target: ReactionTarget

    @State private var filter: ReactionKind?

    var body: some View {
        let reactions = store.reactions(on: target)
        let groups = reactions.groups
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if groups.count > 1 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                filterChip(nil, text: "All \(reactions.people.count)")
                                ForEach(groups) { group in
                                    filterChip(group.kind, text: "\(group.kind.emoji) \(group.memberIDs.count)")
                                }
                            }
                        }
                    }

                    if reactions.isEmpty {
                        Text("No reactions yet.")
                            .font(.reading(.subheadline))
                            .foregroundStyle(AppTheme.muted)
                    }

                    VStack(spacing: 0) {
                        let ids = filter.flatMap { kind in groups.first { $0.kind == kind }?.memberIDs } ?? reactions.people
                        ForEach(Array(ids.enumerated()), id: \.element) { index, id in
                            if let member = store.members.first(where: { $0.id == id }) {
                                if index > 0 {
                                    Divider().overlay(AppTheme.hairline).padding(.leading, 52)
                                }
                                NavigationLink(value: member) {
                                    row(member, kinds: groups.filter { $0.memberIDs.contains(id) }.map(\.kind))
                                }
                                .buttonStyle(PressableStyle(scale: 0.98))
                            }
                        }
                    }
                    .cardStyle()
                }
                .padding(20)
                .animation(.snappy(duration: 0.25), value: filter)
            }
            .background(AppTheme.pageBackground)
            .navigationTitle("Reactions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(AppTheme.pageBackground, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .font(.display(.subheadline, .semibold))
                }
            }
            .navigationDestination(for: Member.self) { member in
                MemberDetailView(member: member)
            }
        }
    }

    private func filterChip(_ kind: ReactionKind?, text: String) -> some View {
        Button {
            filter = kind
        } label: {
            LabelChip(text: text, isSelected: filter == kind)
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(kind.map { "\($0.label) only" } ?? "Everyone")
    }

    private func row(_ member: Member, kinds: [ReactionKind]) -> some View {
        HStack(spacing: 12) {
            AvatarView(member: member, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(member.id == store.currentMember?.id ? "\(member.name) (you)" : member.name)
                    .font(.display(.subheadline, .semibold))
                    .foregroundStyle(AppTheme.ink)
                if !member.titleLine.isEmpty {
                    Text(member.titleLine)
                        .font(.display(.caption, .medium))
                        .foregroundStyle(AppTheme.muted)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Text(kinds.map(\.emoji).joined(separator: " "))
                .font(.system(size: 17))
                .accessibilityLabel(kinds.map(\.label).joined(separator: ", "))
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }
}

// MARK: - Layout

/// Lays chips out left to right, wrapping to a new line when they run out of
/// room, so five reactions fit on a narrow reply.
struct ReactionFlow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if needed > width, !current.indices.isEmpty {
                rows.append(current)
                current = Row(indices: [index], width: size.width, height: size.height)
            } else {
                current.indices.append(index)
                current.width = needed
                current.height = max(current.height, size.height)
            }
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}
