import SwiftUI
import StrandAnalytics
import StrandDesign

/// What Apple Health holds, in the range the owning screen has already picked and trimmed.
struct AppleHealthReadings {
    let restingHR, hrv, oxygen, breathing, steps, energy, vo2: DataReading
    let weight, lean, fat, bmi, asleep: DataReading
    let workouts: Int
    /// The weigh-in logbook payload (spec 031): trend caption + the newest entries + the two
    /// actions the body card offers. The owning screen owns the repository; this is view data.
    let weightLog: WeightLogData
}

/// The Neo weight card's interactive half: the smoothed trend caption, the weigh-in entries
/// (newest first), and callbacks into the owning screen — the page never reaches into the
/// repository itself.
struct WeightLogData {
    let trendCaption: String?
    let entries: [WeightEntry]
    /// Present a fresh weigh-in sheet.
    let log: () -> Void
    /// Present the sheet over an existing (MOVA-owned) entry.
    let edit: (WeightEntry) -> Void
    /// Format a stored kilogram value for display (the screen's unit preference).
    let massLabel: (Double) -> String
}

struct AppleHealthCharts: View {
    let all: AppleHealthReadings

    var body: some View {
        NeoSectionTitle("Heart and vitals")
        DataChartBlock(reading: all.restingHR)
        DataChartBlock(reading: all.hrv)
        DataPair {
            DataChartTile(reading: all.oxygen)
            DataChartTile(reading: all.breathing)
        }
        NeoSectionTitle("Activity and energy")
        DataChartBlock(reading: all.steps)
        DataPair {
            DataChartTile(reading: all.energy)
            VStack(spacing: 10) {
                small("VO₂ max", value: all.vo2.latest.map(all.vo2.format), note: all.vo2.asOf ?? settingsText("No readings recorded."))
                small("Workouts", value: "\(all.workouts)", note: all.workouts > 0 ? settingsText("Apple-logged") : nil)
            }
        }
        NeoSectionTitle("Body")
        AppleHealthBody(all: all)
        DataPair {
            DataChartTile(reading: all.weight, showsRange: false)
            DataChartTile(reading: all.lean, showsRange: false)
        }
        DataPair {
            DataChartTile(reading: all.fat, showsRange: false)
            DataChartTile(reading: all.bmi, showsRange: false)
        }
        NeoSectionTitle("Sleep")
        DataChartBlock(reading: all.asleep, leadsWithMean: true)
    }

    private func small(_ title: LocalizedStringKey, value: String?, note: String?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
            DataValue(value, font: NeoStyle.tileNumber)
            if let note { Text(note).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary) }
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .neoBlock(radius: NeoStyle.readingRadius, padding: 14)
        .accessibilityElement(children: .combine)
    }
}

/// What the weight is made of, and how each part has moved.
private struct AppleHealthBody: View {
    let all: AppleHealthReadings

    var body: some View {
        let parts = [("Weight", all.weight), ("Lean mass", all.lean), ("Body fat", all.fat), ("BMI", all.bmi)]
            .filter { !$0.1.points.isEmpty }
        if parts.isEmpty {
            // Even with no imported readings the weigh-in logbook stays reachable — Android's
            // Health overview row opens the same sheet on an empty series (spec 031 parity).
            VStack(alignment: .leading, spacing: MovaMetrics.space4) {
                SettingsBody(settingsText("No readings recorded."))
                WeightLogBlock(log: all.weightLog)
            }
            .neoBlock(.warm)
        } else {
            VStack(alignment: .leading, spacing: MovaMetrics.space4) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Weight").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                        DataValue(all.weight.latest.map(all.weight.format))
                    }
                    Spacer(minLength: MovaMetrics.space2)
                    if let asOf = all.weight.asOf { DataTag(asOf) }
                }
                .accessibilityElement(children: .combine)
                split
                DataTable(heads: [settingsText("Average"), settingsText("Lowest"), settingsText("Highest")],
                          lines: parts.map { name, reading in
                    .init(name: String(localized: String.LocalizationValue(name)),
                          cells: [reading.text(reading.mean), reading.text(reading.lowest), reading.text(reading.highest)])
                })
                WeightLogBlock(log: all.weightLog)
            }
            .neoBlock(.warm)
        }
    }

    /// Only when both parts were measured on the same day, so the two halves belong together.
    @ViewBuilder private var split: some View {
        if let lean = all.lean.points.last, let fat = all.fat.points.last, lean.day == fat.day,
           (1...75).contains(fat.value) {
            GeometryReader { geo in
                let fatWidth = max(74, (geo.size.width - 5) * fat.value / 100)
                HStack(spacing: 5) {
                    part("Lean mass", all.lean.format(lean.value), ink: .white)
                        .frame(width: geo.size.width - 5 - fatWidth, height: 64)
                        .background(NeoHue.warm.solid, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    part("Fat", all.fat.format(fat.value), ink: StrandPalette.textPrimary)
                        .frame(width: fatWidth, height: 64)
                        .background(NeoHue.warm.mid, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
            }
            .frame(height: 64)
            .accessibilityElement(children: .combine)
        }
    }

    private func part(_ name: LocalizedStringKey, _ value: String, ink: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(name).font(NeoStyle.label)
            Text(value).font(NeoStyle.cardTitle).monospacedDigit()
        }
        .foregroundStyle(ink).lineLimit(1).minimumScaleFactor(0.5)
        .padding(.horizontal, MovaMetrics.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The weigh-in logbook under the body table (spec 031): trend readout, a Log button, and the
/// newest entries. MOVA-owned rows open the sheet; imported days show their store and stay
/// inert — `WeightEntry.isEditable` is the gate. Kept standalone so the owning page can also
/// mount it in the no-data empty state (Android's Health overview row is always reachable).
struct WeightLogBlock: View {
    let log: WeightLogData

    var body: some View {
        if let caption = log.trendCaption {
            Text(caption).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
        }
        Button(settingsText("Log weigh-in")) { log.log() }
            .buttonStyle(SettingsButtonStyle())
        if !log.entries.isEmpty {
            VStack(alignment: .leading, spacing: MovaMetrics.space2) {
                ForEach(log.entries.prefix(8)) { entry in
                    let line = HStack(spacing: 8) {
                        Text(entry.day)
                            .font(NeoStyle.caption).monospacedDigit()
                            .foregroundStyle(StrandPalette.textSecondary)
                        Text(log.massLabel(entry.value))
                            .font(NeoStyle.rowNumber).monospacedDigit()
                            .foregroundStyle(StrandPalette.textPrimary)
                        if entry.source != .manual {
                            Text(entry.source == .appleHealth
                                 ? settingsText("Apple Health") : settingsText("Imported"))
                                .font(NeoStyle.caption)
                                .foregroundStyle(StrandPalette.textTertiary)
                        }
                        if let mark = entry.waterMark {
                            Label(WaterMarkText.name(mark), systemImage: "drop.fill")
                                .font(NeoStyle.caption)
                                .foregroundStyle(StrandPalette.metricCyan)
                        }
                        Spacer()
                        if entry.isEditable {
                            Image(systemName: "chevron.right")
                                .font(NeoStyle.caption)
                                .foregroundStyle(StrandPalette.textTertiary)
                        }
                    }
                    if entry.isEditable {
                        Button { log.edit(entry) } label: { line }
                            .buttonStyle(.plain)
                    } else {
                        line
                    }
                }
            }
        }
    }
}

/// The live link with Apple Health: its state, the way to turn it on, and syncing now.
struct AppleHealthSyncBlock: View {
    @EnvironmentObject private var health: HealthKitBridge
    let enable: () -> Void
    let sync: () -> Void

    var body: some View {
        switch health.auth {
        case .unavailable:
            VStack(alignment: .leading, spacing: MovaMetrics.space2) {
                SettingsBody(settingsText("Apple Health isn't available on \(Platform.deviceNounPhrase)."))
                failure
            }
            .dataQuiet()
        case .entitlementMissing: blocked
        case .unknown, .denied: offer
        case .authorized: connected
        }
    }

    private var connected: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Live sync").font(NeoStyle.cardTitle).accessibilityAddTraits(.isHeader)
                Spacer(minLength: MovaMetrics.space2)
                DataTag(health.syncing ? settingsText("Syncing") : settingsText("Connected"),
                        fill: .white, ink: NeoStyle.onScene)
            }
            VStack(alignment: .leading, spacing: 2) {
                if let last = health.lastSync {
                    Text(relativeAgo(last.timeIntervalSince1970)).font(NeoStyle.blockNumber)
                        .minimumScaleFactor(0.6)
                    Text("Last synced. New strap data is written automatically.").font(NeoStyle.bodyStrong)
                } else {
                    Text("Connected. New strap data is written automatically, with periodic background refresh when iOS allows it.")
                        .font(NeoStyle.bodyStrong)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            Button(action: sync) {
                Text("Sync now").font(NeoStyle.button).foregroundStyle(NeoStyle.onScene)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Color.white.opacity(health.syncing ? 0.55 : 1), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(SettingsPressStyle())
            .disabled(health.syncing)
            if let error = health.lastError {
                Text(error).font(NeoStyle.label).fixedSize(horizontal: false, vertical: true)
            }
        }
        .dataSolid(.charge)
    }

    private var offer: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            DataHead(symbol: "heart", hue: .heart, title: settingsText("Read and write live"))
            SettingsBody(settingsText("Read your heart rate, HRV, blood oxygen, respiratory rate, sleep, steps and energy straight from Apple Health, and write MOVA's strap data back: sleep with full stages, continuous heart rate, workouts, and nightly vitals. Everything stays on \(Platform.deviceNounPhrase)."))
            Button("Enable Apple Health", action: enable).buttonStyle(SettingsButtonStyle())
            if health.auth == .denied {
                SettingsBody(settingsText("If you don't see the prompt, enable MOVA under Settings › Health › Data Access & Devices."))
            }
            failure
        }
        .neoBlock()
    }

    private var blocked: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            DataHead(symbol: "exclamationmark.triangle", hue: .warm,
                     title: settingsText("This install can't connect directly"))
            SettingsBody(settingsText("This install can't connect to Apple Health directly. It was signed with a profile that doesn't include Apple's Health permission, so there's nothing to enable, and MOVA won't appear under Settings › Health."))
            SettingsBody(settingsText("To get your Apple Health data in anyway: import a Health export .zip in Data Sources, or turn on Shortcuts Export to feed your strap data into Health without the entitlement. (A build installed from the App Store or signed with a paid Apple Developer account connects directly.)"))
            SettingsButtons {
                NavigationLink("Data sources", value: MoreDestination.dataSources)
                    .buttonStyle(SettingsButtonStyle())
                NavigationLink("Shortcuts export", value: MoreDestination.shortcutsExport)
                    .buttonStyle(SettingsButtonStyle(tone: .white))
            }
            failure
        }
        .neoBlock(.warm)
    }

    @ViewBuilder private var failure: some View {
        if let error = health.lastError {
            Text(error).font(NeoStyle.label).foregroundStyle(NeoHue.heart.strong)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
