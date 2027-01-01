import SwiftUI
import StrandDesign

/// Caffeine window (#526) — log a caffeine intake (time + OPTIONAL mg) and see a plain on-device
/// "still active" hint. OPT-IN, manual-first: nothing shows until the user logs an intake, and the
/// estimate is clearly framed as a rough guide from a ~5–6 h half-life decay, never a measurement or a
/// health claim. Reuses the journal logging patterns (UserDefaults-backed store, pill controls, MovaCard).
///
/// Honesty is enforced in the model (`CaffeineDecay` / `CaffeineLogStore`): an unknown amount stays
/// unknown (we never invent mg), the active hint covers the dose-unknown case in words, and the copy
/// states it's an estimate from what was logged.
struct CaffeineLogCard: View {
    /// The shared UserDefaults-backed store (#949). Shared rather than owned here so the Apple Health
    /// import and this card write through the same instance — see `CaffeineLogStore.shared`.
    @ObservedObject private var store = CaffeineLogStore.shared

    /// Drives a live recompute of the estimate while the card is on screen (the decay is time-based).
    @State private var tick = Date()
    private let ticker = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    @State private var mgDraft = ""
    /// "How long ago" quick options for logging — hours back from now.
    private let quickHoursAgo: [Int] = [0, 1, 2, 3]

    // PR#566 — caffeine cutoff window + late-intake nudge. OPT-IN (default OFF, manual-first):
    // when enabled, MOVA works back from the user's bedtime by the dose's decay lead and flags any logged
    // intake that lands past that cutoff, with a calm inline nudge. Keys MIRROR the Android prefs
    // (KEY_CAFFEINE_CUTOFF / KEY_CAFFEINE_BEDTIME_MIN, default 23:00) so a layout reads the same on both.
    @AppStorage(Self.cutoffEnabledKey) private var cutoffEnabled = false
    @AppStorage(Self.bedtimeMinutesKey) private var bedtimeMinutes = 23 * 60
    static let cutoffEnabledKey = "mova.caffeine.cutoffNudge"
    static let bedtimeMinutesKey = "mova.caffeine.bedtimeMinutes"

    var body: some View {
        #if os(iOS)
        if NeoDesign.enabled {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            NeoSectionTitle("Caffeine")
            VStack(alignment: .leading, spacing: 14) {
                neoActive
                neoLog
                if !store.intakes.isEmpty { neoList }
                neoCutoff
            }
            .neoBlock(.warm)
        }
        .onReceive(ticker) { tick = $0 }
        } else {
        VStack(alignment: .leading, spacing: MovaMetrics.gap) {
            SectionHeader("Caffeine", overline: "Log")
            MovaCard(tint: StrandPalette.accent) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Log a coffee, tea, or energy drink and MOVA shows a rough estimate of how much may still be active. It's a guide based on a typical 5 to 6 hour half-life, not a measurement.")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)

                    activeHint

                    // PR#566 — the late-intake nudge sits right under the active hint when the cutoff is on
                    // and a logged intake is past it, so the timing warning is the first thing read.
                    lateIntakeNudge

                    Divider().overlay(StrandPalette.hairline)

                    // Optional amount — leave blank if you don't know it. We never invent a number.
                    HStack {
                        TextField("Amount in mg (optional)", text: $mgDraft)
                            .textFieldStyle(.roundedBorder)
                        #if os(iOS)
                            .keyboardType(.numberPad)
                        #endif
                        Text("mg")
                            .font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.textTertiary)
                    }

                    // Log "now" or a quick number of hours ago — mirrors the journal's day-pill row.
                    HStack {
                        Text("Had it")
                            .font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.textSecondary)
                        Spacer()
                        ForEach(quickHoursAgo, id: \.self) { h in
                            logPill(h == 0 ? "Now" : "\(h)h ago", hoursAgo: h)
                        }
                    }

                    Divider().overlay(StrandPalette.hairline)
                    cutoffSection

                    if !store.intakes.isEmpty {
                        Divider().overlay(StrandPalette.hairline)
                        loggedList
                    }
                }
            }
        }
        .onReceive(ticker) { tick = $0 }
        }
        #else
        VStack(alignment: .leading, spacing: MovaMetrics.gap) {
            SectionHeader("Caffeine", overline: "Log")
            MovaCard(tint: StrandPalette.accent) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Log a coffee, tea, or energy drink and MOVA shows a rough estimate of how much may still be active. It's a guide based on a typical 5 to 6 hour half-life, not a measurement.")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)

                    activeHint

                    // PR#566 — the late-intake nudge sits right under the active hint when the cutoff is on
                    // and a logged intake is past it, so the timing warning is the first thing read.
                    lateIntakeNudge

                    Divider().overlay(StrandPalette.hairline)

                    // Optional amount — leave blank if you don't know it. We never invent a number.
                    HStack {
                        TextField("Amount in mg (optional)", text: $mgDraft)
                            .textFieldStyle(.roundedBorder)
                        #if os(iOS)
                            .keyboardType(.numberPad)
                        #endif
                        Text("mg")
                            .font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.textTertiary)
                    }

                    // Log "now" or a quick number of hours ago — mirrors the journal's day-pill row.
                    HStack {
                        Text("Had it")
                            .font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.textSecondary)
                        Spacer()
                        ForEach(quickHoursAgo, id: \.self) { h in
                            logPill(h == 0 ? "Now" : "\(h)h ago", hoursAgo: h)
                        }
                    }

                    Divider().overlay(StrandPalette.hairline)
                    cutoffSection

                    if !store.intakes.isEmpty {
                        Divider().overlay(StrandPalette.hairline)
                        loggedList
                    }
                }
            }
        }
        .onReceive(ticker) { tick = $0 }
        #endif
    }

    #if os(iOS)
    // MARK: - iPhone layout

    private var neoActive: some View {
        let est = store.estimate()
        return VStack(alignment: .leading, spacing: MovaMetrics.space2) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(est.hasActive ? "May still be active" : store.intakes.isEmpty ? "Nothing logged" : "Mostly cleared")
                        .font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                    if est.hasActive {
                        NeoNumber(est.totalRemainingMg.map { String(localized: "About \(Int($0.rounded()))") }
                                        ?? String(localized: "Some caffeine"),
                                    unit: est.totalRemainingMg == nil ? nil : "mg", font: NeoStyle.blockNumber)
                    }
                }
                Spacer(minLength: MovaMetrics.space2)
                InsightsDisc(symbol: "cup.and.saucer.fill", color: NeoHue.warm.strong, size: 56)
            }
            if est.hasActive {
                InsightsText(activeDetail(est).sentenceStart)
                if est.totalRemainingMg != nil { InsightsCaffeineBars(left: hoursAhead) }
            } else {
                InsightsText(store.intakes.isEmpty
                             ? String(localized: "No caffeine logged. Log an intake to see an estimate.")
                             : String(localized: "Estimated mostly cleared. Nothing logged is likely still active."))
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// The same estimate, asked again for each of the next hours.
    private var hoursAhead: [(time: String, mg: Double)] {
        (0..<9).map { hour in
            let at = tick.addingTimeInterval(Double(hour) * 3600)
            let mg = CaffeineActiveEstimate.compute(intakes: store.intakes, now: at).totalRemainingMg ?? 0
            return (hour == 0 ? String(localized: "Now") : StressHourBars.hourWord(Int(at.timeIntervalSince1970)), mg)
        }
    }

    private var neoLog: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Log one").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                TextField("Amount in mg (optional)", text: $mgDraft)
                    .font(NeoStyle.body).multilineTextAlignment(.trailing)
                    .keyboardType(.numberPad)
                    .frame(minHeight: NeoStyle.minHitTarget)
            }
            .padding(.horizontal, 4)
            InsightsRow(spacing: 6) {
                ForEach(quickHoursAgo, id: \.self) { h in
                    InsightsChip(title: h == 0 ? String(localized: "Now") : String(localized: "\(h)h ago"),
                                 chosen: h == 0, fill: NeoStyle.track) { logIntake(hoursAgo: h) }
                        .accessibilityLabel(h == 0 ? "Log caffeine now" : "Log caffeine \(h) hours ago")
                        .accessibilityRemoveTraits(.isSelected)
                }
            }
        }
        .padding(MovaMetrics.space3)
        .background(NeoStyle.trackOnHue, in: RoundedRectangle(cornerRadius: NeoStyle.factRadius, style: .continuous))
    }

    private var neoList: some View {
        VStack(spacing: 0) {
            ForEach(store.intakes) { intake in
                HStack {
                    Text(intake.mg.map { String(localized: "\(Self.timeFormatter.string(from: intake.at)), \(Int($0.rounded())) mg") }
                         ?? String(localized: "\(Self.timeFormatter.string(from: intake.at)), amount not logged"))
                        .font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                    Spacer(minLength: MovaMetrics.space2)
                    if intake.isImported {
                        InsightsTag("Apple Health").padding(.trailing, MovaMetrics.space2)
                    } else {
                        Button { store.remove(intake.id) } label: {
                            Image(systemName: "xmark").font(.system(.subheadline, weight: .bold))
                                .foregroundStyle(StrandPalette.textSecondary)
                                .frame(width: NeoStyle.minHitTarget, height: NeoStyle.minHitTarget)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove caffeine intake at \(Self.timeFormatter.string(from: intake.at))")
                    }
                }
                .frame(minHeight: NeoStyle.minHitTarget)
            }
        }
        .padding(.leading, MovaMetrics.space4).padding(.trailing, MovaMetrics.space2).padding(.vertical, 6)
        .background(NeoStyle.trackOnHue, in: RoundedRectangle(cornerRadius: NeoStyle.factRadius, style: .continuous))
    }

    private var neoCutoff: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: $cutoffEnabled) {
                SettingsWords(title: String(localized: "Cutoff before bed"),
                              note: String(localized: "Warn me when I log caffeine too close to bedtime. A timing guide from your own bedtime, not a measurement."))
            }
            .tint(NeoHue.charge.strong)
            .accessibilityLabel("Warn me about caffeine close to bedtime")
            if cutoffEnabled {
                InsightsRow(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Bedtime").font(NeoStyle.label).foregroundStyle(StrandPalette.textSecondary)
                        DatePicker("Bedtime", selection: bedtimeBinding, displayedComponents: .hourAndMinute)
                            .labelsHidden()
                    }
                    .neoBlock(radius: NeoStyle.factRadius, padding: 14)
                    NeoFact("Stop after about", value: cutoffTimeLabel)
                }
                .fixedSize(horizontal: false, vertical: true)
                if latePastCutoffCount > 0 {
                    HStack(alignment: .top, spacing: MovaMetrics.space2) {
                        Image(systemName: "moon.zzz.fill").foregroundStyle(NeoHue.warm.strong).accessibilityHidden(true)
                        InsightsText(lateNudgeText, font: NeoStyle.bodyStrong, color: StrandPalette.textPrimary)
                    }
                    .accessibilityElement(children: .combine)
                }
                InsightsText(String(localized: "Stop caffeine after about \(cutoffTimeLabel) to keep most of it cleared by \(timeLabel(bedtimeMinutes))."))
            }
            InsightsText(String(localized: "A guide based on a typical 5 to 6 hour half-life, not a measurement."))
        }
    }
    #endif

    // MARK: - Cutoff window (PR#566) — bedtime + late-intake nudge

    /// The bedtime + cutoff controls: a toggle, and (when on) a bedtime picker plus the derived "stop after"
    /// time. OFF by default — nothing here surfaces or nags until the user opts in. The cutoff time itself is
    /// computed from the dose-decay lead (`CaffeineDecay.cutoffMinutesSinceMidnight`), so it's never a magic
    /// number and matches the "still active" math.
    @ViewBuilder private var cutoffSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Cutoff before bed")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textPrimary)
                    Text("Warn me when I log caffeine too close to bedtime. A timing guide from your own bedtime, not a measurement.")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Toggle("", isOn: $cutoffEnabled)
                    .labelsHidden().toggleStyle(.switch).tint(StrandPalette.accent)
                    .accessibilityLabel("Warn me about caffeine close to bedtime")
            }
            if cutoffEnabled {
                HStack {
                    Text("Bedtime")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textSecondary)
                    Spacer()
                    DatePicker("", selection: bedtimeBinding, displayedComponents: .hourAndMinute)
                        .labelsHidden()
                        .accessibilityLabel("Bedtime")
                }
                Text("Stop caffeine after about \(cutoffTimeLabel) to keep most of it cleared by \(timeLabel(bedtimeMinutes)).")
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The late-intake nudge — shown only when the cutoff is ON and at least one logged intake (today) falls
    /// past the cutoff for the user's bedtime. Honest: it warns about TIMING ("may keep you up"), never a
    /// health claim, and it disappears the moment no logged intake is past cutoff.
    @ViewBuilder private var lateIntakeNudge: some View {
        if cutoffEnabled, latePastCutoffCount > 0 {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "moon.zzz")
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.statusWarning)
                    .accessibilityHidden(true)
                Text(lateNudgeText)
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.statusWarning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .background(StrandPalette.statusWarning.opacity(0.10),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .accessibilityElement(children: .combine)
        }
    }

    /// Count of logged intakes whose local time-of-day is past the bedtime cutoff. Uses the shared decay
    /// model's `isPastCutoff` so the UI and the cutoff math can't drift. Each intake's wall-clock minute is
    /// compared against the cutoff derived from the user's bedtime.
    private var latePastCutoffCount: Int {
        store.intakes.filter { intake in
            CaffeineDecay.isPastCutoff(intakeMinutes: minutesSinceMidnight(intake.at),
                                       bedtimeMinutes: bedtimeMinutes)
        }.count
    }

    private var lateNudgeText: String {
        let n = latePastCutoffCount
        // Whole-phrase variants per count so translators see complete sentences (never a stitched lead).
        return n == 1
            ? String(localized: "A logged caffeine is past your bedtime cutoff. It may still be on board and keep you up. Just a timing heads-up.")
            : String(localized: "\(n) logged caffeines are past your bedtime cutoff. They may still be on board and keep you up. Just a timing heads-up.")
    }

    /// The cutoff time-of-day label, derived from bedtime minus the dose-decay lead (shared model).
    private var cutoffTimeLabel: String {
        timeLabel(CaffeineDecay.cutoffMinutesSinceMidnight(bedtimeMinutes: bedtimeMinutes))
    }

    /// Local minutes-since-midnight for a logged intake's wall-clock time.
    private func minutesSinceMidnight(_ date: Date) -> Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    /// Bridges the minutes-since-midnight bedtime pref to the DatePicker's Date.
    private var bedtimeBinding: Binding<Date> {
        Binding(
            get: {
                var c = DateComponents()
                c.hour = bedtimeMinutes / 60
                c.minute = bedtimeMinutes % 60
                return Calendar.current.date(from: c) ?? Date()
            },
            set: { date in
                let c = Calendar.current.dateComponents([.hour, .minute], from: date)
                bedtimeMinutes = min(max((c.hour ?? 23) * 60 + (c.minute ?? 0), 0), 24 * 60 - 1)
            }
        )
    }

    private func timeLabel(_ minutes: Int) -> String {
        var c = DateComponents()
        c.hour = minutes / 60
        c.minute = minutes % 60
        let date = Calendar.current.date(from: c) ?? Date()
        return Self.cutoffTimeFormatter.string(from: date)
    }

    /// #1821: routed through AppClock so the Clock format setting reaches this label. Was a `static
    /// let`, which would have frozen the reader's choice at first use until the app relaunched.
    private static var cutoffTimeFormatter: DateFormatter { AppClock.hourMinuteFormatter() }

    // MARK: - Active hint

    /// The "caffeine still active" readout. Computed from the logged intakes via the decay model. Shows
    /// an mg estimate only when at least one active intake had a known amount; otherwise it's worded
    /// without a number (honest: we don't fabricate a dose). Renders a calm "all clear" line when nothing
    /// is active so the card always reads as live, never blank.
    @ViewBuilder private var activeHint: some View {
        let est = store.estimate()
        if est.hasActive {
            VStack(alignment: .leading, spacing: 4) {
                Text(activeTitle(est))
                    .font(StrandFont.headline)
                    .foregroundStyle(StrandPalette.textPrimary)
                Text(activeDetail(est))
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        } else {
            Text(store.intakes.isEmpty
                 ? "No caffeine logged. Log an intake to see an estimate."
                 : "Estimated mostly cleared. Nothing logged is likely still active.")
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func activeTitle(_ est: CaffeineActiveEstimate) -> String {
        if let mg = est.totalRemainingMg {
            return String(localized: "About \(Int(mg.rounded())) mg may still be active")
        }
        return String(localized: "Caffeine may still be active")
    }

    /// Whole-phrase variants per combination (recent-intake line and/or multi-intake line) so
    /// translators always see a complete sentence rather than joined fragments.
    private func activeDetail(_ est: CaffeineActiveEstimate) -> String {
        let recent = est.hoursSinceMostRecentActive.map(hoursLabel)
        let count = est.activeIntakeCount
        switch (recent, count > 1) {
        case (let r?, true):
            return String(localized: "most recent intake about \(r) ago · \(count) intakes still in the estimate. Rough guide only, based on what you logged.")
        case (let r?, false):
            return String(localized: "most recent intake about \(r) ago. Rough guide only, based on what you logged.")
        case (nil, true):
            return String(localized: "\(count) intakes still in the estimate. Rough guide only, based on what you logged.")
        case (nil, false):
            return String(localized: "Rough guide only, based on what you logged.")
        }
    }

    private func hoursLabel(_ hrs: Double) -> String {
        if hrs < 1 { return String(localized: "under an hour") }
        let rounded = Int(hrs.rounded())
        return rounded == 1 ? String(localized: "1 hour") : String(localized: "\(rounded) hours")
    }

    // MARK: - Logged list

    @ViewBuilder private var loggedList: some View {
        Text("Logged today")
            .font(StrandFont.caption)
            .foregroundStyle(StrandPalette.textTertiary)
        ForEach(store.intakes) { intake in
            HStack {
                Text(intakeLabel(intake))
                    .font(StrandFont.body)
                    .foregroundStyle(StrandPalette.textPrimary)
                Spacer()
                // No remove control on an imported intake (#949): the next sync re-reads the same window
                // from Apple Health and would bring it straight back, so offering the button would be
                // offering something MOVA cannot honour. Remove it where it was logged.
                if intake.isImported {
                    Text("Apple Health")
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textTertiary)
                } else {
                    Button {
                        store.remove(intake.id)
                    } label: {
                        Image(systemName: "minus.circle.fill")
                            .font(StrandFont.body)
                            .foregroundStyle(StrandPalette.statusCritical)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove caffeine intake at \(Self.timeFormatter.string(from: intake.at))")
                }
            }
        }
    }

    private func intakeLabel(_ intake: CaffeineIntake) -> String {
        let time = Self.timeFormatter.string(from: intake.at)
        if let mg = intake.mg {
            return String(localized: "\(time) · \(Int(mg.rounded())) mg")
        }
        return String(localized: "\(time) · amount not logged")
    }

    // MARK: - Controls

    private func logPill(_ label: LocalizedStringKey, hoursAgo: Int) -> some View {
        pillButton(label, selected: false) { logIntake(hoursAgo: hoursAgo) }
    }

    private func logIntake(hoursAgo: Int) {
        let mg = Double(mgDraft.trimmingCharacters(in: .whitespaces))   // nil if blank/invalid
        let at = Calendar.current.date(byAdding: .hour, value: -hoursAgo, to: tick) ?? tick
        store.log(at: at, mg: mg)
        mgDraft = ""
    }

    private func pillButton(_ label: LocalizedStringKey, selected: Bool,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(StrandFont.footnote)
                .foregroundStyle(selected ? StrandPalette.surfaceBase : StrandPalette.textSecondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(selected ? StrandPalette.accent : StrandPalette.surfaceInset, in: Capsule())
                .overlay(Capsule().stroke(selected ? StrandPalette.accent : StrandPalette.hairline,
                                          lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    /// #1821: routed through AppClock so the Clock format setting reaches this label. Was a `static
    /// let`, which would have frozen the reader's choice at first use until the app relaunched.
    private static var timeFormatter: DateFormatter { AppClock.hourMinuteFormatter() }
}

#if os(iOS)
private extension String {
    /// The catalogue's detail line starts in lower case because it used to follow a title.
    var sentenceStart: String { prefix(1).uppercased() + dropFirst() }
}
#endif
