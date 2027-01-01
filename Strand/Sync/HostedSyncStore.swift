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
    @Published var notice: String?          // transient success/info line for the UI

    private var auth = SyncAuthManager()
    private var http: SyncHttpClient?
    private var sessionObserver: NSObjectProtocol?
    private let cursors = SyncCursorStore()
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
        // spec 036 FR-18: the SAME response feeds the coordinator's pull gates
        // via `knownStatus` — before this, `hotPull` re-fetched status verbatim.
        let status = deep ? try? await client.status() : nil
        if deep {
            let expected = status?.tables.reduce(0) { $0 + Int($1.count) } ?? 0
            restoring = (0, expected)
        }
        // spec 036 FR-18: the hot phase already posts `movaHostedSyncApplied` → `repo.refresh()`
        // (~50 store reads), and `summary.pulled` COUNTS those same hot rows — so a deep pass that
        // drained nothing after hot still fired a second full refresh. Snapshot the pulled count at
        // hot-done and re-notify only if the backlog drain actually added rows.
        var pulledAtHotDone = 0
        let summary = await SyncCoordinator(
            http: client, cursors: cursors, local: local,
            onPullProgress: { [weak self] pageRows in
                guard let self, let current = self.restoring else { return }
                self.restoring = (current.pulled + pageRows, current.expected)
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
        let now = Date()
        lastSyncAt = now
        lastSummary = summary
        UserDefaults.standard.set(now.timeIntervalSince1970, forKey: Self.lastSyncDefaultsKey)
        let pulledTotal = summary.pulled.values.reduce(0, +)
        if pulledTotal > 0 && (!deep || pulledTotal > pulledAtHotDone) {
            NotificationCenter.default.post(name: .movaHostedSyncApplied, object: summary)
        }
        return summary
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
