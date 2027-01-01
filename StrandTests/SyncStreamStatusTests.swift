import XCTest
@testable import Strand

/// Spec-035 unit tests on the Swift twin: catalog completeness against
/// `SyncStreams.all` (the drift guard — a new syncable table must land in a
/// stream) plus the classifier semantics. The byte-identical oracle output
/// lives in Android's `SyncStreamSwiftOracleTest`; this is the mirror guard
/// for Swift-side drift.
final class SyncStreamStatusTests: XCTestCase {

    func testCatalogCoversEverySyncableTableExactlyOnce() {
        let members = SyncStreamCatalog.all.flatMap(\.tables)
        XCTAssertEqual(members.sorted(), SyncStreams.all.sorted())
        XCTAssertEqual(members.count, Set(members).count)
        XCTAssertEqual(SyncStreamCatalog.all.count,
                       Set(SyncStreamCatalog.all.map(\.id)).count)
    }

    func testStreamIdRoutesMembersAndRejectsUnknowns() {
        XCTAssertEqual(SyncStreamCatalog.streamId(for: "hr_sample"), "heart")
        XCTAssertEqual(SyncStreamCatalog.streamId(for: "lift_set"), "lift")
        XCTAssertEqual(SyncStreamCatalog.streamId(for: "cursors"), "system")
        XCTAssertNil(SyncStreamCatalog.streamId(for: "user_profile"))
    }

    func testErrorTableParsesCoordinatorShapes() {
        XCTAssertEqual(SyncStreamClassifier.errorTable("upload:hr_sample:HTTP 429"), "hr_sample")
        XCTAssertEqual(SyncStreamClassifier.errorTable("pull:metric_series:quota exceeded: retry later"),
                       "metric_series")
        XCTAssertEqual(SyncStreamClassifier.errorTable("hot-pull:workout:HTTP 500"), "workout")
        XCTAssertNil(SyncStreamClassifier.errorTable("Profile sync failed"))
        XCTAssertNil(SyncStreamClassifier.errorTable(""))
        XCTAssertNil(SyncStreamClassifier.errorTable("upload:"))
    }

    func testClassifierPrecedence() {
        // attention outranks pending
        var i = SyncStreamInputs(pullHighwater: 0, everSynced: false,
                                 serverRows: 7, serverUpdatedAt: 50,
                                 hasPendingUpload: true,
                                 error: "pull:battery:HTTP 500")
        XCTAssertEqual(SyncStreamClassifier.classify(id: "vitals", i).state, .attention)
        // serverNewer beats localNewer (first match wins)
        i = SyncStreamInputs(pullHighwater: 10, everSynced: true,
                             serverRows: nil, serverUpdatedAt: 20,
                             hasPendingUpload: true, error: nil)
        let pending = SyncStreamClassifier.classify(id: "scores", i)
        XCTAssertEqual(pending.state, .pending)
        XCTAssertEqual(pending.pendingReason, .serverNewer)
        // boundary: serverUpdatedAt == pullHighwater is not "newer"
        i = SyncStreamInputs(pullHighwater: 500, everSynced: true,
                             serverRows: 9, serverUpdatedAt: 500,
                             hasPendingUpload: false, error: nil)
        XCTAssertEqual(SyncStreamClassifier.classify(id: "workouts", i).state, .synced)
        // local rows waiting → pending(localNewer) even when never synced
        i = SyncStreamInputs(pullHighwater: 0, everSynced: false,
                             serverRows: 0, serverUpdatedAt: nil,
                             hasPendingUpload: true, error: nil)
        let local = SyncStreamClassifier.classify(id: "body", i)
        XCTAssertEqual(local.state, .pending)
        XCTAssertEqual(local.pendingReason, .localNewer)
        // nothing anywhere → neverSynced
        i = SyncStreamInputs(pullHighwater: 0, everSynced: false,
                             serverRows: nil, serverUpdatedAt: nil,
                             hasPendingUpload: false, error: nil)
        XCTAssertEqual(SyncStreamClassifier.classify(id: "journal", i).state, .neverSynced)
        // second device: server holds rows never pulled → pending(serverNewer)
        i = SyncStreamInputs(pullHighwater: 0, everSynced: false,
                             serverRows: 2, serverUpdatedAt: 42,
                             hasPendingUpload: false, error: nil)
        XCTAssertEqual(SyncStreamClassifier.classify(id: "system", i).pendingReason, .serverNewer)
    }
}
