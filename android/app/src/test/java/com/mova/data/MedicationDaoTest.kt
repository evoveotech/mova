package com.mova.data

import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Storage-contract tests for `medication` + `medicationDose` (spec 044) — the Kotlin mirror
 * of Swift's `MedicationStoreTests`. As with `BodyWeightStoreTest` there's no Robolectric
 * here, so the DAO's `@Transaction` logic runs against a hand-written in-memory fake: the
 * @Query primitives are faked, the materialization idempotency under test is the production
 * code path.
 */
class MedicationDaoTest {

    private class FakeDao : MedicationDao {
        val meds = LinkedHashMap<String, Medication>()
        val doses = LinkedHashMap<String, MedicationDose>()

        override suspend fun upsertMedications(rows: List<Medication>) {
            rows.forEach { meds[it.id] = it }
        }

        override suspend fun medications(deviceId: String) =
            meds.values.filter { it.deviceId == deviceId }
                .sortedWith(compareByDescending<Medication> { it.enabled }.thenBy { it.name.lowercase() })

        override suspend fun enabledMedications(deviceId: String) =
            meds.values.filter { it.deviceId == deviceId && it.enabled }

        override suspend fun medicationById(id: String) = meds[id]

        override suspend fun setMedicationEnabled(id: String, enabled: Boolean, updatedAt: Long) {
            meds[id]?.let { meds[id] = it.copy(enabled = enabled, updatedAt = updatedAt) }
        }

        override suspend fun deleteMedication(id: String) { meds.remove(id) }

        override suspend fun insertDosesIgnore(rows: List<MedicationDose>): List<Long> {
            val ids = mutableListOf<Long>()
            for (r in rows) {
                val dup = doses.values.any {
                    it.medicationId == r.medicationId && it.scheduledFor == r.scheduledFor
                }
                if (!dup) { doses[r.id] = r; ids.add(1) }
            }
            return ids
        }

        override suspend fun markDoseTaken(id: String, takenAt: Long) {
            doses[id]?.let { doses[id] = it.copy(status = "taken", takenAt = takenAt) }
        }

        override suspend fun markDoseSkipped(id: String) {
            doses[id]?.let { doses[id] = it.copy(status = "skipped", takenAt = null) }
        }

        override suspend fun doseById(id: String) = doses[id]

        override suspend fun doseFor(medicationId: String, scheduledFor: Long) =
            doses.values.firstOrNull { it.medicationId == medicationId && it.scheduledFor == scheduledFor }

        override suspend fun dosesInRange(deviceId: String, from: Long, to: Long) =
            doses.values.filter { it.deviceId == deviceId && it.scheduledFor >= from && it.scheduledFor < to }
                .sortedBy { it.scheduledFor }

        override suspend fun recentDoses(medicationId: String, limit: Int) =
            doses.values.filter { it.medicationId == medicationId }
                .sortedByDescending { it.scheduledFor }.take(limit)

        override suspend fun dosesForMedicationInRange(medicationId: String, from: Long, to: Long) =
            doses.values.filter { it.medicationId == medicationId && it.scheduledFor >= from && it.scheduledFor < to }
                .sortedBy { it.scheduledFor }
    }

    private fun med(id: String = "med-1", enabled: Boolean = true) = Medication(
        id = id, deviceId = "dev-1", name = "Metformin", doseText = "500 mg",
        timesJson = "[\"08:00\",\"20:00\"]", weekdaysJson = "[]",
        startDay = "2025-01-06", endDay = null, enabled = enabled,
        createdAt = 1_735_900_000, updatedAt = 1_735_900_000,
    )

    @Test
    fun materializeDoses_isIdempotent() = runBlocking {
        val dao = FakeDao()
        val m = med()
        dao.upsertMedications(listOf(m))

        dao.materializeDoses(m, listOf(1_736_140_800, 1_736_227_200), now = 1_736_100_000)
        assertEquals(2, dao.doses.values.size)
        assertTrue(dao.doses.values.all { it.status == "pending" })

        // replaying the same window adds nothing
        dao.materializeDoses(m, listOf(1_736_140_800, 1_736_227_200), now = 1_736_200_000)
        assertEquals(2, dao.doses.values.size)
    }

    @Test
    fun markTakenAndSkipped_stampAndKeep() = runBlocking {
        val dao = FakeDao()
        dao.upsertMedications(listOf(med()))
        dao.materializeDoses(med(), listOf(1_736_140_800, 1_736_227_200), now = 1_736_100_000)

        val sorted = dao.doses.values.sortedBy { it.scheduledFor }
        dao.markDoseTaken(sorted[0].id, takenAt = 1_736_142_000)
        dao.markDoseSkipped(sorted[1].id)

        val after = dao.doses.values.sortedBy { it.scheduledFor }
        assertEquals("taken", after[0].status)
        assertEquals(1_736_142_000L, after[0].takenAt)
        assertEquals("skipped", after[1].status)
        assertNull(after[1].takenAt)
    }

    @Test
    fun deleteMedication_keepsDoseHistory() = runBlocking {
        val dao = FakeDao()
        dao.upsertMedications(listOf(med()))
        dao.materializeDoses(med(), listOf(1_736_140_800), now = 1_736_100_000)

        dao.deleteMedication("med-1")
        assertNull(dao.medicationById("med-1"))
        // FR-07: the honest record outlives the plan
        assertEquals(1, dao.recentDoses("med-1", 10).size)
    }

    @Test
    fun setEnabled_pausesWithoutDeleting() = runBlocking {
        val dao = FakeDao()
        dao.upsertMedications(listOf(med()))
        dao.setMedicationEnabled("med-1", enabled = false, updatedAt = 1_735_900_100)

        assertTrue(dao.enabledMedications("dev-1").isEmpty())
        assertEquals(1, dao.medications("dev-1").size)
        assertEquals(false, dao.medicationById("med-1")?.enabled)
    }
}
