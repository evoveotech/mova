import SwiftUI
import StrandDesign
import StrandAnalytics
import WhoopStore

// MARK: - MOVA Health: the body clock and its planner

/// Health's body clock card with the last night behind it, and the trip planner it opens.
struct HealthBodyClock: View {
    let estimate: CircadianEngine.PhaseEstimate
    let lastSleep: CachedSleepSession?
    @State private var planning = false

    /// Bed and wake as clock hours, from the same last sleep the estimate is compared with.
    private var window: (bed: Double, wake: Double)? {
        guard let s = lastSleep, s.endTs > s.effectiveStartTs else { return nil }
        func hour(_ ts: Int) -> Double {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: Double(ts)))
            return Double(parts.hour ?? 0) + Double(parts.minute ?? 0) / 60
        }
        return (hour(s.effectiveStartTs), hour(s.endTs))
    }

    var body: some View {
        // Without a night there is no sleep window to plan from, so the button stays away.
        BodyClockCard(estimate: estimate, onOpenPlanner: window == nil ? nil : { planning = true }, sleepWindow: window)
            .sheet(isPresented: $planning) {
                if let window { HealthPlanner(bed: window.bed, wake: window.wake) }
            }
    }
}

/// The last sleep as a band, with the body clock's low as a dot on it.
struct HealthClockBand: View {
    let bed: Double
    let wake: Double
    let low: Double

    private static func wrap(_ h: Double) -> Double {
        (h.truncatingRemainder(dividingBy: 24) + 24).truncatingRemainder(dividingBy: 24)
    }

    var body: some View {
        let length = max(0.5, Self.wrap(wake - bed))
        // The low sits before or after bedtime, whichever is nearer.
        let raw = Self.wrap(low - bed), at = raw > (24 + length) / 2 ? raw - 24 : raw
        let start = min(0, at) - 1.5, end = max(length, at) + 1.5
        GeometryReader { geo in
            let w = geo.size.width
            let x = { (h: Double) -> CGFloat in w * NeoGraph.fraction(h, in: start...end) }
            let labels = HealthLayout.spread([x(0), x(at), x(length)], gap: 82, width: w)
            ZStack(alignment: .topLeading) {
                Capsule().fill(NeoStyle.trackOnHue).frame(width: w, height: 30)
                Capsule().fill(NeoHue.rest.mid).frame(width: max(30, x(length) - x(0)), height: 30).offset(x: x(0))
                Circle().fill(NeoHue.rest.strong).frame(width: 30, height: 30).position(x: x(at), y: 15)
                label(HealthClock.text(bed), at: labels[0])
                label(String(localized: "Low \(HealthClock.text(low))"), at: labels[1], strong: true)
                label(HealthClock.text(wake), at: labels[2])
            }
        }
        .frame(height: 58)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Last sleep \(HealthClock.text(bed)) to \(HealthClock.text(wake)), body clock low around \(HealthClock.text(low))")
    }

    private func label(_ text: String, at x: CGFloat, strong: Bool = false) -> some View {
        Text(text).font(strong ? NeoStyle.unit : NeoStyle.caption)
            .foregroundStyle(strong ? StrandPalette.textPrimary : StrandPalette.textSecondary)
            .lineLimit(1).minimumScaleFactor(0.6)
            .frame(width: 82)
            .position(x: x, y: 45)
    }
}

enum HealthClock {
    /// A clock hour such as 22.5 in the wearer's own 12 or 24 hour style.
    static func text(_ hour: Double) -> String {
        let minutes = ((Int((hour * 60).rounded()) % 1440) + 1440) % 1440
        let date = Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date()
        return AppClock.hourMinute(date)
    }
}

/// Works out a light and sleep timing plan for a trip or a new shift. Nothing is saved.
struct HealthPlanner: View {
    let bed: Double
    let wake: Double
    @Environment(\.dismiss) private var dismiss
    @State private var hours = 3
    @State private var earlier = true

    var body: some View {
        let plan = CircadianEngine.planShift(shiftHours: Double(earlier ? hours : -hours),
                                             currentSleepHour: bed, currentWakeHour: wake)
        NavigationStack {
            ScreenScaffold(title: "Plan a trip or shift", subtitle: "Light + sleep timing only", trailing: {
                NeoIconButton(symbol: "xmark", label: "Close") { dismiss() }
            }) {
                VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                    VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                        SettingsPills(label: String(localized: "Direction"),
                                      options: [(true, String(localized: "Earlier, or east")),
                                                (false, String(localized: "Later, or west"))], selection: $earlier)
                        SettingsStepLine(title: String(localized: "Hours to move"), value: "\(hours)", unit: "h",
                                         spoken: String(localized: "\(hours) hours"),
                                         down: { hours = max(1, hours - 1) }, up: { hours = min(12, hours + 1) })
                        HealthWords(String(localized: "Starts from your last sleep, \(HealthClock.text(bed)) to \(HealthClock.text(wake))."))
                    }
                    .neoBlock(.breath)
                    NeoSectionTitle("Your plan")
                    ForEach(plan.days, id: \.dayIndex) { day($0) }
                    SettingsNote(localizedPlanNote(plan))
                }
            }
        }
    }

    private func day(_ day: CircadianEngine.DayPlan) -> some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space2) {
            HealthEnds(alignment: .firstTextBaseline) {
                Text("Day \(day.dayIndex)").font(NeoStyle.cardTitle)
            } trailing: {
                Text("\(HealthClock.text(day.targetSleepHour)) – \(HealthClock.text(day.targetWakeHour))").font(NeoStyle.name)
            }
            line("sun.max.fill", .warm, "Bright light",
                 "\(HealthClock.text(day.brightLightStartHour)) – \(HealthClock.text(day.brightLightEndHour))")
            line("moon.fill", .rest, earlier ? "Keep it dim from" : "Go easy on bright light from",
                 HealthClock.text(day.dimFromHour))
        }
        .foregroundStyle(StrandPalette.textPrimary)
        .neoBlock()
        .accessibilityElement(children: .combine)
    }

    private func line(_ symbol: String, _ hue: NeoHue, _ title: LocalizedStringKey, _ value: String) -> some View {
        HStack(spacing: 10) {
            NeoSpot(symbol, hue: hue, size: 32)
            Text(title).font(NeoStyle.body).frame(maxWidth: .infinity, alignment: .leading)
            Text(value).font(NeoStyle.name).monospacedDigit()
        }
    }
}
