import SwiftUI
import StrandDesign

// MARK: - MOVA settings: strap name, log and syncing

struct SettingsStrapPage: View {
    let model: AppModel
    @AppStorage(ScreenIdle.strapSyncKeepAwakeKey) private var syncKeepScreenOn = false

    var body: some View {
        SettingsPage(settingsText("Strap")) {
            SettingsNote(settingsText("MOVA pairs directly with your WHOOP over Bluetooth: no WHOOP app, no cloud."))
            SettingsStrapName(model: model)
#if DEBUG
            // Raw strap log — development builds only; hidden in production.
            NeoSectionTitle("Strap log")
            log
#endif
            NeoSectionTitle("Syncing")
            SettingsRows {
                SettingsSwitch(title: settingsText("Keep screen on while syncing"),
                               note: settingsText("Holds the screen awake while MOVA pulls stored history from your strap, so you can watch a long sync finish without the phone locking. Only applies while a sync is running and MOVA is open. The screen sleeps normally the rest of the time. It uses a bit more battery while the screen stays on."),
                               isOn: $syncKeepScreenOn)
            }
        }
    }

    #if DEBUG
    private var log: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            SettingsBody(settingsText("Grab this when you report a bug. It shows what the app saw. The full live log is also on the Live screen."))
            SettingsButtons {
                Button("Copy") { PlatformPasteboard.copy(model.live.exportableLogText()) }
                    .buttonStyle(SettingsButtonStyle())
                Button("Save…") {
                    Task {
                        let extra = await DebugDataDiagnostics.dynamicLines(repo: model.repo)
                        FileExport.exportText(model.live.exportableLogText(extraHeaderLines: extra),
                                              suggestedName: FileExport.timestampedName("mova-strap-log", ext: "txt"))
                    }
                }
                .buttonStyle(SettingsButtonStyle(tone: .grey))
            }
        }
        .neoBlock()
    }
    #endif
}

/// The name a WHOOP 4.0 shows over Bluetooth. The 5/MG has no such command, so it never sees this.
private struct SettingsStrapName: View {
    let model: AppModel
    @EnvironmentObject private var live: LiveState
    @AppStorage("selectedWhoopModel") private var selectedWhoopModelRaw = WhoopModel.whoop4.rawValue
    @State private var draft = ""
    @FocusState private var typing: Bool

    var body: some View {
        if selectedWhoopModelRaw == WhoopModel.whoop4.rawValue {
            VStack(alignment: .leading, spacing: 10) {
                Text("Strap name").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                if live.connected {
                    Text(live.advertisingName ?? "–").font(NeoStyle.tileNumber)
                        .foregroundStyle(StrandPalette.textPrimary).lineLimit(1).minimumScaleFactor(0.6)
                        .accessibilityLabel("Current: \(live.advertisingName ?? "—")")
                    TextField("New strap name", text: $draft)
                        .font(NeoStyle.body).foregroundStyle(StrandPalette.textPrimary)
                        .autocorrectionDisabled()
                        .focused($typing)
                        .padding(.horizontal, MovaMetrics.space4)
                        .frame(minHeight: 48)
                        .background(StrandPalette.surfaceRaised, in: Capsule())
                        .accessibilityLabel("New strap name")
                    Button("Rename") {
                        typing = false
                        model.ble.renameStrap(draft)
                    }
                    .buttonStyle(SettingsButtonStyle())
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if let status = live.renameStatus {
                        Text(status.neoNamed).font(NeoStyle.label).foregroundStyle(StrandPalette.textPrimary)
                    }
                } else {
                    SettingsBody(settingsText("Connect your strap to see its name and change it."))
                }
                SettingsBody(settingsText("Changes the Bluetooth name your WHOOP 4.0 advertises (what you see when pairing). The strap reboots to apply, so the new name appears the next time it connects. WHOOP 4.0 only."))
            }
            .neoBlock(.charge, radius: NeoStyle.heroRadius)
        }
    }
}
