import SwiftUI
import StrandAnalytics
import StrandDesign

/// Spec 043: "one line logs anything." A single field parses through `QuickLogParser` (the
/// spec-043 twin — deterministic, oracle-pinned against Kotlin) and shows WHAT the line became
/// before anything is written (FR-03). Confirm routes the intent through the existing stores —
/// weigh-in → `body_weight_entry`, food → `food_entry`, caffeine → the existing
/// `CaffeineLogStore` lane, everything else → a journal note. No new table, no new dedup keys.
/// Sits first in the Insights "log today" block, above the journal card.
struct QuickLogCard: View {
    @EnvironmentObject var repo: Repository
    @State private var line = ""
    /// The last thing written, kept until the field changes — a calm "it landed" read,
    /// not a toast.
    @State private var loggedLabel: String? = nil
    @State private var logging = false

    private var parsed: QuickLogParse { QuickLogParser.parse(line) }
    private var canLog: Bool {
        if case .invalid = parsed.intent { return false }
        return !logging
    }

    var body: some View {
        #if os(iOS)
        if NeoDesign.enabled {
            VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                NeoSectionTitle("Quick log")
                VStack(alignment: .leading, spacing: 14) {
                    guide
                    field(font: NeoStyle.body)
                    interpretation(font: NeoStyle.body)
                    actions
                }
                .neoBlock(.warm)
            }
        } else {
            classic
        }
        #else
        classic
        #endif
    }

    private var classic: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.gap) {
            SectionHeader("Quick log", overline: "Log")
            MovaCard(tint: StrandPalette.accent) {
                VStack(alignment: .leading, spacing: 10) {
                    guide
                    field(font: StrandFont.body)
                    interpretation(font: StrandFont.footnote)
                    actions
                }
            }
        }
    }

    private var guide: some View {
        Text("One line logs a weigh-in, food, caffeine, or a note — try \"75.2 kg\", \"coffee 80mg\", \"lunch pasta 650\". Anything else lands as a journal note.")
            .font(StrandFont.footnote)
            .foregroundStyle(StrandPalette.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func field(font: Font) -> some View {
        TextField("e.g. lunch pasta 650 @16:30", text: $line)
            .font(font)
            .textFieldStyle(.roundedBorder)
            .submitLabel(.done)
            // onChangeCompat, not onChange: the zero/one-arg form is macOS 14+, and this card
            // also compiles for the macOS 13 classic shell.
            .onChangeCompat(of: line) { _ in loggedLabel = nil }
    }

    /// "What the line became" — live, before any write (FR-03). Weight is a day-level record,
    /// so no clock; food/caffeine show the `@HH:MM` time or "now"; a note says so.
    @ViewBuilder private func interpretation(font: Font) -> some View {
        if let loggedLabel {
            Label(loggedLabel, systemImage: "checkmark.circle.fill")
                .font(font)
                .foregroundStyle(StrandPalette.statusPositive)
        } else if line.trimmingCharacters(in: .whitespaces).isEmpty {
            Text("Type one line — nothing is written until you tap Log.")
                .font(font)
                .foregroundStyle(StrandPalette.textTertiary)
        } else {
            Label(interpretationText, systemImage: interpretationSymbol)
                .font(font)
                .foregroundStyle(canLog ? StrandPalette.textSecondary : StrandPalette.statusWarning)
        }
    }

    private var actions: some View {
        HStack(spacing: MovaMetrics.space3) {
            MovaButton("Log", systemImage: "checkmark", kind: .primary) { Task { await write() } }
                .disabled(!canLog)
            MovaButton("Clear", kind: .secondary) { line = "" }
                .disabled(line.isEmpty)
            Spacer()
        }
    }

    // MARK: - Interpretation copy

    private var interpretationSymbol: String {
        switch parsed.intent {
        case .weight: return "scalemass"
        case .food: return "fork.knife"
        case .caffeine: return "cup.and.saucer.fill"
        case .note: return "note.text"
        case .invalid: return "exclamationmark.circle"
        }
    }

    private var interpretationText: String {
        switch parsed.intent {
        case .weight(let kg):
            return String(localized: "Weigh-in · \(Self.kgLabel(kg)) · today")
        case .food(let name, let kcal, let meal):
            let mealPart = meal.map { " · \(mealLabel($0))" } ?? ""
            return String(localized: "Food · \(name) · \(Self.kcalLabel(kcal))\(mealPart) · \(timeClause)")
        case .caffeine(let mg):
            let mgPart = mg.map { " · \(Int($0.rounded())) mg" } ?? ""
            return String(localized: "Caffeine\(mgPart) · \(timeClause)")
        case .note:
            return String(localized: "Journal note")
        case .invalid:
            return String(localized: "Can't store that — check the number")
        }
    }

    private var timeClause: String {
        if let mins = parsed.atMinutes {
            return String(localized: "today \(Self.timeString(mins))")
        }
        return String(localized: "now")
    }

    private func mealLabel(_ meal: FoodLog.MealKind) -> String {
        switch meal {
        case .breakfast: return String(localized: "Breakfast")
        case .lunch: return String(localized: "Lunch")
        case .dinner: return String(localized: "Dinner")
        case .snack: return String(localized: "Snack")
        }
    }

    // MARK: - Write

    /// The exact write paths every other logging surface uses — same stores, same dedup keys,
    /// same sync. `@HH:MM` lands on today's clock; weight stays a day-level record; a note
    /// keeps its line (the `@…` stays in the text per FR-05).
    private func write() async {
        logging = true
        defer { logging = false }
        let at = parsed.atMinutes.map(Self.todayAtMinutes) ?? Date()
        switch parsed.intent {
        case .weight(let kg):
            guard await repo.logWeight(kg: kg, at: Date()) != nil else { return }
            loggedLabel = String(localized: "Logged a weigh-in")
        case .food(let name, let kcal, let meal):
            guard await repo.logFood(name: name, kcal: kcal, at: at, meal: meal) != nil else { return }
            loggedLabel = String(localized: "Logged food")
        case .caffeine(let mg):
            CaffeineLogStore.shared.log(at: at, mg: mg)
            loggedLabel = String(localized: "Logged caffeine")
        case .note(let text):
            await repo.saveJournalAnswer(day: Repository.localDayKey(Date()),
                                         question: "note", answeredYes: true, notes: text)
            loggedLabel = String(localized: "Logged a note")
        case .invalid:
            return
        }
        line = ""
    }

    /// Today at `mins` past local midnight — the `@HH:MM` timestamp (food/caffeine only).
    private static func todayAtMinutes(_ mins: Int) -> Date {
        Calendar.current.date(bySettingHour: mins / 60, minute: mins % 60, second: 0,
                              of: Date()) ?? Date()
    }

    private static func timeString(_ mins: Int) -> String {
        Self.timeFormatter.string(from: todayAtMinutes(mins))
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.timeStyle = .short
        f.dateStyle = .none
        return f
    }()

    private static func kgLabel(_ kg: Double) -> String {
        String(format: "%.1f kg", kg)
    }

    private static func kcalLabel(_ kcal: Double) -> String {
        String(localized: "\(Int(kcal.rounded())) kcal")
    }
}
