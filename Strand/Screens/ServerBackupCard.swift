import SwiftUI
import StrandDesign

/// Server-side .movabak backup slot (spec 038): one whole-database backup per
/// account, envelope-encrypted at rest. Signed-out users never see this card —
/// the account sheet owns the sign-in path.
///
/// Owns its own `HostedSyncStore` (the convention: surfaces create one rather
/// than share) and refreshes the slot meta on appear. Restore reuses the same
/// destructive-confirm + relaunch outcome as a file restore.
struct ServerBackupCard: View {
    @StateObject private var store: HostedSyncStore
    private let repo: Repository

    @State private var error: String?
    @State private var info: String?
    @State private var confirmRestore = false
    @State private var confirmDelete = false
    @State private var confirmOversize = false

    init(repo: Repository) {
        self.repo = repo
        _store = StateObject(wrappedValue: HostedSyncStore { await repo.syncLocalDataSource() })
    }

    var body: some View {
        if store.isSignedIn {
            card
                .onAppear {
                    store.reloadSession()
                    Task { await store.refreshServerBackup() }
                }
                .alert(String(localized: "Restore the server backup?"), isPresented: $confirmRestore) {
                    Button(String(localized: "Replace all data"), role: .destructive) { runRestore(allowOversize: false) }
                    Button(String(localized: "Cancel"), role: .cancel) {}
                } message: {
                    Text(String(localized: "Replace all current data on this device with the server backup? This cannot be undone."))
                }
                .alert(String(localized: "Backup is larger than the restore limit"), isPresented: $confirmOversize) {
                    Button(String(localized: "Restore anyway"), role: .destructive) { runRestore(allowOversize: true) }
                    Button(String(localized: "Cancel"), role: .cancel) {}
                } message: {
                    Text(String(localized: "The stored backup is bigger than MOVA restores without asking. Restore it anyway?"))
                }
                .alert(String(localized: "Delete the server backup?"), isPresented: $confirmDelete) {
                    Button(String(localized: "Delete"), role: .destructive) { runDelete() }
                    Button(String(localized: "Cancel"), role: .cancel) {}
                } message: {
                    Text(String(localized: "Remove the backup stored on MOVA's servers? Row sync is unaffected."))
                }
        }
    }

    private var card: some View {
        StrandCard(padding: 20) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Server backup")
                    .font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                Text(metaLine)
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                // FR-08: honest security posture — at-rest envelope encryption,
                // not E2E (spec 010 owns that). Plain words, no hedging.
                Text("Stored encrypted at rest on MOVA's servers. MOVA holds the keys, so it is not end-to-end encrypted.")
                    .font(StrandFont.caption).foregroundStyle(StrandPalette.accent)
                    .fixedSize(horizontal: false, vertical: true)
                if let error {
                    Text(error).font(StrandFont.caption).foregroundStyle(StrandPalette.statusCritical)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let info {
                    Text(info).font(StrandFont.caption).foregroundStyle(StrandPalette.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 10) {
                    if store.serverBackupBusy {
                        MovaButton("Working…", systemImage: "icloud.and.arrow.up",
                                   kind: .secondary) {}
                            .disabled(true)
                    } else {
                        MovaButton("Upload now", systemImage: "icloud.and.arrow.up",
                                   kind: .secondary) { runUpload() }
                    }
                    MovaButton("Restore…", systemImage: "arrow.uturn.backward",
                               kind: .secondary) { confirmRestore = true }
                        .disabled(store.serverBackupBusy || store.serverBackup == nil)
                    if store.serverBackup != nil {
                        MovaButton("Delete", systemImage: "trash", kind: .tertiary) {
                            confirmDelete = true
                        }
                            .disabled(store.serverBackupBusy)
                    }
                }
            }
        }
    }

    private var metaLine: String {
        if let meta = store.serverBackup {
            let when = relativeTime(meta.uploadedAt)
            let size = ByteCountFormatter.string(fromByteCount: meta.bytes, countStyle: .file)
            if let label = meta.deviceLabel, !label.isEmpty {
                return String(localized: "Saved \(when) · \(size) · from \(label)")
            }
            return String(localized: "Saved \(when) · \(size)")
        }
        return String(localized: "No server backup yet.")
    }

    // MARK: - Ops

    private func runUpload() {
        error = nil; info = nil
        Task {
            let failure = await store.uploadServerBackup {
                await repo.checkpointForBackup()
            }
            if let failure { error = failure }
            else { info = String(localized: "Server backup saved.") }
        }
    }

    private func runRestore(allowOversize: Bool) {
        error = nil; info = nil
        Task {
            switch await store.restoreServerBackup(allowOversize: allowOversize) {
            case .imported:
                info = String(localized: "Restored. Fully quit and reopen MOVA to load it.")
            case .restoreTooLarge:
                confirmOversize = true
            case .failure(let message):
                error = message
            case .cancelled:
                break
            case .exported, .exportedOversize:
                error = String(localized: "Couldn't restore the server backup.")
            }
        }
    }

    private func runDelete() {
        error = nil; info = nil
        Task {
            if let failure = await store.deleteServerBackup() {
                error = failure
            } else {
                info = String(localized: "Server backup deleted.")
            }
        }
    }

    private func relativeTime(_ ms: Int64) -> String {
        RelativeDateTimeFormatter().localizedString(
            for: Date(timeIntervalSince1970: Double(ms) / 1000.0), relativeTo: Date())
    }
}
