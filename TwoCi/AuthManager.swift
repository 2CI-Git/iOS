import Foundation
import Security

struct SupabaseAuthSession: Codable, Equatable {
    let accessToken: String
    let refreshToken: String?
    let expiresAt: Date?
}

enum AuthState: Equatable {
    case checking
    case signedOut
    case signedIn
}

/// Signs members in by magic link, keeps the session in the Keychain, and
/// refreshes it before it expires so members are not bounced to the sign-in
/// screen every hour.
@MainActor
final class AuthManager: ObservableObject {
    /// The app's one session. Notification buttons use it too, so two copies
    /// never refresh the same token (Supabase rotates refresh tokens, and the
    /// loser of that race would be signed out).
    static let shared = AuthManager()

    @Published private(set) var state: AuthState = .checking
    @Published var statusMessage: String?
    @Published var errorMessage: String?
    @Published var isWorking = false
    @Published private(set) var isDemo = false

    private let callbackURL = "twoci://auth-callback"
    private let keychain = KeychainStore(service: "com.twoci.ios.session", account: "supabase")
    private var session: SupabaseAuthSession?
    private var refreshTask: Task<SupabaseAuthSession, Error>?

    /// The current token, possibly expired. Use `validAccessToken()` for requests.
    var accessToken: String? { session?.accessToken }

    var userID: UUID? {
        guard let claims = session.flatMap({ JWTClaims(token: $0.accessToken) }) else { return nil }
        return UUID(uuidString: claims.sub)
    }

    init() {
        restoreSession()
        #if DEBUG
        if let screen = ScreenshotMode.screen {
            if screen == "signin" {
                session = nil
                state = .signedOut
            } else {
                continueInDemoMode()
            }
        }
        #endif
    }

    // MARK: - Sign in

    func sendMagicLink(to email: String) async {
        let normalizedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        guard normalizedEmail.contains("@"), normalizedEmail.contains(".") else {
            errorMessage = "Enter a valid email address."
            return
        }

        isWorking = true
        errorMessage = nil
        statusMessage = nil

        do {
            try await SupabaseAuthClient().sendMagicLink(email: normalizedEmail, redirectTo: callbackURL)
            statusMessage = "Check \(normalizedEmail) for your 2CI sign-in link."
        } catch {
            errorMessage = error.localizedDescription
        }

        isWorking = false
    }

    /// Password sign-in, for the App Review account only.
    func signInForReview(email: String, password: String) async {
        let normalizedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard normalizedEmail == SupabaseConfig.reviewEmail, !password.isEmpty else {
            errorMessage = "Enter the password from the review notes."
            return
        }

        isWorking = true
        errorMessage = nil
        statusMessage = nil

        do {
            let newSession = try await SupabaseAuthClient().signIn(email: normalizedEmail, password: password)
            saveSession(newSession)
            isDemo = false
            state = .signedIn
        } catch AuthClientError.requestFailed(let statusCode) where statusCode == 400 {
            errorMessage = "That password didn't work."
        } catch {
            errorMessage = error.localizedDescription
        }

        isWorking = false
    }

    func handleAuthCallback(_ url: URL) {
        guard url.scheme == "twoci" else { return }

        let values = authValues(from: url)

        guard let accessToken = values["access_token"] else {
            errorMessage = values["error_description"]?.replacingOccurrences(of: "+", with: " ")
                ?? values["error"]
                ?? "That sign-in link didn't work. Request a new one below."
            state = .signedOut
            return
        }

        let expiresAt: Date?
        if let expiresAtValue = values["expires_at"], let seconds = TimeInterval(expiresAtValue) {
            expiresAt = Date(timeIntervalSince1970: seconds)
        } else if let expiresInValue = values["expires_in"], let expiresIn = TimeInterval(expiresInValue) {
            expiresAt = Date().addingTimeInterval(expiresIn)
        } else {
            expiresAt = nil
        }

        saveSession(SupabaseAuthSession(
            accessToken: accessToken,
            refreshToken: values["refresh_token"],
            expiresAt: expiresAt
        ))
        statusMessage = nil
        errorMessage = nil
        isDemo = false
        state = .signedIn
    }

    func signOut() {
        refreshTask?.cancel()
        refreshTask = nil
        keychain.delete()
        session = nil
        statusMessage = nil
        isDemo = false
        state = .signedOut
    }

    /// Signs out and explains why, for an expired or revoked session.
    func signOut(reason: String) {
        signOut()
        errorMessage = reason
    }

    #if DEBUG
    func continueInDemoMode() {
        statusMessage = nil
        errorMessage = nil
        isDemo = true
        state = .signedIn
    }
    #endif

    // MARK: - Tokens

    /// A token that is valid for at least the next minute, refreshing first if
    /// needed. Throws `AuthError.sessionExpired` when the member must sign in
    /// again.
    func validAccessToken() async throws -> String {
        guard let session else { throw AuthError.sessionExpired }

        if let expiresAt = session.expiresAt, expiresAt.timeIntervalSinceNow < 60 {
            return try await refresh().accessToken
        }
        return session.accessToken
    }

    /// Refreshes the session. Concurrent callers share one network request,
    /// because Supabase rotates refresh tokens and a second use of the old one
    /// would fail.
    @discardableResult
    func refresh() async throws -> SupabaseAuthSession {
        if let refreshTask {
            return try await refreshTask.value
        }

        guard let refreshToken = session?.refreshToken else {
            signOut(reason: "Your session ended. Sign in again with your email.")
            throw AuthError.sessionExpired
        }

        let task = Task { try await SupabaseAuthClient().refresh(refreshToken: refreshToken) }
        refreshTask = task
        defer { refreshTask = nil }

        do {
            let newSession = try await task.value
            saveSession(newSession)
            return newSession
        } catch AuthClientError.requestFailed(let statusCode) where (400..<500).contains(statusCode) {
            // The refresh token was revoked or already used: a real sign-out.
            signOut(reason: "Your session ended. Sign in again with your email.")
            throw AuthError.sessionExpired
        }
        // Network errors fall through and are thrown as-is; the session is kept
        // so the member is not signed out by a bad connection.
    }

    // MARK: - Storage

    private func restoreSession() {
        // One-time move from UserDefaults, where earlier builds kept the session.
        let legacyKey = "supabaseAuthSession"
        if let legacy = UserDefaults.standard.data(forKey: legacyKey) {
            keychain.save(legacy)
            UserDefaults.standard.removeObject(forKey: legacyKey)
        }

        guard
            let data = keychain.load(),
            let restoredSession = try? JSONDecoder().decode(SupabaseAuthSession.self, from: data)
        else {
            state = .signedOut
            return
        }

        // An expired access token is fine: the refresh token renews it on the
        // first request. Only a missing refresh token means signing in again.
        if let expiresAt = restoredSession.expiresAt, expiresAt <= Date(), restoredSession.refreshToken == nil {
            signOut()
            return
        }

        session = restoredSession
        state = .signedIn
    }

    private func saveSession(_ newSession: SupabaseAuthSession) {
        session = newSession
        if let data = try? JSONEncoder().encode(newSession) {
            keychain.save(data)
        }
    }

    private func authValues(from url: URL) -> [String: String] {
        var values: [String: String] = [:]

        if let components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            components.queryItems?.forEach { values[$0.name] = $0.value }
        }

        if let fragment = url.fragment {
            URLComponents(string: "twoci://auth-callback?\(fragment)")?.queryItems?.forEach {
                values[$0.name] = $0.value
            }
        }

        return values
    }
}

enum AuthError: LocalizedError {
    case sessionExpired

    var errorDescription: String? {
        "Your session ended. Sign in again with your email."
    }
}

// MARK: - Auth API

private struct SupabaseAuthClient {
    func sendMagicLink(email: String, redirectTo: String) async throws {
        var components = URLComponents(url: SupabaseConfig.projectURL.appending(path: "auth/v1/otp"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "redirect_to", value: redirectTo)]

        var request = URLRequest(url: components.url!)
        request.httpMethod = "POST"
        request.allHTTPHeaderFields = SupabaseConfig.defaultHeaders
        request.httpBody = try JSONEncoder().encode(
            MagicLinkRequest(
                email: email,
                createUser: false,
                options: MagicLinkOptions(emailRedirectTo: redirectTo)
            )
        )

        let (_, response) = try await URLSession.shared.data(for: request)
        try check(response)
    }

    func signIn(email: String, password: String) async throws -> SupabaseAuthSession {
        try await token(grantType: "password", body: ["email": email, "password": password])
    }

    func refresh(refreshToken: String) async throws -> SupabaseAuthSession {
        try await token(grantType: "refresh_token", body: ["refresh_token": refreshToken])
    }

    private func token(grantType: String, body: [String: String]) async throws -> SupabaseAuthSession {
        var components = URLComponents(url: SupabaseConfig.projectURL.appending(path: "auth/v1/token"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "grant_type", value: grantType)]

        var request = URLRequest(url: components.url!)
        request.httpMethod = "POST"
        request.allHTTPHeaderFields = SupabaseConfig.defaultHeaders
        request.httpBody = try JSONEncoder().encode(body)

        let (data, response) = try await URLSession.shared.data(for: request)
        try check(response)

        let decoded = try JSONDecoder().decode(TokenResponse.self, from: data)
        let expiresAt: Date? = decoded.expiresAt.map { Date(timeIntervalSince1970: $0) }
            ?? decoded.expiresIn.map { Date().addingTimeInterval($0) }

        return SupabaseAuthSession(
            accessToken: decoded.accessToken,
            refreshToken: decoded.refreshToken,
            expiresAt: expiresAt
        )
    }

    private func check(_ response: URLResponse) throws {
        guard let httpResponse = response as? HTTPURLResponse else {
            throw AuthClientError.invalidResponse
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            throw AuthClientError.requestFailed(statusCode: httpResponse.statusCode)
        }
    }
}

private struct TokenResponse: Decodable {
    let accessToken: String
    let refreshToken: String?
    let expiresIn: TimeInterval?
    let expiresAt: TimeInterval?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
        case expiresAt = "expires_at"
    }
}

private struct MagicLinkRequest: Encodable {
    let email: String
    let createUser: Bool
    let options: MagicLinkOptions

    enum CodingKeys: String, CodingKey {
        case email
        case createUser = "create_user"
        case options
    }
}

private struct MagicLinkOptions: Encodable {
    let emailRedirectTo: String

    enum CodingKeys: String, CodingKey {
        case emailRedirectTo = "email_redirect_to"
    }
}

private enum AuthClientError: LocalizedError {
    case invalidResponse
    case requestFailed(statusCode: Int)

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            "Couldn't reach 2CI. Check your connection and try again."
        case .requestFailed(let statusCode) where statusCode == 422 || statusCode == 400:
            "That email isn't on the 2CI invite list. Use the address your invite went to."
        case .requestFailed(let statusCode) where statusCode == 429:
            "Too many sign-in links requested. Wait a minute and try again."
        case .requestFailed:
            "Couldn't send the sign-in link. Try again in a moment."
        }
    }
}

private struct JWTClaims: Decodable {
    let sub: String

    init?(token: String) {
        guard
            let payload = token.split(separator: ".").dropFirst().first,
            let data = Data(base64URLEncoded: String(payload)),
            let claims = try? JSONDecoder().decode(JWTClaims.self, from: data)
        else { return nil }
        self = claims
    }
}

private extension Data {
    init?(base64URLEncoded value: String) {
        var base64 = value
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")

        let padding = base64.count % 4
        if padding > 0 {
            base64.append(String(repeating: "=", count: 4 - padding))
        }

        self.init(base64Encoded: base64)
    }
}

// MARK: - Keychain

/// A single Keychain item. Readable after first unlock, so a background push
/// handler can use the session; never synced to iCloud or other devices.
struct KeychainStore {
    let service: String
    let account: String

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    func save(_ data: Data) {
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]

        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var addQuery = query
            addQuery.merge(attributes) { $1 }
            SecItemAdd(addQuery as CFDictionary, nil)
        }
    }

    func load() -> Data? {
        var loadQuery = query
        loadQuery[kSecReturnData as String] = true
        loadQuery[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        guard SecItemCopyMatching(loadQuery as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    func delete() {
        SecItemDelete(query as CFDictionary)
    }
}
