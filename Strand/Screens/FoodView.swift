import SwiftUI
import StrandAnalytics
import StrandDesign
import WhoopStore
import Foundation

// MARK: - Food page (spec 032 / F5-A) — one screen every shell shares
//
// A logical-day log of what the wearer ate: day switcher on the 04:00-rollover day key, the day's
// summed totals up top, entries grouped into meals, and one sheet that adds or edits an entry.
// The catalogue, barcode and estimation surfaces stay upstream (spec B+); this is the manual-entry
// slice — name, kcal, when, an optional meal pick, macros and note.
//
// Kotlin twin: `com.mova.ui.FoodScreen` + `FoodScreen.FoodEntrySheet` (same page, Compose).

/// What the entry sheet edits: a new log entry or an existing one. `Identifiable` so `.sheet(item:)`
/// presents it — which also rebuilds the sheet when a different row is tapped.
struct FoodEntryDraft: Identifiable {
    let id: String
    let name: String
    let kcal: Double
    let proteinG: Double?
    let carbsG: Double?
    let fatG: Double?
    let at: Date
    let meal: FoodLog.MealKind?
    let note: String?
    /// False for a brand-new entry — the sheet hides Delete and the save path inserts.
    let isExisting: Bool

    /// A fresh entry stamped on the logical day currently on screen (or now, when looking at today).
    init(onDay dayKey: String, calendar: Calendar = .current) {
        self.id = UUID().uuidString
        self.name = ""
        self.kcal = 0
        self.proteinG = nil
        self.carbsG = nil
        self.fatG = nil
        // On today's page the entry defaults to now; on another day's it defaults to noon of that
        // logical day — noon never straddles the 04:00 rollover.
        let isToday = dayKey == LogicalDay.key(Date(), calendar: calendar)
        self.at = isToday ? Date()
            : (LogicalDay.moment(onDay: dayKey, timeOf: Date(), calendar: calendar)
               ?? WeightSeries.date(forDay: dayKey, in: calendar.timeZone) ?? Date())
        self.meal = nil
        self.note = nil
        self.isExisting = false
    }

    /// An existing entry from the log.
    init(entry: FoodEntry) {
        self.id = entry.id
        self.name = entry.name
        self.kcal = entry.kcal
        self.proteinG = entry.proteinG
        self.carbsG = entry.carbsG
        self.fatG = entry.fatG
        self.at = Date(timeIntervalSince1970: TimeInterval(entry.loggedAt))
        self.meal = entry.meal.flatMap(FoodLog.MealKind.init(rawValue:))
        self.note = entry.note
        self.isExisting = true
    }
}

/// A picked meal in words — the sheet's picker and the meal-group headers both read here.
/// Kotlin twin: `FoodScreen.mealLabel`.
enum MealKindText {
    static func name(_ meal: FoodLog.MealKind) -> String {
        switch meal {
        case .breakfast: String(localized: "Breakfast")
        case .lunch: String(localized: "Lunch")
        case .dinner: String(localized: "Dinner")
        case .snack: String(localized: "Snack")
        }
    }
}

struct FoodView: View {
    @EnvironmentObject var repo: Repository

    /// The logical day on screen — `nil` until the first load stamps today.
    @State private var dayKey: String = ""
    @State private var day: FoodLog.FoodDay?
    @State private var draft: FoodEntryDraft?
    @State private var loaded = false
    @State private var refreshing = false

    /// Today under the 04:00 rollover — a 02:00 glance still reads yesterday.
    private var todayKey: String { LogicalDay.key(Date()) }

    var body: some View {
        ScreenScaffold(title: "Food",
                       subtitle: "What you ate, day by day.",
                       onRefresh: { await refresh() },
                       trailing: { trailingButtons }) {
            VStack(alignment: .leading, spacing: MovaMetrics.sectionGap) {
                daySwitcher
                if loaded {
                    totalsCard
                    if let day, !day.meals.isEmpty {
                        ForEach(day.meals) { meal in
                            mealSection(meal)
                        }
                    } else {
                        Text(dayKey == todayKey
                             ? "Nothing logged yet today. Tap + to log what you ate."
                             : "Nothing logged on this day.")
                            .font(StrandFont.subhead)
                            .foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    loadingCard
                }
            }
        }
        .task {
            dayKey = todayKey
            await reload()
        }
        .onChange(of: dayKey) { _ in
            Task { await reload() }
        }
        .sheet(item: $draft) { d in
            FoodEntrySheet(draft: d,
                           onSave: { name, kcal, protein, carbs, fat, at, meal, note in
                               if d.isExisting {
                                   _ = await repo.updateFood(id: d.id, name: name, kcal: kcal,
                                                             proteinG: protein, carbsG: carbs,
                                                             fatG: fat, at: at, meal: meal, note: note)
                               } else {
                                   _ = await repo.logFood(name: name, kcal: kcal, at: at, meal: meal,
                                                          proteinG: protein, carbsG: carbs,
                                                          fatG: fat, note: note)
                               }
                               await reload()
                           },
                           onDelete: d.isExisting ? {
                               _ = await repo.deleteFood(id: d.id)
                               await reload()
                           } : nil)
        }
    }

    // MARK: - Day switcher

    /// The logical-day picker: prev/next chevrons step the calendar day the key names; a "Today"
    /// jump appears whenever the page is not on today.
    private var daySwitcher: some View {
        HStack(spacing: MovaMetrics.gap) {
            Button { shiftDay(by: -1) } label: {
                Image(systemName: "chevron.left")
                    .font(StrandFont.headline)
                    .foregroundStyle(StrandPalette.accent)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Previous day")

            Spacer()

            Text(dayLabel)
                .font(StrandFont.headline)
                .foregroundStyle(StrandPalette.textPrimary)

            Spacer()

            Button { shiftDay(by: 1) } label: {
                Image(systemName: "chevron.right")
                    .font(StrandFont.headline)
                    .foregroundStyle(dayKey < todayKey ? StrandPalette.accent
                                                       : StrandPalette.textTertiary)
            }
            .buttonStyle(.plain)
            .disabled(dayKey >= todayKey)
            .accessibilityLabel("Next day")

            if dayKey != todayKey {
                Button(String(localized: "Today")) { dayKey = todayKey }
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.accent)
                    .buttonStyle(.plain)
            }
        }
        .padding(.vertical, MovaMetrics.space2)
    }

    /// The day key in words — "Today" / "Yesterday" where the logical day reads so, else a date.
    private var dayLabel: String {
        guard !dayKey.isEmpty else { return "" }
        if dayKey == todayKey { return String(localized: "Today") }
        let yesterday = shiftedDayKey(from: todayKey, by: -1)
        if dayKey == yesterday { return String(localized: "Yesterday") }
        guard let noon = WeightSeries.date(forDay: dayKey, in: .current) else { return dayKey }
        return noon.formatted(date: .abbreviated, time: .omitted)
    }

    /// `dayKey` moved `delta` calendar days (noon-anchored, so DST cannot skip or repeat).
    private func shiftDay(by delta: Int) {
        let next = shiftedDayKey(from: dayKey, by: delta)
        if !next.isEmpty { dayKey = next }
    }

    private func shiftedDayKey(from key: String, by delta: Int) -> String {
        guard let noon = WeightSeries.date(forDay: key, in: .current),
              let moved = Calendar.current.date(byAdding: .day, value: delta, to: noon)
        else { return "" }
        return Repository.localDayKey(moved)
    }

    // MARK: - Header + meals

    /// The day's summed intake: kcal always, each macro only when some entry knew it.
    private var totalsCard: some View {
        MovaCard {
            VStack(alignment: .leading, spacing: MovaMetrics.gap) {
                Text("Day total").strandOverline()
                HStack(alignment: .firstTextBaseline, spacing: MovaMetrics.gap) {
                    Text("\(Int((day?.totals.kcal ?? 0).rounded()))")
                        .font(StrandFont.title2)
                        .foregroundStyle(StrandPalette.textPrimary)
                    Text("kcal")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textSecondary)
                    Spacer()
                    macroCaption
                }
            }
        }
    }

    /// The macro tail of the header — each gram figure only when the day knows it.
    @ViewBuilder private var macroCaption: some View {
        let totals = day?.totals ?? FoodLog.FoodTotals()
        HStack(spacing: MovaMetrics.gap) {
            if let p = totals.proteinG { macroPill("P", grams: p) }
            if let c = totals.carbsG { macroPill("C", grams: c) }
            if let f = totals.fatG { macroPill("F", grams: f) }
        }
        .font(StrandFont.footnote)
        .foregroundStyle(StrandPalette.textSecondary)
    }

    private func macroPill(_ letter: String, grams: Double) -> some View {
        Text("\(letter) \(Int(grams.rounded())) g")
    }

    /// One meal group: its kind and subtotal up top, the entries under it in eating order.
    private func mealSection(_ meal: FoodLog.Meal) -> some View {
        MovaCard {
            VStack(alignment: .leading, spacing: MovaMetrics.gap) {
                HStack(alignment: .firstTextBaseline) {
                    Label(MealKindText.name(meal.kind), systemImage: mealIcon(meal.kind))
                        .font(StrandFont.headline)
                        .foregroundStyle(StrandPalette.textPrimary)
                    Spacer()
                    Text("\(Int(meal.totals.kcal.rounded())) kcal")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                }
                ForEach(meal.entries, id: \.id) { entry in
                    entryRow(entry)
                }
            }
        }
    }

    /// One log line: time, name (+note), kcal; taps open the editor.
    private func entryRow(_ entry: FoodEntry) -> some View {
        Button {
            draft = FoodEntryDraft(entry: entry)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: MovaMetrics.gap) {
                Text(Date(timeIntervalSince1970: TimeInterval(entry.loggedAt))
                    .formatted(date: .omitted, time: .shortened))
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .frame(width: 64, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.name)
                        .font(StrandFont.body)
                        .foregroundStyle(StrandPalette.textPrimary)
                    if let note = entry.note, !note.isEmpty {
                        Text(note)
                            .font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.textSecondary)
                            .lineLimit(2)
                    }
                }
                Spacer()
                Text("\(Int(entry.kcal.rounded())) kcal")
                    .font(StrandFont.body)
                    .foregroundStyle(StrandPalette.textSecondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(entry.name), \(Int(entry.kcal.rounded())) kcal")
    }

    private func mealIcon(_ kind: FoodLog.MealKind) -> String {
        switch kind {
        case .breakfast: return "sunrise.fill"
        case .lunch: return "sun.max.fill"
        case .dinner: return "moon.stars.fill"
        case .snack: return "carrot.fill"
        }
    }

    // MARK: - Chrome

    private var trailingButtons: some View {
        HStack(spacing: MovaMetrics.gap) {
            if refreshing {
                ProgressView().controlSize(.small)
            }
            Button { draft = FoodEntryDraft(onDay: dayKey.isEmpty ? todayKey : dayKey) } label: {
                Image(systemName: "plus")
                    .font(StrandFont.headline)
                    .foregroundStyle(StrandPalette.accent)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Log food")
        }
    }

    private var loadingCard: some View {
        MovaCard {
            VStack(alignment: .leading, spacing: MovaMetrics.gap) {
                Text("Loading").strandOverline()
                ProgressView()
            }
        }
    }

    // MARK: - Loading

    private func reload() async {
        guard !dayKey.isEmpty else { return }
        day = await repo.foodDay(dayKey)
        loaded = true
    }

    private func refresh() async {
        refreshing = true
        defer { refreshing = false }
        await reload()
    }
}

// MARK: - Entry sheet

/// The add/edit sheet: name + kcal are the entry; macros, meal pick and note are optional. The draft
/// carries display strings so an empty macro field means "unknown" rather than zero.
/// Kotlin twin: `FoodScreen.FoodEntrySheet` (MovaBottomSheet).
struct FoodEntrySheet: View {
    let draft: FoodEntryDraft
    let onSave: (String, Double, Double?, Double?, Double?, Date, FoodLog.MealKind?, String?) async -> Void
    /// Nil for a new entry — there is nothing to delete yet.
    let onDelete: (() async -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var name: String = ""
    @State private var kcalText: String = ""
    @State private var proteinText: String = ""
    @State private var carbsText: String = ""
    @State private var fatText: String = ""
    @State private var at: Date = Date()
    @State private var meal: FoodLog.MealKind?
    @State private var note: String = ""
    @State private var saving = false
    @State private var confirmingDelete = false

    /// A typed number or nil; an empty optional field is "unknown", not zero. A comma decimal
    /// separator parses too — half the shipped locales type it.
    private static func parse(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        return Double(trimmed.replacingOccurrences(of: ",", with: "."))
    }

    /// Save is allowed when the name is non-blank and kcal parses to a finite plausible figure
    /// (same bound `isValidFoodEntry` enforces), with every typed macro a finite non-negative.
    private var canSave: Bool {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let kcal = Self.parse(kcalText), kcal >= 0, kcal < 50_000 else { return false }
        for field in [proteinText, carbsText, fatText] {
            let trimmed = field.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty {
                guard let value = Self.parse(field), value >= 0, value < 1_000_000 else { return false }
            }
        }
        return true
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("What did you eat?", text: $name)
                    HStack {
                        TextField("Calories", text: $kcalText)
                            #if os(iOS)
                            .keyboardType(.decimalPad)
                            #endif
                        Text("kcal")
                            .font(StrandFont.body)
                            .foregroundStyle(StrandPalette.textSecondary)
                    }
                    DatePicker("When", selection: $at)
                    Picker("Meal", selection: $meal) {
                        Text("From time").tag(FoodLog.MealKind?.none)
                        ForEach(FoodLog.MealKind.allCases, id: \.self) { kind in
                            Text(MealKindText.name(kind)).tag(FoodLog.MealKind?.some(kind))
                        }
                    }
                }
                Section("Macros (optional)") {
                    macroField("Protein", text: $proteinText)
                    macroField("Carbs", text: $carbsText)
                    macroField("Fat", text: $fatText)
                }
                Section("Note") {
                    TextField("Optional", text: $note, axis: .vertical)
                }
                if onDelete != nil {
                    Section {
                        Button(role: .destructive) {
                            confirmingDelete = true
                        } label: {
                            Text("Delete entry").frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            .navigationTitle(Text(draft.isExisting ? "Edit entry" : "Log food"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let kcal = Self.parse(kcalText) else { return }
                        Task {
                            saving = true
                            await onSave(name.trimmingCharacters(in: .whitespacesAndNewlines), kcal,
                                         Self.parse(proteinText), Self.parse(carbsText),
                                         Self.parse(fatText), at, meal,
                                         note.isEmpty ? nil : note)
                            dismiss()
                        }
                    }
                    .disabled(!canSave || saving)
                }
            }
            .confirmationDialog(Text("Delete this entry?"), isPresented: $confirmingDelete,
                                titleVisibility: .visible) {
                Button("Delete entry", role: .destructive) {
                    Task {
                        saving = true
                        if let onDelete { await onDelete() }
                        dismiss()
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
        }
        .onAppear {
            name = draft.name
            kcalText = draft.isExisting ? String(format: "%.0f", draft.kcal) : ""
            proteinText = draft.proteinG.map { String(format: "%.1f", $0) } ?? ""
            carbsText = draft.carbsG.map { String(format: "%.1f", $0) } ?? ""
            fatText = draft.fatG.map { String(format: "%.1f", $0) } ?? ""
            at = draft.at
            meal = draft.meal
            note = draft.note ?? ""
        }
    }

    /// One optional gram field — blank stays unknown.
    private func macroField(_ label: LocalizedStringKey, text: Binding<String>) -> some View {
        HStack {
            TextField(label, text: text)
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
            Text("g")
                .font(StrandFont.body)
                .foregroundStyle(StrandPalette.textSecondary)
        }
    }
}

