import XCTest
@testable import Strand

/// Pins the unified metric-explanation model (FR-003). Kotlin twin: `MetricExplanationRegistryTest`.
final class MetricExplanationsTests: XCTestCase {

    func testRegistryCoversTheAuditedStableIds() {
        // Byte-identical with the Android MetricId set — the audit's fixed list, asserted wholesale
        // so a renamed or dropped id fails loudly rather than silently re-routing to the fallback.
        let auditedKeys: Set<String> = [
            "recovery", "readiness", "effort", "session_effort", "acute_load", "chronic_load",
            "training_balance", "rest_score", "sleep_duration", "time_in_bed", "sleep_efficiency",
            "sleep_stage", "sleep_need", "sleep_debt", "sleep_consistency", "sleep_need_coverage",
            "restorative_sleep_share", "hrv", "resting_hr",
            "respiratory_rate", "spo2", "skin_temperature", "heart_rate", "heart_rate_zone",
            "percent_max_hr", "max_hr", "average_hr", "peak_hr", "steps", "steps_average_30",
            "active_energy", "body_weight", "hydration", "stress", "daytime_stress", "vo2_max",
            "fitness_age", "vitality", "energy_intake", "protein", "carbohydrate", "fat", "mood",
            "session_duration", "session_distance", "session_active_energy", "session_hr",
            "session_count", "unrecognized_series", "session_steps",
        ]
        let keys = MetricId.allCases.map { $0.rawValue }
        XCTAssertEqual(auditedKeys.count, keys.count)
        XCTAssertEqual(auditedKeys, Set(keys))
        // Every id resolves to a populated, distinctly-named entry.
        XCTAssertEqual(keys.count, Set(MetricId.allCases.map { MetricExplanationRegistry.explanation(for: $0).name }).count)
        for id in MetricId.allCases {
            let entry = MetricExplanationRegistry.explanation(for: id)
            for field in [entry.name, entry.meaning, entry.unit, entry.interpretation, entry.limitation] {
                XCTAssertFalse(field.isEmpty, "\(id) has an empty explanation field")
            }
        }
    }

    func testExplorerKeyMappingUsesSpecificEntriesAndAnExplicitUnknown() {
        XCTAssertEqual(exploreMetricId("sleep_total_min"), .sleepDuration)
        XCTAssertEqual(exploreMetricId("strain"), .effort)
        XCTAssertEqual(exploreMetricId("hrv"), .hrv)
        XCTAssertEqual(exploreMetricId("max_hr"), .peakHr)
        XCTAssertEqual(exploreMetricId("calories_in"), .energyIntake)
        XCTAssertEqual(exploreMetricId("mood"), .mood)
        // Unmapped catalog keys land on the honest "undocumented" entry — never a guessed metric.
        XCTAssertEqual(exploreMetricId("unknown_custom_series"), .unrecognizedSeries)
        // Every catalog key resolves to SOME entry (unknown → fallback, never a crash).
        for descriptor in MetricCatalog.all {
            _ = MetricExplanationRegistry.explanation(for: exploreMetricId(descriptor.key))
        }
    }

    func testHrvMethodFollowsEvidenceWhileStalenessStaysIndependent() {
        var imported = MetricExplanationContext()
        imported.source = "Apple Health source fixture"
        imported.evidence = .appleExportSdnn
        imported.stale = true
        var calculated = MetricExplanationContext()
        calculated.evidence = .sleepRmssd
        XCTAssertEqual(imported.methodFor(.hrv), .imported)
        XCTAssertEqual(calculated.methodFor(.hrv), .calculated)
        XCTAssertEqual(imported.availability, .available)
        XCTAssertTrue(imported.stale)
        // Evidence must not leak onto the wrong metric…
        XCTAssertNil(imported.methodFor(.spo2))
        // …nor survive a contradicting declared method.
        var contradicting = imported
        contradicting.method = .estimated
        XCTAssertNil(contradicting.evidenceFor(.hrv))
    }

    func testEstimateAndMissingContextsDoNotBorrowAttribution() {
        var candidate = MetricExplanationContext()
        candidate.evidence = .unverifiedSpo2
        XCTAssertEqual(candidate.methodFor(.spo2), .estimated)
        var unavailable = MetricExplanationContext()
        unavailable.availability = .permissionUnavailable
        XCTAssertNil(unavailable.methodFor(.spo2))
        XCTAssertNil(unavailable.source)
        XCTAssertNil(unavailable.baseline)
        // FR-003 bans universal good/bad labels on context metrics — these keep `.context`.
        for id in [MetricId.hrv, .restingHr, .effort, .spo2] {
            XCTAssertEqual(MetricExplanationRegistry.explanation(for: id).direction, .context)
        }
    }
}
