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

/// The sync streams matching the server registry — every registered table
/// except `user_profile` (which syncs through the dedicated /api/v1/profile
/// endpoint). Streams a platform doesn't have (e.g. `oura_raw`/`cursors`/
/// `raw_batch` on Android, `raw_imu_sample` on post-v41 builds) are simply
/// skipped — `PRAGMA table_info` returns no columns and the bridge no-ops.
/// Blob columns cross the wire base64-encoded (`AnyCodable` encodes `Data`,
/// pull decodes strings into BLOB-typed columns server-side/PRAGMA-tagged).
enum SyncStreams {
    static let append = [
        "hr_sample", "rr_interval", "event", "battery",
        "spo2_sample", "skin_temp_sample", "resp_sample", "gravity_sample",
        "step_sample", "sleep_state_sample", "ppg_hr_sample",
        "apple_step_hour",
        "ppg_waveform_sample", "raw_imu_sample", "v18_aux_sample",
        "ecg_waveform_sample", "raw_batch",
    ]
    static let mutable = [
        "daily_metric", "sleep_session", "workout", "journal",
        "apple_daily", "metric_series",
        "device", "paired_device", "day_ownership",
        "cursors", "lab_marker", "live_session",
        "dismissed_sleep", "dismissed_workout",
        "coach_message", "score_input_provenance",
        "lift_exercise", "lift_program", "lift_program_item",
        "lift_session", "lift_set",
        "oura_raw", "body_weight_entry",
        "food_entry", "fasting_window",
        "medication", "medication_dose",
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

// MARK: - E2E ciphertext channel (spec 010)

/// The account's key bundle — salt + phrase-wrapped DEK + KDF params, all
/// opaque to the server. Presence = "E2E enabled" (GET 404s on the at-rest
/// tier, so no separate flag exists to drift).
struct E2eBundleResponse: Decodable {
    let salt: String           // base64, 16 bytes
    let wrappedDek: String     // base64, nonce||ct||tag
    let iterations: Int
    let keyVersion: Int
    let updatedAt: Int64
}

/// One encrypted row on the wire: `k` = base64 blind key, `d` = base64
/// nonce||ciphertext||tag.
struct E2eRow {
    let k: String
    let d: String
}

struct E2eUploadResponse: Decodable {
    let table: String
    let inserted: Int
}

/// Same cursor contract as `SyncPullResponse`; rows are ciphertext envelopes
/// the client decrypts before handing to `upsertPulledRows`.
struct E2ePullResponse: Decodable {
    let table: String
    let since: Int64
    let upTo: Int64
    let rows: [E2eRow]
    let hasMore: Bool
}

extension E2eRow: Decodable {}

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
        // BYTEA columns cross the wire base64 — the server decodes to byte[]
        // and envelope-encrypts before storage.
        case let v as Data: try container.encode(v.base64EncodedString())
        case let v as [String: AnyCodable]:
            try container.encode(v.mapValues { $0 })
        default: try container.encodeNil()
        }
    }
}
