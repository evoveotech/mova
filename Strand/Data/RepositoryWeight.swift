import Foundation
import StrandAnalytics
import WhoopStore

// MARK: - Weight facade (spec 031) — Repository's reach into `bodyWeightEntry` + the union series
//
// The reads UNION `mova-weight` weigh-ins over the phone-store imports per day; the writes keep
// `bodyWeightEntry` and its `metricSeries` projection in lockstep via `BodyWeightStore`. The pure
// decisions live in `StrandAnalytics.WeightSeries` / `WeightTrendSummary` — this facade only
// supplies the store and the clock.
//
// Kotlin twin: `BodyWeightStore` (the `com.mova.data` wearer-op facade: `weightSeries`,
// `weightEntries`, `weightTrendSummary`, `logWeight`, `updateWeight`, `deleteWeight`).
// noop_forge source: `Strand/Data/WeightSeries.swift`.
//
// Deliberately absent vs the fork: `.weightLogged` notifications + HealthKit write-back and the
// energy-model re-pricing (`scheduleEnergyRefresh`) — follow-on work per spec 031 scope.

extension Repository {

    /// The canonical daily weight series over `[from, to]` (yyyy-MM-dd), oldest first — MOVA
    /// weigh-ins unioned over the phone-store imports.
    /// Kotlin twin: `BodyWeightStore.weightSeries`.
    func weightSeries(from: String, to: String) async -> [WeightPoint] {
        guard let store = await storeHandle() else { return [] }
        async let manual = (try? await store.metricSeries(deviceId: WhoopStore.movaWeightSourceId,
                                                          key: WhoopStore.bodyWeightMetricKey,
                                                          from: from, to: to)) ?? []
        async let apple = (try? await store.metricSeries(deviceId: Self.appleHealthSource,
                                                         key: WhoopStore.bodyWeightMetricKey,
                                                         from: from, to: to)) ?? []
        // The phone's health store is Health Connect on Android — a phone has one store or the
        // other, so both feed the same imported tier; a manual weigh-in still wins its day.
        async let healthConnect = (try? await store.metricSeries(deviceId: Self.healthConnectSource,
                                                                 key: WhoopStore.bodyWeightMetricKey,
                                                                 from: from, to: to)) ?? []
        let appleRows = await apple
        let healthConnectRows = await healthConnect
        let imported = (appleRows + healthConnectRows).map { ($0.day, $0.value) }
        return WeightSeries.merge(manual: (await manual).map { ($0.day, $0.value) },
                                  imported: imported)
    }

    /// The canonical daily weight series of the last `days`, oldest first.
    /// Kotlin twin: `BodyWeightStore.weightSeriesLast`.
    func weightSeriesLast(days: Int = 4000) async -> [WeightPoint] {
        let now = Date()
        return await weightSeries(
            from: Self.dayString(now.addingTimeInterval(-Double(days) * 86_400)),
            to: Self.dayString(now.addingTimeInterval(86_400)))
    }

    /// The same resolution as plain `(day, value)` pairs, for callers that want a series to feed
    /// into `GoalMeasure` / a chart and don't care which source a day came from.
    /// Kotlin twin: `BodyWeightStore.weightDailyValues`.
    func weightDailyValues(days: Int = 4000) async -> [(day: String, value: Double)] {
        await weightSeriesLast(days: days).map { ($0.day, $0.value) }
    }

    /// The smoothed weight summary the weight surfaces share. One accessor rather than each screen
    /// folding its own series: two screens smoothing the same weigh-ins with the same config would
    /// still be two places to change, and one of them would eventually be missed.
    /// Kotlin twin: `BodyWeightStore.weightTrendSummary`.
    func weightTrendSummary(days: Int = 4000) async -> WeightTrendSummary? {
        let zone = TimeZone.current
        let dated = await weightSeriesLast(days: days).compactMap { point -> (date: Date, value: Double)? in
            WeightSeries.date(forDay: point.day, in: zone).map { ($0, point.value) }
        }
        return WeightTrendSummary.summarize(dated)
    }

    /// The dated smoothed line a weight chart draws — same fold as `weightTrendSummary`.
    /// Kotlin twin: `BodyWeightStore.weightSmoothedSeries`.
    func weightSmoothedSeries(days: Int = 4000) async -> [(date: Date, value: Double)] {
        let zone = TimeZone.current
        let dated = await weightSeriesLast(days: days).compactMap { point -> (date: Date, value: Double)? in
            WeightSeries.date(forDay: point.day, in: zone).map { ($0, point.value) }
        }
        return WeightTrendSummary.smoothedSeries(dated)
    }

    /// The weigh-in history for the detail list, newest first.
    /// Kotlin twin: `BodyWeightStore.weightEntries`.
    func weightEntries(days: Int = 4000) async -> [WeightEntry] {
        guard let store = await storeHandle() else { return [] }
        let now = Date()
        let from = Self.dayString(now.addingTimeInterval(-Double(days) * 86_400))
        let to = Self.dayString(now.addingTimeInterval(86_400))
        let manual = (try? await store.bodyWeightsInRange(deviceId: WhoopStore.movaWeightSourceId,
                                                          from: from, to: to)) ?? []
        let imported = await weightSeriesImported(from: from, to: to, store: store)
        return WeightSeries.mergeEntries(manual: manual, imported: imported)
    }

    /// The imported-tier daily cells for `[from, to]` — apple-health ∪ health-connect, the half of
    /// the union `mergeEntries` needs. Named so `weightSeries` and `weightEntries` cannot drift
    /// into reading two different imported sets.
    private func weightSeriesImported(from: String, to: String,
                                      store: WhoopStore) async -> [(day: String, value: Double)] {
        async let apple = (try? await store.metricSeries(deviceId: Self.appleHealthSource,
                                                         key: WhoopStore.bodyWeightMetricKey,
                                                         from: from, to: to)) ?? []
        async let healthConnect = (try? await store.metricSeries(deviceId: Self.healthConnectSource,
                                                                 key: WhoopStore.bodyWeightMetricKey,
                                                                 from: from, to: to)) ?? []
        let appleRows = await apple
        let healthConnectRows = await healthConnect
        return (appleRows + healthConnectRows).map { ($0.day, $0.value) }
    }

    /// The most recent measurement from EITHER source, or nil when nothing has ever been recorded.
    /// The window is `GoalMeasure.weightWindowDays` — the SAME 90 days goal tracking judges a
    /// weight goal over, so "current weight" here and "where am I now" there can never disagree.
    /// Kotlin twin: `BodyWeightStore.latestWeightKg`.
    func latestWeightKg() async -> Double? {
        await weightSeriesLast(days: GoalMeasure.weightWindowDays).last?.value
    }

    // MARK: - Writes

    /// Record a weigh-in. `at` is the instant it was taken, which may be in the past — someone
    /// entering yesterday's scale reading is the ordinary case, not an edge case.
    /// Returns the stored row. Kotlin twin: `BodyWeightStore.logWeight`.
    @discardableResult
    func logWeight(kg: Double, at: Date = Date(), note: String? = nil,
                   source: WeightSource = .manual,
                   waterMark: BodyWeightRow.WaterMark? = nil) async -> BodyWeightRow? {
        guard kg > 0, let store = await storeHandle() else { return nil }
        let row = BodyWeightRow(id: UUID().uuidString,
                                deviceId: WhoopStore.movaWeightSourceId,
                                day: Self.localDayKey(at),
                                takenAt: Int(at.timeIntervalSince1970),
                                weightKg: kg,
                                source: source.storageToken,
                                note: note?.isEmpty == true ? nil : note,
                                waterMark: waterMark)
        guard (try? await store.upsertBodyWeights([row])) != nil else { return nil }
        await refresh()
        return row
    }

    /// Edit an existing weigh-in in place, keeping its id. A changed instant may move it to
    /// another day, so `replaceBodyWeight` re-projects BOTH the old and the new day — otherwise
    /// the old day keeps a value no measurement backs any more.
    /// Kotlin twin: `BodyWeightStore.updateWeight`.
    @discardableResult
    func updateWeight(id: String, kg: Double, at: Date, note: String?,
                      waterMark: BodyWeightRow.WaterMark? = nil) async -> Bool {
        guard kg > 0, let store = await storeHandle() else { return false }
        let existing = (try? await store.bodyWeights(deviceId: WhoopStore.movaWeightSourceId))?
            .first { $0.id == id }
        guard let existing else { return false }
        let row = BodyWeightRow(id: id,
                                deviceId: WhoopStore.movaWeightSourceId,
                                day: Self.localDayKey(at),
                                takenAt: Int(at.timeIntervalSince1970),
                                weightKg: kg,
                                source: existing.source,
                                note: note?.isEmpty == true ? nil : note,
                                waterMark: waterMark)
        guard (try? await store.replaceBodyWeight(id: id, with: row)) != nil else { return false }
        await refresh()
        return true
    }

    /// Delete a weigh-in MOVA owns. Imported days are not deletable here — `WeightEntry.isEditable`
    /// is what the UI gates on, and this returns false for an unknown id rather than pretending.
    /// Kotlin twin: `BodyWeightStore.deleteWeight`.
    @discardableResult
    func deleteWeight(id: String) async -> Bool {
        guard let store = await storeHandle() else { return false }
        // Only mova-weight rows are MOVA's to delete: an id that exists under another deviceId is
        // not the wearer's weigh-in.
        let owned = (try? await store.bodyWeights(deviceId: WhoopStore.movaWeightSourceId))?
            .contains { $0.id == id } ?? false
        guard owned else { return false }
        let deleted = (try? await store.deleteBodyWeight(id: id)) ?? false
        if deleted { await refresh() }
        return deleted
    }
}
