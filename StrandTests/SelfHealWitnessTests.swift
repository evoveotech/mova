import XCTest
import WhoopStore
import WhoopProtocol
@testable import Strand

/// 036/FR-10: `Repository.selfHealEditedStages` must skip a night's ~54 h raw re-read while the
/// night's raw-input witness (per-window stream + HR fingerprints plus stager toggles) matches the
/// last attempt's — and must read again the moment any stream row lands in the window.
final class SelfHealWitnessTests: XCTestCase {
    private let deviceId = "my-whoop"

    @MainActor
    func testUnchangedWitnessSkipsRestageReadAndNewRawReArms() async throws {
        let store = try await WhoopStore.inMemory()
        let repo = Repository(deviceId: deviceId)
        repo.setStoreForTesting(store)

        // Unique-per-run bounds keep the UserDefaults witness keys hermetic across runs.
        let now = Int(Date().timeIntervalSince1970)
        let start = now - 10 * 3_600, end = now - 2 * 3_600
        _ = try await store.upsertSleepSessions(
            [CachedSleepSession(startTs: start, endTs: end, efficiency: nil, restingHr: nil,
                                avgHrv: nil, stagesJSON: "[]", userEdited: true)],
            deviceId: deviceId + "-mova")

        // Pass 1: no witness yet → the night is read once (sparse raw → nil restage) and the
        // witness is banked.
        _ = await repo.selfHealEditedStages(from: start - 7_200, to: now + 3_600)
        XCTAssertEqual(repo.loadFireCounts["selfHealRawRead", default: 0], 1)

        // Pass 2: identical streams → the witness matches and restageFromRaw is not entered.
        _ = await repo.selfHealEditedStages(from: start - 7_200, to: now + 3_600)
        XCTAssertEqual(repo.loadFireCounts["selfHealRawRead", default: 0], 1,
                       "an unchanged witness must skip the ~54 h re-read, not re-run it")

        // A new raw row inside the ±1 h padded window moves the fingerprint → the night re-reads.
        _ = try await store.insert(
            Streams(gravity: [GravitySample(ts: start + 3_600, x: 0.6, y: 0, z: 1)]),
            deviceId: deviceId)
        _ = await repo.selfHealEditedStages(from: start - 7_200, to: now + 3_600)
        XCTAssertEqual(repo.loadFireCounts["selfHealRawRead", default: 0], 2,
                       "a landed stream row must move the witness and re-arm the restage read")
    }

    @MainActor
    func testUneditedNightsNeverTouchTheGate() async throws {
        let store = try await WhoopStore.inMemory()
        let repo = Repository(deviceId: deviceId)
        repo.setStoreForTesting(store)

        let now = Int(Date().timeIntervalSince1970)
        let start = now - 10 * 3_600, end = now - 2 * 3_600
        _ = try await store.upsertSleepSessions(
            [CachedSleepSession(startTs: start, endTs: end, efficiency: nil, restingHr: nil,
                                avgHrv: nil, stagesJSON: "[]", userEdited: false)],
            deviceId: deviceId + "-mova")

        _ = await repo.selfHealEditedStages(from: start - 7_200, to: now + 3_600)
        XCTAssertEqual(repo.loadFireCounts["selfHealRawRead", default: 0], 0,
                       "the self-heal only ever considers userEdited rows")
    }
}
