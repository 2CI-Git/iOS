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

/// Signs members in with an emailed code or link, keeps the session in the Keychain, and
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
    /// Set once a code is on its way: the sign-in screen switches to code entry.
    @Published private(set) var codeEmail: String?
    /// When the member may ask for another email. Supabase allows one every 60 seconds.
    @Published private(set) var resendAvailableAt: Date?

    /// The length of Supabase's email code (Auth > Providers > Email > Email OTP Length).
    static let codeLength = 6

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
            if screen == "signin" || screen == "signin-code" {
                session = nil
                state = .signedOut
                if screen == "signin-code" {
                    codeEmail = "alex@company.com"
                    resendAvailableAt = Date().addingTimeInterval(42)
                }
            } else {
                continueInDemoMode()
            }
        }
        #endif
    }

    // MARK: - Sign in

    /// Emails a sign-in code and link (the Magic Link template carries both),
    /// then moves the screen to code entry.
    func sendSignInEmail(to email: String) async {
        let normalizedEmail = Self.normalize(email)

        guard Self.looksLikeEmail(normalizedEmail) else {
            errorMessage = "Enter a valid email address."
            return
        }

        isWorking = true
        errorMessage = nil
        statusMessage = nil

        do {
            try await SupabaseAuthClient().sendSignInEmail(email: normalizedEmail, redirectTo: callbackURL)
            codeEmail = normalizedEmail
            resendAvailableAt = Date().addingTimeInterval(60)
            rememberPendingCode()
        } catch AuthClientError.requestFailed(429, let detail) {
            // One already went out in the last minute, so it's in their inbox.
            // Go straight to code entry rather than calling it an error.
            codeEmail = normalizedEmail
            resendAvailableAt = Date().addingTimeInterval(TimeInterval(detail?.retryAfterSeconds ?? 60))
            rememberPendingCode()
        } catch {
            errorMessage = error.localizedDescription
        }

        isWorking = false
    }

    /// Sends a fresh code to the address already on the code screen.
    func resendCode() async {
        guard let codeEmail else { return }
        await sendSignInEmail(to: codeEmail)
        if errorMessage == nil {
            statusMessage = "New code sent. Use the newest email."
        }
    }

    /// For a member who already has a code (an invite, or an email sent from
    /// another device): go to code entry without sending another.
    func enterExistingCode(for email: String) {
        let normalizedEmail = Self.normalize(email)
        guard Self.looksLikeEmail(normalizedEmail) else {
            errorMessage = "Enter your email first, so we know whose code it is."
            return
        }
        errorMessage = nil
        statusMessage = nil
        codeEmail = normalizedEmail
        rememberPendingCode()
    }

    func useDifferentEmail() {
        codeEmail = nil
        resendAvailableAt = nil
        errorMessage = nil
        statusMessage = nil
        forgetPendingCode()
    }

    func verifyCode(_ code: String) async {
        guard let codeEmail, !isWorking else { return }
        let digits = code.filter(\.isNumber)
        guard digits.count == Self.codeLength else { return }

        isWorking = true
        errorMessage = nil
        statusMessage = nil

        do {
            let newSession = try await SupabaseAuthClient().verifyCode(email: codeEmail, code: digits)
            completeSignIn(newSession)
        } catch AuthClientError.requestFailed(429, _) {
            errorMessage = "Too many tries. Wait a minute, then try the code again."
        } catch AuthClientError.requestFailed(let status, _) where (400..<500).contains(status) {
            errorMessage = "That code didn't work. Check it against your newest 2CI email, or send a new one."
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
        } catch AuthClientError.requestFailed(400, _) {
            errorMessage = "That password didn't work."
        } catch {
            errorMessage = error.localizedDescription
        }

        isWorking = false
    }

    func handleAuthCallback(_ url: URL) {
        guard url.scheme == "twoci" else { return }

        let values = authValues(from: url)

        // The email's button goes to admin.the2ci.com/open-app, which hands
        // the app the token hash. Nothing is used up until the app verifies
        // it here, so a computer or a mail scanner opening the link first
        // leaves both the link and the code working.
        if let tokenHash = values["token_hash"], !tokenHash.isEmpty {
            let type = ["email", "magiclink", "invite"].contains(values["type"] ?? "") ? values["type"]! : "email"
            Task { await verifyLink(tokenHash: tokenHash, type: type) }
            return
        }

        guard let accessToken = values["access_token"] else {
            // Supabase sends otp_expired both for an old link and for one
            // already opened, most often on a computer.
            errorMessage = codeEmail != nil
                ? "That link was already used or has expired. Type the code from your newest 2CI email, or send a new one."
                : "That link was already used or has expired. Enter your email to get a new code."
            statusMessage = nil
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

        completeSignIn(SupabaseAuthSession(
            accessToken: accessToken,
            refreshToken: values["refresh_token"],
            expiresAt: expiresAt
        ))
    }

    private func verifyLink(tokenHash: String, type: String) async {
        guard !isWorking else { return }
        isWorking = true
        errorMessage = nil
        statusMessage = nil

        do {
            completeSignIn(try await SupabaseAuthClient().verifyLink(tokenHash: tokenHash, type: type))
        } catch AuthClientError.requestFailed(let status, _) where (400..<500).contains(status) {
            errorMessage = codeEmail != nil
                ? "That link was already used or has expired. Type the code from your newest 2CI email, or send a new one."
                : "That link was already used or has expired. Enter your email to get a new code."
            state = .signedOut
        } catch {
            errorMessage = error.localizedDescription
            state = .signedOut
        }

        isWorking = false
    }

    private func completeSignIn(_ newSession: SupabaseAuthSession) {
        saveSession(newSession)
        codeEmail = nil
        resendAvailableAt = nil
        forgetPendingCode()
        statusMessage = nil
        errorMessage = nil
        isDemo = false
        state = .signedIn
    }

    // MARK: - Pending code

    /// The code screen survives the app being closed while the member checks
    /// email. Kept for 15 minutes, longer than anyone takes to find it.
    private let pendingEmailKey = "signInPendingEmail"
    private let pendingSentAtKey = "signInPendingAt"
    private let resendAtKey = "signInResendAt"

    private func rememberPendingCode() {
        let defaults = UserDefaults.standard
        defaults.set(codeEmail, forKey: pendingEmailKey)
        defaults.set(Date(), forKey: pendingSentAtKey)
        defaults.set(resendAvailableAt, forKey: resendAtKey)
    }

    private func forgetPendingCode() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: pendingEmailKey)
        defaults.removeObject(forKey: pendingSentAtKey)
        defaults.removeObject(forKey: resendAtKey)
    }

    private func restorePendingCode() {
        let defaults = UserDefaults.standard
        guard
            let email = defaults.string(forKey: pendingEmailKey),
            let sentAt = defaults.object(forKey: pendingSentAtKey) as? Date,
            Date().timeIntervalSince(sentAt) < 15 * 60
        else {
            forgetPendingCode()
            return
        }
        codeEmail = email
        resendAvailableAt = defaults.object(forKey: resendAtKey) as? Date
    }

    private static func normalize(_ email: String) -> String {
        email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func looksLikeEmail(_ email: String) -> Bool {
        email.contains("@") && email.contains(".")
    }

    func signOut() {
        refreshTask?.cancel()
        refreshTask = nil
        keychain.delete()
        session = nil
        statusMessage = nil
        codeEmail = nil
        resendAvailableAt = nil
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
        } catch AuthClientError.requestFailed(let statusCode, _) where (400..<500).contains(statusCode) {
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
            restorePendingCode()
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
    /// POST /otp. Sends the Magic Link template, which carries both the code
    /// and the link.
    func sendSignInEmail(email: String, redirectTo: String) async throws {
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

        let (data, response) = try await URLSession.shared.data(for: request)
        try check(response, data: data)
    }

    /// POST /verify with type "email", which accepts both sign-in codes and
    /// invite codes.
    func verifyCode(email: String, code: String) async throws -> SupabaseAuthSession {
        var request = URLRequest(url: SupabaseConfig.projectURL.appending(path: "auth/v1/verify"))
        request.httpMethod = "POST"
        request.allHTTPHeaderFields = SupabaseConfig.defaultHeaders
        request.httpBody = try JSONEncoder().encode(["type": "email", "email": email, "token": code])

        let (data, response) = try await URLSession.shared.data(for: request)
        try check(response, data: data)
        return try session(from: data)
    }

    /// POST /verify with the token hash from the email's button.
    func verifyLink(tokenHash: String, type: String) async throws -> SupabaseAuthSession {
        var request = URLRequest(url: SupabaseConfig.projectURL.appending(path: "auth/v1/verify"))
        request.httpMethod = "POST"
        request.allHTTPHeaderFields = SupabaseConfig.defaultHeaders
        request.httpBody = try JSONEncoder().encode(["type": type, "token_hash": tokenHash])

        let (data, response) = try await URLSession.shared.data(for: request)
        try check(response, data: data)
        return try session(from: data)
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
        try check(response, data: data)
        return try session(from: data)
    }

    private func session(from data: Data) throws -> SupabaseAuthSession {
        let decoded = try JSONDecoder().decode(TokenResponse.self, from: data)
        let expiresAt: Date? = decoded.expiresAt.map { Date(timeIntervalSince1970: $0) }
            ?? decoded.expiresIn.map { Date().addingTimeInterval($0) }

        return SupabaseAuthSession(
            accessToken: decoded.accessToken,
            refreshToken: decoded.refreshToken,
            expiresAt: expiresAt
        )
    }

    private func check(_ response: URLResponse, data: Data) throws {
        guard let httpResponse = response as? HTTPURLResponse else {
            throw AuthClientError.invalidResponse
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            throw AuthClientError.requestFailed(
                statusCode: httpResponse.statusCode,
                detail: try? JSONDecoder().decode(AuthErrorBody.self, from: data)
            )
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

/// Supabase Auth's error body, e.g. {"error_code": "over_email_send_rate_limit",
/// "msg": "For security purposes, you can only request this after 43 seconds."}.
private struct AuthErrorBody: Decodable {
    let errorCode: String?
    let msg: String?

    enum CodingKeys: String, CodingKey {
        case errorCode = "error_code"
        case msg
    }

    /// The wait Supabase names in a rate-limit message, if it names one.
    var retryAfterSeconds: Int? {
        guard let msg, let range = msg.range(of: #"after (\d+) second"#, options: .regularExpression) else { return nil }
        return Int(msg[range].filter(\.isNumber))
    }
}

private enum AuthClientError: LocalizedError {
    case invalidResponse
    case requestFailed(statusCode: Int, detail: AuthErrorBody?)

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            "Couldn't reach 2CI. Check your connection and try again."
        case .requestFailed(let statusCode, _) where statusCode == 422 || statusCode == 400:
            // Supabase answers the same way for an address with no login and
            // for an invite that was never opened, so the copy covers both.
            "We couldn't find a 2CI login for that email. Use the address your invite went to. If you haven't opened your invite yet, start there."
        case .requestFailed(let statusCode, _) where statusCode == 429:
            "Too many emails requested. Wait a minute and try again."
        case .requestFailed:
            "Couldn't send your sign-in email. Try again in a moment."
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
