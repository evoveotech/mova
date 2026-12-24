import SwiftUI
import StrandDesign

// MARK: - Data sources page (iPhone)
//
// How each source looks. The imports, their limits and the delete question stay in DataSourcesView.

struct DataSourcesIntro: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Everything stays on \(Platform.deviceNounPhrase).").font(NeoStyle.sectionTitle)
                .foregroundStyle(StrandPalette.textPrimary)
            Text("Bring your history in once, then it's yours.").font(NeoStyle.body)
                .foregroundStyle(StrandPalette.textSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, MovaMetrics.space1)
    }
}

struct DataWhoopBlock: View {
    let days: Int
    let sleeps: Int
    let working: Bool
    let blocked: Bool
    let summary: String?
    let failed: Bool
    let onImport: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            HStack {
                Text("WHOOP export").font(NeoStyle.cardTitle).accessibilityAddTraits(.isHeader)
                Spacer()
                DataTag(days > 0 ? String(localized: "Imported") : String(localized: "Nothing imported"))
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 28) { counts }
                VStack(alignment: .leading, spacing: MovaMetrics.space2) { counts }
            }
            Text("Recovery, strain, sleep and workouts from a data export (.zip). Works for WHOOP 4.0, 5.0 and MG. Get one at app.whoop.com, Data Management.")
                .font(NeoStyle.body)
                .fixedSize(horizontal: false, vertical: true)
            if let summary {
                Label(summary, systemImage: failed ? "exclamationmark.triangle" : "checkmark")
                    .font(NeoStyle.noteStrong)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button(working ? "Importing…" : "Choose export", action: onImport)
                .buttonStyle(SettingsButtonStyle(tone: .white))
                .disabled(blocked)
        }
        .dataSolid(.charge)
    }

    @ViewBuilder private var counts: some View {
        count(days, "days stored")
        count(sleeps, "sleeps stored")
    }

    private func count(_ value: Int, _ name: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value, format: .number).font(NeoStyle.heroNumber).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.5)
            Text(name).font(NeoStyle.name)
        }
        .accessibilityElement(children: .combine)
    }
}

struct DataHealthBlock: View {
    let working: Bool
    let blocked: Bool
    let removing: Bool
    let removeBlocked: Bool
    let summary: String?
    let failed: Bool
    let removed: String?
    let onImport: () -> Void
    let onRemove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            DataHead(symbol: "heart", hue: .heart, title: "Apple Health",
                     note: String(localized: "Heart rate, HRV, sleep, blood oxygen, steps and more"))
            DataSteps(steps: [
                String(localized: "Open the Health app and tap your profile."),
                String(localized: "Tap Export All Health Data."),
                String(localized: "Choose the export.zip here. Large exports take a minute or two.")
            ], hue: .heart)
            SettingsButtons {
                Button(working ? "Working…" : "Choose export.zip", action: onImport)
                    .buttonStyle(SettingsButtonStyle(tone: .dark))
                    .disabled(blocked)
                Button(removing ? "Removing…" : "Remove data", role: .destructive, action: onRemove)
                    .buttonStyle(DataShortButton(ink: NeoHue.heart.strong, wide: true))
                    .disabled(removeBlocked)
                    .accessibilityLabel("Remove Apple Health imported data")
            }
            if let summary { DataResult(text: summary, failed: failed) }
            if let removed { DataResult(text: removed, failed: false) }
            SettingsBody(String(localized: "Removing permanently deletes everything imported from Apple Health. Your live strap data is untouched. This can't be undone."))
        }
        .neoBlock(.heart)
    }
}

/// What an import said when it finished.
struct DataResult: View {
    let text: String
    let failed: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: failed ? "exclamationmark.triangle" : "checkmark")
                .font(.system(.footnote, weight: .bold))
                .foregroundStyle(failed ? NeoHue.warm.strong : NeoHue.charge.strong)
                .accessibilityHidden(true)
            Text(text.neoNamed).font(NeoStyle.noteStrong).foregroundStyle(StrandPalette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

struct DataImportBusy: View {
    let othersWait: Bool

    var body: some View {
        HStack(spacing: 14) {
            ProgressView().tint(NeoHue.charge.strong)
            SettingsWords(title: String(localized: "Importing"),
                          note: othersWait ? String(localized: "The other imports wait until this one is done.") : nil)
        }
        .neoBlock(.charge)
        .accessibilityElement(children: .combine)
    }
}

/// One smaller source: its spot, words, and whatever it offers underneath.
struct DataRowFrame<Content: View>: View {
    let symbol: String
    let hue: NeoHue
    let title: String
    let note: String
    var last = false
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: MovaMetrics.space3) {
                Image(systemName: symbol).font(.system(.body, weight: .semibold)).foregroundStyle(hue.strong)
                    .frame(width: 44, height: 44)
                    .background(hue == .plain ? NeoStyle.track : hue.pale, in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(NeoStyle.cardTitle).foregroundStyle(StrandPalette.textPrimary)
                            .accessibilityAddTraits(.isHeader)
                        SettingsBody(note)
                    }
                    content()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, MovaMetrics.space4)
            if !last { Rectangle().fill(NeoStyle.track).frame(height: 1) }
        }
        .padding(.horizontal, NeoStyle.blockPadding)
    }
}

struct DataImportRow: View {
    let symbol: String
    let hue: NeoHue
    let title: String
    let note: String
    let button: String
    let working: Bool
    let blocked: Bool
    let summary: String?
    let failed: Bool
    var last = false
    let action: () -> Void

    var body: some View {
        DataRowFrame(symbol: symbol, hue: hue, title: title, note: note, last: last) {
            Button(working ? String(localized: "Importing…") : button, action: action)
                .buttonStyle(DataShortButton(fill: NeoStyle.track))
                .disabled(blocked)
                .accessibilityLabel(working ? String(localized: "Importing…") : "\(title). \(button)")
            if let summary { DataResult(text: summary, failed: failed) }
        }
    }
}

// MARK: Live

struct DataStrapBlock: View {
    /// nil hides the broadcast toggle — MOVA's BLE layer has no strap-side HR broadcast command
    /// (upstream gates one here).
    var broadcasts: Binding<Bool>?
    @EnvironmentObject private var live: LiveState

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            DataHead(symbol: "antenna.radiowaves.left.and.right", title: String(localized: "WHOOP strap"),
                     note: String(localized: "Straight over Bluetooth. No WHOOP app, no cloud."))
            state
            if let broadcasts {
                SettingsSwitch(title: String(localized: "Broadcast heart rate from the strap"),
                               note: String(localized: "Broadcasts the strap's own live heart rate over Bluetooth."),
                               isOn: broadcasts, hue: .charge)
            }
        }
        .neoBlock()
    }

    @ViewBuilder private var state: some View {
        if live.encryptedBond {
            DataTag(String(localized: "Bonded, streaming"), fill: NeoHue.charge.solid, ink: .white)
        } else if live.bonded {
            DataTag(String(localized: "Live HR (not fully paired)"), fill: NeoHue.warm.mid)
        } else if live.connected {
            DataTag(String(localized: "Connected"), fill: NeoHue.warm.mid)
        } else {
            DataTag(String(localized: "Not connected. Open Live to pair."), fill: NeoHue.heart.pale)
        }
    }
}

struct DataShareBlock: View {
    @ObservedObject var broadcaster: HrBroadcaster
    @Binding var on: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsSwitch(title: String(localized: "Broadcast heart rate from this phone"),
                           note: String(localized: "Off by default"), isOn: $on, hue: .effort)
            if on {
                DataTag(broadcaster.advertising ? String(localized: "Broadcasting") : String(localized: "Starting…"),
                        fill: broadcaster.advertising ? StrandPalette.surfaceRaised : NeoHue.warm.mid)
                DataShareStatus(note: broadcaster.statusNote, readers: broadcaster.subscriberCount)
            }
            SettingsBody(String(localized: "Shares your strap's heart rate again as a standard Bluetooth sensor, so a gym treadmill, bike, Zwift, Peloton or any fitness app nearby can read it. Pair MOVA from there, like any heart-rate strap. Local Bluetooth only. Nothing leaves this phone."))
            DataPair {
                source("WHOOP 4.0", String(localized: "Shares the strap's own live heart rate."))
                source(String(localized: "5.0 and MG"),
                       String(localized: "Shares the live heart rate MOVA works out from the strap once connected."))
            }
        }
        .neoBlock(.effort)
    }

    private func source(_ name: String, _ note: String) -> some View {
        SettingsWords(title: name, note: note)
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(StrandPalette.surfaceRaised,
                        in: RoundedRectangle(cornerRadius: NeoStyle.factRadius, style: .continuous))
            .accessibilityElement(children: .combine)
    }
}

/// Reads the live heart rate by itself, so a new beat redraws only this.
private struct DataShareStatus: View {
    let note: String?
    let readers: Int
    @EnvironmentObject private var live: LiveState

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let bpm = live.heartRate {
                NeoNumber("\(bpm)", unit: String(localized: "bpm"), font: NeoStyle.blockNumber)
            }
            Text(line).font(NeoStyle.bodyStrong).foregroundStyle(StrandPalette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var line: String {
        if let note { return note.neoNamed }
        if readers == 1 { return String(localized: "1 device reading your heart rate") }
        if readers > 1 { return String(localized: "\(readers) devices reading your heart rate") }
        if live.heartRate != nil { return String(localized: "Waiting for a device to pair.") }
        return String(localized: "No live heart rate yet. Open Live to pair your strap.")
    }
}
