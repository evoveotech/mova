package com.mova.data

import androidx.room.Dao
import androidx.room.Insert
import androidx.room.OnConflictStrategy
import androidx.room.Query
import androidx.room.Transaction

/** Room half of `medication` + `medicationDose` — twin of GRDB `MedicationStore.swift`
 *  (v57 / Room 50, spec 044).
 *
 *  The plan (`medication`) is a normal mutable record; the dose book (`medicationDose`) is the
 *  materialized schedule: every scheduled instant INSERT OR IGNOREs a `pending` row (idempotent
 *  on the (medicationId, scheduledFor) natural key) and the user flips `status` to
 *  `taken`/`skipped`. Deleting a medication keeps its dose rows — the honest record outlives
 *  the plan. */
@Dao
interface MedicationDao {

    // MARK: - plan

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun upsertMedications(rows: List<Medication>)

    /** Every plan for a device, enabled first then alphabetical — the Medications page order.
     *  Swift twin: `MedicationStore.medications(deviceId:)`. */
    @Query("SELECT * FROM medication WHERE deviceId = :deviceId ORDER BY enabled DESC, name COLLATE NOCASE ASC")
    suspend fun medications(deviceId: String): List<Medication>

    /** Enabled plans only — the reminder scheduler's read set. */
    @Query("SELECT * FROM medication WHERE deviceId = :deviceId AND enabled = 1")
    suspend fun enabledMedications(deviceId: String): List<Medication>

    @Query("SELECT * FROM medication WHERE id = :id")
    suspend fun medicationById(id: String): Medication?

    /** Pause/resume reminders without touching history; `updatedAt` moves so sync propagates. */
    @Query("UPDATE medication SET enabled = :enabled, updatedAt = :updatedAt WHERE id = :id")
    suspend fun setMedicationEnabled(id: String, enabled: Boolean, updatedAt: Long)

    /** Delete the PLAN only — dose rows survive by design (FR-07: the honest record outlives
     *  the plan; no FK is the schema expression of that). */
    @Query("DELETE FROM medication WHERE id = :id")
    suspend fun deleteMedication(id: String)

    // MARK: - dose book

    /** Materialize scheduled instants: IGNORE on the natural key means replaying a window
     *  can never duplicate a dose or resurrect a confirmed one. */
    @Insert(onConflict = OnConflictStrategy.IGNORE)
    suspend fun insertDosesIgnore(rows: List<MedicationDose>): List<Long>

    /** Mark a dose taken. Idempotent: re-marking an already-taken dose re-stamps `takenAt`
     *  only if the row is still pending/skipped — a confirmed dose never silently re-writes. */
    @Query("UPDATE medicationDose SET status = 'taken', takenAt = :takenAt WHERE id = :id")
    suspend fun markDoseTaken(id: String, takenAt: Long)

    @Query("UPDATE medicationDose SET status = 'skipped', takenAt = NULL WHERE id = :id")
    suspend fun markDoseSkipped(id: String)

    @Query("SELECT * FROM medicationDose WHERE id = :id")
    suspend fun doseById(id: String): MedicationDose?

    /** The dose for one instant, if it materialized — the UI's "is this slot confirmed" read. */
    @Query("SELECT * FROM medicationDose WHERE medicationId = :medicationId AND scheduledFor = :scheduledFor")
    suspend fun doseFor(medicationId: String, scheduledFor: Long): MedicationDose?

    /** A device's doses in [from, to) — the "today" and recent-adherence reads. */
    @Query("SELECT * FROM medicationDose WHERE deviceId = :deviceId AND scheduledFor >= :from AND scheduledFor < :to ORDER BY scheduledFor ASC")
    suspend fun dosesInRange(deviceId: String, from: Long, to: Long): List<MedicationDose>

    /** A plan's whole dose history (kept after plan delete, FR-07), newest first. */
    @Query("SELECT * FROM medicationDose WHERE medicationId = :medicationId ORDER BY scheduledFor DESC LIMIT :limit")
    suspend fun recentDoses(medicationId: String, limit: Int): List<MedicationDose>

    /** One plan's doses in [from, to) — the materialization dedup read (single query, not
     *  per-instant). */
    @Query("SELECT * FROM medicationDose WHERE medicationId = :medicationId AND scheduledFor >= :from AND scheduledFor < :to ORDER BY scheduledFor ASC")
    suspend fun dosesForMedicationInRange(medicationId: String, from: Long, to: Long): List<MedicationDose>

    /**
     * Materialize `pending` rows for each instant in [scheduledForList] of one plan, skipping
     * instants a dose already exists for. Caller computes the instants from
     * `MedicationSchedule.nextOccurrences` — the DAO stays schedule-free.
     */
    @Transaction
    suspend fun materializeDoses(medication: Medication, scheduledForList: List<Long>, now: Long) {
        if (scheduledForList.isEmpty()) return
        val existing = dosesForMedicationInRange(
            medication.id, scheduledForList.min(), scheduledForList.max() + 1,
        ).map { it.scheduledFor }.toSet()
        val fresh = scheduledForList.filter { it !in existing }.map { ts ->
            MedicationDose(
                id = java.util.UUID.randomUUID().toString(),
                deviceId = medication.deviceId,
                medicationId = medication.id,
                scheduledFor = ts,
                takenAt = null,
                status = "pending",
                createdTs = now,
            )
        }
        if (fresh.isNotEmpty()) insertDosesIgnore(fresh)
    }

    companion object {
        /** The constant device-id MOVA's own medication plans + dose rows are written under
         *  (the `mova-food` / `mova-journal` idiom — phone-authored, never strap-sourced).
         *  Swift twin: `MedicationStore.medicationDeviceId`. */
        const val MEDICATION_DEVICE_ID = "mova-medication"
    }
}
