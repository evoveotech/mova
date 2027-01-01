package com.mova.sync

import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * Spec-010 parity oracle: the EXPECTED literal below is verbatim stdout of
 * `Tools/E2eCryptoOracle/main.swift` compiled against the Swift twins
 * (`Strand/Sync/SyncCrypto.swift` + `Strand/Sync/SyncTableKeys.swift`):
 *
 *     swiftc -O Strand/Sync/SyncCrypto.swift Strand/Sync/SyncTableKeys.swift \
 *         Tools/E2eCryptoOracle/main.swift -o /tmp/e2e-oracle && /tmp/e2e-oracle
 *
 * Regenerate the literal, never edit it to make this pass. The mirror test
 * guarding the other direction is `StrandTests/SyncCryptoTests`.
 */
class SyncCryptoOracleTest {

    @Test
    fun `crypto construction matches the Swift oracle byte-identically`() {
        val lines = mutableListOf<String>()

        fun hex(b: ByteArray) = b.joinToString("") { "%02x".format(it) }
        fun bytes(s: String): ByteArray =
            ByteArray(s.length / 2) { s.substring(it * 2, it * 2 + 2).toInt(16).toByte() }

        // wordlist sanity
        lines += "wordlist:count=${SyncCrypto.WORDLIST.size}"
        lines += "wordlist:first=${SyncCrypto.WORDLIST[0]}"
        lines += "wordlist:last=${SyncCrypto.WORDLIST[255]}"
        lines += "wordlist:w1=${SyncCrypto.WORDLIST[1]}"
        lines += "wordlist:w255=${SyncCrypto.WORDLIST[254]}"

        // phrase <-> entropy
        val entropy = bytes("000102030405060708090a0b0c0d0e0f")
        val phrase = SyncCrypto.phraseFromEntropy(entropy)
        lines += "phrase:count=${phrase.size}"
        lines += "phrase:joined=${phrase.joinToString(" ")}"
        val roundTrip = SyncCrypto.entropyFromPhrase(phrase)
        lines += "phrase:roundtrip=${roundTrip?.let { hex(it) } ?: "nil"}"
        lines += "phrase:badword=" + (if (SyncCrypto.entropyFromPhrase(
                listOf("notaword") + phrase.drop(1)) == null) "nil" else "accepted")
        lines += "phrase:short=" + (if (SyncCrypto.entropyFromPhrase(
                phrase.dropLast(1)) == null) "nil" else "accepted")
        lines += "phrase:case=" + (SyncCrypto.entropyFromPhrase(
            phrase.map { it.uppercase() })?.let { hex(it) } ?: "nil")

        // KEK derivation
        val salt = bytes("101112131415161718191a1b1c1d1e1f")
        val kek = SyncCrypto.deriveKek(entropy, salt)
        lines += "kek:${hex(kek)}"
        val kek2 = SyncCrypto.deriveKek(bytes("ffeeddccbbaa99887766554433221100"), salt)
        lines += "kek2:${hex(kek2)}"

        // wrap / unwrap with fixed nonce
        val dek = bytes("202122232425262728292a2b2c2d2e2f303132333435363738393a3b3c3d3e3f")
        val nonce = bytes("404142434445464748494a4b")
        val wrapped = SyncCrypto.wrapDek(dek, kek, nonce)
        lines += "wrap:len=${wrapped.size}"
        lines += "wrap:${hex(wrapped)}"
        lines += "unwrap:ok=${SyncCrypto.unwrapDek(wrapped, kek)?.let { hex(it) } ?: "nil"}"
        val wrongKek = SyncCrypto.deriveKek(bytes("00000000000000000000000000000000"), salt)
        lines += "unwrap:wrongkey=" + (if (SyncCrypto.unwrapDek(wrapped, wrongKek) == null) "nil" else "opened")

        // canonical natural keys + blind keys
        lines += "tables:count=${SyncTableKeys.NATURAL_KEYS.size}"
        lines += "tables:names=${SyncTableKeys.NATURAL_KEYS.keys.sorted().joinToString(",")}"

        val row = mapOf<String, Any?>(
            "device_id" to "AA:BB:CC:DD:EE:FF-mova",
            "ts" to 1_700_000_000L,
            "bpm" to 62L,
            "synced" to 0L,
        )
        val natKey = SyncCrypto.canonicalNaturalKey(SyncTableKeys.NATURAL_KEYS["hr_sample"]!!, row)!!
        lines += "natkey:$natKey"
        lines += "blind:${hex(SyncCrypto.blindKey("hr_sample", natKey, dek))}"

        val wkRow = mapOf<String, Any?>(
            "device_id" to "dev-1",
            "start_ts" to 1_700_000_000L,
            "sport" to "running",
            "end_ts" to 1_700_003_600L,
        )
        val wkNat = SyncCrypto.canonicalNaturalKey(SyncTableKeys.NATURAL_KEYS["workout"]!!, wkRow)!!
        lines += "natkey2:$wkNat"
        lines += "blind2:${hex(SyncCrypto.blindKey("workout", wkNat, dek))}"
        lines += "natkey:missing=" + (if (SyncCrypto.canonicalNaturalKey(
                SyncTableKeys.NATURAL_KEYS["workout"]!!, mapOf("device_id" to "d")) == null) "nil" else "present")

        // canonical JSON
        val mixed = mapOf<String, Any?>(
            "z_col" to 42L,
            "a_col" to "hello \"world\" \\o/ \u0001",
            "d_int" to 7.0,
            "d_frac" to 0.3,
            "d_neg" to -12.25,
            "flag" to true,
            "nothing" to null,
            "blob" to byteArrayOf(0xde.toByte(), 0xad.toByte(), 0xbe.toByte(), 0xef.toByte()),
            "neg" to -5L,
        )
        lines += "cjson:" + String(SyncCrypto.canonicalJson(mixed), Charsets.UTF_8)

        // row encrypt/decrypt with fixed nonce
        val encRow = mapOf<String, Any?>(
            "device_id" to "dev-1",
            "day" to "2024-06-01",
            "recovery" to 87L,
            "weight_kg" to 72.5,
            "note" to "felt ünwell",
        )
        val ct = SyncCrypto.encryptRow("daily_metric", encRow, dek, nonce)
        lines += "enc:${hex(ct)}"
        val dec = SyncCrypto.decryptRow("daily_metric", ct, dek)!!
        lines += "dec:recovery=${dec["recovery"] ?: "nil"}"
        lines += "dec:weight=${dec["weight_kg"] ?: "nil"}"
        lines += "dec:note=${dec["note"] ?: "nil"}"
        lines += "dec:wrongtable=" + (if (SyncCrypto.decryptRow("journal", ct, dek) == null) "nil" else "opened")
        lines += "dec:wrongkey=" + (if (SyncCrypto.decryptRow("daily_metric", ct, wrongKek) == null) "nil" else "opened")

        assertEquals(EXPECTED, lines.joinToString("\n"))
    }

    private companion object {
        const val EXPECTED = """wordlist:count=256
wordlist:first=amber
wordlist:last=aspen
wordlist:w1=apple
wordlist:w255=anvil
phrase:count=16
phrase:joined=amber apple arch arena arrow atlas autumn badge bamboo banner beacon berry birch bloom bonus breeze
phrase:roundtrip=000102030405060708090a0b0c0d0e0f
phrase:badword=nil
phrase:short=nil
phrase:case=000102030405060708090a0b0c0d0e0f
kek:360ffa278005a827f5e35336c5e06cafa997f3bc9b00122d47b5c0dc3979d608
kek2:154ed792b0a07d7ce67535f52e832356a66b223bf63522b1710a0c66943503b0
wrap:len=60
wrap:404142434445464748494a4be96ceda584d0202044c899bce1590bc8b7132c9d0dacb2d3884c28f7a67c267162cffd11b4a5b7df5722a0585a7296b2
unwrap:ok=202122232425262728292a2b2c2d2e2f303132333435363738393a3b3c3d3e3f
unwrap:wrongkey=nil
tables:count=44
tables:names=apple_daily,apple_step_hour,battery,body_weight_entry,coach_message,cursors,daily_metric,day_ownership,device,dismissed_sleep,dismissed_workout,ecg_waveform_sample,event,fasting_window,food_entry,gravity_sample,hr_sample,journal,lab_marker,lift_exercise,lift_program,lift_program_item,lift_session,lift_set,live_session,medication,medication_dose,metric_series,oura_raw,paired_device,ppg_hr_sample,ppg_waveform_sample,raw_batch,raw_imu_sample,resp_sample,rr_interval,score_input_provenance,skin_temp_sample,sleep_session,sleep_state_sample,spo2_sample,step_sample,v18_aux_sample,workout
natkey:device_id=AA:BB:CC:DD:EE:FF-mova|ts=1700000000
blind:080ae7b81b59695ae2e8e3fabe4f2dad
natkey2:device_id=dev-1|start_ts=1700000000|sport=running
blind2:4dc4f18441c7031575c90bd54ae314fd
natkey:missing=nil
cjson:{"a_col":"hello \"world\" \\o/ \u0001","blob":"3q2+7w==","d_frac":"~d:3fd3333333333333","d_int":7,"d_neg":"~d:c028800000000000","flag":true,"neg":-5,"nothing":null,"z_col":42}
enc:404142434445464748494a4bb976d9e02954ff296002621ca87a675f23bfbfafd724c2a8079df15f098eed38e8777a681bed830a6ff952f0f8f289cdb8fd85449d296c930981a50c048976635083c7fe70514520d024660812f5030e6f2c57b1ded4daa9634f42aa14685145e22225a20ccbafafd3aecc672338e4ebaab608bdaa888a999c2b80aa4606
dec:recovery=87
dec:weight=72.5
dec:note=felt ünwell
dec:wrongtable=nil
dec:wrongkey=nil"""
    }
}
