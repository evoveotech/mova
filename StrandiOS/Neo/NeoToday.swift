import SwiftUI
import StrandDesign
import StrandAnalytics
import WhoopStore

// MARK: - MOVA Today
//
// The top of the Today tab: the character, one sentence about the day, one suggestion, and the three
// scores. `LiquidTodayView` owns the data and every section below, and passes the figures in, so nothing
// here can show a different number from the rest of the page.

struct NeoHero: View {
    let charge: LiquidTodayView.ChargeDisplay
    /// nil until the first load.
    let advice: TodayAdvice?
    let isToday: Bool
    /// nil when live sessions are switched off in Settings.
    let startSession: (() -> Void)?

    @EnvironmentObject private var router: NavRouter
    @AppStorage(NeoCharacter.storageKey) private var characterRaw = NeoCharacter.goose.rawValue
    @State private var workingOut = false
    @State private var celebrating = false
    @State private var sheet: Sheet?

    private enum Sheet: String, Identifiable {
        case picker, breathe
        var id: String { rawValue }
    }

    private var character: NeoCharacter { .resolve(characterRaw) }

    var body: some View {
        let training = workingOut && isToday
        let special: CharacterMood? = training ? .train : celebrating && isToday ? .party : nil
        VStack(alignment: .leading, spacing: 0) {
            CharacterScene(character: character,
                           pose: special.map { .named($0, for: character) } ?? .forCharge(charge.pct, character: character),
                           mood: special ?? .forCharge(charge.pct))
                .overlay(alignment: .topTrailing) {
                    Button("Change") { sheet = .picker }
                        .buttonStyle(NeoButtonStyle(filled: false))
                        .padding(MovaMetrics.space2)
                        .accessibilityLabel("Change character")
                }
            VStack(alignment: .leading, spacing: MovaMetrics.space1) {
                Text(advice?.headline ?? " ").font(NeoStyle.headline)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text(words).font(NeoStyle.body)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let advice, isToday {
                    CharacterSpeech(advice: advice, character: character)
                    action(advice).padding(.top, 10)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, MovaMetrics.space5)
            .padding(.vertical, 18)
        }
        .background(StrandPalette.surfaceRaised)
        .clipShape(RoundedRectangle(cornerRadius: NeoStyle.heroRadius, style: .continuous))
        .background { WorkoutWatcher(active: $workingOut) }
        .onChange(of: workingOut) { was, now in celebrating = was && !now }
        .task(id: celebrating) {
            guard celebrating else { return }
            try? await Task.sleep(for: .seconds(12))
            if !Task.isCancelled { celebrating = false }
        }
        .sheet(item: $sheet) { which in
            switch which {
            case .picker: CharacterPicker(current: character)
            case .breathe:
                NavigationStack {
                    BreathingView().toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { sheet = nil } }
                    }
                }
            }
        }
    }

    /// Why, then what to do about it. A past day has nothing left to do.
    private var words: String {
        guard let advice else { return " " }
        return isToday ? "\(advice.reason) \(advice.tip)" : advice.reason
    }

    @ViewBuilder private func action(_ advice: TodayAdvice) -> some View {
        switch advice.action {
        case .session:
            if let startSession { wide("Start session", startSession) }
        case .breathe: wide("Breathe") { sheet = .breathe }
        case .strap: wide("Check data sources") { router.openDevices() }
        }
    }

    private func wide(_ title: LocalizedStringKey, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).frame(maxWidth: .infinity, minHeight: 50) }
            .buttonStyle(NeoButtonStyle())
    }
}

/// The words on Today. Says only what the numbers support, and never suggests a harder day when the
/// app's own readiness verdict says otherwise.
struct TodayAdvice: Equatable {
    enum Action { case session, breathe, strap }

    let headline: String
    let reason: String
    let tip: String
    let action: Action

    init(charge: LiquidTodayView.ChargeDisplay, day: DailyMetric?, baselines: ChargeBaselines.Resolved?,
         readiness: ReadinessEngine.Level, returning: Bool, isToday: Bool) {
        guard let pct = charge.pct else {
            action = .strap
            tip = String(localized: "Check that your data source shares HRV with MOVA.")
            if !isToday {
                headline = String(localized: "No Charge this day")
                reason = String(localized: "Anything else that was recorded is below.")
            } else if let progress = charge.calibrationDetail {
                // The baseline only counts recent nights, so a long break starts it again.
                headline = returning ? String(localized: "Welcome back") : String(localized: "Getting to know you")
                reason = returning ? String(localized: "It's been a while. \(progress)") : progress
            } else {
                headline = String(localized: "No recent scores")
                reason = String(localized: "Charge compares your HRV with your usual range.")
            }
            return
        }
        headline = pct < 34 ? String(localized: "Take it easy")
            : pct < 67 ? String(localized: "Steady") : String(localized: "Ready to go")
        if case .carried(_, let caption) = charge {
            reason = String(localized: "\(caption). Today's Charge isn't in yet.")
        } else {
            // The learned range is the current one, so it only describes today.
            reason = isToday ? Self.explain(day, baselines) : String(localized: "Your Charge was \(Int(pct.rounded())).")
        }
        if pct < 34 || readiness == .rundown || readiness == .strained {
            tip = String(localized: "Keep it light and get to bed early.")
            action = .breathe
        } else {
            tip = pct >= 67 && readiness == .primed ? String(localized: "A harder session suits you today.")
                : String(localized: "A normal day. Train as you feel.")
            action = .session
        }
    }

    /// Where HRV and resting heart rate sit against the wearer's own learned range.
    private static func explain(_ day: DailyMetric?, _ baselines: ChargeBaselines.Resolved?) -> String {
        func place(_ value: Double?, _ state: BaselineState?) -> Int? {
            guard let value, let state, state.usable else { return nil }
            let d = Baselines.deviation(value, state: state)
            return d.inNormalRange ? 0 : d.delta > 0 ? 1 : -1
        }
        let hrv = place(day?.avgHrv, baselines?.hrv)
        let resting = place(day?.restingHr.map(Double.init), baselines?.restingHR)
        switch (hrv, resting) {
        case (1?, 1?):   return String(localized: "HRV and resting heart rate are both above your usual.")
        case (1?, .some(-1)):  return String(localized: "HRV is above your usual and resting heart rate is below it.")
        case (1?, _):    return String(localized: "HRV is above your usual.")
        case (.some(-1), 1?):  return String(localized: "HRV is below your usual and resting heart rate is above it.")
        case (.some(-1), .some(-1)): return String(localized: "HRV and resting heart rate are both below your usual.")
        case (.some(-1), _):   return String(localized: "HRV is below your usual.")
        case (_, 1?):    return String(localized: "Resting heart rate is above your usual.")
        case (_, .some(-1)):   return String(localized: "Resting heart rate is below your usual.")
        case (0?, _), (_, 0?): return String(localized: "HRV and resting heart rate are in your usual range.")
        default:         return String(localized: "Based on last night's sleep.")
        }
    }
}

// MARK: - Scores

/// Three tiles side by side, or stacked at the largest text sizes.
struct NeoScoreRow<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 10))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
        layout { content }
    }
}

/// A score. The tile opens its trend; the small "i" opens how it is worked out.
struct ScoreTile: View {
    let title: LocalizedStringKey
    let value: String?
    let note: String
    let hue: NeoHue
    let metric: String
    let pendingIcon: String
    var nights: Int? = nil
    var carried = false
    let onGuide: () -> Void

    var body: some View {
        NavigationLink(value: TabRoute.metric(metric)) {
            NeoScoreTile(title, value: value, note: note, hue: hue, pendingIcon: pendingIcon,
                         progress: nights.map { ($0, Baselines.minNightsSeed) }, carried: carried,
                         pendingSpoken: nights.map {
                             String(localized: "Learning your baseline, \($0) of \(Baselines.minNightsSeed) nights.")
                         })
        }
        .buttonStyle(LiquidPressStyle())
        .overlay(alignment: .topTrailing) {
            Button(action: onGuide) {
                Image(systemName: "info.circle").font(NeoStyle.label)
                    .foregroundStyle(Color.white)
                    .frame(width: NeoStyle.minHitTarget, height: NeoStyle.minHitTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("How \(Text(title)) is worked out"))
        }
    }
}

/// Reports only "a workout is running", filtering out `AppModel`'s once-a-second updates.
private struct WorkoutWatcher: View {
    @EnvironmentObject private var app: AppModel
    @Binding var active: Bool

    var body: some View {
        Color.clear.onReceive(app.$activeWorkout) { workout in
            if active != (workout != nil) { active = workout != nil }
        }
    }
}

// MARK: - Account upsell

/// The signed-out nudge on Neo Today — the `AccountUpsellCard` twin in Neo
/// chrome: same prefs key, same self-erasing behaviour (renders only while
/// signed out and until dismissed), same `HostedSyncView` sheet, same
/// loss-protection copy. NOT yet placed in NeoToday's layout — wiring it in is
/// a deliberate placement decision (the classic and liquid Todays carry it
/// above the reorderable sections).
struct TodayAccountUpsell: View {
    let repo: Repository
    @AppStorage(AccountUpsellPrefs.dismissedKey) private var dismissed = false
    @StateObject private var store: HostedSyncStore
    @State private var showAccount = false

    init(repo: Repository) {
        self.repo = repo
        _store = StateObject(wrappedValue: HostedSyncStore { await repo.syncLocalDataSource() })
    }

    private static let isoDay: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// Names the user's own oldest data day — "your history since Nov 14" lands
    /// harder than "your data". Generic hook until the store has its first day.
    private var hookTitle: String {
        guard let earliest = repo.freshness.earliestDay,
              let day = Self.isoDay.date(from: earliest) else {
            return String(localized: "Your data lives only on this device")
        }
        let formatted = day.formatted(.dateTime.month(.wide).day())
        return String(localized: "Your history since \(formatted) lives only on this device")
    }

    var body: some View {
        if !dismissed && !store.isSignedIn {
            VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                HStack(alignment: .top, spacing: MovaMetrics.space3) {
                    NeoSpot("lock.shield", hue: .charge, size: 44)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(hookTitle).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                        Text("That's the privacy promise — nothing leaves this device without you asking. But it also means a lost phone or reinstall takes it all. A MOVA account keeps a copy safe and restores it on any device — this one stays the master.")
                            .font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                    NeoIconButton(symbol: "xmark", label: "Dismiss account suggestion", action: { dismissed = true })
                }
                Button("Protect my data") { showAccount = true }
                    .buttonStyle(NeoButtonStyle())
                Text("Optional — MOVA works fully offline, account or not.")
                    .font(NeoStyle.label).foregroundStyle(StrandPalette.textTertiary)
            }
            .neoBlock(.charge, radius: NeoStyle.heroRadius)
            .onAppear { store.reloadSession() }
            .sheet(isPresented: $showAccount, onDismiss: { store.reloadSession() }) {
                HostedSyncView(repo: repo, onClose: { showAccount = false })
            }
        }
    }
}
