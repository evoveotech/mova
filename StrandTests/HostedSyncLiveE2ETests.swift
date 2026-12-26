import XCTest
import GRDB
@testable import Strand

/// LIVE end-to-end test against a running MOVA server — the full real path:
/// register → upload (device A) → pull (device B) → delete account, exercised
/// through `SyncHttpClient`, `SyncCoordinator` and `GrdbSyncLocalDataSource`,
/// not hand-rolled curls.
///
/// Skipped unless `MOVA_E2E_BASE` is set (e.g. `http://localhost:8080`).
/// Run: MOVA_E2E_BASE=http://localhost:8080 xcodebuild ... -only-testing:StrandTests/HostedSyncLiveE2ETests
final class HostedSyncLiveE2ETests: XCTestCase {

    private var base: String!
    private var authA: SyncAuthManager!
    private var authB: SyncAuthManager!

    /// Two in-memory databases = two devices sharing one account.
    private var dbA: DatabaseQueue!
    private var dbB: DatabaseQueue!

    override func setUpWithError() throws {
        // xcodebuild doesn't forward shell env into the hosted test bundle, so
        // the live base URL is opted in via a file: write it before running —
        //   echo -n http://localhost:8080 > /tmp/mova_e2e_base
        base = ProcessInfo.processInfo.environment["MOVA_E2E_BASE"]
            ?? (try? String(contentsOfFile: "/tmp/mova_e2e_base", encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
        try XCTSkipUnless(base?.isEmpty == false, "write /tmp/mova_e2e_base to run the live E2E")

        authA = SyncAuthManager()
        authB = SyncAuthManager()
        authA.clear(); authB.clear()  // start credential-free

        dbA = try Self.makeDB()
        dbB = try Self.makeDB()
    }

    override func tearDown() {
        authA?.clear(); authB?.clear()
    }

    func testRegisterUploadPullRoundTrip() async throws {
        let stamp = Int(Date().timeIntervalSince1970)
        let email = "e2e-\(stamp)@test.dev"
        let password = "E2ePass-\(stamp)x"

        // ── 1. Register device A ─────────────────────────────────────────
        var clientA = Self.client(auth: authA, base: base)
        let reg = try await clientA.register(
            email: email, password: password, displayName: "E2E Device A",
            acceptedTermsVersion: Terms.currentVersion,
            acceptedPrivacyVersion: Terms.privacyVersion,
            ageAttested: true)
        XCTAssertFalse(reg.accessToken.isEmpty)
        XCTAssertEqual(reg.email, email)
        // Probe: tokens must survive the Keychain round-trip inside the
        // sandboxed test host, or authed requests go out header-less (403).
        XCTAssertNotNil(authA.accessToken, "Keychain write failed — access token not persisted")

        // Isolate: hand-built request with the persisted token — if this 200s,
        // the problem is inside SyncHttpClient's request path, not the token.
        var manual = URLRequest(url: URL(string: "\(base!)/api/v1/sync/status")!)
        manual.setValue("Bearer \(authA.accessToken!)", forHTTPHeaderField: "Authorization")
        let (mdata, mresp) = try await URLSession.shared.data(for: manual)
        let mcode = (mresp as? HTTPURLResponse)?.statusCode ?? -1
        XCTAssertEqual(mcode, 200, "manual Bearer request failed: \(mcode) \(String(data: mdata, encoding: .utf8) ?? "")")

        // ── 2. Seed device A's local DB (camelCase schema), sync ────────
        try await dbA.write { db in
            try db.execute(sql: """
                INSERT INTO hrSample (deviceId, ts, bpm) VALUES
                ('iphone-a', \(stamp), 62), ('iphone-a', \(stamp + 1), 63)
                """)
            try db.execute(sql: """
                INSERT INTO dailyMetric (deviceId, day, steps) VALUES ('iphone-a', '2026-12-19', 4321)
                """)
        }
        let coordA = Self.coordinator(client: clientA, db: dbA, suite: "e2eA_\(stamp)")
        let summaryA = await coordA.syncOnce(deep: true)
        XCTAssertTrue(summaryA.errors.isEmpty, "upload errors: \(summaryA.errors)")
        XCTAssertEqual(summaryA.uploaded["hr_sample"], 2)
        XCTAssertEqual(summaryA.uploaded["daily_metric"], 1)

        // ── 3. Simulate the watch lane: a galaxy-watch row lands via the
        //       same upload API (what the watch app does), on device A's
        //       account ───────────────────────────────────────────────────
        _ = try await clientA.upload(SyncUploadRequest(
            table: "hr_sample",
            rows: [["device_id": AnyCodable("galaxy-watch"),
                    "ts": AnyCodable(Int64(stamp + 10)),
                    "bpm": AnyCodable(Int64(71)),
                    "synced": AnyCodable(Int64(1))]]))

        // ── 4. Device B logs into the SAME account and syncs ─────────────
        var clientB = Self.client(auth: authB, base: base)
        let login = try await clientB.login(email: email, password: password)
        XCTAssertEqual(login.email, email)

        let coordB = Self.coordinator(client: clientB, db: dbB, suite: "e2eB_\(stamp)")
        let summaryB = await coordB.syncOnce(deep: true)
        // The server pull budget is 30/min per user (RateLimitFilter) and this
        // test burns device A's pass + a status probe already, so device B's
        // tail-end tables may be throttled — tolerate 429s but nothing else.
        let hardErrors = summaryB.errors.filter { !$0.contains("Rate limit") }
        XCTAssertTrue(hardErrors.isEmpty, "pull errors: \(hardErrors)")
        XCTAssertEqual(summaryB.pulled["hr_sample"], 3, "2 iphone-a + 1 galaxy-watch rows")
        XCTAssertEqual(summaryB.pulled["daily_metric"], 1)

        // Rows must land under camelCase columns with values intact.
        let hrRows = try await dbB.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM hrSample ORDER BY ts")
        }
        XCTAssertEqual(hrRows.count, 3)
        XCTAssertEqual(Self.int(hrRows[0], "bpm"), 62)
        XCTAssertEqual(Self.text(hrRows[2], "deviceId"), "galaxy-watch")
        XCTAssertEqual(Self.int(hrRows[2], "bpm"), 71)

        let daily = try await dbB.read { db in
            try Row.fetchOne(db, sql: "SELECT * FROM dailyMetric")
        }
        XCTAssertEqual(Self.text(daily, "day"), "2026-12-19")
        XCTAssertEqual(Self.int(daily, "steps"), 4321)

        // ── 5. Second pass is a no-op (highwaters + watermarks hold) ─────
        let again = await coordB.syncOnce(deep: true)
        XCTAssertNil(again.pulled["hr_sample"])
        XCTAssertNil(again.uploaded["hr_sample"])

        // ── 6. Logout, re-login, delete the account ──────────────────────
        try await clientB.logout()
        clientB = Self.client(auth: authB, base: base)
        _ = try await clientB.login(email: email, password: password)
        try await clientB.deleteAccount()

        // Deleted account must not log in again.
        let dead = Self.client(auth: SyncAuthManager(), base: base)
        do {
            _ = try await dead.login(email: email, password: password)
            XCTFail("login succeeded after account deletion")
        } catch { /* expected: 401/404 */ }
    }

    // MARK: - Fixtures

    private static func client(auth: SyncAuthManager, base: String) -> SyncHttpClient {
        SyncHttpClient(auth: auth, config: SyncConfig(serverURL: URL(string: base)!))
    }

    private static func coordinator(client: SyncHttpClient, db: DatabaseQueue, suite: String) -> SyncCoordinator {
        SyncCoordinator(
            http: client,
            cursors: SyncCursorStore(defaults: UserDefaults(suiteName: suite)!),
            local: GrdbSyncLocalDataSource(
                dbWriter: db,
                cursors: SyncCursorStore(defaults: UserDefaults(suiteName: "\(suite)_ulw")!)))
    }

    private static func makeDB() throws -> DatabaseQueue {
        let db = try DatabaseQueue()
        try db.write { db in
            // Matches the real schema: append tables carry `synced` (added by
            // migration v5) — the server stores it NOT NULL and rejects the
            // upload when the column is absent from the row.
            try db.execute(sql: """
                CREATE TABLE hrSample (deviceId TEXT NOT NULL, ts INTEGER NOT NULL, bpm INTEGER NOT NULL,
                                       synced INTEGER NOT NULL DEFAULT 0,
                                       PRIMARY KEY (deviceId, ts))
                """)
            try db.execute(sql: """
                CREATE TABLE dailyMetric (deviceId TEXT NOT NULL, day TEXT NOT NULL, steps INTEGER,
                                          PRIMARY KEY (deviceId, day))
                """)
        }
        return db
    }

    private static func int(_ row: Row?, _ column: String) -> Int64? {
        guard case .int64(let v) = row?.first(where: { $0.0 == column })?.1.storage else { return nil }
        return v
    }

    private static func text(_ row: Row?, _ column: String) -> String? {
        guard case .string(let v) = row?.first(where: { $0.0 == column })?.1.storage else { return nil }
        return v
    }
}
