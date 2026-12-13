import SwiftUI

struct DirectoryView: View {
    @EnvironmentObject private var store: AppStore
    /// One pick per facet. Picks combine: Cohort 2 and Dallas–Fort Worth
    /// shows only the Cohort 2 members in Dallas–Fort Worth.
    @State private var picks: [DirectoryFilter: String] = [:]
    @State private var searchText = ""

    private func options(for facet: DirectoryFilter) -> [String] {
        switch facet {
        case .cohort:
            let cohorts = Set(store.members.flatMap(\.allCohorts)).sorted { $0.number < $1.number }
            var options = cohorts.map(\.shortLabel)
            if store.members.contains(where: { $0.role == .council }) { options.append("Council") }
            return options
        case .area:
            return Array(Set(store.members.map(\.areaOrCity).filter { !$0.isEmpty })).sorted()
        case .challenge:
            return store.sharedChallenges.map(\.name)
        }
    }

    private func member(_ member: Member, matches value: String, in facet: DirectoryFilter) -> Bool {
        switch facet {
        case .cohort: value == "Council" ? member.role == .council : member.allCohorts.contains { $0.shortLabel == value }
        case .area: member.areaOrCity == value
        case .challenge: member.challenges.contains { $0.name == value }
        }
    }

    /// Members who pass every pick except `facet`'s, so each menu can say how
    /// many people an option would leave.
    private func filtered(ignoring facet: DirectoryFilter? = nil) -> [Member] {
        store.members.filter { m in
            picks.allSatisfy { f, value in f == facet || member(m, matches: value, in: f) }
        }
    }

    /// Members after the filters and search, best match first, with a note
    /// when the match is somewhere the card doesn't show.
    private var results: [(member: Member, note: String?)] {
        let members = filtered()
        let words = MemberSearch.queryWords(searchText)
        guard !words.isEmpty else { return members.map { ($0, nil) } }

        return members
            .compactMap { member -> (Member, MemberSearch.Match)? in
                MemberSearch.match(member.searchEntry, queryWords: words).map { (member, $0) }
            }
            .sorted { $0.1.score != $1.1.score ? $0.1.score > $1.1.score : $0.0.name < $1.0.name }
            .map { member, match in (member, match.note.map { Self.noteText($0.kind, $0.text) }) }
    }

    private static func noteText(_ kind: MemberSearch.Kind, _ text: String) -> String {
        switch kind {
        case .function: return "Function: \(text)"
        case .challenge: return "Hard thing right now: \(text)"
        case .goal: return "Working toward: \(text)"
        default: return "“\(text)”"
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    BrandHeader(
                        title: "Directory",
                        subtitle: "Find the member who has seen the version of the problem you're in."
                    )

                    let found = results
                    filterBar(count: found.count)

                    if found.isEmpty {
                        EmptyStateView(
                            systemImage: "person.2.slash",
                            title: "No one matches",
                            message: picks.isEmpty
                                ? "Try a different word, or a shorter one."
                                : searchText.trimmed.isEmpty
                                    ? "Try loosening a filter."
                                    : "Try a different word, or clear the filters.",
                            actionTitle: picks.isEmpty ? nil : "Clear filters",
                            action: { picks = [:] }
                        )
                    }

                    ForEach(found, id: \.member.id) { result in
                        NavigationLink(value: result.member) {
                            MemberCard(member: result.member, matchNote: result.note)
                        }
                        .buttonStyle(PressableStyle(scale: 0.98))
                    }
                }
                .padding(20)
                .animation(.snappy(duration: 0.25), value: picks)
            }
            .searchable(text: $searchText, prompt: "Name, role, company, or city")
            #if DEBUG
            .onAppear {
                if !ScreenshotMode.directorySearch.isEmpty { searchText = ScreenshotMode.directorySearch }
                if ScreenshotMode.is("directory-filtered"), let first = options(for: .cohort).first {
                    picks[.cohort] = first
                }
            }
            #endif
            .refreshable { await store.refresh() }
            .background(AppTheme.pageBackground)
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: Member.self) { member in
                MemberDetailView(member: member)
            }
        }
        .background(AppTheme.navy.ignoresSafeArea())
    }

    // MARK: - Filters

    /// Three menus side by side, so every filter is two taps away and nothing
    /// scrolls sideways. A set filter fills in and shows its value.
    private func filterBar(count: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                // Challenge shows up once three or more members share one.
                ForEach(DirectoryFilter.allCases.filter { !options(for: $0).isEmpty }) { facet in
                    facetMenu(facet)
                }
            }

            if !picks.isEmpty {
                HStack(spacing: 6) {
                    Text(count == 1 ? "1 member" : "\(count) members")
                        .foregroundStyle(AppTheme.muted)
                    Text("·").foregroundStyle(AppTheme.muted)
                    Button("Clear filters") {
                        picks = [:]
                        UISelectionFeedbackGenerator().selectionChanged()
                    }
                    .foregroundStyle(AppTheme.accent)
                }
                .font(.display(.footnote, .medium))
                .transition(.opacity)
            }
        }
    }

    /// A set cohort reads "🌵 Cohort 2" on its button, not the whole
    /// "Cohort 2 · 🌵 Scottsdale".
    private func buttonText(_ value: String, in facet: DirectoryFilter) -> String {
        guard facet == .cohort,
              let cohort = store.members.lazy.flatMap(\.allCohorts).first(where: { $0.shortLabel == value })
        else { return value }
        return cohort.emoji.isEmpty ? "Cohort \(cohort.number)" : "\(cohort.emoji) Cohort \(cohort.number)"
    }

    private func facetMenu(_ facet: DirectoryFilter) -> some View {
        let values = options(for: facet)
        let pick = picks[facet]
        let pool = filtered(ignoring: facet)

        return Menu {
            Picker(facet.rawValue, selection: Binding(
                get: { picks[facet] },
                set: { value in
                    picks[facet] = value
                    UISelectionFeedbackGenerator().selectionChanged()
                }
            )) {
                Text(facet.anyLabel).tag(String?.none)
                ForEach(values, id: \.self) { value in
                    let n = pool.filter { member($0, matches: value, in: facet) }.count
                    VStack {
                        Text(value)
                        Text(n == 1 ? "1 member" : "\(n) members")
                    }
                    .tag(String?.some(value))
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(pick.map { buttonText($0, in: facet) } ?? facet.rawValue)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
                    .opacity(0.7)
            }
            .font(.display(.subheadline, .semibold))
            .foregroundStyle(pick == nil ? AppTheme.strong : AppTheme.onSelectedFill)
            .padding(.horizontal, 12)
            .frame(minHeight: 36)
            .frame(maxWidth: pick == nil ? nil : 180)
            .background(pick == nil ? AppTheme.chipFill : AppTheme.selectedFill, in: Capsule())
            .contentShape(Capsule())
        }
        .accessibilityLabel(pick.map { "\(facet.rawValue): \($0)" } ?? "Filter by \(facet.rawValue.lowercased())")
        .accessibilityHint("Opens a list to choose from")
    }
}

private extension Member {
    var searchEntry: MemberSearch.Entry {
        typealias F = MemberSearch.Field
        var fields = [
            F(kind: .name, text: name),
            F(kind: .title, text: title),
            F(kind: .company, text: company),
            F(kind: .function, text: function),
            F(kind: .place, text: [place, area].filter { !$0.isEmpty }.joined(separator: " ")),
            F(kind: .cohort, text: (allCohorts.map(\.shortLabel) + [role == .council ? "Council" : ""]).joined(separator: " ")),
            F(kind: .headline, text: headline),
        ]
        fields += challenges.map { F(kind: .challenge, text: $0.name) }
        fields += goals.map { F(kind: .goal, text: $0.name) }
        return MemberSearch.Entry(fields)
    }
}

private enum DirectoryFilter: String, CaseIterable, Identifiable {
    case cohort = "Cohort"
    case area = "Area"
    case challenge = "Challenge"

    var id: String { rawValue }

    var anyLabel: String {
        switch self {
        case .cohort: "Any cohort"
        case .area: "Anywhere"
        case .challenge: "Any challenge"
        }
    }
}

struct MemberCard: View {
    @EnvironmentObject private var store: AppStore
    let member: Member
    var showsChallenges = true
    /// Why this member came up in a search, when the card doesn't show it.
    var matchNote: String?

    /// Only challenges shared by three or more members show on cards.
    private var visibleChallenges: [String] {
        let shared = Set(store.sharedChallenges.map(\.id))
        return member.challenges.filter { shared.contains($0.id) }.map(\.name)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            AvatarView(member: member, size: 56)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(member.name)
                        .font(.display(.headline, .semibold))
                        .foregroundStyle(AppTheme.ink)
                    Spacer()
                    if member.role != .member {
                        RoleBadge(role: member.role)
                    }
                }

                if !member.titleLine.isEmpty {
                    Text(member.titleLine)
                        .font(.reading(.subheadline))
                        .foregroundStyle(AppTheme.muted)
                }

                Text([member.place, member.cohortLabel].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.display(.caption, .semibold))
                    .foregroundStyle(AppTheme.strong)

                if let matchNote {
                    Label(matchNote, systemImage: "magnifyingglass")
                        .font(.display(.caption, .medium))
                        .foregroundStyle(AppTheme.muted)
                        .lineLimit(2)
                }

                if showsChallenges && !visibleChallenges.isEmpty {
                    FlowLayout(items: visibleChallenges)
                        .padding(.top, 2)
                }
            }
        }
        .cardStyle()
        .accessibilityElement(children: .combine)
    }
}

struct MemberDetailView: View {
    @EnvironmentObject private var store: AppStore
    let member: Member
    /// Shows "Refer a friend" under the header (the You tab only).
    var onRefer: (() -> Void)? = nil

    /// The freshest copy, so edits to your own profile show immediately.
    private var current: Member {
        store.members.first { $0.id == member.id } ?? member
    }

    var body: some View {
        let member = current

        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .top, spacing: 16) {
                        AvatarView(member: member, size: 76)

                        VStack(alignment: .leading, spacing: 6) {
                            Text(member.name)
                                .font(.display(.title3, .bold))
                                .foregroundStyle(AppTheme.ink)

                            if !member.titleLine.isEmpty {
                                Text(member.titleLine)
                                    .font(.display(.subheadline, .semibold))
                                    .foregroundStyle(AppTheme.ink.opacity(0.82))
                            }

                            if member.role != .member {
                                RoleBadge(role: member.role)
                            }
                        }
                    }

                    if !member.headline.isEmpty {
                        Text(member.headline)
                            .font(.reading(.callout, .italic))
                            .foregroundStyle(AppTheme.ink.opacity(0.82))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardStyle()

                if let onRefer {
                    ReferCard(action: onRefer)
                }

                VStack(alignment: .leading, spacing: 8) {
                    if !member.place.isEmpty {
                        ProfileFactRow(label: "City", value: member.place)
                    }
                    if member.allCohorts.count > 1 {
                        ProfileFactRow(label: "Cohorts", value: member.allCohorts.map { [$0.shortLabel, $0.dateRange ?? ""].filter { !$0.isEmpty }.joined(separator: " · ") }.joined(separator: "\n"))
                    } else if !member.cohortLabel.isEmpty {
                        ProfileFactRow(label: "Cohort", value: [member.cohortLabel, member.cohort?.dateRange ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                    }
                    if !member.function.isEmpty {
                        ProfileFactRow(label: "Function", value: member.function)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardStyle()

                if !member.challenges.isEmpty || !member.goals.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        if !member.challenges.isEmpty {
                            PickSection(title: "The hard thing right now", items: member.challenges.map(\.name))
                        }
                        if !member.goals.isEmpty {
                            PickSection(title: "Working toward", items: member.goals.map(\.name))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cardStyle()
                }

                contactSection(member)
            }
            .padding(20)
        }
        .background(AppTheme.pageBackground)
        .navigationTitle(member.name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            // Your own card doesn't count as viewing a profile.
            if member.id != store.currentMember?.id {
                store.activity.record(.profileViewed)
            }
        }
    }

    @ViewBuilder
    private func contactSection(_ member: Member) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Get in touch")
                .font(.display(.headline, .semibold))

            ForEach([member.email] + store.otherEmails(of: member.id), id: \.self) { email in
                if let url = URL(string: "mailto:\(email)") {
                    Link(destination: url) {
                        ContactActionRow(title: "Email", detail: email, systemImage: "envelope.fill")
                    }
                    .buttonStyle(.plain)
                }
            }

            if let phone = member.phone {
                let digits = phone.filter { $0.isNumber || $0 == "+" }
                if let call = URL(string: "tel:\(digits)") {
                    Link(destination: call) {
                        ContactActionRow(title: "Call", detail: phone, systemImage: "phone.fill")
                    }
                    .buttonStyle(.plain)
                }
                if let text = URL(string: "sms:\(digits)") {
                    Link(destination: text) {
                        ContactActionRow(title: "Text", detail: phone, systemImage: "message.fill")
                    }
                    .buttonStyle(.plain)
                }
            }

            if let linkedIn = URL(string: member.linkedinURL), !member.linkedinURL.isEmpty, linkedIn.scheme?.hasPrefix("http") == true {
                Link(destination: linkedIn) {
                    ContactActionRow(title: "LinkedIn", detail: "View profile", systemImage: "person.text.rectangle")
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }
}

struct PickSection: View {
    let title: String
    let items: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.display(.caption, .bold))
                .textCase(.uppercase)
                .tracking(0.8)
                .foregroundStyle(AppTheme.muted)
            FlowLayout(items: items)
        }
    }
}

private struct ProfileFactRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(.display(.caption, .semibold))
                .foregroundStyle(AppTheme.muted)
                .frame(width: 72, alignment: .leading)

            Text(value)
                .font(.display(.subheadline, .semibold))
                .foregroundStyle(AppTheme.ink)
        }
    }
}

private struct ContactActionRow: View {
    let title: String
    let detail: String
    let systemImage: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.headline)
                .foregroundStyle(AppTheme.strong)
                .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.display(.subheadline, .semibold))
                    .foregroundStyle(AppTheme.ink)

                Text(detail)
                    .font(.display(.caption, .medium))
                    .foregroundStyle(AppTheme.muted)
            }

            Spacer()

            Image(systemName: "arrow.up.forward")
                .font(.caption.weight(.bold))
                .foregroundStyle(AppTheme.strong)
        }
        .padding(12)
        .background(AppTheme.chipFill)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// Chips that wrap onto as many lines as they need.
struct FlowLayout: View {
    let items: [String]

    var body: some View {
        WrappingStack(spacing: 6) {
            ForEach(items, id: \.self) { item in
                LabelChip(text: item)
            }
        }
    }
}

struct WrappingStack: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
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

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = rows[rows.count - 1].indices.isEmpty ? size.width : rows[rows.count - 1].width + spacing + size.width
            if needed > width && !rows[rows.count - 1].indices.isEmpty {
                rows.append(Row())
            }
            var row = rows[rows.count - 1]
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
            rows[rows.count - 1] = row
        }
        return rows.filter { !$0.indices.isEmpty }
    }
}
