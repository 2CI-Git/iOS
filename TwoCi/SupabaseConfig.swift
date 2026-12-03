import Foundation

enum SupabaseConfig {
    static let projectURL = URL(string: "https://rpdnwkpenataotqiejxq.supabase.co")!
    static let publishableKey = "sb_publishable_SI_23uv-Zy7ZqN1VWr73NA_dJ30jQeV"

    /// Apple's App Review account. Typing this address shows a password field
    /// instead of sending a link, since a reviewer can't open our email. The
    /// account and its password live only in Supabase and App Store Connect.
    static let reviewEmail = "appreview@the2ci.com"

    static var defaultHeaders: [String: String] {
        [
            "apikey": publishableKey,
            "Authorization": "Bearer \(publishableKey)",
            "Content-Type": "application/json"
        ]
    }

    static func authenticatedHeaders(accessToken: String) -> [String: String] {
        [
            "apikey": publishableKey,
            "Authorization": "Bearer \(accessToken)",
            "Content-Type": "application/json"
        ]
    }
}
