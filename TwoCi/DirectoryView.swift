import SwiftUI

struct DirectoryView: View {
    @EnvironmentObject private var store: AppStore
    @State private var selectedFilter = DirectoryFilter.cohort
    @State private var selectedValue: String?
    @State private var searchText = ""

    private var filterOptions: [String] {
        switch selectedFilter {
        case .cohort:
            let cohorts = Set(store.members.compactMap(\.cohort)).sorted { $0.number < $1.number }
            var options = cohorts.map(\.shortLabel)
            if store.members.contains(where: { $0.role == .council }) { options.append("Council") }
            return options
        case .area:
            return Array(Set(store.members.map(\.areaOrCity).filter { !$0.isEmpty })).sorted()
        case .challenge:
            return store.sharedChallenges.map(\.name)
        }
    }

    /// Members after the chip filter and search, best match first, with a
    /// note when the match is somewhere the card doesn't show.
    private var results: [(member: Member, note: String?)] {
        var members = store.members

        if let selectedValue {
            switch selectedFilter {
            case .cohort:
                members = members.filter {
                    selectedValue == "Council" ? $0.role == .council : $0.cohort?.shortLabel == selectedValue
                }
            case .area:
                members = members.filter { $0.areaOrCity == selectedValue }
            case .challenge:
                members = members.filter { $0.challenges.contains { $0.name == selectedValue } }
            }
        }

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

                    Picker("Filter by", selection: $selectedFilter) {
                        ForEach(DirectoryFilter.allCases) { filter in
                            Text(filter.rawValue).tag(filter)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: selectedFilter) {
                        selectedValue = nil
                    }

                    filterChips

                    let found = results
                    if found.isEmpty {
                        EmptyStateView(
                            systemImage: "person.2.slash",
                            title: "No one matches",
                            message: selectedValue == nil
                                ? "Try a different word, or a shorter one."
                                : searchText.trimmed.isEmpty
                                    ? "Try another filter."
                                    : "Try a different word, or switch back to Everyone."
                        )
                    }

                    ForEach(found, id: \.member.id) { result in
                        NavigationLink(value: result.member) {
                            MemberCard(member: result.member, matchNote: result.note)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(20)
            }
            .searchable(text: $searchText, prompt: "Name, role, company, or city")
            #if DEBUG
            .onAppear {
                if !ScreenshotMode.directorySearch.isEmpty { searchText = ScreenshotMode.directorySearch }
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

    @ViewBuilder
    private var filterChips: some View {
        if selectedFilter == .challenge && filterOptions.isEmpty {
            Text("Challenges appear here once three or more members share one.")
                .font(.footnote)
                .foregroundStyle(AppTheme.muted)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    chip("Everyone", isSelected: selectedValue == nil) { selectedValue = nil }
                    ForEach(filterOptions, id: \.self) { value in
                        chip(selectedFilter == .area ? displayPlace(value) : value, isSelected: selectedValue == value) {
                            selectedValue = value
                        }
                    }
                }
            }
        }
    }

    private func chip(_ text: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            LabelChip(text: text, isSelected: isSelected)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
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
            F(kind: .cohort, text: [cohortLabel, role == .council ? "Council" : ""].joined(separator: " ")),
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
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.ink)
                    Spacer()
                    if member.role != .member {
                        RoleBadge(role: member.role)
                    }
                }

                if !member.titleLine.isEmpty {
                    Text(member.titleLine)
                        .font(.callout)
                        .foregroundStyle(AppTheme.muted)
                }

                Text([displayPlace(member.place), member.cohortLabel].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.strong)

                if let matchNote {
                    Label(matchNote, systemImage: "magnifyingglass")
                        .font(.caption)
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
                                .font(.title3.bold())
                                .foregroundStyle(AppTheme.ink)

                            if !member.titleLine.isEmpty {
                                Text(member.titleLine)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AppTheme.ink.opacity(0.82))
                            }

                            if member.role != .member {
                                RoleBadge(role: member.role)
                            }
                        }
                    }

                    if !member.headline.isEmpty {
                        Text(member.headline)
                            .font(.callout)
                            .italic()
                            .foregroundStyle(AppTheme.ink.opacity(0.82))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardStyle()

                VStack(alignment: .leading, spacing: 8) {
                    if !member.place.isEmpty {
                        ProfileFactRow(label: "City", value: displayPlace(member.place))
                    }
                    if !member.cohortLabel.isEmpty {
                        ProfileFactRow(label: "Cohort", value: member.cohortLabel)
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
                .font(.headline)

            if let url = URL(string: "mailto:\(member.email)") {
                Link(destination: url) {
                    ContactActionRow(title: "Email", detail: member.email, systemImage: "envelope.fill")
                }
                .buttonStyle(.plain)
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
                .font(.caption.weight(.bold))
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
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.muted)
                .frame(width: 72, alignment: .leading)

            Text(value)
                .font(.subheadline.weight(.semibold))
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
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.ink)

                Text(detail)
                    .font(.caption)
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
