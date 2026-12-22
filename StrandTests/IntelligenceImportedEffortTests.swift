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
}
