import XCTest
@testable import WhoopStore

/// Spec 036 FR-11 — `workoutSpans` is the (startTs, endTs, source) exclusion-set projection:
/// same window + ordering rules as `workouts`, without the full WorkoutRow decode.
final class WorkoutSpansTests: XCTestCase {

    private func row(_ start: Int, _ end: Int, source: String = "manual",
                     sport: String = "Run") -> WorkoutRow {
        WorkoutRow(startTs: start, endTs: end, sport: sport, source: source,
                   durationS: Double(end - start), energyKcal: 200, avgHr: 140, maxHr: 170,
                   strain: 12.5, distanceM: 5000, zonesJSON: "{}", notes: "a note",
                   steps: 3000)
    }

    func testSpansProjectionMatchesFullRowWindows() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.upsertWorkouts(
            [row(1000, 2000), row(3000, 4000, source: "apple-health"),
             row(5000, 6000, source: "whoop-9-mova")],
            deviceId: "my-whoop")
        _ = try await store.upsertWorkouts([row(1000, 2000, sport: "Swim")],
                                           deviceId: "whoop-2")

        let spans = try await store.workoutSpans(deviceId: "my-whoop",
                                                 from: 0, to: 7000, limit: 100)
        XCTAssertEqual(spans.count, 3)
        XCTAssertEqual(spans.map(\.startTs), [1000, 3000, 5000])
        XCTAssertEqual(spans.map(\.endTs), [2000, 4000, 6000])
        XCTAssertEqual(spans.map(\.source), ["manual", "apple-health", "whoop-9-mova"])

        // Another device id's rows stay out of the projection.
        let other = try await store.workoutSpans(deviceId: "whoop-2",
                                                 from: 0, to: 7000, limit: 100)
        XCTAssertEqual(other.count, 1)
    }
}
