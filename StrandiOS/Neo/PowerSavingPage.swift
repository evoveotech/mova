import SwiftUI
import StrandDesign

// MARK: - Power saving, iPhone
//
// The same four stored settings as the Mac screen, each applied through `AppModel.applyPowerSaving()`.
// The strap's charge lives in small leaf views, because `LiveState` changes every second.

struct PowerSavingPage: View {
    @EnvironmentObject private var model: AppModel

    @AppStorage(PuffinFlags.powerSavingKey) private var on = false
    @AppStorage(PuffinFlags.powerSavingBatteryPctKey) private var storedPct = 20
    /// Stored inverted, so a fresh install pauses HRV capture once power saving is on.
    @AppStorage(PuffinFlags.pauseHrvDisabledKey) private var pauseHrvDisabled = false
    @AppStorage(PuffinFlags.lowRefreshKey) private var lowRefresh = false

    /// Zero in the store means never chosen, the way `PuffinFlags` reads it.
    private var threshold: Int { storedPct == 0 ? 20 : storedPct }

    var body: some View {
        ScreenScaffold(title: "Power saving") {
            VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                batteryCard
                Text("The strap keeps banking data on its own, so nothing is lost. MOVA just talks to it less often, in larger batches, to help it last until you can charge it.")
                    .font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 6)
                NeoSectionTitle("How often it syncs", note: String(localized: "In 3 hours"))
                PowerSavingCadenceLive(on: on, lowRefresh: lowRefresh, threshold: threshold)
                if on {
                    NeoSectionTitle("Save more")
                    more
                }
            }
        }
        .onChangeCompat(of: on) { _ in model.applyPowerSaving() }
        .onChangeCompat(of: storedPct) { _ in model.applyPowerSaving() }
        .onChangeCompat(of: pauseHrvDisabled) { _ in model.applyPowerSaving() }
        .onChangeCompat(of: lowRefresh) { _ in model.applyPowerSaving() }
    }

    private var batteryCard: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space4) {
            Toggle(isOn: $on) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Power saving mode").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                    PowerSavingStatus(on: on, threshold: threshold)
                }
            }
            .toggleStyle(AutomationSwitchStyle())
            PowerSavingBatteryLive(threshold: on ? threshold : nil)
            if on {
                VStack(alignment: .leading, spacing: MovaMetrics.space2) {
                    Text("Kick in at (strap battery)").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                    HStack(spacing: 6) {
                        ForEach(Array(stride(from: 10, through: 35, by: 5)), id: \.self) { pct in choice(pct) }
                    }
                }
            }
        }
        .neoBlock(on ? .charge : .plain, radius: NeoStyle.heroRadius)
    }

    private func choice(_ pct: Int) -> some View {
        let picked = pct == threshold
        return Button { storedPct = pct } label: {
            Text(verbatim: "\(pct)").font(NeoStyle.name).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.5)
                .foregroundStyle(picked ? StrandPalette.surfaceRaised : StrandPalette.textPrimary)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(picked ? StrandPalette.textPrimary : NeoStyle.trackOnHue, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: "\(pct)%"))
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    private var more: some View {
        AutomationGroup {
            AutomationSwitchRow(title: "Pause HRV capture",
                                note: "While your strap's battery is low, stop the always-on background HRV stream, the biggest continuous drain on the strap. A Live screen still shows heart rate, and it re-arms automatically once the strap is charged.",
                                hue: .rest, symbol: "waveform.path.ecg",
                                isOn: Binding(get: { !pauseHrvDisabled }, set: { pauseHrvDisabled = !$0 }))
            AutomationSwitchRow(title: "Low refresh",
                                note: "Sync in the background every hour instead of every 15 minutes, whatever the strap's charge. Fewer reconnections is the biggest saving on a WHOOP 4.0. Nothing is lost: the strap banks everything and hands it over in larger batches. Pull to sync still runs straight away, and live heart rate is untouched.",
                                hue: .charge, symbol: "icloud", isOn: $lowRefresh)
        }
    }
}

// MARK: - Live leaves

/// The strap's charge as power saving sees it. Nil when there is no strap reading to show.
@MainActor
private struct PowerSavingCharge {
    let pct: Int?
    let charging: Bool

    init(_ live: LiveState) {
        pct = live.activeIsWhoop ? live.batteryPct.map { Int($0.rounded()) } : nil
        charging = live.charging == true
    }

    /// The same gate the strap link uses to slow down.
    func saving(at threshold: Int) -> Bool {
        guard let pct else { return false }
        return BLEManager.lowPowerThrottleActive(batteryPct: pct, charging: charging, thresholdPct: threshold)
    }
}

private struct PowerSavingStatus: View {
    @EnvironmentObject private var live: LiveState
    let on: Bool
    let threshold: Int

    var body: some View {
        Text(line).font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.leading)
    }

    private var line: LocalizedStringKey {
        let charge = PowerSavingCharge(live)
        if !on { return "Slows background strap sync (every 45 min instead of 15) while your strap's battery is low." }
        if charge.pct == nil { return "On. Your strap hasn't reported its battery yet." }
        if charge.saving(at: threshold) { return "On, and saving now." }
        if charge.charging { return "On, waiting while your strap charges." }
        return "On, waiting until your strap drops to \(threshold)%."
    }
}

private struct PowerSavingBatteryLive: View {
    @EnvironmentObject private var live: LiveState
    let threshold: Int?

    var body: some View {
        PowerSavingBattery(pct: PowerSavingCharge(live).pct, threshold: threshold)
    }
}

private struct PowerSavingCadenceLive: View {
    @EnvironmentObject private var live: LiveState
    let on: Bool
    let lowRefresh: Bool
    let threshold: Int

    var body: some View {
        let base = BLEManager.baseBackfillInterval(lowRefresh: on && lowRefresh)
        let low = BLEManager.lowBatteryBackfillIntervalSeconds
        PowerSavingCadence(current: on && PowerSavingCharge(live).saving(at: threshold) ? max(base, low) : base)
    }
}

// MARK: - Drawings

/// The strap's battery, with a mark where power saving starts.
private struct PowerSavingBattery: View {
    let pct: Int?
    let threshold: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                GeometryReader { geo in cell(geo.size.width - 16) }
                    .frame(height: 96)
                    .padding(8)
                    .background(empty, in: RoundedRectangle(cornerRadius: 34, style: .continuous))
                Capsule().fill(empty).frame(width: 12, height: 44)
            }
            if let threshold {
                GeometryReader { geo in
                    Text("Kicks in at \(threshold)%").font(NeoStyle.label)
                        .foregroundStyle(StrandPalette.textPrimary)
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .padding(.leading, max(0, 8 + (geo.size.width - 34) * Double(threshold) / 100 - 20))
                }
                .frame(height: 20)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Strap battery")
        .accessibilityValue(spoken)
    }

    private var empty: Color { threshold == nil ? NeoStyle.track : NeoStyle.trackOnHue }

    private func cell(_ available: CGFloat) -> some View {
        let width = available + 16
        let filled = width * Double(min(100, max(0, pct ?? 0))) / 100
        let inside = filled > 150
        return ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: min(27, filled / 2), style: .continuous)
                .fill(NeoHue.charge.solid).frame(width: filled)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(pct.map { "\($0)" } ?? "–").font(NeoStyle.heroNumber).monospacedDigit()
                if pct != nil { Text(verbatim: "%").font(NeoStyle.number) }
            }
            .foregroundStyle(inside ? Color.white : StrandPalette.textPrimary)
            .lineLimit(1).minimumScaleFactor(0.5)
            .padding(.horizontal, MovaMetrics.space4)
            .frame(width: inside ? filled : width - max(filled, mark(width)), alignment: inside ? .trailing : .leading)
            .offset(x: inside ? 0 : max(filled, mark(width)))
            if threshold != nil {
                Capsule().fill(StrandPalette.textPrimary).frame(width: 5)
                    .offset(x: mark(width) - 2.5)
            }
        }
        .frame(height: 96)
    }

    private func mark(_ width: CGFloat) -> CGFloat { width * Double(threshold ?? 0) / 100 }

    private var spoken: Text {
        guard let pct else { return Text("Not reported yet") }
        guard let threshold else { return Text(verbatim: "\(pct)%") }
        return Text("\(pct)%. Kicks in at \(threshold)%")
    }
}

/// Three hours of background syncs at each pace, one capsule a sync. The pace in use is solid.
private struct PowerSavingCadence: View {
    let current: Int

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space4) {
            pace("Normal", BLEManager.backfillIntervalSeconds)
            pace("Battery low", BLEManager.lowBatteryBackfillIntervalSeconds)
            pace("Low refresh", BLEManager.lowRefreshBackfillIntervalSeconds)
        }
        .neoBlock()
    }

    private func pace(_ name: LocalizedStringKey, _ seconds: Int) -> some View {
        let inUse = seconds == current
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: MovaMetrics.space2) {
                Text(name)
                if inUse {
                    Text("Now").font(NeoStyle.noteStrong).foregroundStyle(Color.white)
                        .padding(.horizontal, MovaMetrics.space2).padding(.vertical, 2)
                        .background(NeoHue.charge.solid, in: Capsule())
                }
                Spacer(minLength: MovaMetrics.space2)
                Text(seconds == 3600 ? "Every hour" : "Every \(seconds / 60) min")
            }
            .font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
            HStack(spacing: 3) {
                ForEach(0..<(3 * 3600 / seconds), id: \.self) { _ in
                    Capsule().fill(inUse ? NeoHue.charge.solid : NeoHue.charge.mid)
                }
            }
            .frame(height: 26)
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }
}
