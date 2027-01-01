import SwiftUI
import StrandDesign
import WhoopStore
import WhoopProtocol
import StrandAnalytics

// MARK: - Devices page (iPhone)
//
// How the bands look. What each one may do, and every confirmation, is decided in DevicesView and arrives here
// on the card.

// MARK: The active band

struct DevicePageActive: View {
    let card: DeviceCard
    /// Off in the demo screens, which carry no live strap.
    var showsSync = false

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            DeviceHero(card: card)
            DeviceTroubles(card: card)
            if showsSync { DeviceSyncBlock(onStop: card.onAbortSync) }
            DeviceFacts(card: card)
            DeviceReads(profile: card.profile)
            DeviceActions(card: card)
        }
    }
}

/// The character standing on the band's own battery.
private struct DeviceHero: View {
    let card: DeviceCard
    @AppStorage(NeoCharacter.storageKey) private var characterRaw = NeoCharacter.goose.rawValue
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let character = NeoCharacter.resolve(characterRaw)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .bottom, spacing: MovaMetrics.space2) {
                VStack(alignment: .leading, spacing: MovaMetrics.space1) {
                    Text(card.device.displayName).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    if card.profile.displayModel != card.device.displayName {
                        Text(card.profile.displayModel).font(NeoStyle.factNumber)
                            .foregroundStyle(StrandPalette.textPrimary)
                    }
                    DeviceStateTags(card: card, onHue: true).padding(.top, MovaMetrics.space1)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, MovaMetrics.space3)
                Spacer(minLength: 0)
                if !textSize.isAccessibilitySize {
                    CharacterView(character, pose: .named(.steady, for: character), mood: .steady)
                        .frame(width: 112, height: 112)
                        .accessibilityHidden(true)
                }
            }
            if let percent = card.liveBatteryPct { DeviceBattery(percent: percent) }
            Text(signalLine).font(NeoStyle.body).foregroundStyle(StrandPalette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, MovaMetrics.space3)
        }
        .neoBlock(.charge)
    }

    private var signalLine: String {
        guard let frame = card.liveLastFrame else { return card.lastSeenLine }
        return card.lastSeenLine + ". " + String(localized: "Last signal: \(frame)")
    }
}

private struct DeviceBattery: View {
    let percent: Int
    @ScaledMetric(relativeTo: .title) private var height: CGFloat = 72

    var body: some View {
        let level = min(1, max(0, Double(percent) / 100))
        let inside = level >= 0.4
        HStack(spacing: MovaMetrics.space1) {
            GeometryReader { space in
                let full = space.size.width - 12
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 24, style: .continuous).fill(StrandPalette.surfaceRaised)
                    RoundedRectangle(cornerRadius: 18, style: .continuous).fill(hue.solid)
                        .frame(width: max(12, full * level)).padding(6)
                    Text("\(percent)%").font(NeoStyle.blockNumber).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.5)
                        .foregroundStyle(inside ? Color.white : StrandPalette.textPrimary)
                        .padding(.leading, inside ? 22 : full * level + 20)
                }
            }
            Capsule().fill(StrandPalette.surfaceRaised).frame(width: 9, height: height * 0.4)
        }
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Battery \(percent) percent")
    }

    private var hue: NeoHue { percent < 15 ? .heart : percent < 35 ? .warm : .charge }
}

/// Beta, then the one state the card resolved.
private struct DeviceStateTags: View {
    let card: DeviceCard
    var onHue = false

    var body: some View {
        let state = card.pillState
        let word = String(localized: String.LocalizationValue(state.label))
        HStack(spacing: MovaMetrics.space1) {
            if card.device.sourceKind == .oura {
                DataTag(String(localized: "Limited"), fill: NeoHue.warm.mid)
            }
            switch state.tone {
            case .warning, .critical: DataTag(word, fill: NeoHue.warm.mid)
            case .positive where onHue: DataTag(word, fill: NeoHue.charge.solid, ink: .white)
            default: DataTag(word)
            }
        }
    }
}

/// Only what is really wrong now: a refused pairing, or a strap clock that was never set.
private struct DeviceTroubles: View {
    let card: DeviceCard

    var body: some View {
        if card.bondRefused, let hint = card.pairingHint {
            SettingsWarning(title: String(localized: "Connected, but not paired"), text: hint.neoNamed,
                            symbol: "exclamationmark.triangle")
        }
        // A strap-locking WHOOP build (50.43.1.0/50.43.2.0 — see FirmwareAdvisory) outranks the other
        // troubles: the user needs it BEFORE opening the official app, which triggers the forced update.
        if FirmwareAdvisory.isLockRisk(card.liveFirmware), let firmware = card.liveFirmware {
            SettingsWarning(
                title: String(localized: "Firmware update risk"),
                text: String(localized: "Firmware \(firmware) is reported to lock this strap to the official app — updating through it can drop MOVA's access.").neoNamed,
                symbol: "exclamationmark.triangle")
        }
        if let warning = card.liveClockWarning {
            SettingsWarning(title: String(localized: "The strap's clock is not set"), text: warning.neoNamed,
                            symbol: "clock.badge.exclamationmark")
        }
    }
}

/// Firmware, voltage, pack, clock and history format. A fact the strap has not reported has no tile.
private struct DeviceFacts: View {
    let card: DeviceCard

    var body: some View {
        let battery = [card.liveFirmware != nil, card.liveBatteryMv != nil, card.livePackSocPct != nil]
            .filter { $0 }.count
        if battery > 0 {
            DataGrid(columns: battery) {
                if let firmware = card.liveFirmware { NeoFact("Firmware", value: firmware) }
                if let millivolts = card.liveBatteryMv {
                    NeoFact("Voltage", value: String(format: "%.2f", Double(millivolts) / 1000), unit: "V")
                }
                if let pack = card.livePackSocPct {
                    NeoFact("Battery pack", value: String(format: "%.1f", pack), unit: "%")
                }
            }
        }
        if card.liveClockSet != nil || card.liveHistoryLayout != nil {
            DataPair {
                if let clock = card.liveClockSet { NeoFact("Clock set", value: clock.capitalizedFirst) }
                if let layout = card.liveHistoryLayout { NeoFact("History format", value: "v\(layout)") }
            }
        }
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

private struct DeviceReads: View {
    let profile: DeviceCapabilityProfile

    var body: some View {
        NeoSectionTitle("What it reads")
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            CustomiseFlow(spacing: 6) {
                ForEach(profile.captures.components(separatedBy: " · "), id: \.self) { name in
                    DataTag(name, fill: DeviceReadHue.fill(name))
                }
            }
            Text(profile.powers.neoNamed).font(NeoStyle.body).foregroundStyle(StrandPalette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if !profile.footnote.isEmpty { SettingsBody(profile.footnote.neoNamed) }
        }
        .neoBlock()
    }
}

/// The reading's own colour, matched on the word. A word it does not know stays grey.
enum DeviceReadHue {
    static func fill(_ name: String) -> Color {
        let word = name.lowercased()
        let hues: [(String, NeoHue)] = [
            ("heart", .heart), ("resting", .heart), ("hrv", .charge), ("temp", .warm), ("resp", .breath),
            ("steps", .effort), ("strain", .effort), ("sleep", .rest), ("oxygen", .oxygen),
            ("speed", .effort), ("cadence", .effort), ("power", .effort), ("distance", .charge), ("energy", .warm)
        ]
        return hues.first { word.contains($0.0) }?.1.pale ?? NeoStyle.track
    }
}

private struct DeviceActions: View {
    let card: DeviceCard

    var body: some View {
        let restart = card.isLiveConnected && SourceCoordinator.isWhoop(card.device) ? card.onReboot : nil
        let count = 1 + (restart == nil ? 0 : 1) + (card.onRemove == nil ? 0 : 1)
        DataGrid(columns: count) {
            tile("Rename", "pencil", action: card.onRename)
            if let restart { tile("Restart strap", "arrow.triangle.2.circlepath", action: restart) }
            if let remove = card.onRemove { tile("Remove", "xmark", hue: .heart, action: remove) }
        }
        if restart != nil {
            SettingsNote(String(localized: "A restart disconnects it for about 30 seconds. Removing it keeps the recorded data."))
        } else if card.onRemove != nil {
            SettingsNote(String(localized: "Removing it keeps the recorded data."))
        }
    }

    private func tile(_ name: LocalizedStringKey, _ symbol: String, hue: NeoHue? = nil,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                Image(systemName: symbol).font(.system(.title3, weight: .semibold))
                    .foregroundStyle(hue?.strong ?? StrandPalette.textPrimary)
                    .frame(minHeight: 26)
                    .accessibilityHidden(true)
                Spacer(minLength: 0)
                Text(name).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                    .multilineTextAlignment(.leading)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 100, alignment: .leading)
            .background(hue?.pale ?? NeoStyle.track, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .buttonStyle(LiquidPressStyle())
    }
}

// MARK: Strap history

/// Watches the live strap by itself. Shown only when there is a sync, a last sync or an experimental strap.
struct DeviceSyncBlock: View {
    let onStop: (() -> Void)?
    @EnvironmentObject private var live: LiveState

    var body: some View {
        switch SyncChipState.resolve(live: live) {
        case .syncing(let chunks, _):
            block("arrow.triangle.2.circlepath",
                  chunks > 0 ? String(localized: "Syncing… \(chunks) chunks") : String(localized: "Syncing…"))
        case .synced(let ago):
            block("checkmark", String(localized: "Synced \(ago) ago"))
        case .limitedLive:
            block("checkmark", String(localized: "Connected; strap history sync is limited on this strap"))
        case .hidden:
            EmptyView()
        }
    }

    private func block(_ symbol: String, _ line: String) -> some View {
        DataHead(symbol: symbol, title: String(localized: "Strap history"), note: line) {
            if let onStop { Button("Stop sync", action: onStop).buttonStyle(DataShortButton.dark) }
        }
        .neoBlock()
    }
}

// MARK: Other bands

/// A paired band that is not active, or a removed one in grey.
struct DevicePageBand: View {
    let card: DeviceCard

    private var removed: Bool { card.device.status == .archived }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            DataHead(symbol: card.icon, hue: hue, title: card.device.displayName, note: line) {
                if !removed { DeviceStateTags(card: card) }
            }
            if !removed {
                fact(Text("Reads"), card.profile.captures.replacingOccurrences(of: " · ", with: ", "))
                Text(card.profile.powers.neoNamed).font(NeoStyle.caption)
                    .foregroundStyle(StrandPalette.textPrimary).fixedSize(horizontal: false, vertical: true)
                if !card.profile.footnote.isEmpty { SettingsBody(card.profile.footnote.neoNamed) }
                if card.device.sourceKind == .oura && card.device.status == .paired {
                    SettingsBody(settingsText("Paired locally. MOVA owns this ring while it holds the key. If you reset it again or set it up in the Oura app, MOVA no longer owns it and you would re-add it to take it over."))
                }
            }
            if removed { removedButtons } else { pairedButtons }
        }
        .modifier(DeviceBandBlock(hue: removed ? nil : hue))
    }

    private var line: String {
        removed ? card.lastSeenLine : card.profile.displayModel + ". " + card.lastSeenLine
    }

    private func fact(_ name: Text, _ value: String) -> some View {
        (name.bold() + Text(verbatim: " ") + Text(value)).font(NeoStyle.caption)
            .foregroundStyle(StrandPalette.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var pairedButtons: some View {
        CustomiseFlow {
            // An import is a set of data, not a live band, so it is never offered as the active one.
            if !card.device.isImportSource {
                Button("Make active", action: card.onMakeActive).buttonStyle(DataShortButton.dark)
            }
            Button("Rename", action: card.onRename).buttonStyle(DataShortButton())
            if let remove = card.onRemove {
                Button("Remove", action: remove).buttonStyle(DataShortButton.danger)
            }
        }
    }

    private var removedButtons: some View {
        DataGrid {
            if let readd = card.onReAdd, !card.device.isImportSource {
                Button("Make active", action: readd)
                    .buttonStyle(DataShortButton(fill: StrandPalette.textPrimary, ink: StrandPalette.surfaceRaised, wide: true))
            }
            Button("Rename", action: card.onRename).buttonStyle(DataShortButton(wide: true))
            if let delete = card.onDeleteData {
                Button("Delete its data", action: delete)
                    .buttonStyle(DataShortButton(ink: NeoHue.heart.strong, wide: true))
            }
            if let forget = card.onForget {
                Button("Forget device", action: forget)
                    .buttonStyle(DataShortButton(ink: NeoHue.heart.strong, wide: true))
            }
        }
    }

    private var hue: NeoHue {
        if removed { return .plain }
        switch card.device.sourceKind {
        case .oura: return .rest
        case .ftms: return .effort
        case .huami: return .warm
        case .liveAppleWatch: return .oxygen
        default: return SourceCoordinator.isWhoop(card.device) ? .charge : .heart
        }
    }
}

private struct DeviceBandBlock: ViewModifier {
    let hue: NeoHue?
    func body(content: Content) -> some View {
        if let hue { content.neoBlock(hue) } else { content.dataQuiet(padding: NeoStyle.blockPadding) }
    }
}

/// Names of the bands that can be active. Tapping another one asks first.
struct DeviceSwitcher: View {
    let devices: [PairedDevice]
    let onPick: (PairedDevice) -> Void

    var body: some View {
        SettingsPills(label: String(localized: "Active band"),
                      options: devices.map { ($0.id, $0.displayName) },
                      selection: Binding(
                        get: { devices.first { $0.status == .active }?.id ?? "" },
                        set: { id in
                            if let device = devices.first(where: { $0.id == id }), device.status != .active { onPick(device) }
                        }))
    }
}

// MARK: Compare

struct DeviceCompareBlock: View {
    let data: DeviceStrapCompare
    @AppStorage(UnitPrefs.temperatureKey) private var temperatureRaw = ""
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue

    var body: some View {
        NeoSectionTitle("How your straps compare", note: day)
        VStack(alignment: .leading, spacing: MovaMetrics.space4) {
            NeoKey([.init(data.aName, NeoHue.charge.strong), .init(data.bName, NeoHue.rest.strong)])
            ForEach(data.rows, id: \.metric) { row($0) }
            SettingsBody(String(localized: "A look at your last shared day, not a combined score. Different devices read a little differently, so a difference is not necessarily wrong."))
        }
        .neoBlock()
    }

    private var day: String {
        let read = DateFormatter()
        read.locale = Locale(identifier: "en_US_POSIX")
        read.dateFormat = "yyyy-MM-dd"
        guard let date = read.date(from: data.day) else { return data.day }
        return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }

    private func row(_ row: StrapComparison.Row) -> some View {
        let most = max(abs(row.a ?? 0), abs(row.b ?? 0))
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(name(row.metric)).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                Spacer()
                agreement(row.agreement)
            }
            bar(row.a, row.metric, most: most, color: NeoHue.charge.strong)
            bar(row.b, row.metric, most: most, color: NeoHue.rest.strong)
        }
        .accessibilityElement(children: .combine)
    }

    /// Lengths are against the larger of the two. A skin change from baseline can be below zero, so it has no bar.
    private func bar(_ value: Double?, _ metric: MetricArbitrationPolicy.MetricKind, most: Double,
                     color: Color) -> some View {
        HStack(spacing: 10) {
            if metric == .skinTemp {
                Circle().fill(color).frame(width: 12, height: 12)
                Spacer(minLength: 0)
            } else {
                NeoCompareBar(most > 0 ? (value ?? 0) / most * 0.9 : 0, color: color, height: 14)
            }
            Text(words(value, metric)).font(NeoStyle.name).monospacedDigit()
                .foregroundStyle(StrandPalette.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.6)
                .frame(minWidth: 78, alignment: .trailing)
        }
    }

    private func words(_ value: Double?, _ metric: MetricArbitrationPolicy.MetricKind) -> String {
        guard let value else { return String(localized: "None") }
        let unit = UnitPrefs.resolveTemperature(system: UnitSystem(rawValue: unitSystemRaw) ?? .metric,
                                                override: temperatureRaw)
        let key: String
        switch metric {
        case .restingHR: key = "resting_hr"
        case .heartRate: key = "avg_hr"
        case .hrv: key = "hrv"
        case .spo2: key = "spo2"
        case .skinTemp: key = "skin_temp"
        case .steps: key = "steps"
        case .sleep: key = "sleep_total_min"
        case .calories: key = "active_kcal"
        case .other: key = ""
        }
        return FusionFormat.value(value, metricKey: key, temperature: unit)
    }

    private func name(_ metric: MetricArbitrationPolicy.MetricKind) -> LocalizedStringKey {
        switch metric {
        case .restingHR: return "Resting HR"
        case .heartRate: return "Heart rate"
        case .hrv: return "HRV"
        case .spo2: return "SpO₂"
        case .skinTemp: return "Skin temp"
        case .steps: return "Steps"
        case .sleep: return "Sleep"
        case .calories: return "Calories"
        case .other: return ""
        }
    }

    @ViewBuilder private func agreement(_ state: AgreementState) -> some View {
        switch state {
        case .agree: DataTag(String(localized: "Match"), fill: NeoHue.charge.pale)
        case .minorDelta: DataTag(String(localized: "Close"), fill: NeoStyle.track)
        case .conflict: DataTag(String(localized: "Differs"), fill: NeoHue.warm.mid)
        case .single: DataTag(String(localized: "One strap"), fill: NeoStyle.track)
        }
    }
}

// MARK: Research tools

// Upstream's "Research tools" section (battery/body-location/feature-flag/device-config/reboot/ECG
// protocol probes) was fed by Test Centre, which MOVA deleted in 8d0073fcf0 — the DeviceCard probe
// closures are always nil here, so the section and its mount are removed rather than ported.
