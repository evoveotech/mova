import Foundation

/// The unified-profile sync cycle (docs/proposals/unified-profile-sync.md §4):
///
///   `GET /api/v1/account`   → refresh cached providers + emailVerified (§3.1)
///   `GET /api/v1/profile`   → nil on 404 (first-device bootstrap)
///   `ProfileMerge.merge`    → per-field LWW vs the local `ProfileStore` (§3.3)
///   `ProfileStore.apply`    → write the winning fields locally
///   `PUT /api/v1/profile`   → push the merged document
///
/// Trigger points, per spec: on sign-in completion and piggybacked on each
/// `HostedSyncStore.syncNow` pull cycle (multi-device churn). A local edit only
/// stamps its `fieldTimestamps` entry — the next pass pushes it; there is no
/// dedicated timer.
///
/// Best-effort by construction: every failure is swallowed. The profile lane must
/// never fail, delay, or gate the row-sync pass it rides on — the local store
/// stays authoritative (local-first; the #1314 precedent).
@MainActor
final class HostedProfileSync {
    static let shared = HostedProfileSync()

    /// The app-wide `ProfileStore`, attached once from `AppModel.init`. `weak`:
    /// preview/test stores come and go and must not be pinned by the singleton —
    /// an unattached or dead store simply makes the cycle a no-op.
    private weak var profile: ProfileStore?
    private var auth = SyncAuthManager()
    /// In-flight gate — mirrors `HostedSyncStore.passInFlight`; a second caller
    /// while a cycle runs (e.g. sign-in pull + scheduler tick) is a no-op.
    private var passInFlight = false

    private init() {}

    func attach(profile: ProfileStore) { self.profile = profile }

    /// One full profile cycle. `http` is normally the caller's `SyncHttpClient`
    /// (shared so a 401 refreshes the token once for the whole pass); when nil a
    /// client is built from the persisted session so sign-in paths without a
    /// store instance can still run the cycle.
    func syncNow(http: SyncHttpClient? = nil) async {
        guard !passInFlight else { return }
        passInFlight = true
        defer { passInFlight = false }
        guard let profile, auth.isConfigured else { return }
        guard let client = http ?? makeClient() else { return }

        // §3.1: refresh the account-level facts the provider chip and verify card
        // cache beside the tokens (e.g. a second provider linked on another
        // device). Failure is fine — the cached values still render offline.
        if let account = try? await client.account() {
            if let providers = account.providers { auth.providers = providers }
            if let verified = account.emailVerified { auth.emailVerified = verified }
            if let name = account.displayName, !name.isEmpty { auth.displayName = name }
            if let email = account.email, !email.isEmpty { auth.userEmail = email }
        }

        do {
            // 404 → nil → the merge degrades to the local document verbatim and
            // the PUT below is the first-device bootstrap (§4).
            let remote = try await client.fetchProfile()
                ?? ProfileDocument(fields: ProfileFields(), fieldTimestamps: [:], updatedAt: 0)
            let merged = ProfileMerge.merge(local: profile.syncDocument(), remote: remote)
            profile.apply(merged)
            try await client.putProfile(merged)
        } catch {
            // Offline / 5xx / decode failure — leave the local profile as the
            // surviving authority; the next pass merges and retries the PUT.
        }
    }

    private func makeClient() -> SyncHttpClient? {
        guard let raw = auth.serverURL,
              let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme == "https" || url.scheme == "http" else { return nil }
        return SyncHttpClient(auth: auth, config: SyncConfig(serverURL: url))
    }
}
