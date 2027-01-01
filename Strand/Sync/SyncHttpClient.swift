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

    init(auth: SyncAuthManager, config: SyncConfig, session: URLSession? = nil) {
        self.auth = auth
        self.config = config
        let delegate = NoRedirectSessionDelegate()
        self.session = session ?? URLSession(
            configuration: .default,
            delegate: delegate,
            delegateQueue: nil
        )
    }

    /// Registration REQUIRES the clickwrap consents — the server rejects the
    /// call without both document versions and the age attestation
    /// (`RegisterRequest` validation). UI collects them before calling this.
    func register(
        email: String,
        password: String,
        displayName: String?,
        acceptedTermsVersion: String,
        acceptedPrivacyVersion: String,
        ageAttested: Bool
    ) async throws -> SyncAuthResponse {
        var body: [String: Any] = [
            "email": email,
            "password": password,
            "acceptedTermsVersion": acceptedTermsVersion,
            "acceptedPrivacyVersion": acceptedPrivacyVersion,
            "ageAttested": ageAttested,
        ]
        if let displayName, !displayName.isEmpty { body["displayName"] = displayName }
        let resp = try await post("/api/v1/auth/register", body: body, requireAuth: false)
        let parsed = try parseAuthResponse(resp)
        // Password-only account: no linked providers (spec §3.1). Any linked
        // providers are learned later via `account()` on the next sync pass.
        auth.providers = []
        return parsed
    }

    func login(email: String, password: String) async throws -> SyncAuthResponse {
        let body: [String: Any] = ["email": email, "password": password]
        let resp = try await post("/api/v1/auth/login", body: body, requireAuth: false)
        let parsed = try parseAuthResponse(resp)
        auth.providers = []   // password path — no provider chip until /account says otherwise
        return parsed
    }

    /// OIDC sign-in with a provider-issued ID token (Google / Apple). The server verifies
    /// the token against the provider's JWKS and creates the account on first use — the
    /// consent fields matter only on that create path (same rule as `register`).
    func oauth(
        provider: String,
        idToken: String,
        email: String?,
        acceptedTermsVersion: String,
        acceptedPrivacyVersion: String,
        ageAttested: Bool
    ) async throws -> SyncAuthResponse {
        var body: [String: Any] = [
            "provider": provider,
            "idToken": idToken,
            "acceptedTermsVersion": acceptedTermsVersion,
            "acceptedPrivacyVersion": acceptedPrivacyVersion,
            "ageAttested": ageAttested,
        ]
        if let email, !email.isEmpty { body["email"] = email }
        let resp = try await post("/api/v1/auth/oauth", body: body, requireAuth: false)
        let parsed = try parseAuthResponse(resp)
        // The provider that signed us in is known client-side — cache it so the
        // chip renders offline; `account()` refreshes the full list later.
        auth.providers = [provider]
        return parsed
    }

    /// Revokes the refresh token server-side, then clears local credentials.
    /// Best-effort: a failed call still signs out locally.
    func logout() async throws {
        if let rt = auth.refreshToken {
            let body: [String: Any] = ["refreshToken": rt]
            _ = try? await post("/api/v1/auth/logout", body: body, requireAuth: false)
        }
        auth.clear()
    }

    func forgotPassword(email: String) async throws {
        let body: [String: Any] = ["email": email]
        _ = try await post("/api/v1/auth/password/forgot", body: body, requireAuth: false)
    }

    /// 6-digit code emailed at registration/resend. 204 on success; the server
    /// burns the code after a handful of wrong tries, so surface the error.
    func verifyEmail(email: String, code: String) async throws {
        let body: [String: Any] = ["email": email, "code": code]
        _ = try await post("/api/v1/auth/email/verify", body: body, requireAuth: false)
        auth.emailVerified = true
    }

    /// Always 204 by design (no account enumeration); the server rate-caps
    /// resends per account, so the UI just reports "sent".
    func resendVerification(email: String) async throws {
        let body: [String: Any] = ["email": email]
        _ = try await post("/api/v1/auth/email/resend", body: body, requireAuth: false)
    }

    func resetPassword(resetToken: String, newPassword: String) async throws {
        let body: [String: Any] = ["resetToken": resetToken, "newPassword": newPassword]
        _ = try await post("/api/v1/auth/password/reset", body: body, requireAuth: false)
    }

    func changePassword(currentPassword: String, newPassword: String) async throws {
        let body: [String: Any] = ["currentPassword": currentPassword, "newPassword": newPassword]
        _ = try await post("/api/v1/auth/change-password", body: body, requireAuth: true)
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

    /// Newest-first pull for restore passes: `before` is an inclusive
    /// server_updated_at bound; continue with `before = upTo` (the boundary
    /// second is re-sent and deduped — a batch can stamp 5000 rows into one
    /// second, so an exclusive bound could silently drop rows).
    func pullDesc(table: String, before: Int64, limit: Int) async throws -> SyncPullResponse {
        let path = "/api/v1/sync/pull?table=\(table)&order=desc&before=\(before)&limit=\(limit)"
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

    /// `GET /api/v1/account` (spec §3.1): refreshes the cached provider list and
    /// verification flag beside the tokens.
    func account() async throws -> SyncAccountResponse {
        let resp = try await get("/api/v1/account", requireAuth: true)
        return try JSONDecoder().decode(SyncAccountResponse.self, from: resp)
    }

    /// `GET /api/v1/profile` (spec §3.2). Returns nil on 404 — the server has
    /// never stored a document, i.e. the first-device bootstrap case (§4).
    func fetchProfile() async throws -> ProfileDocument? {
        do {
            let resp = try await get("/api/v1/profile", requireAuth: true)
            return try JSONDecoder().decode(ProfileDocument.self, from: resp)
        } catch SyncError.httpError(404, _) {
            return nil
        }
    }

    /// `PUT /api/v1/profile` — pushes the client-merged document (spec §3.3);
    /// the server answers with its own merged copy.
    @discardableResult
    func putProfile(_ document: ProfileDocument) async throws -> ProfileDocument {
        let body = try JSONEncoder().encode(document)
        let resp = try await put("/api/v1/profile", body: body, requireAuth: true)
        return try JSONDecoder().decode(ProfileDocument.self, from: resp)
    }

    // == Server backup slot (spec 038) ==

    /// `GET /api/v1/backup/meta` — nil when the account has no slot (404).
    func backupMeta() async throws -> ServerBackupMeta? {
        do {
            let resp = try await get("/api/v1/backup/meta", requireAuth: true)
            return try JSONDecoder().decode(ServerBackupMeta.self, from: resp)
        } catch SyncError.httpError(404, _) {
            return nil
        }
    }

    /// `PUT /api/v1/backup` — uploads the raw .movabak bytes; the server
    /// recomputes sha256 and 422s a body that doesn't match the header.
    func putBackup(_ bytes: Data, sha256: String, deviceLabel: String?,
                   appVersion: String?) async throws -> ServerBackupMeta {
        var headers = ["X-Mova-Backup-Sha256": sha256]
        if let deviceLabel, !deviceLabel.isEmpty {
            headers["X-Mova-Device-Label"] = deviceLabel
        }
        if let appVersion, !appVersion.isEmpty {
            headers["X-Mova-App-Version"] = appVersion
        }
        let request = buildRequest("/api/v1/backup", method: "PUT", body: bytes,
                                   requireAuth: true,
                                   contentType: "application/octet-stream",
                                   extraHeaders: headers)
        let resp = try await execute(request)
        return try JSONDecoder().decode(ServerBackupMeta.self, from: resp)
    }

    /// `GET /api/v1/backup` — raw .movabak bytes, nil when no slot exists.
    func downloadBackup() async throws -> Data? {
        do {
            return try await get("/api/v1/backup", requireAuth: true)
        } catch SyncError.httpError(404, _) {
            return nil
        }
    }

    /// `DELETE /api/v1/backup` — idempotent slot removal.
    func deleteBackup() async throws {
        _ = try await delete("/api/v1/backup", requireAuth: true)
    }

    // == Share links (spec 039) ==

    /// `POST /api/v1/shares` — mint a read-only link. The returned
    /// `CreatedShare` is the only place the plaintext token exists.
    func createShare(label: String?, expiresInDays: Int?) async throws -> CreatedShare {
        var body: [String: Any] = [:]
        if let label, !label.isEmpty { body["label"] = label }
        if let expiresInDays { body["expiresInDays"] = expiresInDays }
        let resp = try await post("/api/v1/shares", body: body, requireAuth: true)
        return try JSONDecoder().decode(CreatedShare.self, from: resp)
    }

    /// `GET /api/v1/shares` — the caller's links, metadata only.
    func listShares() async throws -> [ShareLinkInfo] {
        let resp = try await get("/api/v1/shares", requireAuth: true)
        return try JSONDecoder().decode([ShareLinkInfo].self, from: resp)
    }

    /// `DELETE /api/v1/shares/{id}` — revoke; 204 on success.
    func revokeShare(id: String) async throws {
        _ = try await delete("/api/v1/shares/\(id)", requireAuth: true)
    }

    // == End-to-end encryption channel (spec 010) ==

    /// `PUT /api/v1/e2e/bundle` — opt-in / re-wrap. All fields are opaque to
    /// the server: salt + phrase-wrapped DEK + KDF params.
    func putE2eBundle(salt: Data, wrappedDek: Data, iterations: Int, keyVersion: Int) async throws {
        let body: [String: Any] = [
            "salt": salt.base64EncodedString(),
            "wrappedDek": wrappedDek.base64EncodedString(),
            "iterations": iterations,
            "keyVersion": keyVersion,
        ]
        _ = try await put("/api/v1/e2e/bundle", body: try JSONSerialization.data(withJSONObject: body),
                          requireAuth: true)
    }

    /// `GET /api/v1/e2e/bundle` — nil on the at-rest tier (404). Bundle
    /// presence is the account's E2E flag.
    func e2eBundle() async throws -> E2eBundleResponse? {
        do {
            let resp = try await get("/api/v1/e2e/bundle", requireAuth: true)
            return try JSONDecoder().decode(E2eBundleResponse.self, from: resp)
        } catch SyncError.httpError(404, _) {
            return nil
        }
    }

    /// `DELETE /api/v1/e2e/bundle` — disables E2E and drops every ciphertext
    /// row server-side. Plaintext history is untouched.
    func deleteE2eBundle() async throws {
        _ = try await delete("/api/v1/e2e/bundle", requireAuth: true)
    }

    /// `POST /api/v1/e2e/upload` — blind-key + ciphertext rows; upserts on
    /// (user, table, blind key) exactly like the plaintext mirrors.
    func uploadE2e(table: String, rows: [E2eRow]) async throws -> Int {
        let body: [String: Any] = [
            "table": table,
            "rows": rows.map { ["k": $0.k, "d": $0.d] },
        ]
        let resp = try await post("/api/v1/e2e/upload",
                                  body: try JSONSerialization.data(withJSONObject: body),
                                  requireAuth: true)
        return try JSONDecoder().decode(E2eUploadResponse.self, from: resp).inserted
    }

    /// `GET /api/v1/e2e/pull` — identical paging contract to `/sync/pull`.
    func pullE2e(table: String, since: Int64, limit: Int = 1000) async throws -> E2ePullResponse {
        let resp = try await get("/api/v1/e2e/pull?table=\(table)&since=\(since)&limit=\(limit)",
                                 requireAuth: true)
        return try JSONDecoder().decode(E2ePullResponse.self, from: resp)
    }

    /// `order=desc&before=` — newest-first pages for restore hot windows.
    func pullDescE2e(table: String, before: Int64, limit: Int) async throws -> E2ePullResponse {
        let resp = try await get("/api/v1/e2e/pull?table=\(table)&before=\(before)&limit=\(limit)&order=desc",
                                 requireAuth: true)
        return try JSONDecoder().decode(E2ePullResponse.self, from: resp)
    }

    /// `GET /api/v1/e2e/status` — per-table ciphertext counts + stamps; same
    /// shape as `/sync/status` so the status surface covers both channels.
    func e2eStatus() async throws -> SyncStatusResponse {
        let resp = try await get("/api/v1/e2e/status", requireAuth: true)
        return try JSONDecoder().decode(SyncStatusResponse.self, from: resp)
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

    private func put(_ path: String, body: Data, requireAuth: Bool) async throws -> Data {
        let request = buildRequest(path, method: "PUT", body: body, requireAuth: requireAuth)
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

    private func buildRequest(_ path: String, method: String, body: Data?, requireAuth: Bool,
                              contentType: String? = nil,
                              extraHeaders: [String: String] = [:]) -> URLRequest {
        // `path` may embed a query string (e.g. /sync/pull?table=…); joining it
        // through appendingPathComponent would percent-encode the `?` and
        // `&` into the path, so concatenate on the raw string instead.
        let base = config.serverURL.absoluteString.hasSuffix("/")
            ? String(config.serverURL.absoluteString.dropLast())
            : config.serverURL.absoluteString
        var request = URLRequest(url: URL(string: base + path)!)
        request.httpMethod = method
        request.setValue(config.protocolVersion, forHTTPHeaderField: SyncProtocol.versionHeader)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if requireAuth, let token = auth.accessToken {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        for (name, value) in extraHeaders {
            request.setValue(value, forHTTPHeaderField: name)
        }
        if let body = body {
            request.setValue(contentType ?? "application/json; charset=utf-8",
                             forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        return request
    }

    private func buildRequest(_ path: String, method: String, body: [String: Any], requireAuth: Bool) throws -> URLRequest {
        let data = try JSONSerialization.data(withJSONObject: body)
        return buildRequest(path, method: method, body: data, requireAuth: requireAuth)
    }

    // == Pacing + retry ==
    //
    // Sync is a background job — it must never burst. Requests to the sync
    // endpoints are spaced so a long backlog drain stays under the server's
    // per-minute buckets on even a strict deploy (60 uploads/min, 30 pulls/min),
    // and a 429 / 5xx / dropped connection waits and retries in-place instead
    // of failing the table. What still fails stays dirty and the next pass
    // picks it up — the 30-minute cadence IS the slow retry.

    /// Attempts per request (initial + retries) before surfacing an error.
    private static let maxAttempts = 3

    /// Last send time per endpoint class — the actor serializes all calls, so
    /// a shared timestamp is enough to enforce the inter-request gap.
    private var lastFiredAt: [String: Date] = [:]

    private static func paceKey(for request: URLRequest) -> String {
        let path = request.url?.path ?? ""
        if path.contains("/sync/pull") || path.contains("/e2e/pull") { return "pull" }
        if path.contains("/sync/upload") || path.contains("/e2e/upload") { return "upload" }
        return "other"
    }

    /// Deep passes (explicit restore / external power) pull faster — the
    /// server allows ~120 pulls/min; ~0.55s pacing stays under it while still
    /// honouring 429 back-off on stricter self-hosted deploys.
    private var fastPulls = false

    /// Called by the coordinator at pass start: `deep` → fast pull pacing.
    func setFastPulls(_ on: Bool) { fastPulls = on }

    private func paceInterval(forKey key: String) -> TimeInterval {
        switch key {
        case "pull": return fastPulls ? 0.55 : 2.05    // ~109/min deep / ~29/min sustained
        case "upload": return 1.05  // ~57/min sustained
        default: return 0.25
        }
    }

    /// Wait time before a retry. Honors `Retry-After` when the server sends
    /// one; otherwise a modest ramp — the rate bucket refills continuously,
    /// so a short wait usually clears a 429.
    private static func retryDelay(statusCode: Int?, attempt: Int, response: HTTPURLResponse?) -> TimeInterval {
        if let raw = response?.value(forHTTPHeaderField: "Retry-After"), let secs = TimeInterval(raw) {
            return secs
        }
        switch statusCode {
        case 429: return attempt == 1 ? 10 : 30
        default: return attempt == 1 ? 4 : 12 // network drop / 5xx
        }
    }

    private func pace(_ request: URLRequest) async throws {
        let key = Self.paceKey(for: request)
        if let last = lastFiredAt[key] {
            let wait = paceInterval(forKey: key) - Date().timeIntervalSince(last)
            if wait > 0 {
                try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            }
        }
        lastFiredAt[key] = Date()
    }

    private func execute(_ request: URLRequest) async throws -> Data {
        for attempt in 1...Self.maxAttempts {
            try await pace(request)
            let response: (Data, URLResponse)
            do {
                response = try await session.data(for: request)
            } catch {
                // Transient network failure — back off and retry in-place.
                if attempt < Self.maxAttempts {
                    try await Task.sleep(nanoseconds: UInt64(Self.retryDelay(statusCode: nil, attempt: attempt, response: nil) * 1_000_000_000))
                    continue
                }
                throw error
            }
            guard let http = response.1 as? HTTPURLResponse else { throw SyncError.invalidResponse }

            // 401 → single refresh, then retry once. A second 401 clears tokens.
            if http.statusCode == 401, request.value(forHTTPHeaderField: "Authorization") != nil {
                let refreshed: SyncAuthResponse
                do {
                    refreshed = try await refresh()
                } catch let syncError as SyncError {
                    // Only a DEFINITIVE rejection clears the session: the server
                    // answered 401 (or a known auth failure surfaced). A transport
                    // drop, a 5xx, or a 429 is transient — clearing credentials on
                    // it signs the user out for a server wobble, which is how a
                    // backgrounded TestFlight pass killed mid-rotation (or a
                    // redeployed backend) silently logs the account out.
                    switch syncError {
                    case .authFailed, .noRefreshToken:
                        auth.clear()
                        throw SyncError.authFailed
                    case .httpError(let status, _) where status == 401:
                        auth.clear()
                        throw SyncError.authFailed
                    default:
                        throw syncError
                    }
                }
                var retry = request
                retry.setValue("Bearer \(refreshed.accessToken)", forHTTPHeaderField: "Authorization")
                let retried = try await session.data(for: retry)
                guard let http2 = retried.1 as? HTTPURLResponse else { throw SyncError.invalidResponse }
                if http2.statusCode == 401 {
                    auth.clear()
                    throw SyncError.authFailed
                }
                guard (200...299).contains(http2.statusCode) else {
                    throw SyncError.httpError(http2.statusCode, Self.errorMessage(from: retried.0))
                }
                return retried.0
            }

            // Rate-limited or server-erroring → wait and retry in-place.
            if http.statusCode == 429 || http.statusCode >= 500 {
                if attempt < Self.maxAttempts {
                    try await Task.sleep(nanoseconds: UInt64(Self.retryDelay(statusCode: http.statusCode, attempt: attempt, response: http) * 1_000_000_000))
                    continue
                }
                throw SyncError.httpError(http.statusCode, Self.errorMessage(from: response.0))
            }

            guard (200...299).contains(http.statusCode) else {
                throw SyncError.httpError(http.statusCode, Self.errorMessage(from: response.0))
            }
            return response.0
        }
        throw SyncError.invalidResponse // unreachable — loop always returns or throws
    }

    /// Extracts the server's `{"error": "..."}` / `{"message": "..."}` body so
    /// callers can show the real reason ("Email already registered") instead
    /// of a bare status code.
    private static func errorMessage(from data: Data) -> String? {
        guard let body = try? JSONDecoder().decode(SyncErrorBody.self, from: data) else { return nil }
        return body.error ?? body.message
    }

    private func parseAuthResponse(_ data: Data) throws -> SyncAuthResponse {
        let parsed = try JSONDecoder().decode(SyncAuthResponse.self, from: data)
        auth.accessToken = parsed.accessToken
        auth.refreshToken = parsed.refreshToken
        auth.emailVerified = parsed.emailVerified ?? false
        // `isConfigured` needs a resolvable URL beside the tokens; builds without a
        // baked `MovaDefaultSyncServerURL` have no other source, so persist the
        // endpoint that produced these tokens ("saved for real on sign-in").
        auth.serverURL = config.serverURL.absoluteString
        if let email = parsed.email { auth.userEmail = email }
        if let userId = parsed.userId { auth.userId = userId }
        if let displayName = parsed.displayName { auth.displayName = displayName }
        return parsed
    }

    private func encodeUploadRequest(_ request: SyncUploadRequest) throws -> Data {
        // JSONSerialization on the raw Any? values is fatal: it cannot encode `Data`
        // (blob columns — waveform/raw/aux tables) and aborts with an Obj-C exception,
        // crashing the app mid-sync (the 2026-12-30 SIGABRT loop). `AnyCodable` already
        // knows the wire encoding — Data → base64, nil → null — so encode the request.
        try JSONEncoder().encode(request)
    }
}

enum SyncError: Error, LocalizedError {
    case noRefreshToken
    case authFailed
    case invalidResponse
    /// Status code plus the server's decoded `error`/`message` body, when present.
    case httpError(Int, String?)

    var errorDescription: String? {
        switch self {
        case .noRefreshToken: "Session expired — please sign in again."
        case .authFailed: "Your session was rejected — please sign in again."
        case .invalidResponse: "The server returned an unreadable response."
        case let .httpError(code, message):
            message ?? "Server error \(code)."
        }
    }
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
