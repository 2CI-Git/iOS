import Foundation

#if DEBUG
/// Debug-only switches for the screenshot workflow (.github/workflows/
/// screenshots.yml). It launches the app with `-Screenshot <screen>`, which
/// opens demo data on that screen, so every screen can be captured in light
/// and dark mode without signing in. Release builds never see any of this.
enum ScreenshotMode {
    static var screen: String? { UserDefaults.standard.string(forKey: "Screenshot") }
    static var isActive: Bool { screen != nil }
    static func `is`(_ name: String) -> Bool { screen == name }

    /// Screens that show demo data with no posts.
    static var hasNoPosts: Bool { ["feed-empty", "cohort-empty"].contains(screen ?? "") }
    static var hasNoCohort: Bool { screen == "cohort-none" }
    static var directorySearch: String {
        switch screen ?? "" {
        case "directory-empty": "Zanzibar"
        case "directory-search": "ops"
        default: ""
        }
    }

    static var initialTab: ContentView.Tab {
        switch screen ?? "" {
        case "directory", "directory-empty", "directory-search", "directory-filtered", "member": .directory
        case "events", "event", "event-empty", "poll", "events-booked", "events-council", "refer-moment": .events
        case "cohort", "cohort-empty", "cohort-none", "council": .cohort
        case "you", "settings", "edit", "refer": .you
        default: .feed
        }
    }

    /// A sheet opened over the tab, for screens that are normally pushed or
    /// presented.
    enum Sheet: String, Identifiable {
        case post, member, settings, edit, compose, feedback, refer, reactions
        case postLink = "post-link"
        var id: String { rawValue }
    }

    static var sheet: Sheet? { screen.flatMap(Sheet.init(rawValue:)) }
}
#endif
