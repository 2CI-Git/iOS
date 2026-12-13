import SwiftUI

// MARK: - Model

/// "Find a time": Mark offers two to four times to a group (a cohort, an
/// area, Council, or named people), members tap every one that works, and
/// Mark picks the winner in the portal. Picking makes the event, sets a
/// cohort's monthly pattern, or moves an event. Members only answer here.
struct TimePoll: Identifiable, Hashable {
    enum Purpose: String { case new, pattern, move }

    struct Option: Identifiable, Hashable {
        let id: UUID
        let position: Int
        /// The single time, or the first call of a monthly pattern.
        let startsAt: Date
        let timeZoneID: String
        /// 1–4, or -1 for the last week; nil for a single time.
        let weekOfMonth: Int?
        var voterIDs: [UUID]

        var isPattern: Bool { weekOfMonth != nil }
    }

    struct Answer: Hashable {
        let memberID: UUID
        let noneWork: Bool
    }

    let id: UUID
    let purpose: Purpose
    let cohortID: UUID?
    let eventID: UUID?
    let title: String
    let note: String
    let kind: NetworkEvent.Kind
    let place: String
    let address: String
    let hasVideo: Bool
    let durationMinutes: Int
    /// The last day to answer, as the database stores it ("2026-12-11", Eastern).
    let closesOn: String
    let status: String
    let pickedOptionID: UUID?
    /// Whoever started it (Mark). They aren't asked their own question.
    let createdBy: UUID?
    var options: [Option]
    var answers: [Answer]

    var isInPerson: Bool { !place.isEmpty || !address.isEmpty }

    /// Open, and the closing day hasn't passed in Eastern time.
    var isOpen: Bool { status == "open" && closesOn >= Self.todayEastern() }
    var isPicked: Bool { status == "picked" }

    var pickedOption: Option? { options.first { $0.id == pickedOptionID } }

    func answer(of memberID: UUID?) -> Answer? {
        answers.first { $0.memberID == memberID }
    }

    func picks(of memberID: UUID?) -> Set<UUID> {
        guard let memberID else { return [] }
        return Set(options.filter { $0.voterIDs.contains(memberID) }.map(\.id))
    }

    /// Video calls and monthly patterns read in the member's own zone. An
    /// in-person time reads in the local time where it happens; a move reads
    /// the way the event itself does.
    func displayZone(events: [NetworkEvent]) -> TimeZone {
        if purpose == .move, let event = events.first(where: { $0.id == eventID }) { return event.displayZone }
        if purpose == .new, isInPerson, let id = options.first?.timeZoneID, let zone = TimeZone(identifier: id) { return zone }
        return .current
    }

    /// "Closes Fri, Dec 11".
    var closesLine: String { "Closes \(closesDay)" }

    /// "Fri, Dec 11", the last day to answer.
    var closesDay: String {
        guard let date = Self.dayParser.date(from: closesOn) else { return "" }
        return EventFormat.day(Self.eastern).string(from: date)
    }

    // MARK: Option wording

    /// "2nd Tuesday, 12:00 PM" or "Tuesday, Dec 15".
    func optionTitle(_ option: Option, zone: TimeZone) -> String {
        let time = EventFormat.time(zone).string(from: option.startsAt)
        let weekday = Self.formatter("EEEE", zone).string(from: option.startsAt)
        if let week = option.weekOfMonth {
            let ordinal = [1: "1st", 2: "2nd", 3: "3rd", 4: "4th"][week] ?? "Last"
            return "\(ordinal) \(weekday), \(time)\(zoneSuffix(zone, option.startsAt))"
        }
        return "\(weekday), \(Self.formatter("MMM d", zone).string(from: option.startsAt))"
    }

    /// "First one Jan 12" or "6:30 – 8:30 PM CT".
    func optionDetail(_ option: Option, zone: TimeZone) -> String {
        if option.isPattern {
            return "First one \(Self.formatter("MMM d", zone).string(from: option.startsAt))"
        }
        let time = EventFormat.time(zone)
        let end = option.startsAt.addingTimeInterval(TimeInterval(durationMinutes * 60))
        return "\(time.string(from: option.startsAt)) – \(time.string(from: end)) \(EventFormat.zoneName(zone, at: option.startsAt))"
    }

    /// Patterns read in the member's own zone, so the zone only shows when
    /// it's somewhere else.
    private func zoneSuffix(_ zone: TimeZone, _ date: Date) -> String {
        zone.identifier == TimeZone.current.identifier ? "" : " \(EventFormat.zoneName(zone, at: date))"
    }

    // MARK: Dates

    static let eastern = TimeZone(identifier: "America/New_York")!

    private static let dayParser: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = eastern
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func todayEastern(_ now: Date = .now) -> String { dayParser.string(from: now) }
    static func dayEastern(_ date: Date) -> String { dayParser.string(from: date) }

    private static func formatter(_ template: String, _ zone: TimeZone) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.timeZone = zone
        f.setLocalizedDateFormatFromTemplate(template)
        return f
    }
}

/// Navigation value for a poll, kept apart from the UUIDs that open events
/// and posts.
struct PollRoute: Hashable {
    let id: UUID
}

// MARK: - Card

/// The ask, at the top of Events (and Cohort, for a cohort's monthly
/// pattern). Bold until the member answers, then a quiet reminder of what
/// they said, until the poll closes.
struct TimePollCard: View {
    @EnvironmentObject private var store: AppStore
    let poll: TimePoll

    private var cohortLabel: String? {
        guard let id = poll.cohortID,
              let cohort = (store.currentMember?.allCohorts ?? []).first(where: { $0.id == id })
                ?? store.viewableCohorts.first(where: { $0.id == id })
        else { return nil }
        return "Cohort \(cohort.number)"
    }

    private var eyebrow: String {
        ["Find a time", cohortLabel].compactMap { $0 }.joined(separator: " · ")
    }

    private var lead: String {
        switch poll.purpose {
        case .pattern: "Help pick a time that works most months."
        case .move: "This one is moving. Help pick the new time."
        case .new: poll.options.count == 1 ? "One time to check." : "\(poll.options.count) times to choose from."
        }
    }

    var body: some View {
        let me = store.currentMember?.id
        if let answer = poll.answer(of: me) {
            answered(answer, picks: poll.picks(of: me).count)
        } else {
            ask
        }
    }

    private var ask: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(eyebrow)
                .font(.display(.caption2, .bold))
                .textCase(.uppercase)
                .tracking(1.0)
                .foregroundStyle(AppTheme.cream.opacity(0.8))
            Text(poll.title)
                .font(.display(.title3, .bold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            Text("\(lead) \(poll.closesLine).")
                .font(.reading(.subheadline))
                .foregroundStyle(AppTheme.cream.opacity(0.88))
                .fixedSize(horizontal: false, vertical: true)
            Text("Pick the times that work")
                .font(.display(.subheadline, .bold))
                .foregroundStyle(AppTheme.oxblood)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(AppTheme.cream, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.top, 8)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(colors: [EventHero.top, EventHero.bottom], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the times to choose from")
    }

    private func answered(_ answer: TimePoll.Answer, picks: Int) -> some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: answer.noneWork ? "calendar.badge.exclamationmark" : "calendar.badge.checkmark")
                .font(.title3)
                .foregroundStyle(AppTheme.accent)
                .frame(width: 48, height: 52)
                .background(AppTheme.chipFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(eyebrow)
                    .font(.display(.caption2, .bold))
                    .textCase(.uppercase)
                    .tracking(0.8)
                    .foregroundStyle(AppTheme.muted)
                Text(poll.title)
                    .font(.display(.subheadline, .semibold))
                    .foregroundStyle(AppTheme.ink)
                    .multilineTextAlignment(.leading)
                Text(answer.noneWork
                     ? "None of these work for you · \(poll.closesLine)"
                     : "\(picks == 1 ? "1 time works" : "\(picks) times work") for you · \(poll.closesLine)")
                    .font(.display(.caption, .medium))
                    .foregroundStyle(AppTheme.muted)
            }
            Spacer(minLength: 0)
            Text("Change")
                .font(.display(.caption, .semibold))
                .foregroundStyle(AppTheme.accent)
        }
        .cardStyle()
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Poll screen

struct TimePollView: View {
    @EnvironmentObject private var store: AppStore
    let pollID: UUID

    /// What the member has tapped but not sent yet. nil until they touch it.
    @State private var draft: Set<UUID>?
    @State private var draftNoneWork = false
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var justSaved = false

    var body: some View {
        Group {
            if let poll = store.timePolls.first(where: { $0.id == pollID }) {
                content(poll)
            } else {
                EmptyStateView(systemImage: "calendar.badge.exclamationmark", title: "This poll isn't available",
                               message: "Mark may have closed it.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(AppTheme.pageBackground)
            }
        }
        .navigationTitle("Find a time")
        .navigationBarTitleDisplayMode(.inline)
        .saveErrorAlert($errorMessage)
    }

    private func content(_ poll: TimePoll) -> some View {
        let me = store.currentMember?.id
        let saved = poll.picks(of: me)
        let savedNone = poll.answer(of: me)?.noneWork ?? false
        let hasAnswered = poll.answer(of: me) != nil
        let picks = draft ?? saved
        let noneWork = draft == nil ? savedNone : draftNoneWork
        let isChanged = draft != nil && (picks != saved || noneWork != savedNone || !hasAnswered)
        let zone = poll.displayZone(events: store.events)
        let canAnswer = poll.isOpen

        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header(poll, zone: zone)

                if poll.isPicked, let option = poll.pickedOption {
                    pickedBanner(poll, option: option, zone: zone)
                }

                VStack(spacing: 10) {
                    ForEach(poll.options) { option in
                        slot(poll, option, zone: zone, isOn: picks.contains(option.id), enabled: canAnswer && !isSaving)
                    }
                    if canAnswer {
                        noneButton(isOn: noneWork, enabled: !isSaving)
                    }
                    let noneCount = poll.answers.filter(\.noneWork).count
                    if noneCount > 0 {
                        Text(noneCount == 1 ? "1 person said none of these work." : "\(noneCount) people said none of these work.")
                            .font(.display(.caption, .medium))
                            .foregroundStyle(AppTheme.muted)
                            .frame(maxWidth: .infinity)
                    }
                }

                if canAnswer {
                    footer(poll, hasAnswered: hasAnswered, isChanged: isChanged, canSend: !picks.isEmpty || noneWork)
                } else if !poll.isPicked {
                    Text("This poll has closed. Mark will let everyone know the time.")
                        .font(.reading(.footnote))
                        .foregroundStyle(AppTheme.muted)
                        .frame(maxWidth: .infinity)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(20)
        }
        .background(AppTheme.pageBackground)
        .sensoryFeedback(.selection, trigger: picks)
        .sensoryFeedback(.success, trigger: justSaved) { _, new in new }
    }

    private func header(_ poll: TimePoll, zone: TimeZone) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(poll.title)
                .font(.display(.caption, .bold))
                .textCase(.uppercase)
                .tracking(1.0)
                .foregroundStyle(AppTheme.accent)
            Text("Which of these work for you?")
                .font(.display(.title2, .bold))
                .foregroundStyle(AppTheme.ink)
                .fixedSize(horizontal: false, vertical: true)
            if !poll.note.isEmpty {
                Text(poll.note)
                    .font(.reading(.body))
                    .foregroundStyle(AppTheme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
            Text(instructions(poll, zone: zone))
                .font(.reading(.subheadline))
                .foregroundStyle(AppTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func instructions(_ poll: TimePoll, zone: TimeZone) -> String {
        var parts: [String] = []
        if poll.purpose == .new && poll.isInPerson {
            let length = poll.durationMinutes % 60 == 0
                ? (poll.durationMinutes == 60 ? "an hour" : "\(poll.durationMinutes / 60) hours")
                : "\(poll.durationMinutes) minutes"
            parts.append("At \(poll.place.isEmpty ? poll.address : poll.place), for about \(length).")
        }
        parts.append(poll.purpose == .pattern ? "Tap every one you could make most months." : "Tap every one you could make.")
        parts.append(zone.identifier == TimeZone.current.identifier
                     ? "Times are in your time zone."
                     : "Times are local to where it happens (\(EventFormat.zoneName(zone, at: .now))).")
        return parts.joined(separator: " ")
    }

    private func slot(_ poll: TimePoll, _ option: TimePoll.Option, zone: TimeZone, isOn: Bool, enabled: Bool) -> some View {
        let isWinner = poll.isPicked && option.id == poll.pickedOptionID
        return Button {
            var next = draft ?? poll.picks(of: store.currentMember?.id)
            if next.contains(option.id) { next.remove(option.id) } else { next.insert(option.id) }
            draft = next
            draftNoneWork = false
            justSaved = false
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .strokeBorder(isOn ? Color.clear : AppTheme.muted.opacity(0.5), lineWidth: 2)
                        .background(Circle().fill(isOn ? Color.white : Color.clear))
                    if isOn {
                        Image(systemName: "checkmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(AppTheme.oxblood)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .frame(width: 24, height: 24)

                VStack(alignment: .leading, spacing: 2) {
                    Text(poll.optionTitle(option, zone: zone))
                        .font(.display(.subheadline, .bold))
                    Text(poll.optionDetail(option, zone: zone))
                        .font(.display(.caption, .medium))
                        .opacity(0.78)
                }
                .foregroundStyle(isOn ? Color.white : AppTheme.ink)
                .multilineTextAlignment(.leading)

                Spacer(minLength: 8)

                VoterFaces(memberIDs: option.voterIDs, ringColor: isOn ? AppTheme.oxblood : AppTheme.cardBackground)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
            .background(isOn ? AppTheme.brandFill : AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(isWinner ? AppTheme.accent : (isOn ? Color.clear : AppTheme.hairline), lineWidth: isWinner ? 2 : 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .animation(.snappy(duration: 0.22), value: isOn)
        .accessibilityLabel("\(poll.optionTitle(option, zone: zone)), \(poll.optionDetail(option, zone: zone)). \(option.voterIDs.count) can make it.")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func noneButton(isOn: Bool, enabled: Bool) -> some View {
        Button {
            draft = []
            draftNoneWork = !isOn
            justSaved = false
        } label: {
            Label("None of these work for me", systemImage: isOn ? "checkmark.circle.fill" : "circle.slash")
                .font(.display(.subheadline, .semibold))
                .foregroundStyle(isOn ? AppTheme.onSelectedFill : AppTheme.muted)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(isOn ? AppTheme.selectedFill : Color.clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(isOn ? Color.clear : AppTheme.muted.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .animation(.snappy(duration: 0.22), value: isOn)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    @ViewBuilder
    private func footer(_ poll: TimePoll, hasAnswered: Bool, isChanged: Bool, canSend: Bool) -> some View {
        if isChanged {
            Button {
                send(poll)
            } label: {
                Group {
                    if isSaving {
                        ProgressView().tint(.white)
                    } else {
                        Text(hasAnswered ? "Update my answer" : "Send my answer")
                    }
                }
                .font(.display(.subheadline, .semibold))
                .frame(maxWidth: .infinity, minHeight: 48)
                .foregroundStyle(.white)
                .background(AppTheme.brandFill.opacity(canSend ? 1 : 0.4), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canSend || isSaving)
            .transition(.opacity.combined(with: .move(edge: .bottom)))
        } else if hasAnswered {
            Label("Saved. You can change it until \(poll.closesDay).", systemImage: "checkmark.circle")
                .font(.reading(.footnote))
                .foregroundStyle(AppTheme.muted)
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
        } else {
            Text("\(poll.closesLine). Mark picks the time once people have answered.")
                .font(.reading(.footnote))
                .foregroundStyle(AppTheme.muted)
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
        }
    }

    private func pickedBanner(_ poll: TimePoll, option: TimePoll.Option, zone: TimeZone) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Mark picked a time", systemImage: "checkmark.seal.fill")
                .font(.display(.caption, .bold))
                .textCase(.uppercase)
                .tracking(0.8)
                .foregroundStyle(AppTheme.accent)
            Text(poll.optionTitle(option, zone: zone))
                .font(.display(.headline, .semibold))
                .foregroundStyle(AppTheme.ink)
            Text(poll.optionDetail(option, zone: zone))
                .font(.reading(.subheadline))
                .foregroundStyle(AppTheme.muted)
            if let eventID = poll.eventID, store.events.contains(where: { $0.id == eventID }) {
                Button("See the event") {
                    store.requestedEvent = eventID
                    store.requestedTab = .events
                }
                .font(.display(.subheadline, .semibold))
                .tint(AppTheme.accent)
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    private func send(_ poll: TimePoll) {
        let picks = draftNoneWork ? [] : (draft ?? [])
        isSaving = true
        Task {
            do {
                try await store.answerTimePoll(poll, picks: picks)
                withAnimation(.snappy) { draft = nil }
                draftNoneWork = false
                justSaved = true
            } catch {
                errorMessage = error.localizedDescription
            }
            isSaving = false
        }
    }
}

/// Up to three faces of the people who can make a time, then "+N".
struct VoterFaces: View {
    @EnvironmentObject private var store: AppStore
    let memberIDs: [UUID]
    var ringColor: Color = AppTheme.cardBackground

    var body: some View {
        let people = memberIDs.compactMap { id in store.members.first { $0.id == id } }
        let shown = people.prefix(3)
        let extra = memberIDs.count - shown.count
        HStack(spacing: -7) {
            ForEach(Array(shown)) { member in
                AvatarView(member: member, size: 24)
                    .overlay(Circle().stroke(ringColor, lineWidth: 2))
            }
            if extra > 0 {
                Text("+\(extra)")
                    .font(.display(fixedSize: 9, .bold))
                    .foregroundStyle(AppTheme.navy)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(AppTheme.powderBlue))
                    .overlay(Circle().stroke(ringColor, lineWidth: 2))
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Loading and answering

extension AppStore {
    /// Open polls the member is asked in, and recent picked ones (so a push
    /// about the result still opens). Fails quietly before 0018 is applied.
    func loadTimePolls() async {
        guard !isDemo else { return }
        let since = TimePoll.dayEastern(Date.now.addingTimeInterval(-21 * 86_400))
        do {
            let rows = try await client.select([TimePollRow].self, from: "time_polls", query: [
                "select": "id,purpose,cohort_id,event_id,title,note,kind,place,address,video_url,duration_minutes,closes_on,status,picked_option_id,created_by,"
                    + "options:time_poll_options!time_poll_options_poll_id_fkey(id,position,starts_at,time_zone,week_of_month,time_poll_votes(member_profile_id)),"
                    + "time_poll_answers(member_profile_id,none_work)",
                "status": "in.(open,picked)",
                "closes_on": "gte.\(since)",
                "order": "closes_on.asc",
                "limit": "20"
            ])
            timePolls = rows.compactMap(TimePoll.init(row:))
        } catch {
            print("[2CI] Polls not loaded: \(error)")
        }
    }

    /// Replaces the member's answer. No picks means "None of these work".
    func answerTimePoll(_ poll: TimePoll, picks: Set<UUID>) async throws {
        guard let me = currentMember?.id else { return }
        if !isDemo {
            try await client.rpc("answer_time_poll", params: [
                "p_poll": .uuid(poll.id),
                "p_options": .array(picks.map { JSONValue.uuid($0) })
            ])
        }
        guard let index = timePolls.firstIndex(where: { $0.id == poll.id }) else { return }
        timePolls[index].answers.removeAll { $0.memberID == me }
        timePolls[index].answers.append(.init(memberID: me, noneWork: picks.isEmpty))
        for o in timePolls[index].options.indices {
            timePolls[index].options[o].voterIDs.removeAll { $0 == me }
            if picks.contains(timePolls[index].options[o].id) {
                timePolls[index].options[o].voterIDs.append(me)
            }
        }
    }

    func openPollFromNotification(_ id: UUID) async {
        if !timePolls.contains(where: { $0.id == id }) {
            await loadTimePolls()
        }
        requestedPoll = id
        requestedTab = .events
    }

    /// Polls to show as cards: open ones the member is asked in, soonest to
    /// close first. Admins can see every poll, so the one who started it
    /// doesn't get their own ask.
    var openTimePolls: [TimePoll] {
        timePolls.filter { $0.isOpen && $0.createdBy != currentMember?.id }
    }
}

private struct TimePollRow: Decodable {
    struct OptionRow: Decodable {
        struct VoteRow: Decodable { let memberProfileId: UUID }
        let id: UUID
        let position: Int
        let startsAt: Date
        let timeZone: String
        let weekOfMonth: Int?
        let timePollVotes: [VoteRow]?
    }

    struct AnswerRow: Decodable {
        let memberProfileId: UUID
        let noneWork: Bool
    }

    let id: UUID
    let purpose: String
    let cohortId: UUID?
    let eventId: UUID?
    let title: String
    let note: String
    let kind: String
    let place: String
    let address: String
    let videoUrl: String
    let durationMinutes: Int
    let closesOn: String
    let status: String
    let pickedOptionId: UUID?
    let createdBy: UUID?
    let options: [OptionRow]?
    let timePollAnswers: [AnswerRow]?
}

private extension TimePoll {
    init?(row: TimePollRow) {
        guard let purpose = Purpose(rawValue: row.purpose) else { return nil }
        self.init(
            id: row.id,
            purpose: purpose,
            cohortID: row.cohortId,
            eventID: row.eventId,
            title: row.title,
            note: row.note,
            kind: NetworkEvent.Kind(rawValue: row.kind) ?? .other,
            place: row.place,
            address: row.address,
            hasVideo: !row.videoUrl.isEmpty,
            durationMinutes: row.durationMinutes,
            closesOn: row.closesOn,
            status: row.status,
            pickedOptionID: row.pickedOptionId,
            createdBy: row.createdBy,
            options: (row.options ?? []).sorted { $0.position < $1.position }.map { o in
                Option(id: o.id, position: o.position, startsAt: o.startsAt, timeZoneID: o.timeZone,
                       weekOfMonth: o.weekOfMonth, voterIDs: (o.timePollVotes ?? []).map(\.memberProfileId))
            },
            answers: (row.timePollAnswers ?? []).map { Answer(memberID: $0.memberProfileId, noneWork: $0.noneWork) }
        )
    }
}
