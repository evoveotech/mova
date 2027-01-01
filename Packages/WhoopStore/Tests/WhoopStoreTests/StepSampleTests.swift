import XCTest
import GRDB
import WhoopProtocol
@testable import WhoopStore

/// v10 migration: WHOOP5 step_motion_counter persistence (macOS parity with Android, #78).
final class StepSampleTests: XCTestCase {
    func testV10CreatesStepTable() async throws {
        let store = try await WhoopStore.inMemory()
        let tables = try await store.tableNames()
        XCTAssertTrue(tables.contains("stepSample"))
    }

    func testStepPrimaryKeyIsDeviceIdTs() async throws {
        let store = try await WhoopStore.inMemory()
        let cols = try await store.primaryKeyColumns("stepSample")
        XCTAssertEqual(cols, ["deviceId", "ts"])
    }

    func testStepTimestampCoverageIsDeviceScopedAndHalfOpen() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.insert(Streams(steps: [10, 13, 20].map {
            StepSample(ts: $0, counter: 1)
        }), deviceId: "a")
        _ = try await store.insert(Streams(steps: [StepSample(ts: 19, counter: 1)]), deviceId: "b")
        for (start, end, first, last): (Int, Int, Int?, Int?) in [
            (10, 20, 10, 13), (11, 14, 13, 13), (14, 20, nil, nil), (20, 20, nil, nil)
        ] {
            let span = try await store.stepTimestampCoverage(deviceId: "a", from: start, to: end)
            XCTAssertEqual(span.first, first)
            XCTAssertEqual(span.last, last)
        }
    }

    func testDenseDayCoverageBenchmark() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MOVA_BENCH_STEP_COVERAGE"] == "1")
        let store = try await WhoopStore.inMemory()
        for hour in 0..<24 {
            let steps = (0..<3600).map { StepSample(ts: hour * 3600 + $0, counter: $0) }
            _ = try await store.insert(Streams(steps: steps), deviceId: "benchmark")
        }
        var durations = [UInt64]()
        for i in -10..<100 {
            let start = DispatchTime.now().uptimeNanoseconds
            let span = try await store.stepTimestampCoverage(deviceId: "benchmark", from: 0, to: 86400)
            let elapsed = DispatchTime.now().uptimeNanoseconds - start
            XCTAssertEqual(span.first, 0)
            XCTAssertEqual(span.last, 86399)
            if i >= 0 { durations.append(elapsed) }
        }
        durations.sort()
        print("coverage n=100 us p50=\(durations[49]/1000) p95=\(durations[94]/1000) p99=\(durations[98]/1000)")
    }

    func testStepInsertRoundTripAndDedup() async throws {
        let store = try await WhoopStore.inMemory()
        let streams = Streams(steps: [
            StepSample(ts: 1_780_916_150, counter: 50),
            StepSample(ts: 1_780_916_151, counter: 51),
        ])
        _ = try await store.insert(streams, deviceId: "my-whoop")
        let n1 = try await store.stepCountForTest()
        XCTAssertEqual(n1, 2)
        // Re-inserting the same (deviceId, ts) is idempotent, ON CONFLICT DO NOTHING.
        _ = try await store.insert(streams, deviceId: "my-whoop")
        let n2 = try await store.stepCountForTest()
        XCTAssertEqual(n2, 2)
    }

    func testStepRevisionSignatureIsStableAsActiveWindowAdvances() async throws {
        let store = try await WhoopStore.inMemory()
        let day = 1_780_876_800
        _ = try await store.insert(Streams(steps: [
            StepSample(ts: day + 100, counter: 1),
        ]), deviceId: "strap")

        let first = await store.stepDataRevisionSignature(
            deviceId: "strap", from: day, to: day + 1_000)
        let later = await store.stepDataRevisionSignature(
            deviceId: "strap", from: day, to: day + 2_000)

        XCTAssertEqual(first, later)
    }

    func testStepRevisionOnlyInvalidatesTouchedUtcDays() async throws {
        let store = try await WhoopStore.inMemory()
        let day = 1_780_876_800
        _ = try await store.insert(Streams(steps: [
            StepSample(ts: day + 100, counter: 1),
        ]), deviceId: "strap")
        let firstDayBefore = await store.stepDataRevisionSignature(
            deviceId: "strap", from: day, to: day + 86_400)
        let secondDayBefore = await store.stepDataRevisionSignature(
            deviceId: "strap", from: day + 86_400, to: day + 172_800)

        _ = try await store.insert(Streams(steps: [
            StepSample(ts: day + 86_500, counter: 2),
        ]), deviceId: "strap")
        let firstDayAfter = await store.stepDataRevisionSignature(
            deviceId: "strap", from: day, to: day + 86_400)
        let secondDayAfter = await store.stepDataRevisionSignature(
            deviceId: "strap", from: day + 86_400, to: day + 172_800)

        XCTAssertEqual(firstDayBefore, firstDayAfter)
        XCTAssertNotEqual(secondDayBefore, secondDayAfter)
    }

    func testDuplicateStepInsertDoesNotInvalidateRevision() async throws {
        let store = try await WhoopStore.inMemory()
        let sample = StepSample(ts: 1_780_916_150, counter: 50)
        _ = try await store.insert(Streams(steps: [sample]), deviceId: "strap")
        let before = await store.stepDataRevisionSignature(
            deviceId: "strap", from: sample.ts - 1, to: sample.ts + 1)
        _ = try await store.insert(Streams(steps: [sample]), deviceId: "strap")
        let after = await store.stepDataRevisionSignature(
            deviceId: "strap", from: sample.ts - 1, to: sample.ts + 1)
        XCTAssertEqual(before, after)
    }

    /// v19 migration: the @63 activity-class column exists on stepSample (#316).
    func testV19AddsActivityClassColumn() async throws {
        let store = try await WhoopStore.inMemory()
        let cols = try await store.columnNamesForTest(table: "stepSample")
        XCTAssertTrue(cols.contains("activityClass"))
    }

    /// #316, a step sample's `activityClass` (0=still / 1=walk / 2=run) survives a write+read round-trip,
    /// and a nil class (the @63 byte was 0xFF/invalid/absent) round-trips back as nil (an absent class stays
    /// absent, never a fabricated 0/"still"). This is the chain PR #901 botched on Apple:
    /// it SELECTed a column that didn't exist. Here the v19 migration + INSERT + SELECT carry it end to end.
    func testActivityClassRoundTrips() async throws {
        let store = try await WhoopStore.inMemory()
        let streams = Streams(steps: [
            StepSample(ts: 1_780_916_200, counter: 60, activityClass: 0),   // still
            StepSample(ts: 1_780_916_201, counter: 61, activityClass: 1),   // walk
            StepSample(ts: 1_780_916_202, counter: 62, activityClass: 2),   // run
            StepSample(ts: 1_780_916_203, counter: 63, activityClass: nil), // no class (0xFF/invalid/absent)
        ])
        _ = try await store.insert(streams, deviceId: "my-whoop")
        let read = try await store.stepSamples(deviceId: "my-whoop",
                                               from: 1_780_916_200, to: 1_780_916_203, limit: 100)
        XCTAssertEqual(read.count, 4)
        XCTAssertEqual(read.map(\.activityClass), [0, 1, 2, nil])
        // The counter rides through unchanged alongside the new column.
        XCTAssertEqual(read.map(\.counter), [60, 61, 62, 63])
    }
}
