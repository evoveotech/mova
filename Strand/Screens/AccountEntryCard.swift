import SwiftUI
import StrandDesign

/// Account entry-point surfaces. The Account & sync screen used to be
/// reachable only through Settings → "Account & sync" (three taps deep); these
/// cards give the optional sign-in a first-class, visible home while keeping
/// the local-first promise — every card says plainly the app works without an
/// account.
///
/// Two placements, same destination (`HostedSyncView` as a sheet):
/// - `AccountEntryCard` — a permanent row pinned at the top of the More index.
/// - `AccountUpsellCard` — a one-time, dismissible card on Today that renders
///   only while signed out.
///
/// Each surface owns its own `HostedSyncStore` (cheap — it only reads the
/// persisted session on init); the sheet owns another. `store.reloadSession()`
/// on sheet-dismiss keeps the row's label honest after sign-in/out.
///
/// Mirrored on Android: the More-index row twin belongs in `AppRoot`'s More
/// list, the Today upsell in `TodayScreen`; share the `AccountUpsellPrefs`
/// key so a dismissal on one platform reads the same on the other.
enum AccountUpsellPrefs {
    /// Dismissal flag for the Today upsell — the user asked it to leave, so it
    /// never reappears (unlike a nag cadence). Key is platform-neutral for the
    /// Android twin.
    static let dismissedKey = "mova.accountUpsell.dismissed"
}

// MARK: - Shared row

/// The one tappable row both cards render: account icon + state-aware label +
/// chevron, in the standard More/Settings row idiom.
private struct AccountEntryRow: View {
    let store: HostedSyncStore

    private var title: String {
        if !store.isSignedIn { return "MOVA account" }
        if let name = store.displayName, !name.isEmpty { return name }
        return store.email ?? "MOVA account"
    }

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: store.isSignedIn
                  ? "person.crop.circle.badge.checkmark"
                  : "person.crop.circle.badge.plus")
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(StrandPalette.accent)
                .frame(width: 26, alignment: .center)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(StrandFont.body)
                    .foregroundStyle(StrandPalette.textPrimary)
                Text(store.isSignedIn
                     ? "Signed in — syncing across your devices"
                     : "Sign in to sync your data across devices")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(StrandPalette.textTertiary)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 56)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

// MARK: - More index card

/// Pinned at the top of the More index — the account's permanent, one-tap
/// home. A plain `Button` (not a `NavigationLink`) because `HostedSyncView`
/// carries its own close chrome and is presented as a sheet, matching how
/// Settings opens it.
struct AccountEntryCard: View {
    @StateObject private var store: HostedSyncStore
    @State private var showAccount = false
    private let repo: Repository

    init(repo: Repository) {
        self.repo = repo
        _store = StateObject(wrappedValue: HostedSyncStore { await repo.syncLocalDataSource() })
    }

    var body: some View {
        Button { showAccount = true } label: {
            MovaCard(padding: 0) { AccountEntryRow(store: store) }
        }
        .buttonStyle(.plain)
        .accessibilityHint("Double tap to open account and sync")
        // The store reads the persisted session once at init; a read taken while iOS protected data
        // was unavailable (early post-install/reboot window) latches signed-out for the app lifetime,
        // so re-read on every appear — the same refresh the sheet-dismiss path already performs.
        .onAppear { store.reloadSession() }
        .sheet(isPresented: $showAccount, onDismiss: { store.reloadSession() }) {
            HostedSyncView(repo: repo, onClose: { showAccount = false })
        }
    }
}

// MARK: - Today upsell

/// The signed-out nudge on Today — renders above the reorderable sections so
/// it's seen on app open, but self-erases the moment an account exists and
/// stays gone once dismissed. Copy avoids pressure: the account is optional
/// and the app works fully without it.
struct AccountUpsellCard: View {
    @AppStorage(AccountUpsellPrefs.dismissedKey) private var dismissed = false
    @StateObject private var store: HostedSyncStore
    @State private var showAccount = false
    private let repo: Repository

    init(repo: Repository) {
        self.repo = repo
        _store = StateObject(wrappedValue: HostedSyncStore { await repo.syncLocalDataSource() })
    }

    var body: some View {
        if !dismissed && !store.isSignedIn {
            StrandCard(padding: MovaMetrics.space5) {
                VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                    HStack(alignment: .top, spacing: MovaMetrics.space3) {
                        Image(systemName: "person.crop.circle.badge.plus")
                            .font(.title3)
                            .foregroundStyle(StrandPalette.accent)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("One account, every device")
                                .font(StrandFont.subhead)
                                .foregroundStyle(StrandPalette.textPrimary)
                            Text("Sign in and your recovery, sleep and history follow you to any device — and restore on reinstall.")
                                .font(StrandFont.caption)
                                .foregroundStyle(StrandPalette.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 4)
                        Button { dismissed = true } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(StrandPalette.textTertiary)
                                .frame(width: 28, height: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Dismiss account suggestion")
                    }
                    MovaButton("Set up account & sync", systemImage: "arrow.right.circle",
                               kind: .primary, fullWidth: true) {
                        showAccount = true
                    }
                    Text("Optional — MOVA works fully without it.")
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textTertiary)
                }
            }
            .onAppear { store.reloadSession() }
            .sheet(isPresented: $showAccount, onDismiss: { store.reloadSession() }) {
                HostedSyncView(repo: repo, onClose: { showAccount = false })
            }
        }
    }
}
