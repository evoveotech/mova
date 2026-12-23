import Foundation

// MARK: - Sync configuration and protocol constants

/// Configuration for the opt-in hosted sync client. The server URL and auth
/// tokens are stored in `SyncAuthManager` (Keychain). Sync is strictly opt-in:
/// if no server URL or tokens are configured, the sync client is dormant and
/// never interferes with the BLE strap path or local features (local-first,
/// per `docs/SCOPE.md` and `docs/SYNC_PROTOCOL.md`).
struct SyncConfig {
    let serverURL: URL
    let protocolVersion: String = "1.0"
    let maxBatchSize: Int = 5_000
    let defaultPageSize: Int = 1_000
    let timeoutInterval: TimeInterval = 15
}

enum SyncProtocol {
    static let versionHeader = "MOVA-Sync-Version"
    static let version = "1.0"
    static let maxBatchSize = 5_000
    static let maxPageSize = 5_000
    static let defaultPageSize = 1_000
}

/// The sync streams matching the server registry — the original 12 v1 tables
/// plus the Apple-Health-shaped tables the generic bridge can mirror
/// (`apple_daily`, `apple_step_hour`, `metric_series`), which also carry rows
/// written server-side by companion collectors (e.g. the Galaxy Watch bridge).
/// The bridge skips any table absent from the local schema.
enum SyncStreams {
    static let append = [
        "hr_sample", "rr_interval", "event", "battery",
        "spo2_sample", "skin_temp_sample", "resp_sample", "gravity_sample",
        "apple_step_hour",
    ]
    static let mutable = [
        "daily_metric", "sleep_session", "workout", "journal",
        "apple_daily", "metric_series",
    ]
    static let all = append + mutable
}

// MARK: - Wire DTOs

struct SyncAuthResponse: Codable {
    let accessToken: String
    let refreshToken: String
    /// Server echo of the account identity (present on register/login/oauth).
    let userId: String?
    let email: String?
    let displayName: String?
    /// Mailbox-control flag — false for password accounts until the emailed
    /// code/link is confirmed. Absent on pre-verification servers → nil.
    let emailVerified: Bool?
}

/// `GET /api/v1/account` (spec §3.1) — the account-level facts the provider chip
/// and the verify card refresh from on sign-in and each pull cycle. `providers`
/// lists linked `oauth_connection` rows; `hasPassword` is true when the account
/// also carries a password credential (a password-only account returns `[]`).
struct SyncAccountResponse: Decodable {
    let email: String?
    let displayName: String?
    let emailVerified: Bool?
    let providers: [String]?
    let hasPassword: Bool?
}

/// The `{"error": "..."}` (and validation `{"message": ...}`) body the server
/// returns on non-2xx responses — surfaced to the UI so auth failures read
/// like explanations, not HTTP codes.
struct SyncErrorBody: Decodable {
    let error: String?
    let message: String?
}

struct SyncUploadRequest: Encodable {
    let table: String
    let rows: [[String: AnyCodable]]
}

struct SyncUploadResponse: Decodable {
    let table: String
    let inserted: Int
}

struct SyncPullResponse: Decodable {
    let table: String
    let since: Int64
    let upTo: Int64
    let rows: [[String: AnyCodable]]
    let hasMore: Bool
}

struct SyncTableStatus: Decodable {
    let table: String
    let lastUpdatedAt: Int64
    let count: Int64
}

struct SyncStatusResponse: Decodable {
    let tables: [SyncTableStatus]
}

/// Type-erased Codable wrapper for heterogeneous JSON row values.
struct AnyCodable: Codable {
    let value: Any?

    init(_ value: Any?) { self.value = value }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self.value = nil }
        else if let v = try? container.decode(String.self) { self.value = v }
        else if let v = try? container.decode(Int64.self) { self.value = v }
        else if let v = try? container.decode(Double.self) { self.value = v }
        else if let v = try? container.decode(Bool.self) { self.value = v }
        else { self.value = nil }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch value {
        case nil: try container.encodeNil()
        case let v as String: try container.encode(v)
        case let v as Bool: try container.encode(v)
        case let v as Int64: try container.encode(v)
        case let v as Int: try container.encode(v)
        case let v as Double: try container.encode(v)
        case let v as [String: AnyCodable]:
            try container.encode(v.mapValues { $0 })
        default: try container.encodeNil()
        }
    }
}
