import Foundation
import StrandAnalytics
import WhoopStore

// MARK: - Medication plan + dose facade (spec 044)
//
// The Medications page's reach into `medication` + `medicationDose`. The plan table is a
// normal mutable record; the dose book is the materialized schedule. This facade owns the ONE
// materialization pin both reads share: scheduled instants of ENABLED plans in
// [now − 3 days, now + 3 days] become `pending` rows — idempotent on the (medicationId,
// scheduledFor) natural key, so replaying the window can never duplicate a dose or resurrect
// a confirmed one. A PAUSED plan materializes nothing: pausing stops the plan generating
// work, not merely its alerts (FR-07).
//
// Kotlin twin: `com.mova.data.MedicationStore` — the DAO wrapper holding the same pin
// (`LOOKBACK_DAYS`/`HORIZON_DAYS` are the same constants on both sides).

extension Repository {

    /// Days of schedule behind `now` the materialization window covers (recent adherence).
    /// Kotlin twin: `MedicationStore.LOOKBACK_DAYS`.
    private static let medicationLookbackDays = 3
    /// Days of schedule ahead of `now` the materialization window covers (upcoming doses) —
    /// the same horizon `MedicationReminders` schedules over.
    /// Kotlin twin: `MedicationStore.HORIZON_DAYS`.
    private static let medicationHorizonDays = 3

    // MARK: - plan

    /// Every plan, enabled-first alphabetical — the Medications page order.
    /// Kotlin twin: `MedicationStore.medications`.
    func medications() async -> [MedicationRow] {
        guard let store = await storeHandle() else { return [] }
        return (try? await store.medications(deviceId: WhoopStore.medicationDeviceId)) ?? []
    }

    /// Enabled plans only — the reminder scheduler's read set.
    /// Kotlin twin: `MedicationDao.enabledMedications`.
    func enabledMedications() async -> [MedicationRow] {
        guard let store = await storeHandle() else { return [] }
        return (try? await store.enabledMedications(deviceId: WhoopStore.medicationDeviceId)) ?? []
    }

    /// Insert or update a plan, then re-arm reminders — a changed schedule replaces the
    /// pending-request set wholesale. Kotlin twin: `MedicationStore.upsert` + the caller's
    /// `MedicationReminders.reschedule`.
    @discardableResult
    func saveMedication(_ row: MedicationRow) async -> Bool {
        guard let store = await storeHandle() else { return false }
        do { try await store.upsertMedication(row) } catch { return false }
        await rebuildMedicationReminders()
        return true
    }

    /// Pause/resume reminders without touching history; `updatedAt` moves so sync propagates
    /// (FR-07). Kotlin twin: `MedicationStore.setEnabled`.
    @discardableResult
    func setMedicationEnabled(id: String, enabled: Bool) async -> Bool {
        guard let store = await storeHandle() else { return false }
        do {
            try await store.setMedicationEnabled(id: id, enabled: enabled,
                                                 updatedAt: Int(Date().timeIntervalSince1970))
        } catch { return false }
        await rebuildMedicationReminders()
        return true
    }

    /// Delete the PLAN only — dose rows survive by design (FR-07); the reminder rebuild
    /// cancels every pending request it armed. Kotlin twin: `MedicationStore.delete`.
    @discardableResult
    func deleteMedication(id: String) async -> Bool {
        guard let store = await storeHandle() else { return false }
        do { try await store.deleteMedication(id: id) } catch { return false }
        await rebuildMedicationReminders()
        return true
    }

    // MARK: - dose book

    /// Materialize `pending` rows for every ENABLED plan over the pinned window, then let
    /// callers read through `medicationDoses(from:to:)`. Kotlin twin:
    /// `MedicationStore.materializeWindow`.
    func syncMedicationDoses() async {
        guard let store = await storeHandle() else { return }
        let now = Int(Date().timeIntervalSince1970)
        guard let meds = try? await store.enabledMedications(deviceId: WhoopStore.medicationDeviceId)
        else { return }
        for med in meds {
            let instants = MedicationSchedule.planOccurrences(
                timesJson: med.timesJson,
                weekdaysJson: med.weekdaysJson,
                startDay: med.startDay,
                endDay: med.endDay,
                from: now - Self.medicationLookbackDays * 86_400,
                horizonDays: Self.medicationLookbackDays + Self.medicationHorizonDays
            )
            try? await store.materializeDoses(medication: med, scheduledForList: instants,
                                              now: now)
        }
    }

    /// The wearer's doses in [from, to) epoch seconds — the "today" and recent-adherence
    /// reads. Kotlin twin: `MedicationStore.dosesInRange`.
    func medicationDoses(from: Int, to: Int) async -> [MedicationDoseRow] {
        guard let store = await storeHandle() else { return [] }
        return (try? await store.medicationDoses(deviceId: WhoopStore.medicationDeviceId,
                                                 from: from, to: to)) ?? []
    }

    /// A plan's dose history (kept after plan delete, FR-07), newest first.
    /// Kotlin twin: `MedicationStore.recentDoses`.
    func recentMedicationDoses(medicationId: String, limit: Int) async -> [MedicationDoseRow] {
        guard let store = await storeHandle() else { return [] }
        return (try? await store.recentMedicationDoses(medicationId: medicationId,
                                                       limit: limit)) ?? []
    }

    /// Mark a dose taken — idempotent, stamps `takenAt`. Kotlin twin:
    /// `MedicationStore.markTaken`.
    @discardableResult
    func markDoseTaken(id: String) async -> Bool {
        guard let store = await storeHandle() else { return false }
        do {
            try await store.markDoseTaken(id: id, takenAt: Int(Date().timeIntervalSince1970))
            return true
        } catch { return false }
    }

    /// Mark a dose skipped — clears `takenAt`. Kotlin twin: `MedicationStore.markSkipped`.
    @discardableResult
    func markDoseSkipped(id: String) async -> Bool {
        guard let store = await storeHandle() else { return false }
        do { try await store.markDoseSkipped(id: id); return true } catch { return false }
    }

    // MARK: - reminders

    /// Re-arm the pending reminder set from the enabled plans — called after every plan
    /// mutation above and by the app roots on launch/foreground.
    /// Kotlin twin: `MedicationReminders.reschedule`.
    private func rebuildMedicationReminders() async {
        await MedicationReminders.rebuild(medications: await enabledMedications())
    }
}
