import SwiftUI
import StrandDesign
import WhoopProtocol

// MARK: - Devices page: notes, help and the small sheets

struct DevicePending: View {
    var body: some View {
        SettingsWarning(title: String(localized: "Getting your devices ready"),
                        text: String(localized: "Your paired bands will appear here in a moment."),
                        symbol: "clock", hue: .charge)
    }
}

/// The strap's own re-pair guide, with its numbered lines drawn as steps.
struct DeviceRepairGuide: View {
    let guide: String

    var body: some View {
        let lines = guide.neoNamed.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let steps = lines.filter { Self.step($0) != nil }.compactMap(Self.step)
        let lead = lines.filter { Self.step($0) == nil }.joined(separator: "\n")
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            HStack(alignment: .top, spacing: MovaMetrics.space3) {
                NeoSpot("exclamationmark.triangle", hue: .warm, size: 44)
                SettingsWords(title: String(localized: "Can't connect: your strap's pairing was reset"), note: lead)
            }
            .accessibilityElement(children: .combine)
            if !steps.isEmpty { DataSteps(steps: steps, hue: .warm) }
        }
        .neoBlock(.warm)
    }

    /// "2. Do this" as "Do this".
    private static func step(_ line: String) -> String? {
        guard let dot = line.firstIndex(of: "."), Int(line[..<dot]) != nil else { return nil }
        return line[line.index(after: dot)...].trimmingCharacters(in: .whitespaces)
    }
}

struct DeviceSwitchNote: View {
    var body: some View {
        SettingsNote(String(localized: "Making a band active only changes where new live data comes from. Your history stays exactly as it is. If you remove your active strap, you pick a new one or leave none active."))
    }
}

struct DevicePrimaryNote: View {
    var body: some View {
        SettingsNote(settingsText("WHOOP is MOVA's primary, fully-supported band. Other heart-rate straps have limited support: they stream live heart rate and HRV with limited history sync, but not WHOOP's deeper sleep and recovery data."))
    }
}

struct DeviceRemovedNote: View {
    var body: some View {
        SettingsNote(String(localized: "Deleting its data can't be undone. Forgetting it also deletes its data and takes it off this list. You can pair the strap again to pull its recent history back."))
    }
}

/// A research tool's raw reply, to read or copy.
struct DeviceProbeResult: View {
    let title: String
    let note: String?
    /// The words to show while the strap has not answered. Nil once it has.
    let waiting: String?
    let text: String
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space4) {
            Text(title).font(NeoStyle.sectionTitle).foregroundStyle(StrandPalette.textPrimary)
                .accessibilityAddTraits(.isHeader)
            if let note {
                Text(note).font(NeoStyle.bodyStrong).foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .neoBlock(.warm, radius: NeoStyle.factRadius, padding: 14)
            }
            ScrollView {
                Text(waiting ?? text).font(waiting == nil ? StrandFont.mono : NeoStyle.body)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .neoBlock()
            }
            SettingsButtons {
                if waiting == nil {
                    Button("Copy") { PlatformPasteboard.copy(text) }.buttonStyle(SettingsButtonStyle(tone: .white))
                }
                Button("Close", action: onClose).buttonStyle(SettingsButtonStyle(tone: .dark))
            }
        }
        .padding(MovaMetrics.space4)
        .background(StrandPalette.surfaceBase.ignoresSafeArea())
    }
}

/// The wrist choice for the ECG tool. It is written to the strap and stays there, so it has its own page.
struct DeviceWristPage: View {
    let onPick: (Whoop5Ecg.WristSelection) -> Void
    let onCancel: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MovaMetrics.space4) {
                Text("Which wrist do you wear it on?").font(NeoStyle.sectionTitle)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text("This one is different from the other ECG controls: it is a setting written to the strap, and it stays there after you disconnect until you change it again.")
                    .font(NeoStyle.bodyStrong).foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .neoBlock(.warm)
                SettingsBody(settingsText("Which value means “left” and which means “right” comes from WHOOP's own app and the strap firmware, not from a strap MOVA has tested. You can send it again with the other choice at any time, and it changes nothing about your recorded data."))
                SettingsButtons {
                    Button("Left wrist") { onPick(.left) }.buttonStyle(SettingsButtonStyle(tone: .dark))
                    Button("Right wrist") { onPick(.right) }.buttonStyle(SettingsButtonStyle(tone: .dark))
                }
                Button("Cancel", role: .cancel, action: onCancel).buttonStyle(SettingsButtonStyle(tone: .grey))
            }
            .padding(MovaMetrics.space4)
        }
        .background(StrandPalette.surfaceBase.ignoresSafeArea())
    }
}
