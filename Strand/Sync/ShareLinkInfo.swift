import Foundation

/// `POST /api/v1/shares` response (spec 039): the ONLY payload that ever
/// carries the plaintext token. `url` is the `shared.html#t=…` form — the
/// fragment keeps the token out of server access logs and Referer headers.
struct CreatedShare: Codable, Equatable {
    let id: String
    let token: String
    let url: String
}

/// `GET /api/v1/shares` row — owner-facing link metadata. The token is never
/// present: the server stores only its sha256 and returns it once, at create.
/// Timestamps are epoch milliseconds, the sync highwater convention.
struct ShareLinkInfo: Codable, Equatable {
    let id: String
    let label: String?
    let createdAt: Int64?
    let expiresAt: Int64?
    let revokedAt: Int64?
    let lastAccessedAt: Int64?

    var isLive: Bool { revokedAt == nil }
}
