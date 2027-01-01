import CryptoKit
import Foundation
#if os(iOS)
import UIKit
#endif

extension Notification.Name {
    /// Posted after a sync pass lands pulled rows in the local store —
    /// listeners (AppModel) rebuild their read models so the new data shows
    /// without a relaunch. Android needs no analogue: Room flows emit on the
    /// table writes directly.
    static let movaHostedSyncApplied = Notification.Name("movaHostedSyncApplied")

    /// Posted when ANY `HostedSyncStore` instance finishes a sign-in or clears
    /// the session — every other surface's store re-reads its credentials so a
    /// sign-in on one screen (e.g. onboarding) hides the signed-out UI on
    /// already-composed screens (e.g. the Today upsell) whose `onAppear` never
    /// fires again.
    static let movaHostedSyncSessionChanged = Notification.Name("movaHostedSyncSessionChanged")
}

/// UI-facing orchestrator for hosted sync: owns the `SyncAuthManager`
/// credentials, lazily builds the `SyncHttpClient` once a server URL is set,
/// and drives `SyncCoordinator` passes. Local-first stays intact — with no
/// server URL the store is dormant and nothing touches the network.
///
/// Mirrored on Android by `HostedSyncController`.
@MainActor
final class HostedSyncStore: ObservableObject {

    enum Phase: Equatable {
        case signedOut
        case busy(String)          // verb for the in-flight action ("Signing in…")
        case signedIn
    }

    @Published private(set) var phase: Phase = .signedOut
    @Published private(set) var email: String?
    @Published private(set) var displayName: String?
    @Published private(set) var emailVerified = false
    /// Linked sign-in providers ("google"/"apple"; empty = password-only) — the
    /// cached `auth.providers` the chip renders from (spec §3.1).
    @Published private(set) var providers: [String] = []
    @Published private(set) var serverURL: String
    @Published private(set) var lastSyncAt: Date?
    @Published private(set) var lastSummary: SyncSummary?
    @Published private(set) var profileSyncStatus: String?
    /// Live progress while a deep pass drains the backlog — (rows applied,
    /// rows the server reports). Non-nil only mid-drain; the account sheet
    /// turns it into "Restoring your data — N of ~M".
    @Published private(set) var restoring: (pulled: Int, expected: Int)?
    /// Spec 035 — per-stream sync status, one entry per `SyncStreamCatalog`
    /// stream. Rebuilt by `refreshStreamStatuses()` (sheet open) and after
    /// every completed pass; empty while signed out.
    @Published private(set) var streamStatuses: [SyncStreamStatus] = []
    /// Spec 037 — shared drain snapshot. Unlike `restoring` (this instance's
    /// passes only), every deep pass in the process publishes here — the
    /// onboarding restore stage reads it to observe drains the scheduler or
    /// a previous screen started.
    @Published private(set) var restore: RestoreSnapshot = .empty
    /// Spec 037 — one-shot completion data for the sheet's "History restored"
    /// line: set when a deep pass pulls ≥1 row, cleared on the next pass.
    @Published private(set) var restoredNotice: (pulled: Int, errors: Int)?
    /// Spec 038 — the account's server-side .movabak slot metadata. Nil means
    /// "unknown or no slot" until `refreshServerBackup()` runs; signed-out ⇒ nil.
    @Published private(set) var serverBackup: ServerBackupMeta?
    /// True while a slot op (meta refresh, upload, download, delete) is in flight.
    @Published private(set) var serverBackupBusy = false
    /// Spec 039 — the account's share links (metadata only, never tokens).
    @Published private(set) var shares: [ShareLinkInfo] = []
    /// True while a share-link op (refresh, create, revoke) is in flight.
    @Published private(set) var sharesBusy = false

    /// Spec 010 — `e2eEnabled` = the account has a key bundle on the server;
    /// `e2eLocked` = bundle exists but this device holds no DEK (sync pauses
    /// until the recovery phrase unlocks it — FR-04/FR-06).
    @Published private(set) var e2eEnabled = false
    @Published private(set) var e2eLocked = false
    /// True while an E2E op (enable/unlock/disable) is in flight.
    @Published private(set) var e2eBusy = false
    @Published var notice: String?          // transient success/info line for the UI

    private var auth = SyncAuthManager()
    private var http: SyncHttpClient?
    private var sessionObserver: NSObjectProtocol?
    private let cursors = SyncCursorStore()
    /// The last `GET /api/v1/sync/status` snapshot — per-table server row
    /// counts + `lastUpdatedAt` feeding the stream rows' "N on server" and
    /// pending-serverNewer checks. A failed fetch just leaves this stale.
    private var lastStatusSnapshot: SyncStatusResponse?
    /// The local DB handle arrives async (Repository opens WhoopStore lazily).
    private let localSourceProvider: () async -> SyncLocalDataSource?

    /// The UserDefaults key every store instance writes its completed-pass time under — also
    /// read by `HostedSyncScheduler` for the cadence due-check. Shared, not per-instance: a
    /// manual "Sync now" from any surface resets the auto-pass clock.
    static let lastSyncDefaultsKey = "mova_sync_last_at"

    /// Process-wide in-flight flag for a sync pass. Scheduler ticks, foreground catch-ups and
    /// manual taps arrive through DIFFERENT store instances, so the gate lives on the type —
    /// a second caller while a pass runs returns an empty summary rather than double-uploading.
    @MainActor private static var passInFlight = false

    /// - Parameter localSourceProvider: supplies the `SyncLocalDataSource`
    ///   bridging to the on-device store (`Repository.syncLocalDataSource`).
    init(localSourceProvider: @escaping () async -> SyncLocalDataSource?) {
        self.localSourceProvider = localSourceProvider
        self.serverURL = auth.serverURL ?? ""
        self.email = auth.userEmail
        self.displayName = auth.displayName
        self.emailVerified = auth.emailVerified
        self.providers = auth.providers
        let last = UserDefaults.standard.double(forKey: Self.lastSyncDefaultsKey)
        if last > 0 { self.lastSyncAt = Date(timeIntervalSince1970: last) }
        self.restore = RestoreProgressStore.shared.snapshot()
        if auth.isConfigured {
            self.phase = .signedIn
            rebuildClient()
        }
        sessionObserver = NotificationCenter.default.addObserver(
            forName: .movaHostedSyncSessionChanged, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.reloadSession() }
        }
    }

    deinit {
        if let sessionObserver { NotificationCenter.default.removeObserver(sessionObserver) }
    }

    var isSignedIn: Bool { phase == .signedIn }
    var isBusy: Bool { if case .busy = phase { return true }; return false }

    /// Re-reads the persisted session from `SyncAuthManager`. Entry-point
    /// surfaces (the More-tab row, the Today upsell) own a store instance each
    /// while the Account & sync sheet signs in/out through a DIFFERENT one —
    /// this lets a surface refresh itself after its sheet dismisses without
    /// sharing instances across screens.
    func reloadSession() {
        serverURL = auth.serverURL ?? ""
        email = auth.userEmail
        displayName = auth.displayName
        emailVerified = auth.emailVerified
        providers = auth.providers
        if auth.isConfigured {
            phase = .signedIn
            rebuildClient()
        } else {
            phase = .signedOut
            http = nil
        }
    }

    // MARK: - Server URL

    /// Sets the server base URL. Signing in saves it alongside the tokens;
    /// changing it while signed in rebuilts the client in place.
    func setServerURL(_ url: String) {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        serverURL = trimmed
        guard auth.accessToken != nil else { return }   // signed out: saved for real on sign-in
        auth.serverURL = trimmed.isEmpty ? nil : trimmed
        rebuildClient()   // empty URL leaves tokens but makes the client dormant
    }

    // MARK: - Auth actions

    @discardableResult
    func signIn(email: String, password: String) async -> String? {
        guard let client = clientForAuth() else { return "Enter the sync server address first." }
        phase = .busy("Signing in…")
        do {
            let resp = try await client.login(email: email.trimmingCharacters(in: .whitespacesAndNewlines), password: password)
            auth.userEmail = email
            finishSignIn(resp)
            return nil
        } catch {
            phase = .signedOut
            return friendly(error)
        }
    }

    @discardableResult
    func signUp(email: String, password: String, displayName: String) async -> String? {
        guard let client = clientForAuth() else { return "Enter the sync server address first." }
        phase = .busy("Creating account…")
        do {
            let resp = try await client.register(
                email: email.trimmingCharacters(in: .whitespacesAndNewlines),
                password: password,
                displayName: displayName.isEmpty ? nil : displayName,
                acceptedTermsVersion: Terms.currentVersion,
                acceptedPrivacyVersion: Terms.privacyVersion,
                ageAttested: true
            )
            auth.userEmail = email
            finishSignIn(resp)
            return nil
        } catch {
            phase = .signedOut
            return friendly(error)
        }
    }

    /// Provider sign-in (Google / Apple): the caller runs the native consent flow,
    /// hands us the provider's OIDC ID token, and the server verifies it against
    /// the provider's JWKS (`POST /api/v1/auth/oauth`). `ageAttested` comes from the
    /// UI's consent check — it's only meaningful when the sign-in creates the account.
    @discardableResult
    func signInWithOAuth(provider: String, idToken: String, email: String?, ageAttested: Bool) async -> String? {
        guard let client = clientForAuth() else { return "Enter the sync server address first." }
        phase = .busy("Signing in…")
        do {
            let resp = try await client.oauth(
                provider: provider,
                idToken: idToken,
                email: email,
                acceptedTermsVersion: Terms.currentVersion,
                acceptedPrivacyVersion: Terms.privacyVersion,
                ageAttested: ageAttested
            )
            if let email, !email.isEmpty { auth.userEmail = email }
            finishSignIn(resp)
            return nil
        } catch {
            phase = .signedOut
            return friendly(error)
        }
    }

    private func finishSignIn(_ resp: SyncAuthResponse) {
        self.email = auth.userEmail
        self.displayName = auth.displayName ?? resp.displayName
        self.emailVerified = resp.emailVerified ?? false
        self.providers = auth.providers
        phase = .signedIn
        notice = nil
        #if os(iOS)
        HostedSyncBackgroundScheduler.updateSchedule(isConfigured: true)
        #endif
        NotificationCenter.default.post(name: .movaHostedSyncSessionChanged, object: nil)
        // Sign-in is deliberate intent — run the deep pass so a restore starts
        // draining now instead of waiting for the next charging window.
        Task { _ = await syncNow(deep: true) }   // first pull lands companion-device data
    }

    func signOut() async {
        _ = try? await http?.logout()
        resetSession()
    }

    /// Deletes the server-side account AND local credentials (Apple 5.1.1:
    /// deletion must be possible in-app without contacting support).
    @discardableResult
    func deleteAccount() async -> String? {
        guard let client = http else { return "Not connected to a server." }
        do {
            try await client.deleteAccount()
            resetSession()
            return nil
        } catch {
            return friendly(error)
        }
    }

    @discardableResult
    func changePassword(current: String, new: String) async -> String? {
        guard let client = http else { return "Not connected to a server." }
        do {
            try await client.changePassword(currentPassword: current, newPassword: new)
            return nil
        } catch {
            return friendly(error)
        }
    }

    @discardableResult
    func forgotPassword(email: String) async -> String? {
        guard let client = clientForAuth() else { return "Enter the sync server address first." }
        do {
            try await client.forgotPassword(email: email.trimmingCharacters(in: .whitespacesAndNewlines))
            return nil
        } catch {
            return friendly(error)
        }
    }

    /// Submits the 6-digit code mailed at sign-up/resend. On success the
    /// account flips to verified and the verify card hides itself.
    @discardableResult
    func verifyEmail(code: String) async -> String? {
        guard let client = clientForAuth() else { return "Enter the sync server address first." }
        guard let account = auth.userEmail else { return "No account email on file." }
        do {
            try await client.verifyEmail(email: account, code: code.trimmingCharacters(in: .whitespacesAndNewlines))
            emailVerified = true
            return nil
        } catch {
            return friendly(error)
        }
    }

    /// Re-mails the verification code. Server rate-caps resends; the response
    /// is intentionally opaque (204 even for unknown emails).
    @discardableResult
    func resendVerification() async -> String? {
        guard let client = clientForAuth() else { return "Enter the sync server address first." }
        guard let account = auth.userEmail else { return "No account email on file." }
        do {
            try await client.resendVerification(email: account)
            return nil
        } catch {
            return friendly(error)
        }
    }

    // MARK: - Sync

    /// "On charger" check that tiers the pass — the enterprise "back up while
    /// charging" pattern: on battery a pass ships only the newest tail of
    /// every table; external power unlocks the historical backfill. Only
    /// `.unplugged` counts as battery — `.unknown` (simulator, no battery)
    /// must not stall a drain. macOS always counts as powered.
    nonisolated static var hasExternalPower: Bool {
        #if os(iOS)
        UIDevice.current.isBatteryMonitoringEnabled = true
        return UIDevice.current.batteryState != .unplugged
        #else
        return true
        #endif
    }

    /// One upload→pull pass. `deep` defaults to the power state — scheduled
    /// passes tier themselves automatically; a manual "Sync now" passes
    /// `deep: true` because the user explicitly asked for the full drain.
    /// Safe to call while signed out (returns a no-op summary).
    @discardableResult
    func syncNow(deep: Bool = HostedSyncStore.hasExternalPower) async -> SyncSummary {
        guard !Self.passInFlight else { return SyncSummary(uploaded: [:], pulled: [:], errors: []) }
        Self.passInFlight = true
        defer { Self.passInFlight = false }
        guard let client = http else {
            return SyncSummary(uploaded: [:], pulled: [:], errors: [])
        }
        // Unified profile (spec §4): account refresh + GET → merge → apply → PUT
        // ride the same pass — and a local profile edit's field-stamp is what this
        // pushes. Runs BEFORE the row pass and on its own error boundary so a
        // profile failure can never fail sync; reload afterwards picks up whatever
        // providers/emailVerified the account call rewrote (or a cleared session).
        if let failure = await HostedProfileSync.shared.syncNow(http: client) {
            profileSyncStatus = String(localized: "Profile sync not confirmed: \(failure)")
        } else {
            profileSyncStatus = String(localized: "Profile confirmed by server")
        }
        reloadSession()
        guard let client = http, let local = await localSourceProvider() else {
            return SyncSummary(uploaded: [:], pulled: [:], errors: [])
        }
        // Deep passes get a restore meter: the server reports how many rows it
        // holds, the coordinator reports each page applied. `status()` is one
        // cheap call; a failure just leaves `expected` at 0 (count-only UI).
        var expectedRows = 0
        // spec 036 FR-18: the SAME response feeds the coordinator's pull gates
        // via `knownStatus` — before this, `hotPull` re-fetched status verbatim.
        let status = deep ? try? await client.status() : nil
        if deep {
            if let status {
                lastStatusSnapshot = status
                expectedRows = status.tables.reduce(0) { $0 + Int($1.count) }
            }
            restoring = (0, expectedRows)
            restoredNotice = nil
        }
        // spec 036 FR-18: the hot phase already posts `movaHostedSyncApplied` → `repo.refresh()`
        // (~50 store reads), and `summary.pulled` COUNTS those same hot rows — so a deep pass that
        // drained nothing after hot still fired a second full refresh. Snapshot the pulled count at
        // hot-done and re-notify only if the backlog drain actually added rows.
        var pulledAtHotDone = 0
        let summary = await SyncCoordinator(
            http: client, cursors: cursors, local: local,
            expectedRows: expectedRows,
            e2e: .auto,
            onPullProgress: { [weak self] pageRows in
                guard let self, let current = self.restoring else { return }
                self.restoring = (current.pulled + pageRows, current.expected)
                self.refreshRestore()
            },
            onHotPhaseDone: { [weak self] in
                pulledAtHotDone = self?.restoring?.pulled ?? 0
                // Newest rows are in — rebuild the rings/charts now; the
                // backlog drain keeps running behind it.
                NotificationCenter.default.post(name: .movaHostedSyncApplied, object: nil)
            },
            knownStatus: status
        ).syncOnce(deep: deep)
        restoring = nil
        refreshRestore()
        if summary.errors.contains(SyncCoordinator.e2eLockedSentinel) {
            e2eEnabled = true
            e2eLocked = true
        }
        if deep {
            let pulledTotal = summary.pulled.values.reduce(0, +)
            restoredNotice = pulledTotal > 0 ? (pulledTotal, summary.errors.count) : nil
        }
        let now = Date()
        lastSyncAt = now
        lastSummary = summary
        UserDefaults.standard.set(now.timeIntervalSince1970, forKey: Self.lastSyncDefaultsKey)
        // Spec 035 — refresh the per-stream surface with the pass's own
        // cursors/summary (and a fresh snapshot for light passes that never
        // fetched one above).
        if !deep, let snapshot = try? await client.status() {
            lastStatusSnapshot = snapshot
        }
        await recomputeStreamStatuses(local: local)
        let pulledTotal = summary.pulled.values.reduce(0, +)
        if pulledTotal > 0 && (!deep || pulledTotal > pulledAtHotDone) {
            NotificationCenter.default.post(name: .movaHostedSyncApplied, object: summary)
        }
        return summary
    }

    /// Spec 037 — republishes the shared drain snapshot. Restore surfaces poll
    /// this while visible so a drain owned by another store instance (scheduler
    /// pass, earlier screen) still moves their meter.
    func refreshRestore() {
        restore = RestoreProgressStore.shared.snapshot()
    }

    /// Spec 037 FR-06 — "existing local history" for the restore-vs-merge
    /// wording: true when this device holds rows a merge would carry (pending
    /// uploads) or synced before this install (watermarks) — provided no drain
    /// has run yet to pollute the watermark check. A fresh reinstall answers
    /// false on both counts → "restore" wording.
    func hasLocalHistory() async -> Bool {
        if !restore.active && restore.finishedAt == 0 {
            for table in SyncStreams.all
            where cursors.getHighwater(table) > 0 || cursors.getUploadWatermark(table) > 0 {
                return true
            }
        }
        guard let local = await localSourceProvider() else { return false }
        for table in SyncStreams.all {
            if (try? await local.hasUnsyncedRows(table: table)) == true { return true }
        }
        return false
    }

    /// Spec 035 — refetches `status()` and rebuilds `streamStatuses`. The
    /// account sheet calls this on open; a failed fetch degrades to
    /// cursor-only states, never blocks a pass. Signed-out → empty.
    func refreshStreamStatuses() async {
        guard let client = http else { streamStatuses = []; return }
        if let snapshot = try? await client.status() {
            lastStatusSnapshot = snapshot
        }
        await recomputeStreamStatuses(local: await localSourceProvider())
    }

    // MARK: - Server backup slot (spec 038)

    /// Refetches `GET /api/v1/backup/meta`. Signed-out or unreachable leaves
    /// `serverBackup` untouched on failure — a stale meta beats a false "no
    /// backup". Signed-out ⇒ nil.
    func refreshServerBackup() async {
        guard let client = http else { serverBackup = nil; return }
        serverBackupBusy = true
        defer { serverBackupBusy = false }
        // backupMeta() is nil on 404 (no slot) and throws on transport
        // failure — assign on success either way so a real "no slot" clears
        // a stale meta, while a dropped request keeps it.
        do { serverBackup = try await client.backupMeta() } catch {}
    }

    /// Builds a fresh `.movabak` into MOVA's scratch dir and PUTs it to the
    /// slot. Returns nil on success, a user-facing message otherwise.
    /// `checkpoint` is `repo.checkpointForBackup` — the same WAL flush the
    /// file-export path requires.
    func uploadServerBackup(checkpoint: @escaping () async -> Bool) async -> String? {
        guard let client = http else { return String(localized: "Not connected to a server.") }
        serverBackupBusy = true
        defer { serverBackupBusy = false }
        let tmp = MovaScratch.file("server-backup-upload.movabak")
        defer { try? FileManager.default.removeItem(at: tmp) }
        switch await DataBackup.writeBackup(checkpoint: checkpoint, to: tmp) {
        case .exported, .exportedOversize:
            break
        case .failure(let message):
            return message
        default:
            return String(localized: "Backup failed.")
        }
        guard let bytes = try? Data(contentsOf: tmp) else {
            return String(localized: "Couldn't read the backup file for upload.")
        }
        let sha = Self.sha256Hex(bytes)
        do {
            serverBackup = try await client.putBackup(
                bytes, sha256: sha,
                deviceLabel: Self.deviceLabel, appVersion: Self.appVersion)
            return nil
        } catch {
            return friendly(error)
        }
    }

    /// Downloads the slot and hands it to the standard import path
    /// (zip-magic detection, oversize staging, foreign-backup rejection all
    /// apply — same as a file restore). `allowOversize` is the second call's
    /// answer to a `.restoreTooLarge` outcome.
    func restoreServerBackup(allowOversize: Bool = false) async -> DataBackup.BackupResult {
        guard let client = http else {
            return .failure(String(localized: "Not connected to a server."))
        }
        serverBackupBusy = true
        defer { serverBackupBusy = false }
        guard let bytes = try? await client.downloadBackup() else {
            return .failure(String(localized: "There's no server backup to restore."))
        }
        // Verify the bytes against the slot's advertised sha BEFORE they touch
        // disk — a corrupted download never reaches the import path.
        var meta = serverBackup
        if meta == nil { meta = try? await client.backupMeta() }
        if let advertised = meta?.sha256,
           Self.sha256Hex(bytes) != advertised.lowercased() {
            return .failure(String(localized: "The downloaded server backup failed its integrity check."))
        }
        let tmp = MovaScratch.file("server-backup-restore.movabak")
        defer { try? FileManager.default.removeItem(at: tmp) }
        do { try bytes.write(to: tmp, options: .atomic) } catch {
            return .failure(String(localized: "Couldn't stage the server backup for restore."))
        }
        let dbPath: String
        do { dbPath = try StorePaths.defaultDatabasePath() } catch {
            return .failure(String(localized: "Couldn't locate the MOVA database. \(error.localizedDescription)"))
        }
        return DataBackup.restore(from: tmp, toDatabaseAt: dbPath, allowOversize: allowOversize)
    }

    /// `DELETE /api/v1/backup` + clear. Idempotent server-side.
    func deleteServerBackup() async -> String? {
        guard let client = http else { return String(localized: "Not connected to a server.") }
        serverBackupBusy = true
        defer { serverBackupBusy = false }
        do {
            try await client.deleteBackup()
            serverBackup = nil
            return nil
        } catch {
            return friendly(error)
        }
    }

    // MARK: - Share links (spec 039)

    /// Refetches `GET /api/v1/shares`. Signed-out → empty; a dropped fetch
    /// keeps the last list rather than flashing "no links".
    func refreshShares() async {
        guard let client = http else { shares = []; return }
        do { shares = try await client.listShares() } catch {}
    }

    /// `POST /api/v1/shares`. Returns the created link (the only place the
    /// token exists) on success; nil plus `notice` on failure.
    func createShare(label: String?, expiresInDays: Int?) async -> CreatedShare? {
        guard let client = http else {
            notice = String(localized: "Not connected to a server.")
            return nil
        }
        sharesBusy = true
        defer { sharesBusy = false }
        do {
            let created = try await client.createShare(label: label, expiresInDays: expiresInDays)
            shares = try await client.listShares()
            return created
        } catch {
            notice = friendly(error)
            return nil
        }
    }

    /// `DELETE /api/v1/shares/{id}` then refresh. Returns nil on success, a
    /// user-facing message otherwise.
    func revokeShare(id: String) async -> String? {
        guard let client = http else { return String(localized: "Not connected to a server.") }
        sharesBusy = true
        defer { sharesBusy = false }
        do {
            try await client.revokeShare(id: id)
            shares = try await client.listShares()
            return nil
        } catch {
            return friendly(error)
        }
    }

    private static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Device label for the slot's provenance — what wrote the backup.
    private static var deviceLabel: String {
        #if os(iOS)
        return UIDevice.current.name
        #elseif os(macOS)
        return Host.current().localizedName ?? "Mac"
        #else
        return "MOVA device"
        #endif
    }

    private static var appVersion: String? {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    /// Gathers each stream's `SyncStreamInputs` from the cursor store, the
    /// latest `status()` snapshot, the last pass's errors, and the data
    /// source's unsent-row checks — then classifies (spec FR-03).
    private func recomputeStreamStatuses(local: SyncLocalDataSource?) async {
        var errorsByStream: [String: String] = [:]
        for entry in lastSummary?.errors ?? [] {
            guard let table = SyncStreamClassifier.errorTable(entry),
                  let sid = SyncStreamCatalog.streamId(for: table),
                  errorsByStream[sid] == nil else { continue }
            errorsByStream[sid] = entry
        }
        let serverByTable = Dictionary(
            uniqueKeysWithValues: (lastStatusSnapshot?.tables ?? []).map { ($0.table, $0) })
        var out: [SyncStreamStatus] = []
        for stream in SyncStreamCatalog.all {
            var inputs = SyncStreamInputs()
            var rows: Int64 = 0
            var sawSnapshot = false
            for table in stream.tables {
                let highwater = cursors.getHighwater(table)
                if highwater > inputs.pullHighwater { inputs.pullHighwater = highwater }
                if highwater > 0 || cursors.getUploadWatermark(table) > 0
                    || cursors.mutableUploadedStamp(table) > 0 {
                    inputs.everSynced = true
                }
                if let server = serverByTable[table] {
                    sawSnapshot = true
                    rows += server.count
                    if server.lastUpdatedAt > (inputs.serverUpdatedAt ?? 0) {
                        inputs.serverUpdatedAt = server.lastUpdatedAt
                    }
                }
                if let local, (try? await local.hasUnsyncedRows(table: table)) == true {
                    inputs.hasPendingUpload = true
                }
            }
            if sawSnapshot { inputs.serverRows = rows }
            inputs.error = errorsByStream[stream.id]
            out.append(SyncStreamClassifier.classify(id: stream.id, inputs))
        }
        streamStatuses = out
    }

    // MARK: - Internals

    private func clientForAuth() -> SyncHttpClient? {
        if let http { return http }
        guard let url = URL(string: serverURL.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme == "https" || url.scheme == "http" else { return nil }
        let client = SyncHttpClient(auth: auth, config: SyncConfig(serverURL: url))
        http = client
        return client
    }

    // MARK: - End-to-end encryption (spec 010)

    /// Refreshes `e2eEnabled`/`e2eLocked` from the server bundle + the
    /// device's stored DEK. Called from the account screen's refresh pass —
    /// the coordinator itself re-resolves per pass, so this is display state.
    func refreshE2e() async {
        guard let client = http else { e2eEnabled = false; e2eLocked = false; return }
        let bundle = try? await client.e2eBundle()
        e2eEnabled = bundle != nil
        e2eLocked = bundle != nil && auth.e2eDek == nil
    }

    /// Opt-in: generates entropy + DEK, wraps, uploads the bundle, stores the
    /// DEK locally. Returns the 16 recovery words on success — the ONLY place
    /// they exist outside the user's written-down copy; nil plus `notice` on
    /// failure. The caller MUST show them before treating the tier as live.
    func enableE2e() async -> [String]? {
        guard let client = http else {
            notice = String(localized: "Not connected to a server.")
            return nil
        }
        e2eBusy = true
        defer { e2eBusy = false }
        let entropy = SyncCrypto.generateEntropy()
        let phrase = SyncCrypto.phrase(fromEntropy: entropy)
        let salt = SyncCrypto.generateEntropy()      // 16 random bytes
        let kek = SyncCrypto.deriveKek(entropy: entropy, salt: salt)
        let dek = SyncCrypto.generateDek()
        do {
            let wrapped = try SyncCrypto.wrapDek(dek, kek: kek)
            try await client.putE2eBundle(salt: salt, wrappedDek: wrapped,
                                          iterations: SyncCrypto.kdfIterations, keyVersion: 1)
            auth.e2eDek = dek
            e2eEnabled = true
            e2eLocked = false
            return phrase
        } catch {
            notice = friendly(error)
            return nil
        }
    }

    /// Second-device unlock: derive the KEK from the entered phrase + the
    /// bundle's salt, then unwrap the DEK. Wrong phrase → GCM auth failure →
    /// a plain "doesn't match" message; nothing syncs while locked (FR-04/06).
    func unlockE2e(words: [String]) async -> String? {
        guard let client = http else { return String(localized: "Not connected to a server.") }
        guard let entropy = SyncCrypto.entropy(fromPhrase: words) else {
            return String(localized: "That recovery phrase isn't valid — check each word.")
        }
        e2eBusy = true
        defer { e2eBusy = false }
        guard let bundle = try? await client.e2eBundle(),
              let salt = Data(base64Encoded: bundle.salt),
              let wrapped = Data(base64Encoded: bundle.wrappedDek) else {
            return String(localized: "This account doesn't have end-to-end encryption turned on.")
        }
        let kek = SyncCrypto.deriveKek(entropy: entropy, salt: salt,
                                     iterations: bundle.iterations)
        guard let dek = SyncCrypto.unwrapDek(wrapped, kek: kek) else {
            return String(localized: "That phrase doesn't match this account — check each word and try again.")
        }
        auth.e2eDek = dek
        e2eEnabled = true
        e2eLocked = false
        return nil
    }

    /// Disable E2E: drops the bundle + all ciphertext rows server-side and
    /// forgets the DEK locally. Plaintext history stays (FR-05). Returns nil
    /// on success, a user-facing message otherwise.
    func disableE2e() async -> String? {
        guard let client = http else { return String(localized: "Not connected to a server.") }
        e2eBusy = true
        defer { e2eBusy = false }
        do {
            try await client.deleteE2eBundle()
            auth.e2eDek = nil
            e2eEnabled = false
            e2eLocked = false
            return nil
        } catch {
            return friendly(error)
        }
    }

    private func rebuildClient() {
        http = nil
        _ = clientForAuth()
    }

    private func resetSession() {
        auth.clear()
        cursors.clear()
        http = nil
        phase = .signedOut
        email = nil
        displayName = nil
        emailVerified = false
        providers = []
        lastSummary = nil
        profileSyncStatus = nil
        streamStatuses = []
        lastStatusSnapshot = nil
        RestoreProgressStore.shared.clear()
        restore = .empty
        restoredNotice = nil
        serverBackup = nil
        serverBackupBusy = false
        shares = []
        sharesBusy = false
        e2eEnabled = false
        e2eLocked = false
        e2eBusy = false
        #if os(iOS)
        // Sign-out/account deletion makes sync dormant — stop asking iOS for wakes.
        HostedSyncBackgroundScheduler.updateSchedule(isConfigured: false)
        #endif
        NotificationCenter.default.post(name: .movaHostedSyncSessionChanged, object: nil)
    }

    private func friendly(_ error: Error) -> String {
        if let syncError = error as? SyncError, let message = syncError.errorDescription { return message }
        if (error as NSError).domain == NSURLErrorDomain { return "Couldn't reach the server. Check the address and your connection." }
        return error.localizedDescription
    }
}
