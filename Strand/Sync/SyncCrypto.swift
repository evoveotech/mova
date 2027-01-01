import Foundation
import CryptoKit
import CommonCrypto

/// Spec 010 — end-to-end encryption for hosted sync (recovery-phrase tier).
/// Byte-identical twin of Android `SyncCrypto.kt`: identical wordlist, KDF
/// parameters, wire formats, and canonical encodings — pinned by the
/// `Tools/E2eCryptoOracle` vectors asserted on both platforms.
///
/// Construction (spec 010 §Crypto construction):
///   phrase (16 words) <-> 16-byte entropy — byte i -> WORDLIST[byte]
///   KEK  = PBKDF2-HMAC-SHA256(entropy, salt, 210_000) -> 32 bytes
///   wrapped DEK = nonce || AES-256-GCM(KEK, DEK) || tag  (60 bytes)
///   row  = nonce || AES-256-GCM(DEK, canonicalJSON(row), AAD=table) || tag
///   blind key = HMAC-SHA256(DEK, "mova-e2e/v1|" + table + "|" + natkey)[0..<16]
enum SyncCrypto {

    static let kdfIterations = 210_000
    static let entropyBytes = 16
    static let dekBytes = 32
    static let nonceBytes = 12
    static let gcmTagBytes = 16
    static let blindKeyBytes = 16
    static let blindContext = "mova-e2e/v1|"
    /// Non-integral doubles encode as "~d:<16 lowercase hex bits>" so the
    /// canonical JSON is byte-identical across platforms (Double.toString /
    /// String(describing:) format exponents differently).
    static let doubleTag = "~d:"

    /// 256-word list, index = byte value. Identical literal on Android.
    static let wordlist: [String] = [
        "amber", "apple", "arch", "arena", "arrow", "atlas", "autumn", "badge",
        "bamboo", "banner", "beacon", "berry", "birch", "bloom", "bonus", "breeze",
        "brick", "bridge", "brook", "brush", "butter", "cabin", "cactus", "camera",
        "canoe", "cedar", "chalk", "charm", "cherry", "cider", "circle", "citrus",
        "claw", "cliff", "cloud", "clover", "coast", "cobra", "cocoa", "comet",
        "copper", "coral", "crane", "creek", "crystal", "curtain", "cypress", "dance",
        "dawn", "delta", "denim", "desert", "dolphin", "dome", "donkey", "dove",
        "dragon", "drift", "drum", "eagle", "earth", "echo", "ember", "enamel",
        "engine", "epic", "fabric", "falcon", "fern", "field", "figure", "finch",
        "flame", "flint", "flower", "forest", "fossil", "frame", "frost", "galaxy",
        "garden", "gate", "giant", "ginger", "glacier", "globe", "glove", "granite",
        "grape", "gravel", "grove", "harbor", "harvest", "hazel", "hedge", "heron",
        "hill", "honey", "horizon", "hunter", "indigo", "island", "ivory", "jade",
        "jasmine", "jewel", "jungle", "juniper", "kayak", "kelp", "kernel", "kite",
        "lagoon", "lake", "lantern", "larch", "laurel", "leaf", "lemon", "lilac",
        "lily", "linen", "lion", "lizard", "lotus", "lunar", "magnet", "maple",
        "marble", "meadow", "mercury", "metal", "middle", "mill", "mint", "mirror",
        "mist", "moon", "moss", "mountain", "music", "nectar", "needle", "night",
        "north", "nova", "ocean", "olive", "onyx", "opal", "orange", "orchid",
        "otter", "oyster", "paint", "palm", "panda", "panel", "paper", "park",
        "parrot", "pearl", "pebble", "pepper", "petal", "phoenix", "piano", "pilot",
        "pine", "planet", "plume", "polar", "pond", "poppy", "prism", "purple",
        "quartz", "quill", "rabbit", "radar", "rain", "raven", "reed", "ribbon",
        "ridge", "river", "robin", "rock", "rocket", "rose", "ruby", "saddle",
        "sage", "sail", "salmon", "sand", "sapphire", "satin", "scarlet", "scent",
        "shadow", "shell", "shore", "silk", "silver", "slate", "smoke", "snow",
        "solar", "song", "south", "spark", "spring", "spruce", "star", "stone",
        "storm", "stream", "summer", "sunset", "swift", "table", "talon", "teal",
        "temple", "thunder", "tiger", "timber", "topaz", "torch", "trail", "tulip",
        "turtle", "twilight", "valley", "velvet", "vine", "violet", "viper", "walnut",
        "wasp", "water", "wave", "wheat", "willow", "wind", "winter", "wolf",
        "wood", "yellow", "zebra", "zephyr", "zinc", "anchor", "anvil", "aspen",
    ]

    private static let wordIndex: [String: Int] = {
        var m = [String: Int]()
        for (i, w) in wordlist.enumerated() { m[w] = i }
        return m
    }()

    // == Phrase <-> entropy ==

    static func generateEntropy() -> Data {
        var bytes = [UInt8](repeating: 0, count: entropyBytes)
        _ = SecRandomCopyBytes(kSecRandomDefault, entropyBytes, &bytes)
        return Data(bytes)
    }

    static func phrase(fromEntropy entropy: Data) -> [String] {
        entropy.map { wordlist[Int($0)] }
    }

    /// Words must be lowercase members of the list; returns nil on any
    /// unknown word or wrong count.
    static func entropy(fromPhrase words: [String]) -> Data? {
        guard words.count == entropyBytes else { return nil }
        var bytes = [UInt8]()
        bytes.reserveCapacity(entropyBytes)
        for w in words {
            guard let i = wordIndex[w.lowercased()] else { return nil }
            bytes.append(UInt8(i))
        }
        return Data(bytes)
    }

    // == Keys ==

    static func generateDek() -> Data {
        var bytes = [UInt8](repeating: 0, count: dekBytes)
        _ = SecRandomCopyBytes(kSecRandomDefault, dekBytes, &bytes)
        return Data(bytes)
    }

    /// PBKDF2-HMAC-SHA256 (CommonCrypto) — identical output to Android's
    /// `PBKDF2WithHmacSHA256` SecretKeyFactory for the same inputs.
    static func deriveKek(entropy: Data, salt: Data, iterations: Int = kdfIterations) -> Data {
        var out = [UInt8](repeating: 0, count: dekBytes)
        let entropyBytes = [UInt8](entropy)
        let saltBytes = [UInt8](salt)
        CCKeyDerivationPBKDF(
            CCPBKDFAlgorithm(kCCPBKDF2),
            entropyBytes, entropyBytes.count,
            saltBytes, saltBytes.count,
            CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
            UInt32(iterations),
            &out, out.count)
        return Data(out)
    }

    /// nonce(12) || AES-256-GCM(KEK, dek) || tag(16). `nonce` is injectable
    /// only for the parity oracle's deterministic vectors — production calls
    /// always pass nil (random).
    static func wrapDek(_ dek: Data, kek: Data, nonce: Data? = nil) throws -> Data {
        let sealed = try AES.GCM.seal(dek, using: SymmetricKey(data: kek),
                                      nonce: nonce.map { try! AES.GCM.Nonce(data: $0) })
        return sealed.combined!   // combined = nonce || ciphertext || tag
    }

    /// nil on wrong phrase/key (GCM auth failure) — the honest unlock failure.
    static func unwrapDek(_ wrapped: Data, kek: Data) -> Data? {
        guard let box = try? AES.GCM.SealedBox(combined: wrapped),
              let dek = try? AES.GCM.open(box, using: SymmetricKey(data: kek)) else {
            return nil
        }
        return dek
    }

    // == Rows ==

    /// Canonical natural-key string: `col=value` joined by `|` over the given
    /// conflict columns in registry order. All natural-key columns are ints or
    /// strings today; nil is a programming error (a row missing part of its
    /// key cannot be deduped).
    static func canonicalNaturalKey(columns: [String], row: [String: Any?]) -> String? {
        var parts: [String] = []
        for col in columns {
            guard let raw = row[col] ?? nil, let v = scalarLiteral(raw) else { return nil }
            parts.append(col + "=" + v)
        }
        return parts.joined(separator: "|")
    }

    /// HMAC-SHA256(DEK, context + table + "|" + canonical key), truncated to 16
    /// bytes — deterministic, dedups server-side upserts without revealing the
    /// natural key to a dictionary attack.
    static func blindKey(table: String, canonicalKey: String, dek: Data) -> Data {
        let msg = Data((blindContext + table + "|" + canonicalKey).utf8)
        let mac = HMAC<SHA256>.authenticationCode(for: msg, using: SymmetricKey(data: dek))
        return Data(mac.prefix(blindKeyBytes))
    }

    /// Canonical JSON: keys sorted, compact separators; value rendering rules
    /// keep the bytes identical across platforms —
    ///   nil -> null, bool -> true/false, ints -> decimal,
    ///   integral finite doubles -> decimal int,
    ///   other doubles -> "~d:<16 hex IEEE-754 bits>",
    ///   Data -> base64 string (same convention as the BYTEA wire format),
    ///   strings -> escaped JSON literal (only ", \ and <0x20 escaped).
    static func canonicalJson(_ row: [String: Any?]) -> Data {
        var out = "{"
        for (i, key) in row.keys.sorted().enumerated() {
            if i > 0 { out += "," }
            out += jsonString(key) + ":"
            out += canonicalValue(row[key] ?? nil)
        }
        out += "}"
        return Data(out.utf8)
    }

    /// nonce(12) || AES-256-GCM(DEK, canonicalJSON(row), AAD=table) || tag(16).
    /// `nonce` is injectable only for the parity oracle's deterministic
    /// vectors — production calls always pass nil (random).
    static func encryptRow(table: String, row: [String: Any?], dek: Data, nonce: Data? = nil) throws -> Data {
        let sealed = try AES.GCM.seal(canonicalJson(row),
                                      using: SymmetricKey(data: dek),
                                      nonce: nonce.map { try! AES.GCM.Nonce(data: $0) },
                                      authenticating: Data(table.utf8))
        return sealed.combined!
    }

    /// Reverses `encryptRow`; the "~d:" tag restores Doubles. nil on auth
    /// failure (wrong key or tampered row — dropped, never applied).
    static func decryptRow(table: String, blob: Data, dek: Data) -> [String: Any?]? {
        guard let box = try? AES.GCM.SealedBox(combined: blob),
              let plain = try? AES.GCM.open(box, using: SymmetricKey(data: dek),
                                            authenticating: Data(table.utf8)),
              let obj = try? JSONSerialization.jsonObject(with: plain),
              let map = obj as? [String: Any] else {
            return nil
        }
        return map.mapValues(decodeTagged)
    }

    /// "~d:<16 hex>" -> Double(bitPattern:); all other values pass through
    /// (matching what the plaintext pull path hands `upsertPulledRows`).
    static func decodeTagged(_ value: Any) -> Any {
        if let s = value as? String, s.hasPrefix(doubleTag), s.count == 19,
           let bits = UInt64(s.dropFirst(3), radix: 16) {
            return Double(bitPattern: bits)
        }
        return value
    }

    private static func scalarLiteral(_ v: Any) -> String? {
        switch v {
        case let b as Bool: return b ? "1" : "0"   // Bool before NSNumber bridging
        case let i as Int64: return String(i)
        case let i as Int: return String(i)
        case let d as Double:
            if d.isFinite && d == d.rounded(.towardZero) && abs(d) < 9_007_199_254_740_992 {
                return String(Int64(d))
            }
            return d.isFinite ? doubleTag + String(format: "%016llx", d.bitPattern) : nil
        case let s as String: return s
        default: return nil
        }
    }

    private static func canonicalValue(_ v: Any?) -> String {
        guard let v else { return "null" }
        switch v {
        case let b as Bool: return b ? "true" : "false"
        case let i as Int64: return String(i)
        case let i as Int: return String(i)
        case let d as Double:
            if d.isFinite && d == d.rounded(.towardZero) && abs(d) < 9_007_199_254_740_992 {
                return String(Int64(d))
            }
            guard d.isFinite else { return "null" }
            return jsonString(doubleTag + String(format: "%016llx", d.bitPattern))
        case let s as String: return jsonString(s)
        case let d as Data: return jsonString(d.base64EncodedString())
        default: return "null"
        }
    }

    private static func jsonString(_ s: String) -> String {
        var out = "\""
        for scalar in s.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case let c where c.value < 0x20:
                out += String(format: "\\u%04x", c.value)
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out + "\""
    }
}
