import Foundation
import StrandAnalytics
import WhoopStore

// MARK: - Food facade (spec 032 / F5-A) — Repository's reach into `foodEntry` + the day totals
//
// The reads assemble a logical day from `foodEntry` rows; the writes keep `foodEntry` and its
// `metricSeries` `food-log` projection in lockstep via `FoodStore` ops (every change re-banks
// the touched day in the same transaction). The pure decisions — logical-day keying, meal
// grouping, entry builders — live in `StrandAnalytics.FoodLog`/`LogicalDay`.
//
// Kotlin twin: `FoodStore` (the `com.mova.data` wearer-op facade: `foodDay`, `foodEntries`,
// `logFood`, `updateFood`, `deleteFood`).
// noop_forge source: `StrandCore/Food/FoodLog.swift` store-facing ops.

extension Repository {

    /// One logical day of the log: its entries, its meal groups and the summed totals — derived
    /// from the rows (the banked `metricSeries` copy under `food-log` must say the same).
    /// `day` is a yyyy-MM-dd LOGICAL day key. Kotlin twin: `FoodStore.foodDay`.
    func foodDay(_ day: String) async -> FoodLog.FoodDay {
        let entries = await foodEntries(from: day, to: day)
        return FoodLog.FoodDay(day: day, entries: entries, meals: FoodLog.meals(entries),
                               totals: FoodLog.FoodTotals.sum(entries))
    }

    /// Entries on days in [from, to] in eating order. Kotlin twin: `FoodStore.foodEntries`.
    func foodEntries(from: String, to: String) async -> [FoodEntry] {
        guard let store = await storeHandle() else { return [] }
        return (try? await store.foodEntries(deviceId: WhoopStore.foodDeviceId,
                                             from: from, to: to)) ?? []
    }

    // MARK: - Writes

    /// Log "about `kcal` kcal of `name` at `at`" — the spec-A quick entry. Returns nil when the
    /// entry fails validation (blank name, non-finite or absurd kcal).
    /// Kotlin twin: `FoodStore.logFood`.
    @discardableResult
    func logFood(name: String, kcal: Double, at: Date = Date(),
                 meal: FoodLog.MealKind? = nil, proteinG: Double? = nil, carbsG: Double? = nil,
                 fatG: Double? = nil, note: String? = nil) async -> FoodEntry? {
        guard let store = await storeHandle() else { return nil }
        let entry = FoodLog.quickEntry(name: name, kcal: kcal, proteinG: proteinG,
                                       carbsG: carbsG, fatG: fatG, at: at, meal: meal,
                                       note: note?.isEmpty == true ? nil : note)
        guard (try? await store.saveFoodEntries([entry])) == true else { return nil }
        await refresh()
        return entry
    }

    /// Apply an edit to entry `id` — `FoodLog.edited` re-stamps the day when `at` moves, and the
    /// store re-banks BOTH days in one transaction. Only a MOVA-owned entry may be edited.
    /// Kotlin twin: `FoodStore.updateFood`.
    @discardableResult
    func updateFood(id: String, name: String? = nil, kcal: Double? = nil,
                    proteinG: Double?? = nil, carbsG: Double?? = nil, fatG: Double?? = nil,
                    at: Date? = nil, meal: FoodLog.MealKind?? = nil,
                    note: String?? = nil) async -> Bool {
        guard let store = await storeHandle(),
              let existing = try? await store.foodEntry(id: id),
              existing.deviceId == WhoopStore.foodDeviceId else { return false }
        let next = FoodLog.edited(existing, name: name, kcal: kcal, proteinG: proteinG,
                                  carbsG: carbsG, fatG: fatG, at: at, meal: meal, note: note)
        guard (try? await store.saveFoodEntries([next])) == true else { return false }
        await refresh()
        return true
    }

    /// Delete the entry — the day's banked totals follow in the same transaction. Only a
    /// MOVA-owned row may be deleted. Kotlin twin: `FoodStore.deleteFood`.
    @discardableResult
    func deleteFood(id: String) async -> Bool {
        guard let store = await storeHandle(),
              let existing = try? await store.foodEntry(id: id),
              existing.deviceId == WhoopStore.foodDeviceId else { return false }
        guard let removed = try? await store.deleteFoodEntries(ids: [id]), !removed.isEmpty
        else { return false }
        await refresh()
        return true
    }
}
