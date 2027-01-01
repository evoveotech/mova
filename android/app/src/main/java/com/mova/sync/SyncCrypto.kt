package com.mova.sync

import org.json.JSONObject
import java.security.SecureRandom
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.PBEKeySpec
import javax.crypto.spec.SecretKeySpec

/**
 * Spec 010 — end-to-end encryption for hosted sync (recovery-phrase tier).
 * Byte-identical twin of iOS `SyncCrypto.swift`: identical wordlist, KDF
 * parameters, wire formats, and canonical encodings — pinned by the
 * `Tools/E2eCryptoOracle` vectors asserted on both platforms.
 *
 * Construction (spec 010 §Crypto construction):
 *   phrase (16 words) <-> 16-byte entropy — byte i -> WORDLIST[byte]
 *   KEK  = PBKDF2-HMAC-SHA256(entropy, salt, 210_000) -> 32 bytes
 *   wrapped DEK = nonce || AES-256-GCM(KEK, DEK) || tag  (60 bytes)
 *   row  = nonce || AES-256-GCM(DEK, canonicalJSON(row), AAD=table) || tag
 *   blind key = HMAC-SHA256(DEK, "mova-e2e/v1|" + table + "|" + natkey)[0..15]
 */
object SyncCrypto {

    const val KDF_ITERATIONS = 210_000
    const val ENTROPY_BYTES = 16
    const val DEK_BYTES = 32
    const val NONCE_BYTES = 12
    const val GCM_TAG_BITS = 128
    const val BLIND_KEY_BYTES = 16
    const val BLIND_CONTEXT = "mova-e2e/v1|"
    /** Non-integral doubles encode as "~d:<16 lowercase hex bits>" so the
     *  canonical JSON is byte-identical across platforms (Double.toString /
     *  String(describing:) format exponents differently). */
    const val DOUBLE_TAG = "~d:"

    private val random = SecureRandom()

    /** 256-word list, index = byte value. Identical literal on iOS. */
    val WORDLIST: List<String> = listOf(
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
        "wood", "yellow", "zebra", "zephyr", "zinc", "anchor", "anvil", "aspen"
,
    )

    private val wordIndex: Map<String, Int> =
        WORDLIST.withIndex().associate { it.value to it.index }

    // == Phrase <-> entropy ==

    fun generateEntropy(): ByteArray =
        ByteArray(ENTROPY_BYTES).also { random.nextBytes(it) }

    fun phraseFromEntropy(entropy: ByteArray): List<String> =
        entropy.map { WORDLIST[it.toInt() and 0xff] }

    /** Words must be members of the list; returns null on any unknown word or
     *  wrong count. */
    fun entropyFromPhrase(words: List<String>): ByteArray? {
        if (words.size != ENTROPY_BYTES) return null
        val out = ByteArray(ENTROPY_BYTES)
        for ((i, w) in words.withIndex()) {
            out[i] = (wordIndex[w.lowercase()] ?: return null).toByte()
        }
        return out
    }

    // == Keys ==

    fun generateDek(): ByteArray =
        ByteArray(DEK_BYTES).also { random.nextBytes(it) }

    /** PBKDF2-HMAC-SHA256 over the raw entropy bytes. Implemented directly on
     *  `javax.crypto.Mac` — NOT `PBKDF2WithHmacSHA256`, which masks password
     *  chars to 7 bits (PKCS#5 ASCII convention) and so diverges from
     *  CommonCrypto's raw-byte input on iOS for entropy bytes >= 0x80.
     *  Single 32-byte block: dkLen = hash length, so only block 1 is needed. */
    fun deriveKek(entropy: ByteArray, salt: ByteArray, iterations: Int = KDF_ITERATIONS): ByteArray {
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(SecretKeySpec(entropy, "HmacSHA256"))
        var u = mac.doFinal(salt + byteArrayOf(0, 0, 0, 1))   // U1 = PRF(P, S || INT32_BE(1))
        val t = u.copyOf()
        repeat(iterations - 1) {
            u = mac.doFinal(u)
            for (i in t.indices) t[i] = (t[i].toInt() xor u[i].toInt()).toByte()
        }
        return t
    }

    /** nonce(12) || AES-256-GCM(KEK, dek) || tag(16). `nonce` is injectable
     *  only for the parity oracle's deterministic vectors — production calls
     *  always pass null (random). */
    fun wrapDek(dek: ByteArray, kek: ByteArray, nonce: ByteArray? = null): ByteArray {
        val n = nonce ?: ByteArray(NONCE_BYTES).also { random.nextBytes(it) }
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(kek, "AES"), GCMParameterSpec(GCM_TAG_BITS, n))
        return n + cipher.doFinal(dek)
    }

    /** null on wrong phrase/key (GCM auth failure) — the honest unlock failure. */
    fun unwrapDek(wrapped: ByteArray, kek: ByteArray): ByteArray? {
        if (wrapped.size < NONCE_BYTES + DEK_BYTES + GCM_TAG_BITS / 8) return null
        return runCatching {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, SecretKeySpec(kek, "AES"),
                GCMParameterSpec(GCM_TAG_BITS, wrapped.copyOfRange(0, NONCE_BYTES)))
            cipher.doFinal(wrapped.copyOfRange(NONCE_BYTES, wrapped.size))
        }.getOrNull()
    }

    // == Rows ==

    /** Canonical natural-key string: `col=value` joined by `|` over the given
     *  conflict columns in registry order. All natural-key columns are ints or
     *  strings today; null is a programming error (a row missing part of its
     *  key cannot be deduped). */
    fun canonicalNaturalKey(columns: List<String>, row: Map<String, Any?>): String? {
        val parts = ArrayList<String>(columns.size)
        for (col in columns) {
            val raw = row[col] ?: return null
            val v = scalarLiteral(raw) ?: return null
            parts.add("$col=$v")
        }
        return parts.joinToString("|")
    }

    /** HMAC-SHA256(DEK, context + table + "|" + canonical key), truncated to 16
     *  bytes — deterministic, dedups server-side upserts without revealing the
     *  natural key to a dictionary attack. */
    fun blindKey(table: String, canonicalKey: String, dek: ByteArray): ByteArray {
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(SecretKeySpec(dek, "HmacSHA256"))
        return mac.doFinal((BLIND_CONTEXT + table + "|" + canonicalKey).toByteArray(Charsets.UTF_8))
            .copyOfRange(0, BLIND_KEY_BYTES)
    }

    /** Canonical JSON: keys sorted, compact separators; value rendering rules
     *  keep the bytes identical across platforms —
     *    null -> null, bool -> true/false, ints -> decimal,
     *    integral finite doubles -> decimal int,
     *    other doubles -> "~d:<16 hex IEEE-754 bits>",
     *    ByteArray -> base64 string (same convention as the BYTEA wire format),
     *    strings -> escaped JSON literal (only ", \ and <0x20 escaped). */
    fun canonicalJson(row: Map<String, Any?>): ByteArray {
        val out = StringBuilder("{")
        row.keys.sorted().forEachIndexed { i, key ->
            if (i > 0) out.append(',')
            out.append(jsonString(key)).append(':')
            out.append(canonicalValue(row[key]))
        }
        out.append('}')
        return out.toString().toByteArray(Charsets.UTF_8)
    }

    /** nonce(12) || AES-256-GCM(DEK, canonicalJSON(row), AAD=table) || tag(16).
     *  `nonce` is injectable only for the parity oracle's deterministic
     *  vectors — production calls always pass null (random). */
    fun encryptRow(table: String, row: Map<String, Any?>, dek: ByteArray, nonce: ByteArray? = null): ByteArray {
        val n = nonce ?: ByteArray(NONCE_BYTES).also { random.nextBytes(it) }
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(dek, "AES"), GCMParameterSpec(GCM_TAG_BITS, n))
        cipher.updateAAD(table.toByteArray(Charsets.UTF_8))
        return n + cipher.doFinal(canonicalJson(row))
    }

    /** Reverses [encryptRow]; the "~d:" tag restores Doubles. null on auth
     *  failure (wrong key or tampered row — dropped, never applied). */
    fun decryptRow(table: String, blob: ByteArray, dek: ByteArray): Map<String, Any?>? {
        if (blob.size < NONCE_BYTES + GCM_TAG_BITS / 8) return null
        val plain = runCatching {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, SecretKeySpec(dek, "AES"),
                GCMParameterSpec(GCM_TAG_BITS, blob.copyOfRange(0, NONCE_BYTES)))
            cipher.updateAAD(table.toByteArray(Charsets.UTF_8))
            cipher.doFinal(blob.copyOfRange(NONCE_BYTES, blob.size))
        }.getOrNull() ?: return null
        return runCatching {
            val obj = JSONObject(String(plain, Charsets.UTF_8))
            val map = mutableMapOf<String, Any?>()
            for (key in obj.keys()) {
                map[key] = decodeTagged(if (obj.isNull(key)) null else obj.get(key))
            }
            map as Map<String, Any?>
        }.getOrNull()
    }

    /** "~d:<16 hex>" -> Double.fromBits; all other values pass through
     *  (matching what the plaintext pull path hands `upsertPulledRows`). */
    fun decodeTagged(value: Any?): Any? {
        if (value is String && value.startsWith(DOUBLE_TAG) && value.length == 19) {
            val bits = value.substring(3).toULong(16).toLong()
            return Double.fromBits(bits)
        }
        return value
    }

    private fun scalarLiteral(v: Any): String? = when (v) {
        is Boolean -> if (v) "1" else "0"   // Boolean before number branches
        is ByteArray -> null
        is Double, is Float -> {
            val d = (v as Number).toDouble()
            if (d.isFinite() && d == Math.floor(d) && Math.abs(d) < 9007199254740992.0) {
                d.toLong().toString()
            } else if (d.isFinite()) {
                DOUBLE_TAG + "%016x".format(java.lang.Double.doubleToRawLongBits(d))
            } else null
        }
        is Number -> v.toLong().toString()
        is String -> v
        else -> null
    }

    private fun canonicalValue(v: Any?): String = when (v) {
        null -> "null"
        is Boolean -> if (v) "true" else "false"
        is ByteArray -> jsonString(Base64.getEncoder().encodeToString(v))
        is Double, is Float -> {
            val d = (v as Number).toDouble()
            if (d.isFinite() && d == Math.floor(d) && Math.abs(d) < 9007199254740992.0) {
                d.toLong().toString()
            } else if (d.isFinite()) {
                jsonString(DOUBLE_TAG + "%016x".format(java.lang.Double.doubleToRawLongBits(d)))
            } else "null"
        }
        is Number -> v.toLong().toString()
        is String -> jsonString(v)
        else -> "null"
    }

    private fun jsonString(s: String): String {
        val out = StringBuilder("\"")
        for (c in s) {
            when {
                c == '"' -> out.append("\\\"")
                c == '\\' -> out.append("\\\\")
                c.code < 0x20 -> out.append("\\u%04x".format(c.code))
                else -> out.append(c)
            }
        }
        return out.append('"').toString()
    }
}
