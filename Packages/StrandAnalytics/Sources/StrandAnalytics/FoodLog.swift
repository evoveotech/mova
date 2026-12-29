import Foundation
import WhoopStore

/// Pure helpers over the food log — logical-day stamping, meal grouping, entry builders.
/// Database-free: every function takes its inputs and is twin-tested against Kotlin.
///
/// Kotlin twin: `com.mova.analytics.FoodLog`. Fork source: `Food/FoodLog.swift` (StrandCore) —
/// spec-A slice only (no catalogue, pots, favourites or estimation).
public enum FoodLog {

    // MARK: Meals

    /// The meal an entry counts to. Kotlin twin: `FoodLog.MealKind`.
    public enum MealKind: String, CaseIterable, Sendable, Codable {
        case breakfast, lunch, dinner, snack

        /// The meal a time of day usually is, when the wearer did not pick one.
        /// Kotlin twin: `FoodLog.MealKind.around`.
        public static func around(_ date: Date, calendar: Calendar = .current) -> MealKind {
            let parts = calendar.dateComponents([.hour, .minute], from: date)
            let minutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            switch minutes {
            case 4 * 60..<(10 * 60 + 30): return .breakfast
            case (11 * 60)..<(15 * 60): return .lunch
            case (17 * 60)..<(22 * 60): return .dinner
            default: return .snack
            }
        }
    }

    /// The summed nutrients of a meal or a day: `kcal` is always known (every entry carries it);
    /// the macros stay nil when NO contributing entry knew them — unknown is not zero.
    /// Kotlin twin: `FoodLog.FoodTotals`.
    public struct FoodTotals: Equatable, Sendable {
        public var kcal: Double
        public var proteinG: Double?
        public var carbsG: Double?
        public var fatG: Double?

        public init(kcal: Double = 0, proteinG: Double? = nil, carbsG: Double? = nil, fatG: Double? = nil) {
            self.kcal = kcal
            self.proteinG = proteinG
            self.carbsG = carbsG
            self.fatG = fatG
        }

        /// `lhs + rhs`, each macro summing only when at least one side knew it.
        /// Kotlin twin: `FoodLog.FoodTotals.plus`.
        public static func + (lhs: FoodTotals, rhs: FoodTotals) -> FoodTotals {
            FoodTotals(kcal: lhs.kcal + rhs.kcal,
                       proteinG: lhs.proteinG.map { $0 + (rhs.proteinG ?? 0) } ?? rhs.proteinG,
                       carbsG: lhs.carbsG.map { $0 + (rhs.carbsG ?? 0) } ?? rhs.carbsG,
                       fatG: lhs.fatG.map { $0 + (rhs.fatG ?? 0) } ?? rhs.fatG)
        }

        /// The total of `entries` — the same fold the store's day re-bank applies.
        /// Kotlin twin: `FoodLog.FoodTotals.sum`.
        public static func sum(_ entries: [FoodEntry]) -> FoodTotals {
            entries.reduce(FoodTotals()) { $0 + FoodTotals(kcal: $1.kcal, proteinG: $1.proteinG,
                                                           carbsG: $1.carbsG, fatG: $1.fatG) }
        }
    }

    /// Entries eaten together: within `mealGap` of the previous one, or sharing a meal the wearer picked.
    /// Kotlin twin: `FoodLog.Meal`.
    public struct Meal: Equatable, Sendable, Identifiable {
        public var id: String { entries.first?.id ?? "" }
        public var kind: MealKind
        public var start: Date
        public var entries: [FoodEntry]
        public var totals: FoodTotals

        public init(kind: MealKind, start: Date, entries: [FoodEntry], totals: FoodTotals) {
            self.kind = kind
            self.start = start
            self.entries = entries
            self.totals = totals
        }
    }

    /// One logical day of the log — its entries, its meal groups and their summed totals.
    /// Kotlin twin: `FoodLog.FoodDay`.
    public struct FoodDay: Equatable, Sendable {
        public var day: String
        public var entries: [FoodEntry]
        public var meals: [Meal]
        public var totals: FoodTotals

        public init(day: String, entries: [FoodEntry], meals: [Meal], totals: FoodTotals) {
            self.day = day
            self.entries = entries
            self.meals = meals
            self.totals = totals
        }
    }

    /// How far apart two entries can be and still be one meal.
    /// Kotlin twin: `FoodLog.MEAL_GAP`.
    public static let mealGap: TimeInterval = 45 * 60

    /// The day's entries as meals, in eating order: an entry joins the meal before it when it names the SAME
    /// picked meal, or when neither entry picked one and they are no more than `mealGap` apart. Everything
    /// else starts a meal; an unpicked entry's kind comes from `MealKind.around`.
    /// Kotlin twin: `FoodLog.meals`.
    public static func meals(_ entries: [FoodEntry], calendar: Calendar = .current) -> [Meal] {
        var meals: [Meal] = []
        for entry in entries.sorted(by: { ($0.loggedAt, $0.createdAt, $0.id) < ($1.loggedAt, $1.createdAt, $1.id) }) {
            let date = Date(timeIntervalSince1970: TimeInterval(entry.loggedAt))
            let kind = entry.meal.flatMap(MealKind.init(rawValue:)) ?? MealKind.around(date, calendar: calendar)
            if var last = meals.last, let previous = last.entries.last,
               (entry.meal != nil && entry.meal == previous.meal)
                || (entry.meal == nil && previous.meal == nil && entry.loggedAt - previous.loggedAt <= Int(mealGap)) {
                last.entries.append(entry)
                last.totals = last.totals + FoodTotals(kcal: entry.kcal, proteinG: entry.proteinG,
                                                       carbsG: entry.carbsG, fatG: entry.fatG)
                meals[meals.count - 1] = last
            } else {
                meals.append(Meal(kind: kind, start: date, entries: [entry],
                                  totals: FoodTotals(kcal: entry.kcal, proteinG: entry.proteinG,
                                                     carbsG: entry.carbsG, fatG: entry.fatG)))
            }
        }
        return meals
    }

    // MARK: Entries

    /// The day an entry logged at `at` counts to — the LOGICAL day (04:00 rollover).
    /// Kotlin twin: `FoodLog.day`.
    public static func day(of at: Date, calendar: Calendar = .current) -> String {
        LogicalDay.key(at, calendar: calendar)
    }

    /// A calorie figure without a food ("about 600 kcal at the canteen") — the spec-A entry builder.
    /// `note` is MOVA's free-text field (the fork keeps none; spec-A shape per specs/032-food-log.md).
    /// Kotlin twin: `FoodLog.quickEntry`.
    public static func quickEntry(name: String, kcal: Double, proteinG: Double? = nil, carbsG: Double? = nil,
                                  fatG: Double? = nil, at: Date, meal: MealKind? = nil, note: String? = nil,
                                  id: String = UUID().uuidString, now: Date = Date(),
                                  calendar: Calendar = .current) -> FoodEntry {
        let stamp = Int(now.timeIntervalSince1970)
        return FoodEntry(id: id, deviceId: WhoopStore.foodDeviceId,
                         loggedAt: Int(at.timeIntervalSince1970), day: day(of: at, calendar: calendar),
                         meal: meal?.rawValue, name: name, kcal: kcal, proteinG: proteinG,
                         carbsG: carbsG, fatG: fatG, note: note, origin: "quick",
                         createdAt: stamp, updatedAt: stamp)
    }

    /// The same entry with another name, amount, time, meal, macros or note. `at` re-stamps the logical day;
    /// the double-optionals keep "leave it" apart from "clear it". Kotlin twin: `FoodLog.edited`.
    public static func edited(_ entry: FoodEntry, name: String? = nil, kcal: Double? = nil,
                              proteinG: Double?? = nil, carbsG: Double?? = nil, fatG: Double?? = nil,
                              at: Date? = nil, meal: MealKind?? = nil, note: String?? = nil,
                              now: Date = Date(), calendar: Calendar = .current) -> FoodEntry {
        var next = entry
        if let name { next.name = name }
        if let kcal { next.kcal = kcal }
        if let proteinG { next.proteinG = proteinG }
        if let carbsG { next.carbsG = carbsG }
        if let fatG { next.fatG = fatG }
        if let at {
            next.loggedAt = Int(at.timeIntervalSince1970)
            next.day = day(of: at, calendar: calendar)
        }
        if let meal { next.meal = meal?.rawValue }
        if let note { next.note = note }
        next.updatedAt = Int(now.timeIntervalSince1970)
        return next
    }
}
