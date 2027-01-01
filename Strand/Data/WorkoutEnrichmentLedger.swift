import Foundation
import StrandImport
import WhoopStore

/// 036/FR-07: the pure decision core of `HealthKitBridge.collectWorkouts`'s enrichment ledger —
/// which imported workouts may reuse their stored row instead of paying the route/HR/steps
/// healthd round-trips again.
///
/// A workout is reusable only when BOTH hold: the ledger recorded THIS signature for its HK
/// uuid (so no cheap field — times, duration, energy, distance, sport — changed on the Apple
/// Health side), AND a stored row still exists under the natural key the import upserts by
/// (startTs|sport within the device). The second condition is what keeps the ledger honest:
/// a signature hit whose row was deleted underneath falls through and re-enriches, so the map
/// can never hide a workout that isn't actually in the store.
///
/// In `Strand/` rather than `StrandiOS/` on purpose: shared-target, so `StrandTests` can reach
/// it — `HealthKitBridge` itself is iOS-only and testable by nothing.
enum WorkoutEnrichmentLedger {

    /// Signature of the cheap fields the sample itself carries — everything an Apple-Health-side
    /// edit could move. Covers exactly what the stored row derives from before enrichment, so a
    /// matching signature guarantees re-enrichment would reproduce the stored row.
    static func signature(startTs: Int, endTs: Int, durationS: Double,
                          energyKcal: Double, distanceM: Double, sport: String) -> String {
        HealthWriteback.contentSignature([
            String(startTs), String(endTs), String(durationS),
            String(energyKcal), String(distanceM), sport,
        ])
    }

    /// The natural key imported rows dedup by within a device — must match the key the caller
    /// builds `storedByKey` under.
    static func naturalKey(startTs: Int, sport: String) -> String { "\(startTs)|\(sport)" }

    /// The stored row when this workout already paid its enrichment for its current signature,
    /// nil when it must be re-enriched.
    static func reusableRow(uuid: String, signature: String,
                            ledger: [String: String],
                            storedByKey: [String: WorkoutRow],
                            naturalKey: String) -> WorkoutRow? {
        guard ledger[uuid] == signature else { return nil }
        return storedByKey[naturalKey]
    }
}
