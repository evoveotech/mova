import Foundation

/// `GET /api/v1/backup/meta` payload (spec 038): metadata for the account's
/// single server-side .movabak slot. `uploadedAt` is epoch milliseconds — the
/// same convention the sync highwater marks use; the Kotlin twin decodes the
/// identical field names and casing.
struct ServerBackupMeta: Codable, Equatable {
    let bytes: Int64
    let sha256: String
    let uploadedAt: Int64
    let deviceLabel: String?
    let appVersion: String?
}
