import Foundation
import WhoopStore

// WeightSeries.swift — THE one place body weight is resolved from its sources.
//
// Kotlin twin: `com.mova.analytics.WeightSeries` (pure half; the store-reading helpers live on
// the repository layer there too).
// noop_forge source: `Packages/StrandCore/…/WeightSeries.swift` (fork's StrandCore; MOVA carries
// the pure half in StrandAnalytics).
//
// Weight arrives from two places that will never be merged into one store:
//
//   • `apple-health` / `health-connect` — daily `metricSeries` cells, latest-of-day, imported
//     from the phone's health store. Mutable at the source: a sample can be corrected or deleted
//     in Health long after it synced.
//   • `mova-weight` — the daily projection of `bodyWeightEntry` (v53 / Room 46), the weigh-ins
//     the user typed into MOVA, which are editable and deletable here and carry a precise instant.
//
// Health readings are deliberately NOT copied into `bodyWeightEntry`. A copy would need
// permanent reconciliation against a source that changes behind it, and would produce exactly
// the duplicates the natural key exists to prevent. Instead the two are UNIONED per day — the
// same "one source wins a day, never a sum" model the resolver applies to every other metric.
//
// Why this file exists at all: without it every weight read names `source: "apple-health"`
// literally — a weigh-in typed into MOVA would be invisible to all of them. This is the single
// canonical resolver those call sites share.

/// Where a resolved weight value came from. Display-facing: the detail list labels each row with
/// it. `appleHealth` is the IMPORTED tier — on Android the same slot carries Health Connect days
/// and the surface labels it accordingly; a phone has one health store or the other, never both.
/// Kotlin twin: `WeightSeries.WeightSource`.
public enum WeightSource: String, Equatable, Sendable {
    /// Typed into MOVA (editable here).
    case manual
    /// Imported from the phone's health store (read-only here — edit it there).
    case appleHealth

    /// The `bodyWeightEntry.source` token this corresponds to, for rows MOVA itself writes.
    /// Kotlin twin: `WeightSource.storageToken`.
    public var storageToken: String {
        switch self {
        case .manual:      return BodyWeightRow.Source.manual.rawValue
        case .appleHealth: return BodyWeightRow.Source.appleHealth.rawValue
        }
    }
}

/// One resolved day of the weight series.
/// Kotlin twin: `WeightSeries`'s `WeightPoint`.
public struct WeightPoint: Equatable, Sendable {
    public let day: String        // yyyy-MM-dd
    public let value: Double      // kg
    public let source: WeightSource

    public init(day: String, value: Double, source: WeightSource) {
        self.day = day; self.value = value; self.source = source
    }
}

/// One row in the weigh-in history list. A `manual` entry carries the id and instant needed to
/// edit or delete it; an imported day carries neither, because MOVA does not own it.
/// Kotlin twin: `WeightSeries.WeightEntry`.
public struct WeightEntry: Equatable, Identifiable, Sendable {
    /// Stable row identity: the entry id for a MOVA weigh-in, the day key for an imported day.
    public let id: String
    public let day: String
    public let value: Double
    public let source: WeightSource
    /// Precise instant, when the source records one. The imported daily cell does not.
    public let takenAt: Date?
    public let note: String?
    /// A water mark the wearer set on the weigh-in (`BodyWeightRow.WaterMark`); nil for an
    /// imported day.
    public let waterMark: BodyWeightRow.WaterMark?

    /// Whether this row can be edited or deleted in MOVA. False for imported days: the
    /// measurement lives in the health store, and pretending to delete it here would delete
    /// nothing.
    /// Kotlin twin: `WeightEntry.isEditable`.
    public var isEditable: Bool { source == .manual }

    public init(id: String, day: String, value: Double, source: WeightSource, takenAt: Date?,
                note: String?, waterMark: BodyWeightRow.WaterMark? = nil) {
        self.waterMark = waterMark
        self.id = id; self.day = day; self.value = value; self.source = source
        self.takenAt = takenAt
        self.note = note
    }
}

/// The pure half — merging, so it can be unit-tested with no store, no HealthKit and no clock.
/// Kotlin twin: `WeightSeries` object.
public enum WeightSeries {

    /// A `yyyy-MM-dd` day key as a Date, anchored at NOON in `zone` so a timezone shift can never
    /// move a weigh-in onto the neighbouring day. Gregorian, injected zone — byte-identical with
    /// the Kotlin twin (`LocalDate.parse(day).atTime(12,0).atZone(zone)`).
    /// Kotlin twin: `WeightSeries.dateForDay`.
    public static func date(forDay day: String, in zone: TimeZone) -> Date? {
        let parts = day.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3,
              let year = Int(parts[0]), let month = Int(parts[1]), let dom = Int(parts[2]) else {
            return nil
        }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        // Calendar normalizes out-of-range fields (2026-13-40 → 2027-02-09) where the Kotlin
        // twin's LocalDate.parse refuses them — so the components must round-trip unchanged.
        guard let d = cal.date(from: DateComponents(year: year, month: month, day: dom, hour: 12)),
              cal.dateComponents([.year, .month, .day], from: d) ==
                DateComponents(year: year, month: month, day: dom) else { return nil }
        return d
    }

    /// Union two per-day series into one, MOVA's own weigh-in winning any day both cover.
    ///
    /// Manual wins because a person typed it: if someone corrects a scale reading in MOVA for a
    /// day Health also has, the correction is the newer intent. It is a per-day choice, never a
    /// sum — two sources describing one body on one day are the same quantity measured twice.
    ///
    /// The `imported` parameter carries the phone-store tier: `apple-health` points on iOS,
    /// `health-connect` points on Android (a phone has one or the other; the facade concatenates
    /// both reads). Both inputs may be in any order; the result is oldest day first.
    /// Kotlin twin: `WeightSeries.merge`.
    public static func merge(manual: [(day: String, value: Double)],
                             imported: [(day: String, value: Double)]) -> [WeightPoint] {
        var byDay: [String: WeightPoint] = [:]
        // Imported first, so a manual entry on the same day overwrites it rather than the reverse.
        for p in imported {
            byDay[p.day] = WeightPoint(day: p.day, value: p.value, source: .appleHealth)
        }
        for p in manual {
            byDay[p.day] = WeightPoint(day: p.day, value: p.value, source: .manual)
        }
        return byDay.values.sorted { $0.day < $1.day }
    }

    /// The days with a water-marked weigh-in: surfaces that judge the tissue trend (the scale's
    /// weekly look, the energy model's mass history) leave them out, because the water moved
    /// rather than the tissue.
    /// Kotlin has no twin yet — the sheet filters marks from the entries list inline.
    public static func waterMarkedDays(store: WhoopStore, from: String, to: String) async -> Set<String> {
        let rows = (try? await store.bodyWeightsInRange(deviceId: WhoopStore.movaWeightSourceId,
                                                        from: from, to: to)) ?? []
        return Set(rows.filter { $0.waterMark != nil }.map(\.day))
    }

    /// Merge into the history LIST, which is finer-grained than the daily series: every MOVA
    /// weigh-in is its own row (several on one day are all shown, each with its instant), while
    /// the imported tier contributes one row per day it covers and none for a day MOVA already
    /// has a weigh-in on — otherwise the same morning appears twice, once uneditable.
    ///
    /// Newest first: a history list is read from the top.
    /// Kotlin twin: `WeightSeries.mergeEntries`.
    public static func mergeEntries(manual: [BodyWeightRow],
                                    imported: [(day: String, value: Double)]) -> [WeightEntry] {
        let daysWithManual = Set(manual.map(\.day))
        var out: [WeightEntry] = manual.map { row in
            WeightEntry(id: row.id, day: row.day, value: row.weightKg, source: .manual,
                        takenAt: Date(timeIntervalSince1970: TimeInterval(row.takenAt)),
                        note: row.note, waterMark: row.waterMark)
        }
        out += imported
            .filter { !daysWithManual.contains($0.day) }
            .map { WeightEntry(id: "imported-\($0.day)", day: $0.day, value: $0.value,
                               source: .appleHealth, takenAt: nil, note: nil) }
        // Instant first where both have one, day key otherwise — an imported day sorts against a
        // MOVA weigh-in by day alone, which is all the resolution the daily cell actually carries.
        return out.sorted { a, b in
            if a.day != b.day { return a.day > b.day }
            switch (a.takenAt, b.takenAt) {
            case let (x?, y?): return x > y
            case (_?, nil):    return true      // a precise weigh-in sorts above the day's import
            case (nil, _?):    return false
            case (nil, nil):   return a.id > b.id
            }
        }
    }
}

/// Which of the three tiers a displayed body weight actually came from. The Today tiles caption
/// themselves with it, because "80.0 kg" means three different things depending on the answer.
/// Kotlin twin: `WeightSeries.WeightDisplayTier`.
public enum WeightDisplayTier: Equatable, Sendable {
    /// The smoothed trend — what the weight goal is judged on. Only when the fold has settled.
    case trend
    /// The newest real measurement, because the trend is still cold-starting.
    case measured
    /// `ProfileStore.weightKg`: self-reported, never measured. The honest bottom tier.
    case profile
}

extension WeightSeries {

    /// The weight a Today tile should show, and what it is.
    ///
    /// The trend wins when it has settled, because that is the number the goal card measures
    /// against — showing the raw scale reading beside a goal judged on the trend put two
    /// different weights for one body on the same screen. But a trend folded from two weigh-ins
    /// is not a trend, so an unsettled one falls back to the last real measurement rather than
    /// dressing up a cold start.
    ///
    /// The `> 10 kg` floor is the same guard `Repository.resolveWeightKg` applies: it rejects a
    /// stray 0/garbage sample, not a real reading.
    /// Kotlin twin: `WeightSeries.displayWeight`.
    public static func displayWeight(summary: WeightTrendSummary?,
                                     profileWeightKg: Double) -> (kg: Double, tier: WeightDisplayTier) {
        if let s = summary {
            if s.isTrendReliable, s.trendKg > 10 { return (s.trendKg, .trend) }
            if s.latestKg > 10 { return (s.latestKg, .measured) }
        }
        return (profileWeightKg, .profile)
    }

}
