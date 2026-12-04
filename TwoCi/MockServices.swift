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
                city: "Charlotte", state: "NC", cohort: Self.denver, function: "Operations",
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
                id: UUID(), author: roster[2], kind: .prompt,
                title: "What conversation are you avoiding?",
                body: "One prompt for the week: what's the hard conversation sitting on your calendar, and what would make it cleaner by Friday?",
                cohortID: nil, createdAt: now.addingTimeInterval(-7_200),
                replies: [
                    FeedReply(id: UUID(), author: roster[3], body: "Mine is with a founder-led account that needs to hear no. I keep trying to make the no sound like a maybe.", createdAt: now.addingTimeInterval(-5_000)),
                    FeedReply(id: UUID(), author: roster[4], body: "Name the risk directly before offering the path forward. Most people can handle clear faster than careful.", createdAt: now.addingTimeInterval(-4_000))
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
}
