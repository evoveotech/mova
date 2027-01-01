import XCTest
@testable import Strand

/// Spec-010 unit tests on the Swift twin: phrase<->entropy, KEK derivation,
/// wrap/unwrap, blind keys, canonical JSON, and row round-trip — the same
/// vectors `Tools/E2eCryptoOracle` emits and `SyncCryptoOracleTest` (Kotlin)
/// asserts verbatim, so identical inputs must produce identical bytes on both
/// platforms.
final class SyncCryptoTests: XCTestCase {

    private func hex(_ d: Data) -> String { d.map { String(format: "%02x", $0) }.joined() }
    private func bytes(_ s: String) -> Data {
        var d = Data()
        var i = s.startIndex
        while i < s.endIndex {
            d.append(UInt8(s[i...s.index(after: i)], radix: 16)!)
            i = s.index(i, offsetBy: 2)
        }
        return d
    }

    func testWordlistShape() {
        XCTAssertEqual(SyncCrypto.wordlist.count, 256)
        XCTAssertEqual(SyncCrypto.wordlist[0], "amber")
        XCTAssertEqual(SyncCrypto.wordlist[255], "aspen")
        XCTAssertEqual(Set(SyncCrypto.wordlist).count, 256)
    }

    func testPhraseRoundTripsOracleVector() {
        let entropy = bytes("000102030405060708090a0b0c0d0e0f")
        let phrase = SyncCrypto.phrase(fromEntropy: entropy)
        XCTAssertEqual(phrase.joined(separator: " "),
            "amber apple arch arena arrow atlas autumn badge bamboo banner " +
            "beacon berry birch bloom bonus breeze")
        XCTAssertEqual(SyncCrypto.entropy(fromPhrase: phrase).map(hex), "000102030405060708090a0b0c0d0e0f")
        XCTAssertNil(SyncCrypto.entropy(fromPhrase: ["notaword"] + Array(phrase.dropFirst())))
        XCTAssertNil(SyncCrypto.entropy(fromPhrase: Array(phrase.dropLast())))
        XCTAssertEqual(SyncCrypto.entropy(fromPhrase: phrase.map { $0.uppercased() }).map(hex),
            "000102030405060708090a0b0c0d0e0f")
    }

    func testKekMatchesOracleVector() {
        let salt = bytes("101112131415161718191a1b1c1d1e1f")
        XCTAssertEqual(
            hex(SyncCrypto.deriveKek(entropy: bytes("000102030405060708090a0b0c0d0e0f"), salt: salt)),
            "360ffa278005a827f5e35336c5e06cafa997f3bc9b00122d47b5c0dc3979d608")
        XCTAssertEqual(
            hex(SyncCrypto.deriveKek(entropy: bytes("ffeeddccbbaa99887766554433221100"), salt: salt)),
            "154ed792b0a07d7ce67535f52e832356a66b223bf63522b1710a0c66943503b0")
    }

    func testWrapUnwrapMatchesOracleVector() throws {
        let salt = bytes("101112131415161718191a1b1c1d1e1f")
        let kek = SyncCrypto.deriveKek(entropy: bytes("000102030405060708090a0b0c0d0e0f"), salt: salt)
        let dek = bytes("202122232425262728292a2b2c2d2e2f303132333435363738393a3b3c3d3e3f")
        let wrapped = try SyncCrypto.wrapDek(dek, kek: kek, nonce: bytes("404142434445464748494a4b"))
        XCTAssertEqual(wrapped.count, 60)
        XCTAssertEqual(hex(wrapped),
            "404142434445464748494a4be96ceda584d0202044c899bce1590bc8b7132c9d0d" +
            "acb2d3884c28f7a67c267162cffd11b4a5b7df5722a0585a7296b2")
        XCTAssertEqual(SyncCrypto.unwrapDek(wrapped, kek: kek).map(hex),
            "202122232425262728292a2b2c2d2e2f303132333435363738393a3b3c3d3e3f")
        let wrongKek = SyncCrypto.deriveKek(entropy: Data(count: 16), salt: salt)
        XCTAssertNil(SyncCrypto.unwrapDek(wrapped, kek: wrongKek))
    }

    func testBlindKeysMatchOracleVectors() {
        let dek = bytes("202122232425262728292a2b2c2d2e2f303132333435363738393a3b3c3d3e3f")
        XCTAssertEqual(SyncTableKeys.naturalKeys.count, 42)

        let nat = SyncCrypto.canonicalNaturalKey(
            columns: SyncTableKeys.naturalKeys["hr_sample"]!,
            row: ["device_id": "AA:BB:CC:DD:EE:FF-mova", "ts": Int64(1_700_000_000),
                  "bpm": Int64(62), "synced": Int64(0)])
        XCTAssertEqual(nat, "device_id=AA:BB:CC:DD:EE:FF-mova|ts=1700000000")
        XCTAssertEqual(hex(SyncCrypto.blindKey(table: "hr_sample", canonicalKey: nat!, dek: dek)),
            "080ae7b81b59695ae2e8e3fabe4f2dad")

        let wkNat = SyncCrypto.canonicalNaturalKey(
            columns: SyncTableKeys.naturalKeys["workout"]!,
            row: ["device_id": "dev-1", "start_ts": Int64(1_700_000_000),
                  "sport": "running", "end_ts": Int64(1_700_003_600)])
        XCTAssertEqual(wkNat, "device_id=dev-1|start_ts=1700000000|sport=running")
        XCTAssertEqual(hex(SyncCrypto.blindKey(table: "workout", canonicalKey: wkNat!, dek: dek)),
            "4dc4f18441c7031575c90bd54ae314fd")
        XCTAssertNil(SyncCrypto.canonicalNaturalKey(
            columns: SyncTableKeys.naturalKeys["workout"]!, row: ["device_id": "d"]))
    }

    func testCanonicalJsonMatchesOracleVector() {
        let mixed: [String: Any?] = [
            "z_col": Int64(42),
            "a_col": "hello \"world\" \\o/ \u{0001}",
            "d_int": 7.0,
            "d_frac": 0.3,
            "d_neg": -12.25,
            "flag": true,
            "nothing": nil,
            "blob": Data([0xde, 0xad, 0xbe, 0xef]),
            "neg": Int64(-5),
        ]
        XCTAssertEqual(
            String(decoding: SyncCrypto.canonicalJson(mixed), as: UTF8.self),
            "{\"a_col\":\"hello \\\"world\\\" \\\\o/ \\u0001\"," +
            "\"blob\":\"3q2+7w==\",\"d_frac\":\"~d:3fd3333333333333\"," +
            "\"d_int\":7,\"d_neg\":\"~d:c028800000000000\",\"flag\":true," +
            "\"neg\":-5,\"nothing\":null,\"z_col\":42}")
    }

    func testRowRoundTripMatchesOracleVector() throws {
        let salt = bytes("101112131415161718191a1b1c1d1e1f")
        let kek = SyncCrypto.deriveKek(entropy: bytes("000102030405060708090a0b0c0d0e0f"), salt: salt)
        let dek = bytes("202122232425262728292a2b2c2d2e2f303132333435363738393a3b3c3d3e3f")
        let row: [String: Any?] = [
            "device_id": "dev-1", "day": "2024-06-01",
            "recovery": Int64(87), "weight_kg": 72.5, "note": "felt ünwell",
        ]
        let ct = try SyncCrypto.encryptRow(table: "daily_metric", row: row, dek: dek,
                                           nonce: bytes("404142434445464748494a4b"))
        XCTAssertEqual(hex(ct),
            "404142434445464748494a4bb976d9e02954ff296002621ca87a675f23bfbfafd" +
            "724c2a8079df15f098eed38e8777a681bed830a6ff952f0f8f289cdb8fd85449d" +
            "296c930981a50c048976635083c7fe70514520d024660812f5030e6f2c57b1ded" +
            "4daa9634f42aa14685145e22225a20ccbafafd3aecc672338e4ebaab608bdaa88" +
            "8a999c2b80aa4606")
        let dec = SyncCrypto.decryptRow(table: "daily_metric", blob: ct, dek: dek)!
        XCTAssertEqual(dec["recovery"] as? Int64, 87)
        XCTAssertEqual(dec["weight_kg"] as? Double, 72.5)
        XCTAssertEqual(dec["note"] as? String, "felt ünwell")
        XCTAssertNil(SyncCrypto.decryptRow(table: "journal", blob: ct, dek: dek))
        let wrongKek = SyncCrypto.deriveKek(entropy: Data(count: 16), salt: salt)
        XCTAssertNil(SyncCrypto.decryptRow(table: "daily_metric", blob: ct, dek: wrongKek))
    }
}
