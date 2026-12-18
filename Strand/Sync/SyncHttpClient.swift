import Foundation

/// URLSession transport for the hosted sync API. Handles auth headers, the
/// `MOVA-Sync-Version` header, and 401 → refresh-token rotation. No redirects
/// are followed (security: never follow a server redirect for health data).
///
/// A 401 response triggers a single refresh attempt via `SyncAuthManager`; a
/// second 401 forces re-authentication (tokens cleared, sync goes dormant).
///
/// SCAFFOLDED — not compiled in this environment (no Swift toolchain on
/// Windows). Must be compiled on macOS with Xcode to verify.
actor SyncHttpClient {
    private var auth: SyncAuthManager
    private let config: SyncConfig
    private let session: URLSession

    init(auth: SyncAuthManager, config: SyncConfig) {
        self.auth = auth
        self.config = config
        let delegate = NoRedirectSessionDelegate()
        self.session = URLSession(
            configuration: .default,
            delegate: delegate,
            delegateQueue: nil
        )
    }

    func register(email: String, password: String) async throws -> SyncAuthResponse {
        let body: [String: Any] = ["email": email, "password": password]
        let resp = try await post("/api/v1/auth/register", body: body, requireAuth: false)
        return try parseAuthResponse(resp)
    }

    func login(email: String, password: String) async throws -> SyncAuthResponse {
        let body: [String: Any] = ["email": email, "password": password]
        let resp = try await post("/api/v1/auth/login", body: body, requireAuth: false)
        return try parseAuthResponse(resp)
    }

    func refresh() async throws -> SyncAuthResponse {
        guard let rt = auth.refreshToken else { throw SyncError.noRefreshToken }
        let body: [String: Any] = ["refreshToken": rt]
        let resp = try await post("/api/v1/auth/refresh", body: body, requireAuth: false)
        let parsed = try parseAuthResponse(resp)
        auth.accessToken = parsed.accessToken
        auth.refreshToken = parsed.refreshToken
        return parsed
    }

    func upload(_ request: SyncUploadRequest) async throws -> SyncUploadResponse {
        let body = try encodeUploadRequest(request)
        let resp = try await post("/api/v1/sync/upload", body: body, requireAuth: true)
        return try JSONDecoder().decode(SyncUploadResponse.self, from: resp)
    }

    func pull(table: String, since: Int64, limit: Int = 1000) async throws -> SyncPullResponse {
        let path = "/api/v1/sync/pull?table=\(table)&since=\(since)&limit=\(limit)"
        let resp = try await get(path, requireAuth: true)
        return try JSONDecoder().decode(SyncPullResponse.self, from: resp)
    }

    func status() async throws -> SyncStatusResponse {
        let resp = try await get("/api/v1/sync/status", requireAuth: true)
        return try JSONDecoder().decode(SyncStatusResponse.self, from: resp)
    }

    func deleteAccount() async throws {
        _ = try await delete("/api/v1/account", requireAuth: true)
        auth.clear()
    }

    // == Internal HTTP helpers ==

    private func post(_ path: String, body: [String: Any], requireAuth: Bool) async throws -> Data {
        let request = try buildRequest(path, method: "POST", body: body, requireAuth: requireAuth)
        return try await execute(request)
    }

    private func post(_ path: String, body: Data, requireAuth: Bool) async throws -> Data {
        let request = buildRequest(path, method: "POST", body: body, requireAuth: requireAuth)
        return try await execute(request)
    }

    private func get(_ path: String, requireAuth: Bool) async throws -> Data {
        let request = buildRequest(path, method: "GET", body: nil, requireAuth: requireAuth)
        return try await execute(request)
    }

    private func delete(_ path: String, requireAuth: Bool) async throws -> Data {
        let request = buildRequest(path, method: "DELETE", body: nil, requireAuth: requireAuth)
        return try await execute(request)
    }

    private func buildRequest(_ path: String, method: String, body: Data?, requireAuth: Bool) -> URLRequest {
        var request = URLRequest(url: config.serverURL.appendingPathComponent(path))
        request.httpMethod = method
        request.setValue(config.protocolVersion, forHTTPHeaderField: SyncProtocol.versionHeader)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if requireAuth, let token = auth.accessToken {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body = body {
            request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        return request
    }

    private func buildRequest(_ path: String, method: String, body: [String: Any], requireAuth: Bool) throws -> URLRequest {
        let data = try JSONSerialization.data(withJSONObject: body)
        return buildRequest(path, method: method, body: data, requireAuth: requireAuth)
    }

    private func execute(_ request: URLRequest) async throws -> Data {
        var response = try await session.data(for: request)
        guard let http = response.1 as? HTTPURLResponse else { throw SyncError.invalidResponse }

        // 401 → single refresh, then retry once. A second 401 clears tokens.
        if http.statusCode == 401, request.value(forHTTPHeaderField: "Authorization") != nil {
            let refreshed = try? await refresh()
            guard let refreshed = refreshed else {
                auth.clear()
                throw SyncError.authFailed
            }
            var retry = request
            retry.setValue("Bearer \(refreshed.accessToken)", forHTTPHeaderField: "Authorization")
            response = try await session.data(for: retry)
            guard let http2 = response.1 as? HTTPURLResponse else { throw SyncError.invalidResponse }
            if http2.statusCode == 401 {
                auth.clear()
                throw SyncError.authFailed
            }
            guard (200...299).contains(http2.statusCode) else { throw SyncError.httpError(http2.statusCode) }
            return response.0
        }

        guard (200...299).contains(http.statusCode) else { throw SyncError.httpError(http.statusCode) }
        return response.0
    }

    private func parseAuthResponse(_ data: Data) throws -> SyncAuthResponse {
        let parsed = try JSONDecoder().decode(SyncAuthResponse.self, from: data)
        auth.accessToken = parsed.accessToken
        auth.refreshToken = parsed.refreshToken
        return parsed
    }

    private func encodeUploadRequest(_ request: SyncUploadRequest) throws -> Data {
        let dict: [String: Any] = [
            "table": request.table,
            "rows": request.rows.map { row in row.mapValues { $0.value } },
        ]
        return try JSONSerialization.data(withJSONObject: dict)
    }
}

enum SyncError: Error {
    case noRefreshToken
    case authFailed
    case invalidResponse
    case httpError(Int)
}

/// URLSessionDelegate that disables redirect following (security: never
/// follow a server redirect for health data).
private final class NoRedirectSessionDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil) // cancel the redirect
    }
}
