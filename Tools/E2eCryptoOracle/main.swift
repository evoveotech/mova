import Foundation

// E2eCryptoOracle — the spec-010 parity oracle generator.
//
// Prints the canonical vectors for the `SyncCrypto` + `SyncTableKeys` pure
// twins over a fixed input spread. The stdout is pasted verbatim as the
// expected literal in
// `android/app/src/test/java/com/mova/sync/SyncCryptoOracleTest.kt` and
// `StrandTests/SyncCryptoTests.swift` — regenerate with:
//     swiftc -O Strand/Sync/SyncCrypto.swift Strand/Sync/SyncTableKeys.swift \
//         Tools/E2eCryptoOracle/main.swift -o /tmp/e2e-oracle && /tmp/e2e-oracle
// Never edit the test literals to make them pass.
//
// The file under test is the app-target twin — NOT copied into this tool; the
// compile line above pulls it in directly so the oracle can never drift from
// what ships.

func hex(_ d: Data) -> String { d.map { String(format: "%02x", $0) }.joined() }
func bytes(_ s: String) -> Data {
    var d = Data()
    var i = s.startIndex
    while i < s.endIndex {
        let b = UInt8(s[i...s.index(after: i)], radix: 16)!
        d.append(b)
        i = s.index(i, offsetBy: 2)
    }
    return d
}

// MARK: - wordlist sanity (first/last + count pin the whole literal)

print("wordlist:count=\(SyncCrypto.wordlist.count)")
print("wordlist:first=\(SyncCrypto.wordlist[0])")
print("wordlist:last=\(SyncCrypto.wordlist[255])")
print("wordlist:w1=\(SyncCrypto.wordlist[1])")
print("wordlist:w255=\(SyncCrypto.wordlist[254])")

// MARK: - phrase <-> entropy

let entropy = bytes("000102030405060708090a0b0c0d0e0f")
let phrase = SyncCrypto.phrase(fromEntropy: entropy)
print("phrase:count=\(phrase.count)")
print("phrase:joined=\(phrase.joined(separator: " "))")
let roundTrip = SyncCrypto.entropy(fromPhrase: phrase)
print("phrase:roundtrip=\(roundTrip.map { hex($0) } ?? "nil")")
print("phrase:badword=\(SyncCrypto.entropy(fromPhrase: ["notaword"] + Array(phrase.dropFirst())) == nil ? "nil" : "accepted")")
print("phrase:short=\(SyncCrypto.entropy(fromPhrase: Array(phrase.dropLast())) == nil ? "nil" : "accepted")")
print("phrase:case=\(SyncCrypto.entropy(fromPhrase: phrase.map { $0.uppercased() }).map { hex($0) } ?? "nil")")

// MARK: - KEK derivation

let salt = bytes("101112131415161718191a1b1c1d1e1f")
let kek = SyncCrypto.deriveKek(entropy: entropy, salt: salt)
print("kek:\(hex(kek))")
let kek2 = SyncCrypto.deriveKek(entropy: bytes("ffeeddccbbaa99887766554433221100"), salt: salt)
print("kek2:\(hex(kek2))")

// MARK: - wrap / unwrap with fixed nonce

let dek = bytes("202122232425262728292a2b2c2d2e2f303132333435363738393a3b3c3d3e3f")
let nonce = bytes("404142434445464748494a4b")
let wrapped = try! SyncCrypto.wrapDek(dek, kek: kek, nonce: nonce)
print("wrap:len=\(wrapped.count)")
print("wrap:\(hex(wrapped))")
print("unwrap:ok=\(SyncCrypto.unwrapDek(wrapped, kek: kek).map { hex($0) } ?? "nil")")
let wrongKek = SyncCrypto.deriveKek(entropy: bytes("00000000000000000000000000000000"), salt: salt)
print("unwrap:wrongkey=\(SyncCrypto.unwrapDek(wrapped, kek: wrongKek) == nil ? "nil" : "opened")")

// MARK: - canonical natural keys + blind keys

print("tables:count=\(SyncTableKeys.naturalKeys.count)")
print("tables:names=\(SyncTableKeys.naturalKeys.keys.sorted().joined(separator: ","))")

let row: [String: Any?] = [
    "device_id": "AA:BB:CC:DD:EE:FF-mova",
    "ts": Int64(1_700_000_000),
    "bpm": Int64(62),
    "synced": Int64(0),
]
let natKey = SyncCrypto.canonicalNaturalKey(columns: SyncTableKeys.naturalKeys["hr_sample"]!, row: row)!
print("natkey:\(natKey)")
print("blind:\(hex(SyncCrypto.blindKey(table: "hr_sample", canonicalKey: natKey, dek: dek)))")

let wkRow: [String: Any?] = [
    "device_id": "dev-1",
    "start_ts": Int64(1_700_000_000),
    "sport": "running",
    "end_ts": Int64(1_700_003_600),
]
let wkNat = SyncCrypto.canonicalNaturalKey(columns: SyncTableKeys.naturalKeys["workout"]!, row: wkRow)!
print("natkey2:\(wkNat)")
print("blind2:\(hex(SyncCrypto.blindKey(table: "workout", canonicalKey: wkNat, dek: dek)))")
print("natkey:missing=\(SyncCrypto.canonicalNaturalKey(columns: SyncTableKeys.naturalKeys["workout"]!, row: ["device_id": "d"]) == nil ? "nil" : "present")")

// MARK: - canonical JSON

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
print("cjson:\(String(decoding: SyncCrypto.canonicalJson(mixed), as: UTF8.self))")

// MARK: - row encrypt/decrypt with fixed nonce

let encRow: [String: Any?] = [
    "device_id": "dev-1",
    "day": "2024-06-01",
    "recovery": Int64(87),
    "weight_kg": 72.5,
    "note": "felt ünwell",
]
let ct = try! SyncCrypto.encryptRow(table: "daily_metric", row: encRow, dek: dek, nonce: nonce)
print("enc:\(hex(ct))")
let dec = SyncCrypto.decryptRow(table: "daily_metric", blob: ct, dek: dek)!
print("dec:recovery=\(dec["recovery"]! ?? "nil")")
print("dec:weight=\(dec["weight_kg"]! ?? "nil")")
print("dec:note=\(dec["note"]! ?? "nil")")
print("dec:wrongtable=\(SyncCrypto.decryptRow(table: "journal", blob: ct, dek: dek) == nil ? "nil" : "opened")")
print("dec:wrongkey=\(SyncCrypto.decryptRow(table: "daily_metric", blob: ct, dek: wrongKek) == nil ? "nil" : "opened")")
