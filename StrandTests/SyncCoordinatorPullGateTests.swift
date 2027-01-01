import XCTest
import GRDB
@testable import Strand

/// Spec 036 FR-02 — the light pass's `status()`-gated pull. An unchanged pass
/// must cost one `status()` request and ZERO per-table pulls (previously ~43
/// paced pulls, ~90 s of radio, every 30 min); a status failure must pull
/// everything (the pre-gate behavior, so a wobbling endpoint can never
/// silently starve coverage). Twin of `SyncCoordinatorLightPullTest` (Kotlin).
final class SyncCoordinatorPullGateTests: XCTestCase {

    private let order = ["daily_metric", "hr_sample", "event"]

    // MARK: - Gate decision (pure)

    func testLightPullTargetsAllCaughtUpPullsNothing() {
        let targets = SyncCoordinator.lightPullTargets(
            order: order,
            tops: ["daily_metric": 100, "hr_sample": 200, "event": 50]) { _ in 200 }
        XCTAssertEqual(targets, [])
    }

    func testLightPullTargetsNewerServerDataPullsOnlyThatTable() {
        let targets = SyncCoordinator.lightPullTargets(
            order: order,
            tops: ["daily_metric": 100, "hr_sample": 500, "event": 50]) { _ in 200 }
        XCTAssertEqual(targets, ["hr_sample"])
    }

    func testLightPullTargetsTableAbsentFromStatusIsSkipped() {
        let targets = SyncCoordinator.lightPullTargets(order: order, tops: [:]) { _ in 200 }
        XCTAssertEqual(targets, [])
    }

    func testLightPullTargetsStatusFailedPullsEverything() {
        let targets = SyncCoordinator.lightPullTargets(order: order, tops: nil) { _ in 200 }
        XCTAssertEqual(targets, order)
    }

    // MARK: - End to end against a stubbed transport

    private final class RecordingProtocol: URLProtocol {
        nonisolated(unsafe) static var paths: [String] = []
        nonisolated(unsafe) static var handler: (URLRequest) -> (Int, Data) = { _ in (404, Data()) }

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            Self.paths.append(request.url?.absoluteString ?? "")
            let (code, body) = Self.handler(request)
            let resp = HTTPURLResponse(
                url: request.url!, statusCode: code, httpVersion: nil,
                headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }

    private func makeCoordinator(
        statusBody: String,
        pullBody: String,
        cursors: SyncCursorStore
    ) -> SyncCoordinator {
        var auth = SyncAuthManager(service: "test_\(UUID().uuidString)")
        auth.accessToken = "t"
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.protocolClasses = [RecordingProtocol.self]
        let http = SyncHttpClient(
            auth: auth,
            config: SyncConfig(serverURL: URL(string: "https://stub.local")!),
            session: URLSession(configuration: sessionConfig))
        RecordingProtocol.handler = { request in
            let path = request.url?.absoluteString ?? ""
            if path.contains("/sync/status") { return (200, Data(statusBody.utf8)) }
            if path.contains("/sync/pull") { return (200, Data(pullBody.utf8)) }
            return (404, Data())
        }
        let local = GrdbSyncLocalDataSource(
            dbWriter: try! DatabaseQueue(), cursors: cursors)
        return SyncCoordinator(http: http, cursors: cursors, local: local)
    }

    func testUnconfirmedTierStopsBeforeDataSync() async throws {
        let cursors = SyncCursorStore(defaults: UserDefaults(suiteName: "test_\(UUID().uuidString)")!)
        let coord = makeCoordinator(statusBody: "", pullBody: "", cursors: cursors)
        RecordingProtocol.paths = []
        RecordingProtocol.handler = { _ in (200, Data("{}".utf8)) }

        let summary = await coord.syncOnce(deep: false)
        XCTAssertEqual(summary.errors, ["e2e:tier-unconfirmed"])
        XCTAssertEqual(RecordingProtocol.paths.compactMap { URL(string: $0)?.path }, ["/api/v1/e2e/bundle"])
    }

    func testUnchangedLightPassIssuesNoPulls() async throws {
        RecordingProtocol.paths = []
        let cursors = SyncCursorStore(defaults: UserDefaults(suiteName: "test_\(UUID().uuidString)")!)
        for table in SyncStreams.all { cursors.setHighwater(table, upTo: 200) }
        let coord = makeCoordinator(
            statusBody: #"{"tables":[{"table":"hr_sample","lastUpdatedAt":150,"count":9}]}"#,
            pullBody: #"{"table":"hr_sample","since":0,"upTo":0,"rows":[],"hasMore":false}"#,
            cursors: cursors)

        _ = await coord.syncOnce(deep: false)

        XCTAssertEqual(RecordingProtocol.paths.filter { $0.contains("/sync/status") }.count, 1)
        XCTAssertEqual(RecordingProtocol.paths.filter { $0.contains("/sync/pull") }.count, 0)
    }

    func testChangedTableIsPulledOnce() async throws {
        RecordingProtocol.paths = []
        let cursors = SyncCursorStore(defaults: UserDefaults(suiteName: "test_\(UUID().uuidString)")!)
        for table in SyncStreams.all { cursors.setHighwater(table, upTo: 200) }
        let coord = makeCoordinator(
            statusBody: #"{"tables":[{"table":"hr_sample","lastUpdatedAt":300,"count":9}]}"#,
            pullBody: #"{"table":"hr_sample","since":200,"upTo":300,"rows":[],"hasMore":false}"#,
            cursors: cursors)

        let summary = await coord.syncOnce(deep: false)

        let pulls = RecordingProtocol.paths.filter { $0.contains("/sync/pull") }
        XCTAssertEqual(pulls.count, 1)
        XCTAssertTrue(pulls[0].contains("table=hr_sample"))
        XCTAssertEqual(cursors.getHighwater("hr_sample"), 300)
        XCTAssertTrue(summary.errors.isEmpty)
    }
}
