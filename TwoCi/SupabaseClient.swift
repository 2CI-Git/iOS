import Foundation

/// Thin client for Supabase's REST (PostgREST), RPC, and Storage APIs.
///
/// Every request gets a fresh token from `AuthManager`, and a 401 triggers one
/// refresh and retry. Writes ask for the changed rows back, so a write that
/// row-level security silently filtered out (zero rows) is reported as a
/// failure instead of looking like success.
struct SupabaseClient {
    let auth: AuthManager

    // MARK: Reads

    func select<T: Decodable>(_ type: T.Type, from table: String, query: [String: String]) async throws -> T {
        try await send(method: "GET", path: "rest/v1/\(table)", query: query, body: nil, decode: type)
    }

    // MARK: Writes

    /// Inserts one row and returns it.
    func insert<Row: Decodable>(into table: String, values: [String: JSONValue], returning columns: String = "*", as type: Row.Type) async throws -> Row {
        let rows: [Row] = try await send(
            method: "POST",
            path: "rest/v1/\(table)",
            query: ["select": columns],
            body: try JSONEncoder().encode(values),
            prefer: "return=representation",
            decode: [Row].self
        )
        guard let row = rows.first else { throw SupabaseError.notPermitted(table: table) }
        return row
    }

    /// Inserts rows, ignoring any that already exist.
    func insertIgnoringDuplicates(into table: String, rows: [[String: JSONValue]]) async throws {
        guard !rows.isEmpty else { return }
        let _: [IgnoredRow] = try await send(
            method: "POST",
            path: "rest/v1/\(table)",
            query: ["select": "created_at"],
            body: try JSONEncoder().encode(rows),
            prefer: "return=representation,resolution=ignore-duplicates",
            decode: [IgnoredRow].self
        )
    }

    /// Inserts or updates one row by its unique columns.
    func upsert(into table: String, values: [String: JSONValue], onConflict: String) async throws {
        let rows: [IgnoredRow] = try await send(
            method: "POST",
            path: "rest/v1/\(table)",
            query: ["on_conflict": onConflict, "select": "created_at"],
            body: try JSONEncoder().encode(values),
            prefer: "return=representation,resolution=merge-duplicates",
            decode: [IgnoredRow].self
        )
        if rows.isEmpty { throw SupabaseError.notPermitted(table: table) }
    }

    /// Updates rows matching `filter` (PostgREST syntax, e.g. ["id": "eq.<uuid>"]).
    /// Throws if no row was updated.
    func update(_ table: String, filter: [String: String], values: [String: JSONValue]) async throws {
        var query = filter
        query["select"] = "created_at"
        let rows: [IgnoredRow] = try await send(
            method: "PATCH",
            path: "rest/v1/\(table)",
            query: query,
            body: try JSONEncoder().encode(values),
            prefer: "return=representation",
            decode: [IgnoredRow].self
        )
        if rows.isEmpty { throw SupabaseError.notPermitted(table: table) }
    }

    /// Deletes rows matching `filter`. Throws if none was deleted, unless
    /// `allowNone` (for "make sure this is gone" deletes).
    func delete(from table: String, filter: [String: String], allowNone: Bool = false) async throws {
        var query = filter
        query["select"] = "created_at"
        let rows: [IgnoredRow] = try await send(
            method: "DELETE",
            path: "rest/v1/\(table)",
            query: query,
            body: nil,
            prefer: "return=representation",
            decode: [IgnoredRow].self
        )
        if rows.isEmpty && !allowNone { throw SupabaseError.notPermitted(table: table) }
    }

    // MARK: RPC

    func rpc<T: Decodable>(_ function: String, as type: T.Type) async throws -> T {
        try await send(method: "POST", path: "rest/v1/rpc/\(function)", query: [:], body: Data("{}".utf8), decode: type)
    }

    /// Calls a database function with named arguments, ignoring its result.
    func rpc(_ function: String, params: [String: JSONValue]) async throws {
        _ = try await sendRaw(method: "POST", path: "rest/v1/rpc/\(function)", query: [:], body: try JSONEncoder().encode(params), prefer: nil, contentType: "application/json")
    }

    func rpc(_ function: String) async throws {
        _ = try await sendRaw(method: "POST", path: "rest/v1/rpc/\(function)", query: [:], body: Data("{}".utf8), prefer: nil, contentType: "application/json")
    }

    // MARK: Storage

    /// Uploads (or replaces) a file and returns its public URL.
    func upload(bucket: String, path: String, data: Data, contentType: String) async throws -> URL {
        var headers = ["x-upsert": "true"]
        headers["cache-control"] = "3600"
        _ = try await sendRaw(
            method: "POST",
            path: "storage/v1/object/\(bucket)/\(path)",
            query: [:],
            body: data,
            prefer: nil,
            contentType: contentType,
            extraHeaders: headers
        )
        return SupabaseConfig.projectURL.appending(path: "storage/v1/object/public/\(bucket)/\(path)")
    }

    // MARK: Plumbing

    private func send<T: Decodable>(
        method: String,
        path: String,
        query: [String: String],
        body: Data?,
        prefer: String? = nil,
        decode type: T.Type
    ) async throws -> T {
        let data = try await sendRaw(method: method, path: path, query: query, body: body, prefer: prefer, contentType: "application/json")
        do {
            return try SupabaseClient.decoder.decode(T.self, from: data)
        } catch {
            print("[2CI] Could not decode \(path): \(error)")
            throw SupabaseError.unexpectedData(path: path)
        }
    }

    private func sendRaw(
        method: String,
        path: String,
        query: [String: String],
        body: Data?,
        prefer: String?,
        contentType: String,
        extraHeaders: [String: String] = [:],
        isRetry: Bool = false
    ) async throws -> Data {
        var components = URLComponents(url: SupabaseConfig.projectURL.appending(path: path), resolvingAgainstBaseURL: false)
        if !query.isEmpty {
            components?.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let url = components?.url else { throw SupabaseError.unexpectedData(path: path) }

        let token = try await auth.validAccessToken()

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.timeoutInterval = 30
        request.setValue(SupabaseConfig.publishableKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        if let prefer { request.setValue(prefer, forHTTPHeaderField: "Prefer") }
        for (key, value) in extraHeaders { request.setValue(value, forHTTPHeaderField: key) }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw SupabaseError.offline
        }

        guard let http = response as? HTTPURLResponse else { throw SupabaseError.offline }

        if http.statusCode == 401 && !isRetry {
            try await auth.refresh()
            return try await sendRaw(method: method, path: path, query: query, body: body, prefer: prefer, contentType: contentType, extraHeaders: extraHeaders, isRetry: true)
        }

        guard (200..<300).contains(http.statusCode) else {
            let detail = String(data: data, encoding: .utf8) ?? ""
            print("[2CI] \(method) \(path) failed (\(http.statusCode)): \(detail)")
            throw SupabaseError.from(status: http.statusCode, body: data, path: path)
        }

        return data
    }

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let value = try container.decode(String.self)

            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = fractional.date(from: value) { return date }

            let plain = ISO8601DateFormatter()
            if let date = plain.date(from: value) { return date }

            // Postgres `date` columns, e.g. cohort start dates.
            let dateOnly = ISO8601DateFormatter()
            dateOnly.formatOptions = [.withFullDate]
            if let date = dateOnly.date(from: value) { return date }

            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid date: \(value)")
        }
        return decoder
    }()
}

private struct IgnoredRow: Decodable {}

/// A JSON value for request bodies, so writes can mix strings, numbers,
/// booleans, and nulls without a struct per table.
enum JSONValue: Encodable, Equatable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case array([JSONValue])
    case null

    static func uuid(_ value: UUID) -> JSONValue { .string(value.uuidString.lowercased()) }
    static func optionalUUID(_ value: UUID?) -> JSONValue { value.map(uuid) ?? .null }
    static func optionalNumber(_ value: Double?) -> JSONValue { value.map(JSONValue.number) ?? .null }
    static func date(_ value: Date) -> JSONValue { .string(ISO8601DateFormatter().string(from: value)) }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .array(let values): try container.encode(values)
        case .null: try container.encodeNil()
        }
    }
}

/// Errors worded for members, because they appear on screen.
enum SupabaseError: LocalizedError {
    case offline
    case notPermitted(table: String)
    case limitReached(String)
    /// A message the database wrote for members (raised with hint '2ci').
    case refused(String)
    case unexpectedData(path: String)
    case server(status: Int)

    static func from(status: Int, body: Data, path: String) -> SupabaseError {
        let decoded = try? JSONDecoder().decode(PostgrestError.self, from: body)
        let message = decoded?.message ?? ""
        if decoded?.hint == "2ci", !message.isEmpty { return .refused(message) }
        if message.contains("at most") { return .limitReached(message) }
        if status == 401 || status == 403 || message.contains("row-level security") || message.contains("permission denied") {
            return .notPermitted(table: path)
        }
        return .server(status: status)
    }

    var errorDescription: String? {
        switch self {
        case .offline:
            "You're offline, or 2CI can't be reached. Nothing was lost; try again."
        case .notPermitted:
            "That change wasn't allowed. If it should have been, let Mark know."
        case .limitReached(let message):
            message.contains("goal")
                ? "You can pick up to \(PickLimits.goals) goals."
                : "You can pick up to \(PickLimits.challenges) challenges."
        case .refused(let message):
            message
        case .unexpectedData:
            "2CI sent back something this version of the app doesn't understand. An update may be needed."
        case .server:
            "Something went wrong on 2CI's side. Try again in a moment."
        }
    }
}

private struct PostgrestError: Decodable {
    let message: String
    let hint: String?
}
