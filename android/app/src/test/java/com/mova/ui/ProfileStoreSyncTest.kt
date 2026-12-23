package com.mova.ui

import android.content.SharedPreferences
import com.mova.sync.ProfileDocument
import com.mova.sync.ProfileFields
import com.mova.sync.ProfileMerge
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The unified-profile half of [ProfileStore] (docs/proposals/unified-profile-sync.md):
 * per-field edit timestamps under `profile.fieldTimestamps`, the export document for
 * `PUT /api/v1/profile`, and the merge-apply path that writes winners under the
 * `isApplyingRemote` guard so they never re-stamp.
 *
 * No Robolectric — the real [ProfileStore] runs over an in-memory [FakeSharedPreferences]
 * (same fake as [ProfileStoreAgeMigrationTest]).
 */
class ProfileStoreSyncTest {

    @Test
    fun `day cycle follows the account without promoting an unchosen device default`() {
        val phone = ProfileStore(FakeSharedPreferences(), FakeSharedPreferences())
        phone.setDayCycleMode(com.mova.analytics.DayCycleMode.MIDNIGHT)
        val device = FakeSharedPreferences()
        val receiver = ProfileStore(FakeSharedPreferences(), device)
        assertNull(receiver.exportProfileDocument().fields.dayCycleMode)
        val wire = ProfileDocument.parse(phone.exportProfileDocument().toJson())
        receiver.applyMergedProfileDocument(ProfileMerge.merge(receiver.exportProfileDocument(), wire))
        assertEquals("midnight", device.getString(MovaPrefs.KEY_DAY_CYCLE_MODE, null))
        assertEquals(wire.fieldTimestamps["dayCycleMode"], receiver.fieldTimestamps["dayCycleMode"])
    }

    @Test
    fun `edits stamp the per-field merge clock`() {
        val store = ProfileStore(FakeSharedPreferences())
        val before = System.currentTimeMillis()
        store.weightKg = 72.0
        store.sex = "female"
        val stamps = store.fieldTimestamps
        assertTrue(stamps[ProfileFields.KEY_WEIGHT_KG]!! >= before)
        assertTrue(stamps[ProfileFields.KEY_SEX]!! >= before)
        // Untouched fields carry no stamp.
        assertNull(stamps[ProfileFields.KEY_HEIGHT_CM])
    }

    @Test
    fun `export emits all eight fields and serializes dob as ISO`() {
        val store = ProfileStore(FakeSharedPreferences())
        // An untouched profile still exports the full default document — every
        // install has a full profile; a never-edited field simply carries no
        // timestamp, so any remote edit still beats the default (Swift parity).
        val fresh = store.exportProfileDocument()
        assertEquals(75.0, fresh.fields.weightKg!!, 0.0)
        assertEquals("male", fresh.fields.sex)
        assertEquals(178.0, fresh.fields.heightCm!!, 0.0)
        assertEquals(0.0, fresh.fields.waistCm!!, 0.0)
        assertEquals(0, fresh.fields.hrMaxOverride)
        assertEquals(emptyList<Int>(), fresh.fields.hrZoneThresholds)
        assertEquals(0.0, fresh.fields.stepsManualCoefficient!!, 0.0)
        assertTrue(fresh.fields.dateOfBirth!!.matches(Regex("\\d{4}-\\d{2}-\\d{2}")))
        assertTrue(fresh.fieldTimestamps.isEmpty())
        assertEquals(0L, fresh.updatedAt)

        store.weightKg = 70.0
        store.dateOfBirthMillis = ProfileStore.dobForAge(34)
        val doc = store.exportProfileDocument()
        assertEquals(70.0, doc.fields.weightKg!!, 0.0)
        // ISO `YYYY-MM-DD`, no timezone — the §3.2 wire shape.
        val dob = doc.fields.dateOfBirth!!
        assertTrue(dob.matches(Regex("\\d{4}-\\d{2}-\\d{2}")))
        assertEquals(store.dateOfBirthMillis, ProfileStore.isoDayToMillis(dob))
        // updatedAt = max field timestamp.
        assertEquals(doc.fieldTimestamps.values.maxOrNull() ?: 0L, doc.updatedAt)
    }

    @Test
    fun `merge-applied writes do not restamp`() {
        val store = ProfileStore(FakeSharedPreferences())
        store.weightKg = 70.0                          // local edit → stamped
        store.fieldTimestamps = mapOf(ProfileFields.KEY_WEIGHT_KG to 100L)

        // Remote wins weightKg@200 and fills heightCm.
        val remote = ProfileDocument(
            fields = ProfileFields(weightKg = 80.0, heightCm = 181.0),
            fieldTimestamps = mapOf(
                ProfileFields.KEY_WEIGHT_KG to 200L,
                ProfileFields.KEY_HEIGHT_CM to 150L,
            ),
            updatedAt = 200L,
        )
        val merged = ProfileMerge.merge(store.exportProfileDocument(), remote)
        store.applyMergedProfileDocument(merged)

        assertEquals(80.0, store.weightKg, 0.0)
        assertEquals(181.0, store.heightCm, 0.0)
        // The stored stamps are the MERGED ones — the winner's ts, not "now".
        assertEquals(200L, store.fieldTimestamps[ProfileFields.KEY_WEIGHT_KG])
        assertEquals(150L, store.fieldTimestamps[ProfileFields.KEY_HEIGHT_CM])
    }

    @Test
    fun `backup restore does not stamp fields so remote sync stays authoritative`() {
        val store = ProfileStore(FakeSharedPreferences())
        store.applyBackup(
            mapOf(
                "profile.age" to 40,
                "profile.sex" to "female",
                "profile.weightKg" to 80.0,
                "profile.heightCm" to 170.0,
            ),
        )
        // Values land…
        assertEquals(80.0, store.weightKg, 0.0)
        assertEquals("female", store.sex)
        // …but carry no field timestamps. The Swift twin writes raw defaults on
        // restore (no stamp), so any stamped remote value must still win the next
        // merge — a stale .movabak must never clobber newer synced data.
        assertTrue(store.fieldTimestamps.isEmpty())
    }

    @Test
    fun `a remote stamp without a value does not clear the local field`() {
        val store = ProfileStore(FakeSharedPreferences())
        store.hrZoneThresholds = listOf(100, 120, 140, 160, 170)
        store.fieldTimestamps = mapOf(ProfileFields.KEY_HR_ZONE_THRESHOLDS to 100L)

        // An absent value contributes effective ts 0 — the bare 500 stamp is
        // inert: local zones win the merge and survive the apply.
        val remote = ProfileDocument(
            fields = ProfileFields(),
            fieldTimestamps = mapOf(ProfileFields.KEY_HR_ZONE_THRESHOLDS to 500L),
            updatedAt = 500L,
        )
        store.applyMergedProfileDocument(ProfileMerge.merge(store.exportProfileDocument(), remote))
        assertEquals(listOf(100, 120, 140, 160, 170), store.hrZoneThresholds)
        assertTrue(store.hasCustomHrZones)
    }

    @Test
    fun `winning empty array clears local zones`() {
        val store = ProfileStore(FakeSharedPreferences())
        store.hrZoneThresholds = listOf(100, 120, 140, 160, 170)
        store.fieldTimestamps = mapOf(ProfileFields.KEY_HR_ZONE_THRESHOLDS to 100L)

        // The other device disabled custom zones — the exported EMPTY array is a
        // real value and its newer stamp wins; apply removes the pref.
        val remote = ProfileDocument(
            fields = ProfileFields(hrZoneThresholds = emptyList()),
            fieldTimestamps = mapOf(ProfileFields.KEY_HR_ZONE_THRESHOLDS to 500L),
            updatedAt = 500L,
        )
        store.applyMergedProfileDocument(ProfileMerge.merge(store.exportProfileDocument(), remote))
        assertNull(store.hrZoneThresholds)
        assertFalse(store.hasCustomHrZones)
        assertEquals(500L, store.fieldTimestamps[ProfileFields.KEY_HR_ZONE_THRESHOLDS])
    }

    @Test
    fun `winning malformed zones are dropped so local zones survive`() {
        val store = ProfileStore(FakeSharedPreferences())
        store.hrZoneThresholds = listOf(100, 120, 140, 160, 170)
        store.fieldTimestamps = mapOf(ProfileFields.KEY_HR_ZONE_THRESHOLDS to 100L)

        // A corrupt/buggy writer's malformed array wins the merge on timestamp —
        // apply must drop it, not persist it (Swift `apply` gate parity: write
        // only valid-or-empty). Local zones survive untouched.
        val remote = ProfileDocument(
            fields = ProfileFields(hrZoneThresholds = listOf(3, 1)),
            fieldTimestamps = mapOf(ProfileFields.KEY_HR_ZONE_THRESHOLDS to 500L),
            updatedAt = 500L,
        )
        store.applyMergedProfileDocument(ProfileMerge.merge(store.exportProfileDocument(), remote))
        assertEquals(listOf(100, 120, 140, 160, 170), store.hrZoneThresholds)
        assertTrue(store.hasCustomHrZones)
    }

    @Test
    fun `export apply round-trip preserves all synced fields`() {
        val a = ProfileStore(FakeSharedPreferences())
        a.setAge(40)
        a.sex = "female"
        a.weightKg = 66.5
        a.heightCm = 168.0
        a.waistCm = 80.0
        a.hrMaxOverride = 190
        a.hrZoneThresholds = listOf(100, 120, 140, 160, 170)
        a.stepsManualCoefficient = 0.25

        val doc = a.exportProfileDocument()
        val b = ProfileStore(FakeSharedPreferences())
        b.applyMergedProfileDocument(doc)

        assertEquals(40, b.age)
        assertEquals("female", b.sex)
        assertEquals(66.5, b.weightKg, 0.0)
        assertEquals(168.0, b.heightCm, 0.0)
        assertEquals(80.0, b.waistCm, 0.0)
        assertEquals(190, b.hrMaxOverride)
        assertEquals(listOf(100, 120, 140, 160, 170), b.hrZoneThresholds)
        assertEquals(0.25, b.stepsManualCoefficient, 0.0)
    }

    // In-memory SharedPreferences reproducing the read/write contract ProfileStore relies on.
    private class FakeSharedPreferences : SharedPreferences {
        private val map = HashMap<String, Any?>()
        override fun getInt(key: String, defValue: Int): Int = map[key] as? Int ?: defValue
        override fun getLong(key: String, defValue: Long): Long = map[key] as? Long ?: defValue
        override fun getFloat(key: String, defValue: Float): Float = map[key] as? Float ?: defValue
        override fun getBoolean(key: String, defValue: Boolean): Boolean = map[key] as? Boolean ?: defValue
        override fun getString(key: String, defValue: String?): String? = map[key] as? String ?: defValue
        @Suppress("UNCHECKED_CAST")
        override fun getStringSet(key: String, defValues: MutableSet<String>?): MutableSet<String>? =
            map[key] as? MutableSet<String> ?: defValues
        override fun getAll(): MutableMap<String, *> = HashMap(map)
        override fun contains(key: String): Boolean = map.containsKey(key)
        override fun registerOnSharedPreferenceChangeListener(l: SharedPreferences.OnSharedPreferenceChangeListener?) {}
        override fun unregisterOnSharedPreferenceChangeListener(l: SharedPreferences.OnSharedPreferenceChangeListener?) {}
        override fun edit(): SharedPreferences.Editor = FakeEditor()

        private inner class FakeEditor : SharedPreferences.Editor {
            private val pending = HashMap<String, Any?>()
            private val removed = HashSet<String>()
            override fun putString(key: String, value: String?): SharedPreferences.Editor { pending[key] = value; return this }
            override fun putStringSet(key: String, values: MutableSet<String>?): SharedPreferences.Editor { pending[key] = values; return this }
            override fun putInt(key: String, value: Int): SharedPreferences.Editor { pending[key] = value; return this }
            override fun putLong(key: String, value: Long): SharedPreferences.Editor { pending[key] = value; return this }
            override fun putFloat(key: String, value: Float): SharedPreferences.Editor { pending[key] = value; return this }
            override fun putBoolean(key: String, value: Boolean): SharedPreferences.Editor { pending[key] = value; return this }
            override fun remove(key: String): SharedPreferences.Editor { removed.add(key); return this }
            override fun clear(): SharedPreferences.Editor { map.clear(); return this }
            override fun commit(): Boolean { flush(); return true }
            override fun apply() { flush() }
            private fun flush() {
                for (k in removed) map.remove(k)
                map.putAll(pending)
                pending.clear(); removed.clear()
            }
        }
    }
}
