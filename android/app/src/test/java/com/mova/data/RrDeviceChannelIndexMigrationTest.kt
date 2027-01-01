package com.mova.data

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Guards the v48 -> v49 Room migration (spec 036 FR-13, the Android twin of GRDB
 * `v56-rr-device-channel`): `hasWhoop5RrSource`'s probe `WHERE deviceId = ? AND srcChannel
 * IN (5,6,7)` had no usable index — `rrInterval_source_suspect` leads with `srcChannel`
 * (no `deviceId`), so the EXISTS scanned every tagged beat of EVERY strap until a match,
 * and a device with zero tagged rows paid the whole slice. The new index's `deviceId`
 * prefix bounds the probe to the owner's own rows and also serves the flag-filtered
 * scorable reads. The index is declared on the entity — Room's onUpgrade validator
 * rejects any migrated index absent from the declared schema — so the migration must
 * emit byte-for-byte the same CREATE INDEX Room generated. `rrInterval_source_suspect`
 * stays: the fingerprint's global per-channel COUNTs use its `srcChannel` prefix.
 */
class RrDeviceChannelIndexMigrationTest {

    @Test
    fun migration_indexMatchesEntityDeclaration() {
        val up = WhoopDatabase.RR_DEVICE_CHANNEL_INDEX_SQL.uppercase()
        assertTrue(up.contains("`IDX_RRINTERVAL_DEVICECHANNEL`"))
        assertTrue(up.contains("ON `RRINTERVAL`"))
        assertTrue("index must cover (deviceId, srcChannel, tsSuspect) — got: $up",
            up.contains("(`DEVICEID`, `SRCCHANNEL`, `TSSUSPECT`)"))
    }

    @Test
    fun migration_isAdditive_onlyCreateIndex() {
        val up = WhoopDatabase.RR_DEVICE_CHANNEL_INDEX_SQL.uppercase()
        assertTrue(up.startsWith("CREATE INDEX IF NOT EXISTS"))
        assertTrue(!up.contains("DROP") && !up.contains("ALTER") && !up.contains("DELETE"))
    }

    @Test
    fun migration_registeredInChain() {
        assertEquals(48, WhoopDatabase.MIGRATION_48_49.startVersion)
        assertEquals(49, WhoopDatabase.MIGRATION_48_49.endVersion)
        assertTrue(WhoopDatabase.ALL_MIGRATIONS.contains(WhoopDatabase.MIGRATION_48_49))
    }
}
