import XCTest
@testable import Strand

/// Pins the camelCase↔snake_case name mapping the hosted-sync bridge relies on
/// — a drift between this and the Android `SyncNameMapTest` (same cases) would
/// silently corrupt columns in both directions.
final class SyncNameMapTests: XCTestCase {

    // MARK: - camelToSnake

    func testCamelToSnake() {
        let cases: [(String, String)] = [
            ("ts", "ts"),
            ("deviceId", "device_id"),
            ("startTs", "start_ts"),
            ("rrMs", "rr_ms"),
            ("avgSdnn", "avg_sdnn"),
            ("skinTempC", "skin_temp_c"),
            ("stagesJson", "stages_json"),
            ("payloadJson", "payload_json"),
            ("aux1Raw", "aux1_raw"),
            ("v18AuxSample", "v18_aux_sample"),
            ("hrvSd", "hrv_sd"),
            ("userEdited", "user_edited"),
            ("answeredYes", "answered_yes"),
            ("vo2max", "vo2max"),
            ("hrSample", "hr_sample"),
            ("appleStepHour", "apple_step_hour"),
            ("metricSeries", "metric_series"),
            ("URLValue", "url_value"),
        ]
        for (input, expected) in cases {
            XCTAssertEqual(SyncNameMap.camelToSnake(input), expected, "camelToSnake(\(input))")
        }
    }

    // MARK: - snakeToCamel

    func testSnakeToCamel() {
        let cases: [(String, String)] = [
            ("ts", "ts"),
            ("device_id", "deviceId"),
            ("start_ts", "startTs"),
            ("rr_ms", "rrMs"),
            ("avg_sdnn", "avgSdnn"),
            ("skin_temp_c", "skinTempC"),
            ("stages_json", "stagesJson"),
            ("aux1_raw", "aux1Raw"),
            ("v18_aux_sample", "v18AuxSample"),
            ("user_edited", "userEdited"),
            ("answered_yes", "answeredYes"),
            ("vo2max", "vo2max"),
            ("hr_sample", "hrSample"),
            ("apple_step_hour", "appleStepHour"),
            ("metric_series", "metricSeries"),
        ]
        for (input, expected) in cases {
            XCTAssertEqual(SyncNameMap.snakeToCamel(input), expected, "snakeToCamel(\(input))")
        }
    }

    // MARK: - Round-trip on every sync stream

    func testEverySyncStreamTableRoundTrips() {
        for wire in SyncStreams.all {
            XCTAssertEqual(SyncNameMap.wireTable(SyncNameMap.mobileTable(wire)), wire, wire)
        }
    }

    // MARK: - Row conversion

    func testWireRowDropsServerManagedColumns() {
        let local: [String: Any?] = ["deviceId": "galaxy-watch", "ts": 1_700_000_000, "bpm": 62]
        let wire = SyncNameMap.toWireRow(local)
        XCTAssertEqual(wire["device_id"] as? String, "galaxy-watch")
        XCTAssertEqual(wire["ts"] as? Int, 1_700_000_000)
        XCTAssertEqual(wire["bpm"] as? Int, 62)
        XCTAssertFalse(wire.keys.contains("user_id"))
    }

    func testLocalRowDropsServerManagedColumns() {
        let pulled: [String: Any?] = [
            "user_id": "c7cc15ed", "device_id": "galaxy-watch", "ts": 1_700_000_000,
            "bpm": 62, "server_updated_at": 1_700_000_001, "synced": 1,
        ]
        let local = SyncNameMap.toLocalRow(pulled)
        XCTAssertEqual(local["deviceId"] as? String, "galaxy-watch")
        XCTAssertEqual(local["ts"] as? Int, 1_700_000_000)
        XCTAssertEqual(local["bpm"] as? Int, 62)
        XCTAssertNil(local["userId"])
        XCTAssertNil(local["serverUpdatedAt"])
        // `synced` is NOT in the managed set — it survives conversion and is
        // dropped later by the table_info column whitelist.
        XCTAssertEqual(local["synced"] as? Int, 1)
    }
}
