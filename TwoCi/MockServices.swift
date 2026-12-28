import Foundation

/// Demo content for previews and the debug-only "Continue in demo" button.
/// Everyone here is fictional. Live builds never show this.
struct MockDataStore {
    let challenges: [AffinityLabel] = [
        "Influence without authority",
        "Newly in the seat",
        "Managing former peers",
        "Scaling a team fast",
        "Family business",
        "Building a function from scratch"
    ].enumerated().map { AffinityLabel(id: UUID(), name: $0.element, sortOrder: $0.offset + 1) }

    let goals: [Goal] = [
        "Move into the C-suite",
        "Build a stronger bench under me",
        "Get more strategic and less reactive",
        "Grow my influence across the org",
        "Take on a bigger scope or function",
        "Get better at the political side of the job",
        "Work out whether this is the right seat",
        "Build a network outside my company"
    ].enumerated().map { Goal(id: UUID(), name: $0.element, sortOrder: $0.offset + 1) }

    static let scottsdale = CohortSummary(
        id: UUID(uuidString: "00000000-0000-0000-0000-0000000000c2")!,
        number: 2,
        name: "Scottsdale Feb 2026",
        city: "Scottsdale",
        startsOn: ISO8601DateFormatter().date(from: "2026-02-18T00:00:00Z"),
        endsOn: ISO8601DateFormatter().date(from: "2026-02-20T00:00:00Z"),
        status: "completed",
        emoji: "🌵"
    )

    static let denver = CohortSummary(
        id: UUID(uuidString: "00000000-0000-0000-0000-0000000000c3")!,
        number: 3,
        name: "Denver May 2026",
        city: "Denver",
        startsOn: ISO8601DateFormatter().date(from: "2026-05-18T00:00:00Z"),
        endsOn: ISO8601DateFormatter().date(from: "2026-05-20T00:00:00Z"),
        status: "completed"
    )

    func members() -> [Member] {
        [
            Member(
                id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
                name: "Mark Schindler", role: .admin, title: "Founder", company: "Second Circle Institute",
                city: "Denver", state: "CO", function: "Leadership",
                challenges: [], email: "demo-admin@example.com", onboardingCompletedAt: Date()
            ),
            Member(
                id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!,
                name: "Jordan Reyes", role: .member, title: "VP Product", company: "Lumen Health",
                city: "Seattle", state: "WA", cohort: Self.scottsdale, function: "Product",
                headline: "Building the product org I wish I'd joined.",
                challenges: [challenges[1], challenges[3]], goals: [goals[0], goals[2]],
                email: "jordan@example.com", phone: "(206) 555-0142", onboardingCompletedAt: Date()
            ),
            Member(
                id: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!,
                name: "Amber Chen", role: .member, title: "VP Operations", company: "Northstar Labs",
                city: "Chicago", state: "IL", cohort: Self.scottsdale, function: "Operations",
                challenges: [challenges[0], challenges[3]], goals: [goals[3]],
                email: "amber@example.com", phone: "(312) 555-0187", onboardingCompletedAt: Date()
            ),
            Member(
                id: UUID(uuidString: "00000000-0000-0000-0000-000000000004")!,
                name: "Jamie Patel", role: .member, title: "Director of Sales", company: "Fieldkit",
                city: "Fort Worth", state: "TX", cohort: Self.denver, function: "Sales",
                challenges: [challenges[2], challenges[3]], goals: [goals[1]],
                email: "jamie@example.com", hidePhone: true, onboardingCompletedAt: Date()
            ),
            Member(
                id: UUID(uuidString: "00000000-0000-0000-0000-000000000005")!,
                name: "Nora Ellis", role: .council, title: "Former COO", company: "Hearth Systems",
                city: "Charlotte", state: "NC", cohort: Self.scottsdale, cohorts: [Self.scottsdale, Self.denver], function: "Operations",
                challenges: [challenges[0]], goals: [],
                email: "nora@example.com", phone: "(704) 555-0119", onboardingCompletedAt: Date()
            )
        ]
    }

    func posts() -> [FeedPost] {
        let roster = members()
        let now = Date()
        return [
            FeedPost(
                id: UUID(), author: roster[0], kind: .announcement,
                title: "Charlotte is on: 2–4 Feb 2027",
                body: "Cohort 5 meets in Charlotte. If you're an alum near the Carolinas, I'd love you at the closing dinner.",
                cohortID: nil, createdAt: now.addingTimeInterval(-3_600), replies: []
            ),
            FeedPost(
                id: UUID(), author: roster[3], kind: .resource,
                title: "Worth ten minutes before your next offsite",
                body: "Drucker's take on what effective executives actually do still holds up. The chapter on contribution is the one I keep coming back to.\n\nhttps://en.wikipedia.org/wiki/The_Effective_Executive",
                cohortID: nil, createdAt: now.addingTimeInterval(-5_400),
                replies: [
                    FeedReply(id: UUID(), author: roster[1], body: "Same. I reread it every January. There's a good summary at https://en.wikipedia.org/wiki/Peter_Drucker too.", createdAt: now.addingTimeInterval(-4_800),
                              reactions: [FeedReaction(kind: .clap, memberID: roster[3].id, createdAt: now.addingTimeInterval(-4_500))])
                ],
                reactions: [
                    FeedReaction(kind: .idea, memberID: roster[2].id, createdAt: now.addingTimeInterval(-5_200)),
                    FeedReaction(kind: .idea, memberID: roster[1].id, createdAt: now.addingTimeInterval(-5_000)),
                    FeedReaction(kind: .clap, memberID: roster[0].id, createdAt: now.addingTimeInterval(-4_900)),
                    FeedReaction(kind: .idea, memberID: roster[4].id, createdAt: now.addingTimeInterval(-4_700))
                ]
            ),
            FeedPost(
                id: UUID(), author: roster[2], kind: .prompt,
                title: "What conversation are you avoiding?",
                body: "One prompt for the week: what's the hard conversation sitting on your calendar, and what would make it cleaner by Friday?",
                cohortID: nil, createdAt: now.addingTimeInterval(-7_200),
                replies: [
                    FeedReply(id: UUID(), author: roster[3], body: "Mine is with a founder-led account that needs to hear no. I keep trying to make the no sound like a maybe.", createdAt: now.addingTimeInterval(-5_000),
                              reactions: [
                                  FeedReaction(kind: .raise, memberID: roster[2].id, createdAt: now.addingTimeInterval(-4_900)),
                                  FeedReaction(kind: .laugh, memberID: roster[0].id, createdAt: now.addingTimeInterval(-4_800))
                              ]),
                    FeedReply(id: UUID(), author: roster[4], body: "Name the risk directly before offering the path forward. Most people can handle clear faster than careful.", createdAt: now.addingTimeInterval(-4_000),
                              reactions: [
                                  FeedReaction(kind: .idea, memberID: roster[3].id, createdAt: now.addingTimeInterval(-3_800)),
                                  FeedReaction(kind: .idea, memberID: roster[1].id, createdAt: now.addingTimeInterval(-3_700)),
                                  FeedReaction(kind: .clap, memberID: roster[2].id, createdAt: now.addingTimeInterval(-3_600))
                              ])
                ],
                reactions: [
                    FeedReaction(kind: .raise, memberID: roster[0].id, createdAt: now.addingTimeInterval(-6_800)),
                    FeedReaction(kind: .heart, memberID: roster[4].id, createdAt: now.addingTimeInterval(-6_500)),
                    FeedReaction(kind: .raise, memberID: roster[3].id, createdAt: now.addingTimeInterval(-6_000))
                ]
            ),
            FeedPost(
                id: UUID(), author: roster[4], kind: .resource,
                title: "A decision memo format that travels well",
                body: "Sharing the one-page format I used with exec teams when the room had strong opinions and weak alignment.",
                cohortID: nil, createdAt: now.addingTimeInterval(-90_000), replies: []
            )
        ]
    }

    /// The Council's space in the demo (migration 0023).
    static let council = CohortSummary.council(id: UUID(uuidString: "00000000-0000-0000-0000-0000000000cc")!)

    /// A second Council member, for the Council screenshot only.
    func councilGuest() -> Member {
        Member(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000006")!,
            name: "Theo Grant", role: .council, title: "Former CFO", company: "Ridgeline Partners",
            city: "Denver", state: "CO", cohort: Self.denver, function: "Finance",
            challenges: [challenges[5]], goals: [],
            email: "theo@example.com", phone: "(303) 555-0164", onboardingCompletedAt: Date()
        )
    }

    /// Demo posts in the Council's space.
    func councilPosts() -> [FeedPost] {
        let roster = members()
        let theo = councilGuest()
        let now = Date()
        return [
            FeedPost(
                id: UUID(), author: theo, kind: .prompt,
                title: "Who should we bring in for Charlotte?",
                body: "Cohort 5 is in February. I have two operators in mind for the closing dinner. Anyone else we should ask?",
                cohortID: Self.council.id, createdAt: now.addingTimeInterval(-6_000),
                replies: [
                    FeedReply(id: UUID(), author: roster[4], body: "One name from me. I'll send it to you directly.", createdAt: now.addingTimeInterval(-4_200))
                ]
            )
        ]
    }

    func cohortPosts() -> [FeedPost] {
        let roster = members()
        return [
            FeedPost(
                id: UUID(), author: roster[2], kind: .update,
                title: "Three months on",
                body: "Still using the stakeholder map from day two. Who wants a check-in call next week?",
                cohortID: Self.scottsdale.id, createdAt: Date().addingTimeInterval(-20_000), replies: []
            )
        ]
    }

    /// Upcoming events for demo and screenshots, relative to today.
    func events(me: Member, roster: [Member]) -> [NetworkEvent] {
        let cal = Calendar.current
        func at(_ days: Int, _ hour: Int, _ minute: Int = 0, zone: String = "America/New_York") -> Date {
            var c = Calendar(identifier: .gregorian)
            c.timeZone = TimeZone(identifier: zone)!
            let day = cal.date(byAdding: .day, value: days, to: .now)!
            return c.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
        }
        let others = roster.filter { $0.id != me.id }
        return [
            NetworkEvent(
                id: UUID(uuidString: "00000000-0000-0000-0000-0000000000e1")!, kind: .cohortCall,
                title: "Cohort 2 monthly call", details: "Bring one thing that's working and one that isn't.",
                startsAt: at(5, 12), endsAt: at(5, 13), timeZoneID: "America/New_York", allDay: false,
                place: "", address: "", videoURL: URL(string: "https://zoom.us/j/1"), rsvpEnabled: true, isCancelled: false,
                rsvps: others.prefix(3).map { .init(memberID: $0.id, response: .going) }
            ),
            NetworkEvent(
                id: UUID(uuidString: "00000000-0000-0000-0000-0000000000e2")!, kind: .dinner,
                title: "Dallas–Fort Worth dinner",
                details: "A long table, no agenda. Mark has the back room; partners welcome.",
                startsAt: at(12, 18, 30, zone: "America/Chicago"), endsAt: at(12, 21, zone: "America/Chicago"),
                timeZoneID: "America/Chicago", allDay: false, place: "Nick & Sam's", address: "3008 Maple Ave, Dallas, TX",
                videoURL: nil, rsvpEnabled: true, isCancelled: false,
                rsvps: [.init(memberID: me.id, response: .going)] + others.suffix(2).map { .init(memberID: $0.id, response: .going) }
            ),
            NetworkEvent(
                id: UUID(uuidString: "00000000-0000-0000-0000-0000000000e3")!, kind: .openCircle,
                title: "Open Circle: What I'd tell my first-year VP self",
                details: "Three members, ten minutes each, then open conversation.",
                startsAt: at(19, 12), endsAt: at(19, 13), timeZoneID: "America/New_York", allDay: false,
                place: "", address: "", videoURL: URL(string: "https://zoom.us/j/2"), rsvpEnabled: true, isCancelled: false,
                rsvps: others.prefix(4).map { .init(memberID: $0.id, response: .going) }
            ),
            NetworkEvent(
                id: UUID(uuidString: "00000000-0000-0000-0000-0000000000e4")!, kind: .gathering,
                title: "The Back Room", details: "",
                startsAt: at(40, 0, zone: "America/Chicago"), endsAt: at(42, 23, 59, zone: "America/Chicago"),
                timeZoneID: "America/Chicago", allDay: true, place: "Evins Mill", address: "",
                videoURL: nil, rsvpEnabled: true, isCancelled: false, rsvps: []
            ),
        ]
    }

    /// Two Find a time polls: the cohort's monthly pattern (not answered
    /// yet) and an area dinner (answered).
    func timePolls(me: Member, roster: [Member]) -> [TimePoll] {
        let cal = Calendar.current
        func at(_ days: Int, _ hour: Int, _ minute: Int = 0, zone: String = "America/New_York") -> Date {
            var c = Calendar(identifier: .gregorian)
            c.timeZone = TimeZone(identifier: zone)!
            let day = cal.date(byAdding: .day, value: days, to: .now)!
            return c.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
        }
        let others = roster.filter { $0.id != me.id }.map(\.id)
        let closes = TimePoll.dayEastern(cal.date(byAdding: .day, value: 7, to: .now)!)
        return [
            TimePoll(
                id: UUID(uuidString: "00000000-0000-0000-0000-0000000000f1")!, purpose: .pattern,
                cohortID: me.cohort?.id, eventID: nil, title: "Cohort \(me.cohort?.number ?? 2) monthly call",
                note: "Setting our pattern for next year.",
                kind: .cohortCall, place: "", address: "", hasVideo: true, durationMinutes: 60,
                closesOn: closes, status: "open", pickedOptionID: nil, createdBy: nil,
                options: [
                    .init(id: UUID(uuidString: "00000000-0000-0000-0000-0000000001f1")!, position: 0, startsAt: at(38, 12), timeZoneID: "America/New_York", weekOfMonth: 2, voterIDs: Array(others.prefix(3))),
                    .init(id: UUID(uuidString: "00000000-0000-0000-0000-0000000001f2")!, position: 1, startsAt: at(33, 8), timeZoneID: "America/New_York", weekOfMonth: 1, voterIDs: Array(others.dropFirst(3).prefix(1))),
                    .init(id: UUID(uuidString: "00000000-0000-0000-0000-0000000001f3")!, position: 2, startsAt: at(53, 16), timeZoneID: "America/New_York", weekOfMonth: -1, voterIDs: Array(others.prefix(2))),
                ],
                answers: others.map { TimePoll.Answer(memberID: $0, noneWork: false) }
            ),
            TimePoll(
                id: UUID(uuidString: "00000000-0000-0000-0000-0000000000f2")!, purpose: .new,
                cohortID: nil, eventID: nil, title: "Atlanta dinner while Mark is in town",
                note: "I'm in Atlanta that week and would love to get everyone around one table.",
                kind: .dinner, place: "Kimball House", address: "303 E Howard Ave, Decatur, GA", hasVideo: false, durationMinutes: 120,
                closesOn: TimePoll.dayEastern(cal.date(byAdding: .day, value: 4, to: .now)!), status: "open", pickedOptionID: nil, createdBy: nil,
                options: [
                    .init(id: UUID(uuidString: "00000000-0000-0000-0000-0000000002f1")!, position: 0, startsAt: at(10, 18, 30), timeZoneID: "America/New_York", weekOfMonth: nil, voterIDs: [me.id] + others.prefix(1)),
                    .init(id: UUID(uuidString: "00000000-0000-0000-0000-0000000002f2")!, position: 1, startsAt: at(11, 19), timeZoneID: "America/New_York", weekOfMonth: nil, voterIDs: Array(others.dropFirst(2).prefix(1))),
                    .init(id: UUID(uuidString: "00000000-0000-0000-0000-0000000002f3")!, position: 2, startsAt: at(12, 18, 30), timeZoneID: "America/New_York", weekOfMonth: nil, voterIDs: [me.id] + others.prefix(2)),
                ],
                answers: ([me.id] + others.prefix(3)).map { TimePoll.Answer(memberID: $0, noneWork: false) }
                    + others.dropFirst(3).prefix(1).map { TimePoll.Answer(memberID: $0, noneWork: true) }
            ),
        ]
    }
}
