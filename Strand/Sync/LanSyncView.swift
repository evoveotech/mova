import SwiftUI
import StrandDesign

/// Local Wi-Fi Sync settings. On macOS this shows a toggle to run the sync server; on iOS
/// it shows a "Sync to Mac" button that discovers the Mac on the local network and pushes
/// a `.noopbak` snapshot. Both devices must be on the same Wi-Fi.
struct LanSyncView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScreenScaffold(
            title: "Local Wi-Fi Sync",
            subtitle: "Sync your NOOP data between your iPhone and Mac over your local Wi-Fi network. No cloud, no account — just both devices on the same network."
        ) {
            VStack(alignment: .leading, spacing: NoopMetrics.sectionGap) {
                #if os(macOS)
                serverCard
                #else
                clientCard
                #endif
            }
        }
    }

    // MARK: - macOS (server)

    #if os(macOS)
    @StateObject private var server = LanSyncServer(checkpoint: { await AppModel.shared?.repo.checkpointForBackup() ?? false })

    private var serverCard: some View {
        StrandCard(padding: 20, tint: server.isRunning ? StrandPalette.accent : nil) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Sync server")
                            .font(StrandFont.body).foregroundStyle(StrandPalette.textPrimary)
                        Text("When enabled, your Mac is discoverable on your local Wi-Fi. Your iPhone can push its data here.")
                            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Toggle("Sync server", isOn: Binding(
                        get: { server.isRunning },
                        set: { on in on ? server.start() : server.stop() }
                    ))
                    .labelsHidden().toggleStyle(.switch).tint(StrandPalette.accent)
                }

                if server.isRunning {
                    HStack(spacing: 8) {
                        Image(systemName: "wifi")
                            .foregroundStyle(StrandPalette.accent)
                            .accessibilityHidden(true)
                        Text("Listening on local network — open NOOP on your iPhone and tap Sync to Mac.")
                            .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                    }
                }

                if server.isRestoring {
                    HStack(spacing: NoopMetrics.space2) {
                        ProgressView().controlSize(.small)
                        Text("Restoring data from iPhone…")
                            .font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.textSecondary)
                    }
                }

                if let status = server.lastStatus {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(StrandPalette.accent)
                            .accessibilityHidden(true)
                        Text(status)
                            .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                    }
                    if let date = server.lastReceivedAt {
                        Text(date, style: .relative)
                            .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                    }
                }

                Text("After a sync, quit and reopen NOOP on your Mac for the data to appear.")
                    .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear {
            if UserDefaults.standard.bool(forKey: LanSyncServer.enabledKey) {
                server.start()
            }
        }
        .onDisappear {
            // Keep the server running if the user enabled it — just stop the view's reference.
        }
    }
    #endif

    // MARK: - iOS (client)

    #if os(iOS)
    @StateObject private var client = LanSyncClient(checkpoint: { await AppModel.shared?.repo.checkpointForBackup() ?? false })

    private var clientCard: some View {
        StrandCard(padding: 20) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Sync to Mac")
                    .font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)

                Text("Make sure NOOP on your Mac is open and the sync server is enabled in Settings → Local Wi-Fi Sync. Both devices must be on the same Wi-Fi.")
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)

                if let host = client.discoveredHost {
                    HStack(spacing: 8) {
                        Image(systemName: "macbook")
                            .foregroundStyle(StrandPalette.accent)
                            .accessibilityHidden(true)
                        Text("Found: \(host)")
                            .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                    }
                } else if client.isScanning {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Looking for your Mac…")
                            .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                    }
                } else {
                    Text("No Mac found yet.")
                        .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                }

                NoopButton(client.isUploading ? "Syncing…" : "Sync to Mac",
                           systemImage: "arrow.up.arrow.down",
                           kind: .primary, fullWidth: true) {
                    if client.discoveredHost == nil {
                        client.startScanning()
                    }
                    Task { await client.syncNow() }
                }
                .disabled(client.isUploading || client.discoveredHost == nil)

                if let msg = client.lastSyncMessage {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: msg.contains("Synced") ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(msg.contains("Synced") ? StrandPalette.accent : .orange)
                            .accessibilityHidden(true)
                        Text(msg)
                            .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if let date = client.lastSyncDate {
                    Text("Last synced: \(date.formatted(date: .abbreviated, time: .shortened))")
                        .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                }
            }
        }
        .onAppear { client.startScanning() }
        .onDisappear { client.stopScanning() }
    }
    #endif
}
