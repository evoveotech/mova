package com.mova.sync

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The §5.1 fixed merge case matrix of docs/proposals/unified-profile-sync.md —
 * identical expectations to the Swift `ProfileMerge` twin (the parity oracle).
 *
 * Each row is `(localValue@localTs, remoteValue@remoteTs) → expectedValue`.
 * `∅` (absent) is expressed as a null field / missing timestamp entry. Per
 * §3.3: `remoteTs > localTs` wins per field; ties and absent timestamps keep
 * local. Merged `fieldTimestamps` carry the winning side's ts; `updatedAt` is
 * the max.
 */
class ProfileMergeTest {

    private fun doc(
        fields: ProfileFields = ProfileFields(),
        ts: Map<String, Long> = emptyMap(),
        updatedAt: Long = 0L,
    ) = ProfileDocument(fields = fields, fieldTimestamps = ts, updatedAt = updatedAt)

    /** A doc carrying only `weightKg` (the matrix's worked-example field). */
    private fun weightDoc(kg: Double?, ts: Long?) = doc(
        fields = ProfileFields(weightKg = kg),
        ts = if (ts == null) emptyMap() else mapOf(ProfileFields.KEY_WEIGHT_KG to ts),
    )

    @Test
    fun `case1 remote newer wins`() {
        val merged = ProfileMerge.merge(weightDoc(70.0, 100), weightDoc(75.0, 200))
        assertEquals(75.0, merged.fields.weightKg!!, 0.0)
        assertEquals(200L, merged.fieldTimestamps[ProfileFields.KEY_WEIGHT_KG])
        assertEquals(200L, merged.updatedAt)
    }

    @Test
    fun `case2 local newer wins`() {
        val merged = ProfileMerge.merge(weightDoc(70.0, 200), weightDoc(75.0, 100))
        assertEquals(70.0, merged.fields.weightKg!!, 0.0)
        assertEquals(200L, merged.fieldTimestamps[ProfileFields.KEY_WEIGHT_KG])
        assertEquals(200L, merged.updatedAt)
    }

    @Test
    fun `case3 tie keeps local`() {
        val merged = ProfileMerge.merge(weightDoc(70.0, 150), weightDoc(75.0, 150))
        assertEquals(70.0, merged.fields.weightKg!!, 0.0)
        assertEquals(150L, merged.fieldTimestamps[ProfileFields.KEY_WEIGHT_KG])
        assertEquals(150L, merged.updatedAt)
    }

    @Test
    fun `case4 both untimestamped keeps local`() {
        val merged = ProfileMerge.merge(weightDoc(70.0, null), weightDoc(75.0, null))
        assertEquals(70.0, merged.fields.weightKg!!, 0.0)
        // The winner's ts is emitted for every present field — including an
        // explicit 0 (Swift emits the key either way; the wire shape matches).
        assertEquals(0L, merged.fieldTimestamps[ProfileFields.KEY_WEIGHT_KG])
        assertEquals(0L, merged.updatedAt)
    }

    @Test
    fun `case5 field never set locally, remote fills it`() {
        val merged = ProfileMerge.merge(weightDoc(null, null), weightDoc(75.0, 200))
        assertEquals(75.0, merged.fields.weightKg!!, 0.0)
        assertEquals(200L, merged.fieldTimestamps[ProfileFields.KEY_WEIGHT_KG])
    }

    @Test
    fun `case6 field never set remotely, local keeps it`() {
        val merged = ProfileMerge.merge(weightDoc(70.0, 100), weightDoc(null, null))
        assertEquals(70.0, merged.fields.weightKg!!, 0.0)
        assertEquals(100L, merged.fieldTimestamps[ProfileFields.KEY_WEIGHT_KG])
    }

    @Test
    fun `case7 both absent stays absent`() {
        val merged = ProfileMerge.merge(weightDoc(null, null), weightDoc(null, null))
        assertNull(merged.fields.weightKg)
        assertTrue(merged.fieldTimestamps.isEmpty())
        assertEquals(0L, merged.updatedAt)
    }

    @Test
    fun `case8 timestamps decide never the value`() {
        // DOB merge: the LATER timestamp wins even though either date is "valid" —
        // merge never inspects the payload, only the per-field clock.
        val local = doc(
            fields = ProfileFields(dateOfBirth = "1990-05-12"),
            ts = mapOf(ProfileFields.KEY_DATE_OF_BIRTH to 100L),
        )
        val remote = doc(
            fields = ProfileFields(dateOfBirth = "1985-01-01"),
            ts = mapOf(ProfileFields.KEY_DATE_OF_BIRTH to 50L),
        )
        val merged = ProfileMerge.merge(local, remote)
        assertEquals("1990-05-12", merged.fields.dateOfBirth)
        assertEquals(100L, merged.fieldTimestamps[ProfileFields.KEY_DATE_OF_BIRTH])
    }

    @Test
    fun `case9 whole-field win including empty array`() {
        // Arrays merge as whole-field values, never element-wise — the remote's
        // EMPTY list ("conventional zones") wins whole.
        val local = doc(
            fields = ProfileFields(hrZoneThresholds = listOf(180, 170, 160, 150, 140)),
            ts = mapOf(ProfileFields.KEY_HR_ZONE_THRESHOLDS to 100L),
        )
        val remote = doc(
            fields = ProfileFields(hrZoneThresholds = emptyList()),
            ts = mapOf(ProfileFields.KEY_HR_ZONE_THRESHOLDS to 200L),
        )
        val merged = ProfileMerge.merge(local, remote)
        assertEquals(emptyList<Int>(), merged.fields.hrZoneThresholds)
        assertEquals(200L, merged.fieldTimestamps[ProfileFields.KEY_HR_ZONE_THRESHOLDS])
        assertEquals(200L, merged.updatedAt)
    }

    @Test
    fun `bootstrap merging against an empty remote carries every local field`() {
        // First-device shape: no server doc yet → every local field survives and
        // every present field emits its winner ts — an explicit 0 where the local
        // export carries no stamp (the standalone Swift oracle confirms the map
        // is NOT verbatim-equal to the local input: it gains the zero entries).
        val local = doc(
            fields = ProfileFields(
                dateOfBirth = "1990-05-12",
                sex = "female",
                weightKg = 70.0,
                heightCm = 165.0,
            ),
            ts = mapOf(
                ProfileFields.KEY_WEIGHT_KG to 300L,
                ProfileFields.KEY_SEX to 100L,
            ),
        )
        val merged = ProfileMerge.merge(local, ProfileDocument())
        assertEquals(local.fields, merged.fields)
        assertEquals(
            mapOf(
                ProfileFields.KEY_WEIGHT_KG to 300L,
                ProfileFields.KEY_SEX to 100L,
                ProfileFields.KEY_DATE_OF_BIRTH to 0L,
                ProfileFields.KEY_HEIGHT_CM to 0L,
            ),
            merged.fieldTimestamps,
        )
        assertEquals(300L, merged.updatedAt)
    }

    @Test
    fun `multi-field partial win merges per field`() {
        val local = doc(
            fields = ProfileFields(weightKg = 70.0, sex = "male"),
            ts = mapOf(
                ProfileFields.KEY_WEIGHT_KG to 300L,
                ProfileFields.KEY_SEX to 100L,
            ),
        )
        val remote = doc(
            fields = ProfileFields(weightKg = 75.0, sex = "female"),
            ts = mapOf(
                ProfileFields.KEY_WEIGHT_KG to 200L,
                ProfileFields.KEY_SEX to 150L,
            ),
        )
        val merged = ProfileMerge.merge(local, remote)
        assertEquals(70.0, merged.fields.weightKg!!, 0.0)   // local newer (300 > 200)
        assertEquals("female", merged.fields.sex)           // remote newer (150 > 100)
        assertEquals(
            mapOf(ProfileFields.KEY_WEIGHT_KG to 300L, ProfileFields.KEY_SEX to 150L),
            merged.fieldTimestamps,
        )
        assertEquals(300L, merged.updatedAt)
    }

    @Test
    fun `a timestamp without a value never wins`() {
        // An absent VALUE contributes effective ts 0 — a bare stamp on the
        // remote cannot clear the local field, however new it claims to be
        // (oracle: remoteTsNoValue → local zones survive). "Turned off"
        // propagates via a winning EMPTY ARRAY (case9), not via ts-only entries.
        val local = doc(
            fields = ProfileFields(hrZoneThresholds = listOf(180, 170, 160, 150, 140)),
            ts = mapOf(ProfileFields.KEY_HR_ZONE_THRESHOLDS to 100L),
        )
        val remote = doc(
            fields = ProfileFields(),   // value absent…
            ts = mapOf(ProfileFields.KEY_HR_ZONE_THRESHOLDS to 500L),   // …but stamped
        )
        val merged = ProfileMerge.merge(local, remote)
        assertEquals(listOf(180, 170, 160, 150, 140), merged.fields.hrZoneThresholds)
        assertEquals(100L, merged.fieldTimestamps[ProfileFields.KEY_HR_ZONE_THRESHOLDS])
        assertEquals(100L, merged.updatedAt)
    }

    @Test
    fun `untimestamped remote value still fills an absent local`() {
        // localValue == nil ⇒ remote wins regardless of the ts contest — even
        // 0-vs-0 (oracle: remoteUntsFills → 75 with ts 0 emitted).
        val remote = doc(fields = ProfileFields(weightKg = 75.0))
        val merged = ProfileMerge.merge(weightDoc(null, null), remote)
        assertEquals(75.0, merged.fields.weightKg!!, 0.0)
        assertEquals(0L, merged.fieldTimestamps[ProfileFields.KEY_WEIGHT_KG])
        assertEquals(0L, merged.updatedAt)
    }

    @Test
    fun `document json round-trips the wire shape`() {
        val doc = ProfileDocument(
            fields = ProfileFields(
                dateOfBirth = "1990-05-12",
                sex = "male",
                weightKg = 75.5,
                heightCm = 178.0,
                waistCm = 84.0,
                hrMaxOverride = 0,
                hrZoneThresholds = listOf(180, 170, 160, 150, 140),
                stepsManualCoefficient = 0.0,
            ),
            fieldTimestamps = mapOf(ProfileFields.KEY_WEIGHT_KG to 1_720_000_000_000L),
            updatedAt = 1_720_000_000_000L,
        )
        val parsed = ProfileDocument.parse(JSONObject(doc.toJson().toString()))
        assertEquals(doc, parsed)

        // Absent fields stay absent through the wire (not zeroed defaults).
        val sparse = ProfileDocument(fields = ProfileFields(weightKg = 70.0))
        val reparsed = ProfileDocument.parse(JSONObject(sparse.toJson().toString()))
        assertNull(reparsed.fields.sex)
        assertNull(reparsed.fields.waistCm)
        assertEquals(70.0, reparsed.fields.weightKg!!, 0.0)
    }
}
