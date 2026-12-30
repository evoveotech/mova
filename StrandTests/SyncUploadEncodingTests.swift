import XCTest
@testable import Strand

/// Regression for the 2026-12-30 SIGABRT kill loop: `SyncHttpClient` encoded
/// upload bodies with `JSONSerialization` on raw `Any?` row values. Blob
/// columns (`ppg_waveform_sample`, `raw_imu_sample`, `raw_batch`,
/// `ecg_waveform_sample`, `v18_aux_sample`) hand back `Data`, which
/// `JSONSerialization` cannot encode — it raises an Obj-C exception and
/// aborts the process mid-sync. The fix encodes `SyncUploadRequest` through
/// `JSONEncoder`/`AnyCodable` (Data → base64, nil → null), which is the wire
/// contract the server's BYTEA columns already expect.
final class SyncUploadEncodingTests: XCTestCase {

    private var auth: SyncAuthManager!

    override func setUp() {
        super.setUp()
        auth = SyncAuthManager()
        auth.clear()
        OuraURLProtocolStub.reset()
    }

    override func tearDown() {
        auth.clear()
        OuraURLProtocolStub.reset()
        super.tearDown()
    }

    private func client() -> SyncHttpClient {
        SyncHttpClient(
            auth: auth,
            config: SyncConfig(serverURL: URL(string: "http://stub.local")!),
            session: OuraURLProtocolStub.session()
        )
    }

    /// A row shaped like `GrdbSyncLocalDataSource.dictionary(from:)` output:
    /// blob → `Data`, null column → `nil`, numerics → `Int64`/`Double`.
    func testUploadEncodesBlobAndNullRowsWithoutAborting() async throws {
        auth.accessToken = "at"
        OuraURLProtocolStub.queue = [
            .init(status: 200, body: Data(#"{"table":"ppg_waveform_sample","inserted":1}"#.utf8))
        ]
        let blob = Data([0xDE, 0xAD, 0xBE, 0xEF])
        let request = SyncUploadRequest(
            table: "ppg_waveform_sample",
            rows: [[
                "ts": AnyCodable(Int64(1_700_000_000)),
                "waveform": AnyCodable(blob),
                "aux": AnyCodable(nil),
                "gain": AnyCodable(1.5),
                "flag": AnyCodable(true),
                "label": AnyCodable("led-green"),
            ]]
        )
        let response = try await client().upload(request)
        XCTAssertEqual(response.inserted, 1)

        let body = try XCTUnwrap(OuraURLProtocolStub.requestedBodies.last)
        let parsed = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: body) as? [String: Any]
        )
        XCTAssertEqual(parsed["table"] as? String, "ppg_waveform_sample")
        let rows = try XCTUnwrap(parsed["rows"] as? [[String: Any]])
        let row = try XCTUnwrap(rows.first)
        XCTAssertEqual(row["waveform"] as? String, blob.base64EncodedString())
        XCTAssertTrue(row["aux"] is NSNull)
        XCTAssertEqual(row["ts"] as? Int64, 1_700_000_000)
        XCTAssertEqual(row["gain"] as? Double, 1.5)
        XCTAssertEqual(row["flag"] as? Bool, true)
        XCTAssertEqual(row["label"] as? String, "led-green")
    }

    /// An all-scalar row still encodes identically — the JSONEncoder path must
    /// not change the wire shape for the non-blob tables that dominated
    /// uploads before the fix.
    func testUploadEncodesScalarRowsUnchanged() async throws {
        auth.accessToken = "at"
        OuraURLProtocolStub.queue = [
            .init(status: 200, body: Data(#"{"table":"heart_rate_sample","inserted":2}"#.utf8))
        ]
        let request = SyncUploadRequest(
            table: "heart_rate_sample",
            rows: [
                ["ts": AnyCodable(Int64(100)), "bpm": AnyCodable(Int64(62))],
                ["ts": AnyCodable(Int64(160)), "bpm": AnyCodable(Int64(64))],
            ]
        )
        let response = try await client().upload(request)
        XCTAssertEqual(response.inserted, 2)

        let body = try XCTUnwrap(OuraURLProtocolStub.requestedBodies.last)
        let parsed = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: body) as? [String: Any]
        )
        let rows = try XCTUnwrap(parsed["rows"] as? [[String: Any]])
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[0]["bpm"] as? Int64, 62)
        XCTAssertEqual(rows[1]["ts"] as? Int64, 160)
    }
}
