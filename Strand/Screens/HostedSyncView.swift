import SwiftUI
import StrandDesign
#if canImport(UIKit)
import UIKit
#endif

/// Hosted sync & account sheet: sign in, create account, and manage the
/// opt-in cloud sync. Presented from Settings → "Account & sync".
///
/// Local-first rules the copy and the behaviour both honour: MOVA works fully
/// without an account; signing in only adds a secondary cloud copy, and the
/// on-device store stays authoritative (docs/SCOPE.md, docs/SYNC_PROTOCOL.md).
///
/// Mirrored on Android by `SyncAccountScreen`.
struct HostedSyncView: View {
    @StateObject private var store: HostedSyncStore
    let onClose: () -> Void

    @State private var mode: Mode = .signIn
    @State private var email = ""
    @State private var password = ""
    @State private var confirmPassword = ""
    @State private var displayName = ""
    @State private var ageChecked = false
    @State private var termsChecked = false
    @State private var privacyChecked = false
    @State private var error: String?
    @State private var info: String?
    @State private var showDeleteConfirm = false
    @State private var showChangePassword = false
    @State private var currentPassword = ""
    @State private var newPassword = ""
    @State private var verifyCode = ""
    @State private var verifyError: String?
    @State private var verifyInfo: String?
    @State private var streamsExpanded = false
    @State private var shareLabel = ""
    @State private var createdShareURL: String?
    @State private var shareToRevoke: ShareLinkInfo?
    @State private var showE2eEnableConfirm = false
    @State private var e2ePhrase: [String]?
    @State private var unlockPhrase = ""
    @State private var unlockError: String?
    @State private var showE2eDisableConfirm = false

    private enum Mode { case signIn, signUp }

    init(repo: Repository, onClose: @escaping () -> Void) {
        _store = StateObject(wrappedValue: HostedSyncStore { await repo.syncLocalDataSource() })
        self.onClose = onClose
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(StrandPalette.hairline)
            ScrollView {
                VStack(alignment: .leading, spacing: MovaMetrics.sectionSpacing) {
                    if store.isSignedIn {
                        if !store.emailVerified { verifyCard }
                        accountCard
                        deviceCard
                        syncCard
                        e2eCard
                        shareCard
                    } else {
                        oauthCard
                        authCard
                    }
                }
                .padding(MovaMetrics.screenPadding)
            }
        }
        .background(StrandPalette.surfaceBase.ignoresSafeArea())
        .confirmationDialog("Delete your account?", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("Delete account and cloud data", role: .destructive) {
                Task {
                    if let failure = await store.deleteAccount() {
                        error = failure
                    } else {
                        info = "Account deleted. Your on-device data is untouched."
                    }
                }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("This permanently deletes your MOVA account and every row synced to the server. Data on this device stays — nothing local is removed.")
        }
        .sheet(isPresented: $showChangePassword) { changePasswordSheet }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Account & sync")
                    .font(StrandFont.title2)
                    .foregroundStyle(StrandPalette.textPrimary)
                Text(store.isSignedIn
                     ? "Signed in — your data also lives on the sync server."
                     : "Optional. MOVA works fully without an account.")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
            }
            Spacer()
            Button(action: onClose) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(StrandPalette.textTertiary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
        .padding(20)
    }

    // MARK: - Signed out

    /// Provider sign-in — the same shared flow onboarding's Account step runs
    /// (`SyncOAuthFlow`), so a user who skipped onboarding can still reach
    /// Apple/Google sign-in from here.
    private var oauthCard: some View {
        SyncSectionCard(icon: "person.badge.key.fill",
                   title: "Continue with a provider",
                   blurb: "The fastest way in — Apple or Google signs you in and creates the account on the first visit.") {
            SyncOAuthFlow(store: store)
        }
    }

    private var authCard: some View {
        SyncSectionCard(icon: "person.crop.circle.badge.checkmark",
                   title: mode == .signIn ? "Sign in" : "Create account",
                   blurb: "One account syncs every device you collect from — straps, rings, and companion apps.") {
            VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                TextField("Email", text: $email)
                    .syncFieldChrome()
                    #if os(iOS)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    #endif
                    .autocorrectionDisabled()
                if mode == .signUp {
                    TextField("Display name (optional)", text: $displayName)
                        .syncFieldChrome()
                        #if os(iOS)
                        .textInputAutocapitalization(.words)
                        #endif
                }
                SecureField("Password", text: $password)
                    .syncFieldChrome()
                if mode == .signUp {
                    SecureField("Confirm password", text: $confirmPassword)
                        .syncFieldChrome()
                    attestations
                }

                if let error {
                    Text(error)
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.statusCritical)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let info {
                    Text(info)
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if mode == .signIn {
                    MovaButton(store.isBusy ? "Signing in…" : "Sign in",
                               systemImage: "arrow.right.circle", kind: .primary, fullWidth: true) {
                        Task {
                            error = nil; info = nil
                            error = await store.signIn(email: email, password: password)
                        }
                    }
                    .disabled(email.isEmpty || password.isEmpty || store.isBusy)

                    HStack {
                        MovaButton("Forgot password?", kind: .tertiary) {
                            Task {
                                error = nil
                                if let failure = await store.forgotPassword(email: email) {
                                    error = failure
                                } else {
                                    info = "If that email is registered, a reset link is on its way."
                                }
                            }
                        }
                        .disabled(email.isEmpty || store.isBusy)
                        Spacer()
                    }

                    Divider().overlay(StrandPalette.hairline)
                    MovaButton("New here? Create an account", kind: .secondary, fullWidth: true) {
                        mode = .signUp; error = nil; info = nil
                    }
                } else {
                    MovaButton(store.isBusy ? "Creating…" : "Create account",
                               systemImage: "person.badge.plus", kind: .primary, fullWidth: true) {
                        Task {
                            error = nil; info = nil
                            if password != confirmPassword {
                                error = "Passwords don't match."
                                return
                            }
                            error = await store.signUp(email: email, password: password, displayName: displayName)
                        }
                    }
                    .disabled(!signUpReady || store.isBusy)
                    MovaButton("Already have an account? Sign in", kind: .secondary, fullWidth: true) {
                        mode = .signIn; error = nil; info = nil
                    }
                }
            }
        }
    }

    /// Clickwrap consents — the three the server's register endpoint requires
    /// (age, terms version, privacy version). Pattern mirrors the Terms gate.
    private var attestations: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space2 + 2) {
            AttestRow(text: "I am 18 or older.", isOn: $ageChecked)
            AttestRow(text: "I accept the Terms of Use (v\(Terms.currentVersion)).", isOn: $termsChecked)
            AttestRow(text: "I accept the Privacy Policy (v\(Terms.privacyVersion)) — my health data may be stored on the sync server.", isOn: $privacyChecked)
        }
    }

    private var signUpReady: Bool {
        !email.isEmpty && password.count >= 8 && ageChecked && termsChecked && privacyChecked
    }

    // MARK: - Signed in

    /// Mailbox-control prompt — stays up until the emailed code/link is
    /// confirmed (or OAuth asserted the address). The digit-only, 6-char
    /// Binding is the cross-OS equivalent of Android's `isDigit().take(6)`
    /// filter without relying on a post-iOS-17 `onChange` overload.
    private var verifyCard: some View {
        SyncSectionCard(icon: "envelope.badge",
                   title: "Verify your email",
                   blurb: "We sent a 6-digit code to your email — enter it below. It expires in 10 minutes.") {
            VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                TextField("Verification code", text: Binding(
                    get: { verifyCode },
                    set: { verifyCode = String($0.filter(\.isNumber).prefix(6)) }
                ))
                .syncFieldChrome()
                #if os(iOS)
                .keyboardType(.numberPad)
                #endif

                if let verifyError {
                    Text(verifyError)
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.statusCritical)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let verifyInfo {
                    Text(verifyInfo)
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }

                MovaButton(store.isBusy ? "Verifying…" : "Verify",
                           systemImage: "checkmark.seal", kind: .primary, fullWidth: true) {
                    Task {
                        verifyError = nil; verifyInfo = nil
                        if let failure = await store.verifyEmail(code: verifyCode) {
                            verifyError = failure
                        } else {
                            verifyCode = ""
                            info = "Email verified."
                        }
                    }
                }
                .disabled(verifyCode.count != 6 || store.isBusy)

                MovaButton("Resend code", kind: .tertiary) {
                    Task {
                        verifyError = nil; verifyInfo = nil
                        if let failure = await store.resendVerification() {
                            verifyError = failure
                        } else {
                            verifyInfo = "Code sent — check your inbox."
                        }
                    }
                }
                .disabled(store.isBusy)
            }
        }
    }

    private var accountCard: some View {
        SyncSectionCard(icon: "person.crop.circle", title: "Account",
                   blurb: "Your hosted-sync identity. Local data stays on this device either way.") {
            VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                if let displayName = store.displayName, !displayName.isEmpty {
                    Text(displayName)
                        .font(StrandFont.headline)
                        .foregroundStyle(StrandPalette.textPrimary)
                }
                ProviderChip(providers: store.providers)
                Text(store.email ?? "Signed in")
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textSecondary)
                Text(store.serverURL)
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .textSelection(.enabled)

                Divider().overlay(StrandPalette.hairline)

                MovaButton("Change password", systemImage: "key", kind: .secondary, fullWidth: true) {
                    showChangePassword = true
                }
                HStack(spacing: MovaMetrics.space3) {
                    MovaButton("Sign out", kind: .secondary) {
                        Task { await store.signOut() }
                    }
                    Spacer()
                    MovaButton("Delete account", kind: .destructive) {
                        showDeleteConfirm = true
                    }
                }
                if let error {
                    Text(error)
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.statusCritical)
                }
                if let info {
                    Text(info)
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.accent)
                }
            }
        }
    }

    /// "This device" — the account card names the identity; this names the
    /// install, so a multi-device user can tell which phone/Mac a sync came
    /// from (the values are client-side display only — the server has no
    /// device endpoint yet).
    private var deviceCard: some View {
        SyncSectionCard(icon: "iphone", title: "This device",
                   blurb: "Every device you sign into syncs under the same account — this is the one you're on.") {
            VStack(spacing: MovaMetrics.space2 + 2) {
                deviceRow("Name", SyncDeviceIdentity.name)
                deviceRow("Model", SyncDeviceIdentity.model)
                deviceRow("System", SyncDeviceIdentity.systemVersion)
                deviceRow("MOVA", SyncDeviceIdentity.appVersion)
            }
        }
    }

    private func deviceRow(_ label: String, _ value: String) -> some View {
        HStack(spacing: MovaMetrics.space3) {
            Text(label)
                .font(StrandFont.caption)
                .foregroundStyle(StrandPalette.textTertiary)
                .frame(width: 52, alignment: .leading)
            Text(value)
                .font(StrandFont.caption)
                .foregroundStyle(StrandPalette.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
    }

    private var syncCard: some View {
        SyncSectionCard(icon: "arrow.triangle.2.circlepath", title: "Sync",
                   blurb: "Uploads rows collected here and pulls rows from your other devices. Local data stays authoritative.") {
            VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                if let last = store.lastSyncAt {
                    Text("Last synced \(last.formatted(date: .abbreviated, time: .shortened))")
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textTertiary)
                } else {
                    Text("Not synced yet.")
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textTertiary)
                }
                if let restoring = store.restoring {
                    HStack(spacing: MovaMetrics.space2) {
                        ProgressView()
                            .controlSize(.small)
                        if restoring.expected > 0 {
                            Text("Restoring your data — \(restoring.pulled) of ~\(restoring.expected) rows")
                                .font(StrandFont.caption)
                                .foregroundStyle(StrandPalette.textSecondary)
                        } else {
                            Text("Restoring your data…")
                                .font(StrandFont.caption)
                                .foregroundStyle(StrandPalette.textSecondary)
                        }
                    }
                }
                if let restored = store.restoredNotice {
                    if restored.errors > 0 {
                        Text("History restored — \(restored.pulled) rows · \(restored.errors) table errors")
                            .font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.statusWarning)
                    } else {
                        Text("History restored — \(restored.pulled) rows")
                            .font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textSecondary)
                    }
                }
                if let status = store.profileSyncStatus {
                    Text(status).font(StrandFont.caption)
                }
                if let summary = store.lastSummary {
                    let up = summary.uploaded.values.reduce(0, +)
                    let down = summary.pulled.values.reduce(0, +)
                    Text("\(up) uploaded · \(down) pulled\(summary.errors.isEmpty ? "" : " · \(summary.errors.count) table errors")")
                        .font(StrandFont.caption)
                        .foregroundStyle(summary.errors.isEmpty ? StrandPalette.textSecondary : StrandPalette.statusWarning)
                    // The coordinator catches per-table failures into strings — show them verbatim
                    // (capped) so a failing table is diagnosable, not just a count.
                    ForEach(Array(summary.errors.prefix(3)), id: \.self) { entry in
                        Text(entry)
                            .font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textTertiary)
                            .textSelection(.enabled)
                    }
                    if summary.errors.count > 3 {
                        Text("+ \(summary.errors.count - 3) more")
                            .font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textTertiary)
                    }
                }
                MovaButton("Sync now", systemImage: "arrow.triangle.2.circlepath", kind: .primary, fullWidth: true) {
                    // Explicit user intent — run the deep pass (drain the
                    // backlog) even on battery.
                    Task { _ = await store.syncNow(deep: true) }
                }
                streamDisclosure
            }
        }
    }

    /// Spec 039 — opt-in, revocable read-only share links for a coach or
    /// partner. The plaintext token surfaces exactly once (just-created
    /// block); afterwards the list shows metadata only — the server itself
    /// stores only the token's sha256.
    /// Spec 010 — the E2E opt-in surface. Three states: at-rest tier shows
    /// the "turn on" flow (consequence copy → generated 16-word phrase →
    /// confirm written down); enabled+locked shows the phrase-entry unlock;
    /// enabled+unlocked shows the tier status and the disable path.
    private var e2eCard: some View {
        SyncSectionCard(icon: "lock.shield", title: "End-to-end encryption",
                   blurb: "Encrypt your synced data so only your devices can read it — the server stores ciphertext it cannot open. Your data already synced stays; new syncs go encrypted.") {
            VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                if let phrase = e2ePhrase {
                    phraseDisplay(phrase)
                } else if store.e2eEnabled && store.e2eLocked {
                    lockedSection
                } else if store.e2eEnabled {
                    enabledSection
                } else {
                    offSection
                }
            }
        }
        .task { await store.refreshE2e() }
        .confirmationDialog("Turn on end-to-end encryption?",
                            isPresented: $showE2eEnableConfirm, titleVisibility: .visible) {
            Button("Turn on end-to-end encryption") {
                Task {
                    if let phrase = await store.enableE2e() {
                        e2ePhrase = phrase
                    }
                }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("You'll get a 16-word recovery phrase — it's the ONLY way back in on a new device or reinstall. MOVA can't recover it for you. Data already synced stays readable to MOVA; only future syncs are encrypted end-to-end.")
        }
        .confirmationDialog("Turn off end-to-end encryption?",
                            isPresented: $showE2eDisableConfirm, titleVisibility: .visible) {
            Button("Turn off end-to-end encryption", role: .destructive) {
                Task {
                    if let failure = await store.disableE2e() {
                        unlockError = failure
                    }
                }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Encrypted rows on the server are deleted — they can't be decrypted without your key anyway. Synced data stays in the standard encrypted-at-rest tier. You can turn this back on any time with a new phrase.")
        }
    }

    /// The "turn on" entry point.
    private var offSection: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space2) {
            MovaButton(store.e2eBusy ? "Working…" : "Turn on end-to-end encryption",
                       systemImage: "lock.fill", kind: .primary, fullWidth: true) {
                showE2eEnableConfirm = true
            }
            .disabled(store.e2eBusy)
        }
    }

    /// Enabled + unlocked: status + the disable path. Disabling is offered
    /// only when this device holds the DEK (FR-07); a locked device must
    /// enter the phrase first.
    private var enabledSection: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space2) {
            Label("End-to-end encryption is on", systemImage: "checkmark.shield.fill")
                .font(StrandFont.caption)
                .foregroundStyle(StrandPalette.statusPositive)
            Text("New syncs upload as ciphertext — the server can't read them. Synced data from before you turned this on stays in the standard tier. Coaches and shared links see only that earlier data.")
                .font(StrandFont.caption)
                .foregroundStyle(StrandPalette.textTertiary)
            MovaButton("Turn off end-to-end encryption", kind: .secondary) {
                showE2eDisableConfirm = true
            }
            .disabled(store.e2eBusy)
        }
    }

    /// Enabled + locked (bundle exists, this device has no DEK): sync is
    /// paused until the phrase unlocks the key (FR-04/FR-06).
    private var lockedSection: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space2) {
            Label("Sync paused — encryption locked", systemImage: "lock.fill")
                .font(StrandFont.caption)
                .foregroundStyle(StrandPalette.statusWarning)
            Text("This account uses end-to-end encryption but this device doesn't have the key. Enter your 16-word recovery phrase to resume syncing.")
                .font(StrandFont.caption)
                .foregroundStyle(StrandPalette.textTertiary)
            TextField("Recovery phrase — 16 words separated by spaces", text: $unlockPhrase)
                .syncFieldChrome()
            MovaButton(store.e2eBusy ? "Unlocking…" : "Unlock encryption",
                       systemImage: "key.fill", kind: .primary, fullWidth: true) {
                let words = unlockPhrase.split(separator: " ").map(String.init)
                Task {
                    unlockError = await store.unlockE2e(words: words)
                    if unlockError == nil { unlockPhrase = "" }
                }
            }
            .disabled(store.e2eBusy || unlockPhrase.split(separator: " ").count != 16)
            if let failure = unlockError {
                Text(failure)
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.statusCritical)
            }
        }
    }

    /// The generated 16-word phrase — shown exactly once, right after the
    /// bundle lands server-side. The words leave memory when the user
    /// confirms; there is no "show again".
    private func phraseDisplay(_ words: [String]) -> some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space2) {
            Text("Your recovery phrase — write it down now")
                .font(StrandFont.caption)
                .foregroundStyle(StrandPalette.statusWarning)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())],
                      spacing: MovaMetrics.space2) {
                ForEach(Array(words.enumerated()), id: \.offset) { i, word in
                    HStack(spacing: MovaMetrics.space1) {
                        Text("\(i + 1).")
                            .font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textTertiary)
                            .frame(width: 20, alignment: .trailing)
                        Text(word)
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(StrandPalette.textPrimary)
                    }
                }
            }
            .padding(MovaMetrics.space3)
            .background(StrandPalette.surfaceRaised)
            .clipShape(RoundedRectangle(cornerRadius: MovaMetrics.space2, style: .continuous))
            Text("Keep it somewhere safe and offline — MOVA never sees it and can't recover it. Without it, a new device or reinstall can't unlock your encrypted data.")
                .font(StrandFont.caption)
                .foregroundStyle(StrandPalette.textTertiary)
            MovaButton("I've written it down", kind: .primary, fullWidth: true) {
                e2ePhrase = nil
            }
        }
    }

    private var shareCard: some View {
        SyncSectionCard(icon: "link", title: "Sharing",
                   blurb: "Create a read-only link for a coach or partner. Anyone with a link can view your last 30 days of recovery, strain, sleep and workouts — no sign-in needed. Revoke it any time.") {
            VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                TextField("Label (e.g. Coach Sam)", text: $shareLabel)
                    .syncFieldChrome()
                MovaButton(store.sharesBusy ? "Working…" : "Create link",
                           systemImage: "link.badge.plus", kind: .primary, fullWidth: true) {
                    let label = shareLabel.trimmingCharacters(in: .whitespacesAndNewlines)
                    Task {
                        if let created = await store.createShare(
                            label: label.isEmpty ? nil : label, expiresInDays: nil) {
                            createdShareURL = created.url
                            shareLabel = ""
                        }
                    }
                }
                .disabled(store.sharesBusy)

                if let url = createdShareURL {
                    VStack(alignment: .leading, spacing: MovaMetrics.space2) {
                        Text("Link created — copy it now; the full link is never shown again.")
                            .font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.statusWarning)
                        Text(url)
                            .font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textSecondary)
                            .textSelection(.enabled)
                        MovaButton("Copy link", systemImage: "doc.on.doc", kind: .secondary) {
                            PlatformPasteboard.copy(url)
                        }
                    }
                }

                let live = store.shares.filter(\.isLive)
                if !live.isEmpty {
                    ForEach(live, id: \.id) { share in
                        HStack(spacing: MovaMetrics.space2) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(share.label?.isEmpty == false ? share.label! : "Shared link")
                                    .font(StrandFont.caption)
                                    .foregroundStyle(StrandPalette.textPrimary)
                                Text(shareSubtitle(share))
                                    .font(StrandFont.caption)
                                    .foregroundStyle(StrandPalette.textTertiary)
                            }
                            Spacer()
                            MovaButton("Revoke", kind: .tertiary) {
                                shareToRevoke = share
                            }
                        }
                    }
                } else if createdShareURL == nil {
                    Text("No share links yet.")
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textTertiary)
                }
            }
        }
        .task { await store.refreshShares() }
        .confirmationDialog("Revoke this share link?", isPresented: revokeDialogPresented,
                            titleVisibility: .visible) {
            Button("Revoke", role: .destructive) {
                if let share = shareToRevoke {
                    Task { _ = await store.revokeShare(id: share.id) }
                }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Anyone holding it loses access immediately. You can create a new link any time.")
        }
    }

    private var revokeDialogPresented: Binding<Bool> {
        Binding(get: { shareToRevoke != nil }, set: { if !$0 { shareToRevoke = nil } })
    }

    private func shareSubtitle(_ share: ShareLinkInfo) -> String {
        var parts: [String] = []
        if let created = share.createdAt {
            parts.append(String(localized: "created \(Date(timeIntervalSince1970: Double(created) / 1000).formatted(date: .abbreviated, time: .omitted))"))
        }
        if let seen = share.lastAccessedAt {
            parts.append(String(localized: "viewed \(Date(timeIntervalSince1970: Double(seen) / 1000).formatted(date: .abbreviated, time: .omitted))"))
        } else {
            parts.append(String(localized: "never viewed"))
        }
        return parts.joined(separator: " · ")
    }

    /// Spec 035 — the per-stream status surface: a collapsed-by-default
    /// disclosure listing every catalog stream with its derived state. The
    /// `.task` refresh runs when the card appears (signed-in only — the card
    /// itself is gated on `store.isSignedIn`), fetching `status()` once per
    /// open; failures degrade to cursor-only states.
    private var streamDisclosure: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space2) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { streamsExpanded.toggle() }
            } label: {
                HStack(spacing: MovaMetrics.space2) {
                    Image(systemName: streamsExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(StrandPalette.textTertiary)
                        .accessibilityHidden(true)
                    Text("Per-stream sync")
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textSecondary)
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if streamsExpanded {
                ForEach(store.streamStatuses, id: \.id) { streamRow($0) }
            }
        }
        .task { await store.refreshStreamStatuses() }
    }

    private func streamRow(_ status: SyncStreamStatus) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: MovaMetrics.space2) {
                Text(streamTitle(status.id))
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textPrimary)
                Spacer()
                streamChip(status)
            }
            if status.state == .attention, let failure = status.error {
                // Verbatim coordinator diagnostic ("upload:hr_sample:HTTP 429")
                // — not localized.
                Text(failure)
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.statusCritical)
                    .textSelection(.enabled)
            } else if let detail = streamDetail(status) {
                Text(detail)
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .textSelection(.enabled)
            }
        }
        .padding(.vertical, 2)
    }

    private func streamChip(_ status: SyncStreamStatus) -> some View {
        let (text, color): (LocalizedStringKey, Color) = switch status.state {
        case .synced: ("Synced", StrandPalette.statusPositive)
        case .pending: ("Pending", StrandPalette.statusWarning)
        case .attention: ("Attention", StrandPalette.statusCritical)
        case .neverSynced: ("Not synced yet", StrandPalette.textTertiary)
        }
        return Text(text)
            .font(StrandFont.caption)
            .foregroundStyle(color)
    }

    /// The secondary line under a stream row — the reason it is `pending`,
    /// or the server-side row count when synced (`attention` renders its
    /// error verbatim instead).
    private func streamDetail(_ status: SyncStreamStatus) -> LocalizedStringKey? {
        switch status.state {
        case .attention: return nil
        case .pending:
            switch status.pendingReason {
            case .serverNewer: return "Server has newer data"
            case .localNewer: return "Local changes waiting"
            case nil: return nil
            }
        case .synced:
            guard let rows = status.serverRows else { return "Up to date" }
            return "\(rows) rows on server"
        case .neverSynced:
            return "No data yet"
        }
    }

    /// Spec §"Stream catalog" labels — literals so the catalog extractor sees
    /// them; the `id → label` map is UI-only (not part of the parity twin).
    private func streamTitle(_ id: String) -> LocalizedStringKey {
        switch id {
        case "heart": return "Heart rate"
        case "sleep": return "Sleep"
        case "workouts": return "Workouts"
        case "activity": return "Activity"
        case "vitals": return "Vitals"
        case "scores": return "Metrics"
        case "body": return "Body & food"
        case "lift": return "Lift Log"
        case "devices": return "Devices"
        case "journal": return "Journal"
        default: return "App events"
        }
    }

    private var changePasswordSheet: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Change password").font(StrandFont.title2)
                    .foregroundStyle(StrandPalette.textPrimary)
                Spacer()
                Button { showChangePassword = false } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(StrandPalette.textTertiary)
                }
                .buttonStyle(.plain)
            }
            .padding(20)
            Divider().overlay(StrandPalette.hairline)
            VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                SecureField("Current password", text: $currentPassword)
                    .syncFieldChrome()
                SecureField("New password (8+ characters)", text: $newPassword)
                    .syncFieldChrome()
                MovaButton("Update password", systemImage: "checkmark", kind: .primary, fullWidth: true) {
                    Task {
                        if let failure = await store.changePassword(current: currentPassword, new: newPassword) {
                            error = failure
                        } else {
                            showChangePassword = false
                            info = "Password updated."
                        }
                    }
                }
                .disabled(currentPassword.isEmpty || newPassword.count < 8)
            }
            .padding(20)
            Spacer()
        }
        .background(StrandPalette.surfaceBase.ignoresSafeArea())
    }
}

// MARK: - Provider chip

/// The "Signed in with …" badge (spec §3.1): renders from the `auth.providers`
/// list cached beside the tokens, so it works offline and updates whenever the
/// account refresh rewrites the cache. Shared between the account sheet and the
/// unified Settings "Profile & account" header.
struct ProviderChip: View {
    let providers: [String]

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
            Text(title)
        }
        .font(StrandFont.caption)
        .foregroundStyle(StrandPalette.accent)
        .padding(.horizontal, MovaMetrics.space2 + 2)
        .padding(.vertical, 3)
        .background(Capsule(style: .continuous).fill(StrandPalette.accentMuted))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
    }

    private var icon: String {
        if providers.contains("google") { return "g.circle.fill" }   // same glyph as the OAuth button
        if providers.contains("apple") { return "apple.logo" }
        return "envelope.fill"                                        // password-only account
    }

    private var title: String {
        let google = providers.contains("google"), apple = providers.contains("apple")
        if google && apple { return String(localized: "Signed in with Google & Apple") }
        if google { return String(localized: "Signed in with Google") }
        if apple { return String(localized: "Signed in with Apple") }
        return String(localized: "Signed in with Email")
    }
}

// MARK: - Private building blocks (same card language as SettingsSection,
// which stays private to SettingsView)

private struct SyncSectionCard<Content: View>: View {
    let icon: String
    let title: LocalizedStringKey
    let blurb: LocalizedStringKey
    @ViewBuilder var content: () -> Content

    var body: some View {
        StrandCard(padding: MovaMetrics.space5) {
            VStack(alignment: .leading, spacing: MovaMetrics.space4) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Account").strandOverline()
                    HStack(spacing: MovaMetrics.space2 + 2) {
                        Image(systemName: icon)
                            .foregroundStyle(StrandPalette.accent)
                            .accessibilityHidden(true)
                        Text(title)
                            .font(StrandFont.title2)
                            .foregroundStyle(StrandPalette.textPrimary)
                    }
                }
                Text(blurb)
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                content()
            }
        }
    }
}

private struct AttestRow: View {
    let text: String
    @Binding var isOn: Bool

    var body: some View {
        Button { isOn.toggle() } label: {
            HStack(alignment: .top, spacing: MovaMetrics.space2 + 2) {
                Image(systemName: isOn ? "checkmark.square.fill" : "square")
                    .foregroundStyle(isOn ? StrandPalette.accent : StrandPalette.textTertiary)
                Text(text)
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Rounded, neutral field chrome matching the card language — hairline edge,
/// inset surface fill, body font. A plain modifier rather than a
/// `TextFieldStyle` so it also fits `SecureField`.
private struct SyncFieldChrome: ViewModifier {
    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(StrandFont.body)
            .foregroundStyle(StrandPalette.textPrimary)
            .padding(.horizontal, 12)
            .frame(height: MovaMetrics.controlHeight)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(StrandPalette.surfaceInset)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(StrandPalette.hairline, lineWidth: 1)
                    )
            )
    }
}

private extension View {
    func syncFieldChrome() -> some View { modifier(SyncFieldChrome()) }
}

/// What the "This device" card shows. Same hardware-identifier trick as
/// `IOSDiagnostics.machineIdentifier()` (`uname` → `utsname.machine`); on the
/// Simulator it reports the host arch, which is fine — it's a label, not a key.
private enum SyncDeviceIdentity {
    static var name: String {
        #if os(iOS)
        return UIDevice.current.name
        #else
        return Host.current().localizedName ?? "This Mac"
        #endif
    }

    static var model: String {
        var systemInfo = utsname()
        uname(&systemInfo)
        let machine = withUnsafeBytes(of: &systemInfo.machine) { raw -> String in
            String(cString: raw.bindMemory(to: CChar.self).baseAddress!)
        }
        return machine.isEmpty ? "unknown" : machine
    }

    static var systemVersion: String {
        #if os(iOS)
        return "iOS \(UIDevice.current.systemVersion)"
        #else
        return "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)"
        #endif
    }

    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }
}
