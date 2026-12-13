import AuthenticationServices
import SwiftUI

/// "Use my LinkedIn photo": the member signs in to LinkedIn, and the portal
/// (admin.the2ci.com/api/linkedin/callback, migration 0016) saves their
/// LinkedIn photo as their avatar. Only the photo is kept.
enum LinkedInPhoto {
    /// The LinkedIn app's Client ID. Public; the secret lives only in Vercel.
    static let clientID = "77eeeof5lpcz3s"
    static let redirectURI = "https://admin.the2ci.com/api/linkedin/callback"
    static let callbackScheme = "twoci"

    static var isConfigured: Bool { !clientID.isEmpty }

    static func authorizeURL(state: String) -> URL? {
        var components = URLComponents(string: "https://www.linkedin.com/oauth/v2/authorization")
        components?.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "scope", value: "openid profile")
        ]
        return components?.url
    }

    /// What the portal said, from twoci://linkedin?result=…
    static func message(for callback: URL) -> String? {
        let result = URLComponents(url: callback, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "result" }?.value
        switch result {
        case "ok", "cancelled": return nil
        case "nophoto": return "Your LinkedIn profile doesn't have a photo we can use. Add one there, or pick one from your phone."
        case "expired": return "That took a little too long. Try again."
        default: return "Your LinkedIn photo couldn't be saved. Try again, or pick one from your phone."
        }
    }
}

extension AppStore {
    func startLinkedInPhoto() async throws -> URL? {
        guard !isDemo else { return nil }
        let state = try await client.rpc("start_linkedin_photo", as: String.self)
        return LinkedInPhoto.authorizeURL(state: state)
    }
}

/// The button under the photo picker.
struct LinkedInPhotoButton: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @Binding var isWorking: Bool
    @Binding var errorMessage: String?

    var body: some View {
        if LinkedInPhoto.isConfigured {
            Button {
                Task { await run() }
            } label: {
                Label("Use my LinkedIn photo", systemImage: "person.crop.square")
                    .font(.display(.subheadline, .semibold))
            }
            .disabled(isWorking)
        }
    }

    private func run() async {
        isWorking = true
        defer { isWorking = false }
        do {
            guard let url = try await store.startLinkedInPhoto() else { return }
            let callback = try await webAuthenticationSession.authenticate(
                using: url,
                callbackURLScheme: LinkedInPhoto.callbackScheme,
                preferredBrowserSession: .shared
            )
            if let message = LinkedInPhoto.message(for: callback) {
                errorMessage = message
            } else {
                await store.refresh()
            }
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
