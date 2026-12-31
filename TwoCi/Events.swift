import EventKit
import EventKitUI
import SafariServices
import SwiftUI

// MARK: - Models

/// A network event: a cohort's days, a monthly cohort call, Open Circle, an
/// area dinner, the Back Room. Mark adds them in the portal and picks who each
/// one is for; the database only sends a member the events meant for them.
struct NetworkEvent: Identifiable, Hashable {
    enum Kind: String {
        case cohortSession = "cohort_session"
        case cohortCall = "cohort_call"
        case openCircle = "open_circle"
        case dinner, gathering, other

        var label: String {
            switch self {
            case .cohortSession: "Cohort session"
            case .cohortCall: "Cohort call"
            case .openCircle: "Open Circle"
            case .dinner: "Dinner"
            case .gathering: "Gathering"
            case .other: "Event"
            }
        }
    }

    enum Response: String { case going, notGoing = "not_going" }

    struct RSVP: Hashable {
        let memberID: UUID
        let response: Response
    }

    let id: UUID
    let kind: Kind
    let title: String
    let details: String
    let startsAt: Date
    let endsAt: Date?
    /// Where it happens, e.g. America/Chicago for a Dallas dinner.
    let timeZoneID: String
    let allDay: Bool
    let place: String
    let address: String
    let videoURL: URL?
    let rsvpEnabled: Bool
    let isCancelled: Bool
    var rsvps: [RSVP]

    /// A call with no room: shown in the member's own time zone. In-person
    /// events show the local time where they happen ("6:30 PM CT").
    var isVirtual: Bool { place.isEmpty && address.isEmpty }

    var displayZone: TimeZone {
        isVirtual ? .current : (TimeZone(identifier: timeZoneID) ?? .current)
    }

    var end: Date { endsAt ?? startsAt.addingTimeInterval(allDay ? 86_400 : 3_600) }
    var isOver: Bool { end < .now }

    /// Join opens from 15 minutes before until the end.
    var isJoinable: Bool { videoURL != nil && !isCancelled && Date.now >= startsAt.addingTimeInterval(-15 * 60) && !isOver }

    func response(of memberID: UUID?) -> Response? {
        rsvps.first { $0.memberID == memberID }?.response
    }

    var goingIDs: [UUID] { rsvps.filter { $0.response == .going }.map(\.memberID) }

    /// "Tue, Jan 12" or "Tue, Feb 2 – Thu, Feb 4".
    var dayLine: String {
        let day = EventFormat.day(displayZone)
        let first = day.string(from: startsAt)
        guard allDay, let endsAt else { return first }
        let last = day.string(from: endsAt)
        return first == last ? first : "\(first) – \(last)"
    }

    /// "12:00 – 1:00 PM ET", "All day", or nil.
    var timeLine: String {
        if allDay { return "All day" }
        let time = EventFormat.time(displayZone)
        let zone = EventFormat.zoneName(displayZone, at: startsAt)
        if let endsAt {
            return "\(time.string(from: startsAt)) – \(time.string(from: endsAt)) \(zone)"
        }
        return "\(time.string(from: startsAt)) \(zone)"
    }

    var placeLine: String {
        if !place.isEmpty { return place }
        if !address.isEmpty { return address }
        return videoURL != nil ? "Video call" : ""
    }
}

struct OneOnOne: Identifiable, Hashable {
    let id: String
    let startsAt: Date
    let endsAt: Date
    let joinURL: URL?
    let rescheduleURL: URL?
}

enum EventFormat {
    static func day(_ zone: TimeZone) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.timeZone = zone
        f.setLocalizedDateFormatFromTemplate("EEE MMM d")
        return f
    }

    static func time(_ zone: TimeZone) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.timeZone = zone
        f.setLocalizedDateFormatFromTemplate("h:mm a")
        return f
    }

    static func monthTitle(_ date: Date, _ zone: TimeZone) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.timeZone = zone
        f.dateFormat = "MMMM yyyy"
        return f.string(from: date)
    }

    /// "ET", "CT", "MT", "PT" for US zones, else the system's short name.
    static func zoneName(_ zone: TimeZone, at date: Date) -> String {
        switch zone.identifier {
        case "America/New_York", "America/Detroit", "America/Indiana/Indianapolis": return "ET"
        case "America/Chicago": return "CT"
        case "America/Denver", "America/Phoenix", "America/Boise": return "MT"
        case "America/Los_Angeles": return "PT"
        default: return zone.abbreviation(for: date) ?? ""
        }
    }
}

// MARK: - Events tab

struct EventsView: View {
    @EnvironmentObject private var store: AppStore
    @State private var path = NavigationPath()

    /// Upcoming events, grouped by month in the order they happen.
    private struct MonthGroup: Identifiable {
        let title: String
        var events: [NetworkEvent]
        var id: String { title }
    }

    private var months: [MonthGroup] {
        var groups: [MonthGroup] = []
        for event in store.events where !event.isOver {
            let title = EventFormat.monthTitle(event.startsAt, event.displayZone)
            if groups.last?.title == title {
                groups[groups.count - 1].events.append(event)
            } else {
                groups.append(MonthGroup(title: title, events: [event]))
            }
        }
        return groups
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    BrandHeader(
                        title: "Events",
                        subtitle: "Where the network gets together next."
                    )

                    ForEach(store.openTimePolls) { poll in
                        NavigationLink(value: PollRoute(id: poll.id)) {
                            TimePollCard(poll: poll)
                        }
                        .buttonStyle(PressableStyle(scale: 0.98))
                    }

                    OneOnOneCard()

                    let groups = months
                    if groups.isEmpty {
                        EmptyStateView(
                            systemImage: "calendar",
                            title: "Nothing on the calendar yet",
                            message: "When Mark adds an event for you, it shows up here."
                        )
                        .padding(.top, 8)
                    }

                    ForEach(groups) { group in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(group.title)
                                .font(.display(.caption, .bold))
                                .textCase(.uppercase)
                                .tracking(1.2)
                                .foregroundStyle(AppTheme.accent)
                            ForEach(group.events) { event in
                                NavigationLink(value: event.id) {
                                    EventCard(event: event)
                                }
                                .buttonStyle(PressableStyle(scale: 0.98))
                            }
                        }
                    }
                }
                .padding(20)
            }
            .refreshable { await store.refresh() }
            .background(AppTheme.pageBackground)
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: UUID.self) { id in
                EventDetailView(eventID: id)
            }
            .navigationDestination(for: PollRoute.self) { route in
                TimePollView(pollID: route.id)
            }
            .onChange(of: store.requestedEvent) { _, id in openRequested(id) }
            .onChange(of: store.requestedPoll) { _, id in openRequestedPoll(id) }
            // A notification tapped before this tab was ever shown.
            .onAppear {
                openRequested(store.requestedEvent)
                openRequestedPoll(store.requestedPoll)
            }
            #if DEBUG
            .task {
                if ScreenshotMode.is("event"), let first = store.events.first(where: { !$0.isOver && $0.rsvpEnabled }) {
                    path.append(first.id)
                }
                // An event nobody has answered yet, with no description.
                if ScreenshotMode.is("poll"), let poll = store.openTimePolls.first(where: { $0.answer(of: store.currentMember?.id) != nil }) {
                    path.append(PollRoute(id: poll.id))
                }
                if ScreenshotMode.is("event-empty"), let bare = store.events.first(where: { $0.rsvps.isEmpty && !$0.isOver }) {
                    path.append(bare.id)
                }
            }
            #endif
        }
        .background(AppTheme.navy.ignoresSafeArea())
    }

    private func openRequestedPoll(_ id: UUID?) {
        guard let id else { return }
        store.requestedPoll = nil
        path = NavigationPath()
        path.append(PollRoute(id: id))
    }

    private func openRequested(_ id: UUID?) {
        guard let id else { return }
        store.requestedEvent = nil
        path = NavigationPath()
        path.append(id)
    }
}

struct EventCard: View {
    @EnvironmentObject private var store: AppStore
    let event: NetworkEvent

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            DateBadge(date: event.startsAt, zone: event.displayZone, isMuted: event.isCancelled)

            VStack(alignment: .leading, spacing: 5) {
                Text(event.kind.label)
                    .font(.display(.caption2, .bold))
                    .textCase(.uppercase)
                    .tracking(0.8)
                    .foregroundStyle(AppTheme.muted)

                Text(event.title)
                    .font(.display(.subheadline, .semibold))
                    .foregroundStyle(event.isCancelled ? AppTheme.muted : AppTheme.ink)
                    .strikethrough(event.isCancelled)
                    .multilineTextAlignment(.leading)

                Text([event.allDay ? event.dayLine : event.timeLine, event.placeLine].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.display(.caption, .medium))
                    .foregroundStyle(AppTheme.muted)

                if event.isCancelled {
                    Text("Cancelled")
                        .font(.display(.caption, .semibold))
                        .foregroundStyle(AppTheme.council)
                } else if event.rsvpEnabled {
                    HStack(spacing: 8) {
                        if let mine = event.response(of: store.currentMember?.id) {
                            Label(mine == .going ? "You're going" : "Can't make it",
                                  systemImage: mine == .going ? "checkmark.circle.fill" : "xmark.circle")
                                .font(.display(.caption, .semibold))
                                .foregroundStyle(mine == .going ? AppTheme.accent : AppTheme.muted)
                        }
                        let going = event.goingIDs.count
                        if going > 0 {
                            Text(going == 1 ? "1 going" : "\(going) going")
                                .font(.display(.caption, .medium))
                                .foregroundStyle(AppTheme.muted)
                        }
                    }
                    .padding(.top, 1)
                }
            }
            Spacer(minLength: 0)
        }
        .cardStyle()
        .accessibilityElement(children: .combine)
    }
}

struct DateBadge: View {
    let date: Date
    let zone: TimeZone
    var isMuted = false

    var body: some View {
        VStack(spacing: 1) {
            Text(Self.string(date, "MMM", zone))
                .font(.display(.caption2, .bold))
                .textCase(.uppercase)
                .tracking(0.6)
            Text(Self.string(date, "d", zone))
                .font(.display(.title3, .bold))
                .monospacedDigit()
        }
        .foregroundStyle(isMuted ? AppTheme.muted : AppTheme.accent)
        .frame(width: 48, height: 52)
        .background(AppTheme.chipFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityLabel(EventFormat.day(zone).string(from: date))
    }

    private static func string(_ date: Date, _ format: String, _ zone: TimeZone) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.timeZone = zone
        f.dateFormat = format
        return f.string(from: date)
    }
}

// MARK: - Event detail

struct EventDetailView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openURL) private var openURL
    let eventID: UUID
    @State private var isAddingToCalendar = false
    @State private var errorMessage: String?
    @State private var isSaving = false

    var body: some View {
        if let event = store.events.first(where: { $0.id == eventID }) {
            content(event)
        } else {
            EmptyStateView(systemImage: "calendar.badge.exclamationmark", title: "This event isn't available", message: "It may have been removed.")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AppTheme.pageBackground)
        }
    }

    private func content(_ event: NetworkEvent) -> some View {
        let me = store.currentMember?.id
        let mine = event.response(of: me)
        let going = event.goingIDs.compactMap { id in store.members.first { $0.id == id } }

        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                EventHero(event: event)

                VStack(alignment: .leading, spacing: 14) {
                    fact("calendar", event.dayLine, detail: event.allDay ? nil : event.timeLine)
                    if !event.place.isEmpty || !event.address.isEmpty {
                        Button {
                            openMaps(event)
                        } label: {
                            fact("mappin.and.ellipse", event.place.isEmpty ? event.address : event.place,
                                 detail: event.place.isEmpty ? nil : (event.address.isEmpty ? nil : event.address),
                                 tappable: true)
                        }
                        .buttonStyle(.plain)
                    }
                    if event.videoURL != nil {
                        fact("video", "Video call", detail: event.isJoinable ? "Starting now" : "The Join button opens 15 minutes before.")
                    }
                }
                .cardStyle()

                if let url = event.videoURL, event.isJoinable {
                    Button {
                        openURL(url)
                    } label: {
                        Label("Join the call", systemImage: "video.fill")
                            .font(.display(.headline, .semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AppTheme.brandFill)
                    .controlSize(.large)
                }

                if !event.details.isEmpty {
                    Text(event.details)
                        .font(.reading(.body))
                        .lineSpacing(3)
                        .foregroundStyle(AppTheme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if event.rsvpEnabled && !event.isCancelled && !event.isOver {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(mine == nil ? "Are you coming?" : "Your answer")
                            .font(.display(.headline, .semibold))
                            .foregroundStyle(AppTheme.ink)
                        HStack(spacing: 10) {
                            rsvpButton(event, .going, mine: mine)
                            rsvpButton(event, .notGoing, mine: mine)
                        }
                    }
                }

                if !event.isCancelled {
                    Button {
                        isAddingToCalendar = true
                    } label: {
                        Label("Add to Calendar", systemImage: "calendar.badge.plus")
                            .font(.display(.subheadline, .semibold))
                            .foregroundStyle(AppTheme.accent)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(AppTheme.hairline, lineWidth: 1)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                if event.rsvpEnabled && !event.isCancelled && (!going.isEmpty || !event.isOver) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(event.isOver ? "Who went" : "Who's going")
                                .font(.display(.headline, .semibold))
                                .foregroundStyle(AppTheme.ink)
                            Spacer()
                            if !going.isEmpty {
                                Text("\(going.count)")
                                    .font(.display(.subheadline, .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(AppTheme.muted)
                            }
                        }
                        if going.isEmpty {
                            NobodyGoingYet(declined: mine == .notGoing)
                        } else {
                            VStack(spacing: 0) {
                                ForEach(going) { member in
                                    NavigationLink {
                                        MemberDetailView(member: member)
                                    } label: {
                                        HStack(spacing: 12) {
                                            AvatarView(member: member, size: 36)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(member.id == me ? "\(member.name) (you)" : member.name)
                                                    .font(.display(.subheadline, .semibold))
                                                    .foregroundStyle(AppTheme.ink)
                                                Text([member.title, member.company].filter { !$0.isEmpty }.joined(separator: ", "))
                                                    .font(.display(.caption, .medium))
                                                    .foregroundStyle(AppTheme.muted)
                                                    .lineLimit(1)
                                            }
                                            Spacer()
                                        }
                                        .padding(.vertical, 8)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .cardStyle()
                        }
                    }
                }
            }
            .padding(20)
        }
        .background(AppTheme.pageBackground)
        .navigationBarTitleDisplayMode(.inline)
        .saveErrorAlert($errorMessage)
        .brandSheet(isPresented: $isAddingToCalendar) {
            CalendarSheet(event: event)
                .ignoresSafeArea()
        }
    }

    private func fact(_ icon: String, _ title: String, detail: String?, tappable: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .foregroundStyle(AppTheme.accent)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.display(.subheadline, .semibold))
                    .foregroundStyle(AppTheme.ink)
                if let detail {
                    Text(detail)
                        .font(.reading(.subheadline))
                        .foregroundStyle(AppTheme.muted)
                }
            }
            Spacer(minLength: 0)
            if tappable {
                Image(systemName: "arrow.up.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(AppTheme.muted)
            }
        }
        .contentShape(Rectangle())
    }

    /// Going is the main answer, so it carries the brand color until the
    /// member says they can't make it. The chosen answer gets a filled icon
    /// and words that read as a confirmation.
    private func rsvpButton(_ event: NetworkEvent, _ response: NetworkEvent.Response, mine: NetworkEvent.Response?) -> some View {
        let isOn = mine == response
        let isGoing = response == .going
        let title = isGoing ? (isOn ? "You're going" : "Going") : "Can't make it"
        let icon = isGoing ? (isOn ? "checkmark.circle.fill" : "checkmark") : (isOn ? "xmark.circle.fill" : "xmark")
        let isFilled = isGoing ? mine != .notGoing : isOn
        let fill: Color = isGoing ? AppTheme.brandFill : AppTheme.selectedFill
        let text: Color = isGoing ? .white : AppTheme.onSelectedFill
        return Button {
            guard !isSaving else { return }
            isSaving = true
            Task {
                do {
                    try await store.setRSVP(event, response: isOn ? nil : response)
                    UISelectionFeedbackGenerator().selectionChanged()
                } catch {
                    errorMessage = error.localizedDescription
                }
                isSaving = false
            }
        } label: {
            Label(title, systemImage: icon)
                .font(.display(.subheadline, .semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(maxWidth: .infinity, minHeight: 48)
                .foregroundStyle(isFilled ? text : AppTheme.strong)
                .background(isFilled ? fill : AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(isFilled ? Color.clear : AppTheme.hairline, lineWidth: 1)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.snappy(duration: 0.25), value: mine)
        .accessibilityLabel(isGoing ? "Going" : "Can't make it")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func openMaps(_ event: NetworkEvent) {
        let query = [event.place, event.address].filter { !$0.isEmpty }.joined(separator: ", ")
        var components = URLComponents(string: "https://maps.apple.com/")
        components?.queryItems = [URLQueryItem(name: "q", value: query)]
        if let url = components?.url { openURL(url) }
    }
}

/// Apple's own "add event" sheet, filled in. On iOS 17 and later it saves
/// without asking for calendar access.
struct CalendarSheet: UIViewControllerRepresentable {
    let event: NetworkEvent
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> EKEventEditViewController {
        let store = EKEventStore()
        let item = EKEvent(eventStore: store)
        item.title = event.title
        item.startDate = event.startsAt
        item.endDate = event.end
        item.isAllDay = event.allDay
        item.timeZone = event.allDay ? nil : TimeZone(identifier: event.timeZoneID)
        item.location = [event.place, event.address].filter { !$0.isEmpty }.joined(separator: ", ")
        item.url = event.videoURL
        item.notes = [event.details, event.videoURL.map { "Join: \($0.absoluteString)" } ?? ""]
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")

        let controller = EKEventEditViewController()
        controller.eventStore = store
        controller.event = item
        controller.editViewDelegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: EKEventEditViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(dismiss: dismiss) }

    final class Coordinator: NSObject, EKEventEditViewDelegate {
        let dismiss: DismissAction
        init(dismiss: DismissAction) { self.dismiss = dismiss }

        func eventEditViewController(_ controller: EKEventEditViewController, didCompleteWith action: EKEventEditViewAction) {
            if action == .saved { UINotificationFeedbackGenerator().notificationOccurred(.success) }
            dismiss()
        }
    }
}

// MARK: - 1:1s with Mark

struct OneOnOneCard: View {
    @EnvironmentObject private var store: AppStore
    @State private var booking: WebPage?

    var body: some View {
        let next = store.oneOnOnes.first { $0.endsAt > .now }
        if store.bookingURL != nil || next != nil {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "person.2.wave.2.fill")
                        .foregroundStyle(AppTheme.accent)
                    Text("Your 1:1 with Mark")
                        .font(.display(.subheadline, .semibold))
                        .foregroundStyle(AppTheme.ink)
                }

                if let next {
                    let zone = TimeZone.current
                    Text("\(EventFormat.day(zone).string(from: next.startsAt)) · \(EventFormat.time(zone).string(from: next.startsAt)) \(EventFormat.zoneName(zone, at: next.startsAt))")
                        .font(.display(.title3, .semibold))
                        .foregroundStyle(AppTheme.ink)
                    HStack(spacing: 10) {
                        if let join = next.joinURL, Date.now >= next.startsAt.addingTimeInterval(-15 * 60) {
                            Link(destination: join) {
                                Label("Join", systemImage: "video.fill")
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(AppTheme.brandFill)
                        }
                        if let reschedule = next.rescheduleURL {
                            Button("Reschedule") { booking = WebPage(url: reschedule) }
                                .buttonStyle(.bordered)
                                .tint(AppTheme.strong)
                        }
                    }
                    .font(.display(.subheadline, .semibold))
                } else {
                    // Council members book a meeting; coaching is for members.
                    Text(store.currentMember?.role == .council
                        ? "A meeting, just you and Mark. Pick a time that works."
                        : "A coaching session, just you and Mark. Pick a time that works.")
                        .font(.reading(.subheadline))
                        .foregroundStyle(AppTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        booking = store.bookingLink().map { WebPage(url: $0) }
                    } label: {
                        Label("Book time with Mark", systemImage: "calendar.badge.plus")
                            .font(.display(.headline, .semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AppTheme.brandFill)
                    .controlSize(.large)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardStyle()
            .brandSheet(item: $booking, onDismiss: {
                Task { await store.afterBooking() }
            }) { page in
                SafariView(url: page.url).ignoresSafeArea()
            }
        }
    }
}

/// A web page shown in a sheet (Calendly).
struct WebPage: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

struct SafariView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: url)
        controller.preferredControlTintColor = UIColor(AppTheme.accent)
        return controller
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

// MARK: - Loading and saving

extension AppStore {
    /// Events, the member's 1:1s, and the booking link. Loaded apart from the
    /// rest so a hiccup here (or a database without events yet) never keeps
    /// the feed and directory from loading.
    func loadEvents(profileID: UUID) async {
        do {
            let since = ISO8601DateFormatter().string(from: Date.now.addingTimeInterval(-2 * 86_400))
            async let eventRows = client.select([EventRow].self, from: "events", query: [
                "select": "id,kind,title,details,starts_at,ends_at,time_zone,all_day,place,address,video_url,rsvp_enabled,status,event_rsvps(member_profile_id,response)",
                "starts_at": "gte.\(since)",
                "order": "starts_at.asc",
                "limit": "200"
            ])
            async let oneOnOneRows = client.select([OneOnOneRow].self, from: "one_on_ones", query: [
                "select": "calendly_uri,starts_at,ends_at,status,join_url,reschedule_url",
                "status": "eq.active",
                "ends_at": "gte.\(ISO8601DateFormatter().string(from: .now))",
                "order": "starts_at.asc"
            ])
            async let settingRows = client.select([SettingRow].self, from: "app_settings", query: [
                "select": "key,value",
                // The server returns only the link for the member's role.
                "key": "in.(one_on_one_booking_url,one_on_one_council_url)"
            ])
            events = try await eventRows.compactMap(NetworkEvent.init(row:))
            oneOnOnes = try await oneOnOneRows.map(OneOnOne.init(row:))
            noteOneOnOnes()
            let bookingKey = currentMember?.role == .council ? "one_on_one_council_url" : "one_on_one_booking_url"
            bookingURL = try await settingRows.first { $0.key == bookingKey }.flatMap { URL(string: $0.value) }
        } catch {
            print("[2CI] Events not loaded: \(error)")
        }
        await loadTimePolls()
    }

    /// Going, Can't make it, or nil to take the answer back.
    func setRSVP(_ event: NetworkEvent, response: NetworkEvent.Response?) async throws {
        guard let me = currentMember else { return }
        if !isDemo {
            if let response {
                try await client.upsert(into: "event_rsvps", values: [
                    "event_id": .uuid(event.id),
                    "member_profile_id": .uuid(me.id),
                    "response": .string(response.rawValue)
                ], onConflict: "event_id,member_profile_id")
            } else {
                try await client.delete(from: "event_rsvps", filter: [
                    "event_id": "eq.\(event.id.uuidString.lowercased())",
                    "member_profile_id": "eq.\(me.id.uuidString.lowercased())"
                ], allowNone: true)
            }
        }
        guard let index = events.firstIndex(where: { $0.id == event.id }) else { return }
        events[index].rsvps.removeAll { $0.memberID == me.id }
        if let response { events[index].rsvps.append(.init(memberID: me.id, response: response)) }
        if response == .going { offerReferral(.going) }
    }

    /// Mark's Calendly page with the member's name and email filled in.
    func bookingLink(base: URL? = nil) -> URL? {
        guard let base = base ?? bookingURL, var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        var items = (components.queryItems ?? []).filter { !["name", "email"].contains($0.name) }
        if let me = currentMember {
            items.append(URLQueryItem(name: "name", value: me.name))
            if !me.email.isEmpty { items.append(URLQueryItem(name: "email", value: me.email)) }
        }
        components.queryItems = items
        return components.url
    }

    /// Back from Calendly: ask the server to pull it now, then show what's new.
    func afterBooking() async {
        guard !isDemo, let id = currentMember?.id else { return }
        try? await client.rpc("request_one_on_one_sync")
        try? await Task.sleep(for: .seconds(6))
        await loadEvents(profileID: id)
    }

    func openEventFromNotification(_ id: UUID) async {
        if !events.contains(where: { $0.id == id }), let me = currentMember?.id {
            await loadEvents(profileID: me)
        }
        requestedEvent = id
        requestedTab = .events
    }
}

private struct EventRow: Decodable {
    struct RSVPRow: Decodable {
        let memberProfileId: UUID
        let response: String
    }

    let id: UUID
    let kind: String
    let title: String
    let details: String
    let startsAt: Date
    let endsAt: Date?
    let timeZone: String
    let allDay: Bool
    let place: String
    let address: String
    let videoUrl: String
    let rsvpEnabled: Bool
    let status: String
    let eventRsvps: [RSVPRow]?
}

private extension NetworkEvent {
    init?(row: EventRow) {
        guard row.status != "draft" else { return nil }
        self.init(
            id: row.id,
            kind: Kind(rawValue: row.kind) ?? .other,
            title: row.title,
            details: row.details,
            startsAt: row.startsAt,
            endsAt: row.endsAt,
            timeZoneID: row.timeZone,
            allDay: row.allDay,
            place: row.place,
            address: row.address,
            videoURL: row.videoUrl.isEmpty ? nil : URL(string: row.videoUrl),
            rsvpEnabled: row.rsvpEnabled,
            isCancelled: row.status == "cancelled",
            rsvps: (row.eventRsvps ?? []).compactMap { r in
                Response(rawValue: r.response).map { RSVP(memberID: r.memberProfileId, response: $0) }
            }
        )
    }
}

private struct OneOnOneRow: Decodable {
    let calendlyUri: String
    let startsAt: Date
    let endsAt: Date
    let status: String
    let joinUrl: String
    let rescheduleUrl: String
}

private extension OneOnOne {
    init(row: OneOnOneRow) {
        self.init(
            id: row.calendlyUri,
            startsAt: row.startsAt,
            endsAt: row.endsAt,
            joinURL: row.joinUrl.isEmpty ? nil : URL(string: row.joinUrl),
            rescheduleURL: row.rescheduleUrl.isEmpty ? nil : URL(string: row.rescheduleUrl)
        )
    }
}

/// app_settings values are JSON; the booking link is a JSON string.
private struct SettingRow: Decodable {
    let key: String
    let value: String
}

// MARK: - Event hero

/// The top of an event: a maroon band with what kind of event it is, how
/// soon it is, and its name, with the day of the month set large and faint
/// behind it. It gives every event a face, even one with no description yet.
struct EventHero: View {
    let event: NetworkEvent

    static let top = Color(red: 0.541, green: 0.137, blue: 0.314)    // #8A2350
    static let bottom = Color(red: 0.306, green: 0.063, blue: 0.161) // #4E1029

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(event.title)
                .font(.display(.largeTitle, .bold))
                .foregroundStyle(AppTheme.cream)
                .strikethrough(event.isCancelled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 112, alignment: .bottomLeading)
        .padding(.top, 52)
        .padding(20)
        .overlay(alignment: .top) {
            HStack(alignment: .center) {
                Text(event.kind.label)
                    .font(.display(.caption, .bold))
                    .textCase(.uppercase)
                    .tracking(1.2)
                    .foregroundStyle(AppTheme.cream.opacity(0.8))
                Spacer()
                if let when = countdown {
                    Text(when)
                        .font(.display(.caption, .bold))
                        .foregroundStyle(AppTheme.cream)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.white.opacity(0.14), in: Capsule())
                }
            }
            .padding(20)
        }
        .background {
            ZStack(alignment: .bottomTrailing) {
                LinearGradient(colors: [Self.top, AppTheme.oxblood, Self.bottom],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Text(dayNumber)
                    .font(.display(fixedSize: 168, .heavy))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.07))
                    .offset(x: 8, y: 44)
                    .accessibilityHidden(true)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var dayNumber: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.timeZone = event.displayZone
        f.dateFormat = "d"
        return f.string(from: event.startsAt)
    }

    /// "Tomorrow", "In 3 weeks", "Happening now".
    private var countdown: String? {
        if event.isCancelled { return "Cancelled" }
        if event.isOver { return "Ended" }
        if Date.now >= event.startsAt { return "Happening now" }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = event.displayZone
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: .now),
                                           to: calendar.startOfDay(for: event.startsAt)).day ?? 0
        switch days {
        case ..<1: return "Today"
        case 1: return "Tomorrow"
        case 2..<14: return "In \(days) days"
        case 14..<60: return "In \(days / 7) weeks"
        default:
            let months = Int((Double(days) / 30.44).rounded())
            return "In \(months) months"
        }
    }
}

/// Who's going, before anyone has answered.
struct NobodyGoingYet: View {
    /// The member said they can't make it, so don't ask them to go first.
    let declined: Bool

    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: -10) {
                ForEach(0..<3, id: \.self) { _ in
                    Circle()
                        .fill(AppTheme.field)
                        .overlay(
                            Circle().strokeBorder(AppTheme.accent.opacity(0.45),
                                                  style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                        )
                        .overlay(
                            Image(systemName: "person.fill")
                                .font(.caption)
                                .foregroundStyle(AppTheme.accent.opacity(0.5))
                        )
                        .frame(width: 34, height: 34)
                }
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("No one yet")
                    .font(.display(.subheadline, .semibold))
                    .foregroundStyle(AppTheme.ink)
                Text(declined ? "When people say they're going, they'll show up here." : "Be the first to say you're going.")
                    .font(.display(.caption, .medium))
                    .foregroundStyle(AppTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .cardStyle()
    }
}
