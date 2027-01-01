package com.mova.data

import com.mova.analytics.MedicationSchedule
import java.time.ZoneId

/**
 * Wearer operations over `medication` + `medicationDose` (spec 044) — the Kotlin analogue of
 * the Swift `Repository` medication facade (`RepositoryMedication.swift`), same split as
 * `FoodStore` over `FoodDao`.
 *
 * The plan table is a normal mutable record; the dose book is the materialized schedule. This
 * facade owns the ONE materialization pin both reads share: scheduled instants of ENABLED
 * plans in [now − 3 days, now + 3 days] become `pending` rows (idempotent on the
 * (medicationId, scheduledFor) natural key — replaying the window can never duplicate a dose
 * or resurrect a confirmed one). A PAUSED plan materializes nothing: pausing stops the plan
 * generating work, not merely its alerts (FR-07).
 */
internal class MedicationStore(
    private val dao: MedicationDao,
    private val zone: () -> ZoneId = { ZoneId.systemDefault() },
    private val now: () -> Long = { System.currentTimeMillis() / 1000 },
) {
    constructor(db: WhoopDatabase) : this(db.medicationDao())

    // MARK: - plan

    /** Every plan for the wearer, enabled-first alphabetical — the Medications page order.
     *  Swift twin: `Repository.medications`. */
    suspend fun medications(): List<Medication> =
        dao.medications(MedicationDao.MEDICATION_DEVICE_ID)

    suspend fun medicationById(id: String): Medication? = dao.medicationById(id)

    /** Swift twin: `Repository.saveMedication`. */
    suspend fun upsert(medication: Medication) = dao.upsertMedications(listOf(medication))

    /** Pause/resume — history untouched; `updatedAt` moves so sync propagates (FR-07).
     *  Swift twin: `Repository.setMedicationEnabled`. */
    suspend fun setEnabled(id: String, enabled: Boolean) =
        dao.setMedicationEnabled(id, enabled, updatedAt = now())

    /** Delete the PLAN only — dose rows survive by design (FR-07).
     *  Swift twin: `Repository.deleteMedication`. */
    suspend fun delete(id: String) = dao.deleteMedication(id)

    // MARK: - dose book

    /** The pinned materialization window: past LOOKBACK_DAYS plus forward HORIZON_DAYS —
     *  enough for "recent adherence" behind and "today + upcoming" ahead.
     *  Swift twin: `Repository.syncMedicationDoses`. */
    suspend fun materializeWindow() {
        val nowTs = now()
        for (med in dao.enabledMedications(MedicationDao.MEDICATION_DEVICE_ID)) {
            val instants = MedicationSchedule.planOccurrences(
                timesJson = med.timesJson,
                weekdaysJson = med.weekdaysJson,
                startDay = med.startDay,
                endDay = med.endDay,
                from = nowTs - LOOKBACK_DAYS * 86_400,
                horizonDays = LOOKBACK_DAYS + HORIZON_DAYS,
                zone = zone(),
            )
            dao.materializeDoses(med, instants, now = nowTs)
        }
    }

    /** The wearer's doses in [from, to) epoch seconds — the "today" and recent-adherence reads.
     *  Swift twin: `Repository.medicationDoses(from:to:)`. */
    suspend fun dosesInRange(from: Long, to: Long): List<MedicationDose> =
        dao.dosesInRange(MedicationDao.MEDICATION_DEVICE_ID, from, to)

    /** A plan's dose history (kept after plan delete, FR-07), newest first.
     *  Swift twin: `Repository.recentMedicationDoses(medicationId:limit:)`. */
    suspend fun recentDoses(medicationId: String, limit: Int): List<MedicationDose> =
        dao.recentDoses(medicationId, limit)

    /** Mark a dose taken — idempotent, stamps `takenAt`. Swift twin: `Repository.markDoseTaken`. */
    suspend fun markTaken(id: String) = dao.markDoseTaken(id, takenAt = now())

    /** Mark a dose skipped — clears `takenAt`. Swift twin: `Repository.markDoseSkipped`. */
    suspend fun markSkipped(id: String) = dao.markDoseSkipped(id)

    companion object {
        /** Days of schedule behind `now` the materialization window covers (recent adherence). */
        const val LOOKBACK_DAYS = 3

        /** Days of schedule ahead of `now` the materialization window covers (upcoming doses)
         *  — the same horizon [com.mova.notif.MedicationReminders] arms alarms over. */
        const val HORIZON_DAYS = 3
    }
}
