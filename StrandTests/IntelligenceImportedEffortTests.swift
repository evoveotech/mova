import XCTest
import WhoopProtocol
import WhoopStore
@testable import Strand

/// P5 (generic-source-scores spec): an Apple-Health / Health-Connect import now persists the watch's
/// raw HR readings into `hrSample` under its own source id AND registers that id in the device
/// registry when no row exists. These tests pin the consequence that makes it matter:
/// `resolveDayOwner` probes the REGISTRY's devices, so a strap-less day covered only by imported
/// `hrSample` rows resolves to the import source — and `analyzeDay` then scores a real (sparse-gated)
/// day Effort off it — while a strap-covered day still goes to the strap.
final class IntelligenceImportedEffortTests: XCTestCase {

    private func appleDevice() -> PairedDevice {
        PairedDevice(id: "apple-health", brand: "Apple", model: "Apple Watch",
                     sourceKind: .fileImport, capabilities: [.hr, .sleep, .steps],
                     status: .paired, addedAt: 1, lastSeenAt: 1)
    }

    /// Watch-only install shape: the strap id is registered (a WHOOP paired once) but holds NO data
    /// for this window; the import's freshly written `hrSample` rows must own the day (priority 2).
    func testImportedHrSamplesOwnAStramplessDay() async throws {
        let store = try await WhoopStore.inMemory()
        let registry = DeviceRegistryStore(dbQueue: store.registryWriter)
        try registry.add(PairedDevice(id: "my-whoop", brand: "WHOOP", model: "WHOOP 4.0",
                                      sourceKind: .liveBLE, capabilities: [.hr],
                                      status: .active, addedAt: 0, lastSeenAt: 0))
        try registry.add(appleDevice())
        let dayStart = 1_781_481_600
        let from = dayStart - 30 * 3_600, to = dayStart + 12 * 3_600
        // Watch cadence: a reading every five minutes for a waking stretch.
        let watchHr = (0..<60).map { HRSample(ts: dayStart + 6 * 3_600 + $0 * 300, bpm: 74) }
        let written = try store.insertHrSamples(watchHr, deviceId: "apple-health")
        XCTAssertEqual(written, watchHr.count)

        let owner = await IntelligenceEngine.resolveDayOwner(
            day: "2026-06-15", from: from, to: to, store: store, devices: try registry.all(),
            activeId: "my-whoop", registry: registry, fallbackDeviceId: "my-whoop")
        XCTAssertEqual(owner, "apple-health",
                       "imported hrSample rows must let the import source own a strap-less day")
    }

    /// WHOOP still wins where both have data: the active strap is priority 0, imports priority 2,
    /// so a day the strap genuinely measured never hands off to the lower-density import stream.
    func testStrapDayStillWinsOverImportedHr() async throws {
        let store = try await WhoopStore.inMemory()
        let registry = DeviceRegistryStore(dbQueue: store.registryWriter)
        try registry.add(PairedDevice(id: "my-whoop", brand: "WHOOP", model: "WHOOP 4.0",
                                      sourceKind: .liveBLE, capabilities: [.hr],
                                      status: .active, addedAt: 0, lastSeenAt: 0))
        try registry.add(appleDevice())
        let dayStart = 1_781_481_600
        let from = dayStart - 30 * 3_600, to = dayStart + 12 * 3_600
        _ = try store.insertHrSamples(
            (0..<60).map { HRSample(ts: dayStart + 6 * 3_600 + $0 * 300, bpm: 74) },
            deviceId: "apple-health")
        _ = try await store.insert(Streams(hr: [HRSample(ts: dayStart + 3 * 3_600, bpm: 65)]),
                                   deviceId: "my-whoop")

        let owner = await IntelligenceEngine.resolveDayOwner(
            day: "2026-06-15", from: from, to: to, store: store, devices: try registry.all(),
            activeId: "my-whoop", registry: registry, fallbackDeviceId: "my-whoop")
        XCTAssertEqual(owner, "my-whoop", "a strap-measured day never demotes to the import stream")
    }

    /// The registration gap the import now closes: the SAME `hrSample` rows under a device id with
    /// no registry row are invisible — the single registered strap is the fallback and wins by
    /// default even though it holds no data for the window. This is why the import registers
    /// `apple-health` on first write rather than relying on HealthKit authorization to have run.
    func testUnregisteredSourceCannotOwnADay() async throws {
        let store = try await WhoopStore.inMemory()
        let registry = DeviceRegistryStore(dbQueue: store.registryWriter)
        try registry.add(PairedDevice(id: "my-whoop", brand: "WHOOP", model: "WHOOP 4.0",
                                      sourceKind: .liveBLE, capabilities: [.hr],
                                      status: .active, addedAt: 0, lastSeenAt: 0))
        let dayStart = 1_781_481_600
        let from = dayStart - 30 * 3_600, to = dayStart + 12 * 3_600
        _ = try store.insertHrSamples(
            (0..<60).map { HRSample(ts: dayStart + 6 * 3_600 + $0 * 300, bpm: 74) },
            deviceId: "apple-health")   // rows exist; no registry row for the id

        let owner = await IntelligenceEngine.resolveDayOwner(
            day: "2026-06-15", from: from, to: to, store: store, devices: try registry.all(),
            activeId: "my-whoop", registry: registry, fallbackDeviceId: "my-whoop")
        XCTAssertEqual(owner, "my-whoop",
                       "samples under an unregistered id are unreachable — registration is load-bearing")
    }
    /// End-to-end ownership regression for the user-visible bug: once imported HR is dense enough for the
    /// raw scan to own the day, that scan row must not block the same source's aggregate HRV/sleep inputs.
    /// The fold merges them into the ONE computed day, so Charge/Rest appear instead of the scan claiming
    /// the day with nil recovery. No second source contributes anything.
    @MainActor
    func testSameSourceScanAndAggregateMergeIntoOneScoredDay() async throws {
        let store = try await WhoopStore.inMemory()
        let registry = DeviceRegistryStore(dbQueue: store.registryWriter)
        try registry.add(PairedDevice(id: "my-whoop", brand: "WHOOP", model: "WHOOP 4.0",
                                      sourceKind: .liveBLE, capabilities: [.hr],
                                      status: .active, addedAt: 0, lastSeenAt: 0))
        try registry.add(appleDevice())

        let cal = Calendar.current
        let todayStart = cal.startOfDay(for: Date())
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = cal.timeZone
        fmt.dateFormat = "yyyy-MM-dd"
        var rows: [DailyMetric] = []
        for age in 1...10 {
            let date = cal.date(byAdding: .day, value: -age, to: todayStart)!
            rows.append(DailyMetric(day: fmt.string(from: date), totalSleepMin: 420, efficiency: 0.85,
                                    deepMin: 80, remMin: 90, lightMin: 250, disturbances: nil,
                                    restingHr: 52, avgHrv: 50, recovery: nil, strain: nil,
                                    exerciseCount: nil))
        }
        try await store.upsertDailyMetrics(rows, deviceId: "apple-health")

        // Five continuous daytime hours inside yesterday. This is enough for the scan's >=200-sample
        // gate and makes apple-health the day owner; the aggregate rows above still carry the HRV/sleep
        // inputs the raw HR stream cannot carry.
        let yesterdayStart = Int(cal.date(byAdding: .day, value: -1, to: todayStart)!.timeIntervalSince1970)
        let hr = (0..<300).map { HRSample(ts: yesterdayStart + 10 * 3_600 + $0 * 60, bpm: 78) }
        _ = try store.insertHrSamples(hr, deviceId: "apple-health")
        let yesterday = fmt.string(from: Date(timeIntervalSince1970: TimeInterval(yesterdayStart)))

        // A source-provided hypnogram for the night ending yesterday morning: 420 asleep minutes in a
        // 480-minute span. The scan uses this richer same-source view; the aggregate merge must add the
        // HRV/RHR/Charge inputs it cannot see rather than duplicating or replacing the day.
        let sleepEnd = yesterdayStart + 7 * 3_600
        let sleepStart = sleepEnd - 8 * 3_600
        var cursor = sleepStart
        var segments: [String] = []
        for (stage, minutes) in [("light", 250), ("deep", 80), ("rem", 90), ("wake", 60)] {
            let end = cursor + minutes * 60
            segments.append("{\"start\":\(cursor),\"end\":\(end),\"stage\":\"\(stage)\"}")
            cursor = end
        }
        try await store.upsertSleepSessions([
            CachedSleepSession(startTs: sleepStart, endTs: sleepEnd, efficiency: 0.85,
                               restingHr: nil, avgHrv: nil,
                               stagesJSON: "[" + segments.joined(separator: ",") + "]"),
        ], deviceId: "apple-health")

        let repo = Repository(deviceId: "my-whoop")
        repo.setStoreForTesting(store)
        let engine = IntelligenceEngine(repo: repo, profile: ProfileStore(), deviceId: "my-whoop")
        await engine.analyzeRecent(maxDays: 3, force: true)

        let computed = try await store.dailyMetrics(deviceId: "my-whoop-mova", from: yesterday, to: yesterday)
        XCTAssertEqual(computed.count, 1, "scan and aggregate views must merge, not duplicate the day")
        let scored = try XCTUnwrap(computed.first)
        XCTAssertNotNil(scored.recovery, "same-source aggregate HRV must fill the scan day's missing Charge")
        XCTAssertEqual(scored.totalSleepMin, 420)
        XCTAssertNotNil(scored.efficiency)
        XCTAssertEqual(scored.restingHr, 52, "the missing aggregate RHR fills the scan row")
        XCTAssertEqual(scored.avgHrv, 50, "the missing aggregate HRV fills the scan row")
        XCTAssertEqual(engine.results.first { $0.day == yesterday }?.confidence, .building,
                       "a MOVA-derived watch Charge must keep its thin-baseline confidence, not vendor-solid")
        let rest = try await store.metricSeries(deviceId: "my-whoop-mova", key: "sleep_performance",
                                                from: yesterday, to: yesterday)
        XCTAssertFalse(rest.isEmpty, "merged measured sleep must produce a Rest series row")
    }

}
