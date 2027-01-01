import Foundation
import GRDB

// MARK: - v57 store: medication plan + dose log
//
// MedicationStore.swift — GRDB CRUD over the `medication` and `medicationDose` tables
// (migration v57), the source of truth for the user's on-device medication plan and the
// taken-dose record (spec 044).
//
// Kotlin twin: `com.mova.data.MedicationStore` (entities `Medication`/`MedicationDose` in
// `Entities.kt`, DAO `MedicationDao`)
// (Room migration 49→50).
//
// `timesJson`/`weekdaysJson` are the ONLY portable schedule encoding: JSON arrays of
// "HH:MM" local wall-clock times and ISO weekday numbers (1=Mon..7=Sun, empty = every day),
// stored as plain TEXT so a `.movabak` round-trip and the Kotlin decoder read the same
// bytes (FR-02). The dose book materializes one `pending` row per scheduled instant —
// INSERT OR IGNORE on the (medicationId, scheduledFor) natural key, so replaying a window
// is idempotent — and the user flips `status` to `taken`/`skipped` from the Medications
// page, `takenAt` stamping the confirmation (FR-05).
//
// Deleting a medication keeps its dose rows: there is deliberately no FK, so the honest
// record outlives the plan (FR-07). Disabling pauses reminders without deleting anything.

/// One medication plan row.
///
/// Kotlin counterpart: the `Medication` Room entity in `com.mova.data`.
public struct MedicationRow: Equatable, Codable, Sendable {
    public var id: String
    public var deviceId: String
    public var name: String
    /// Optional free-text dose ("500 mg") — shown in-app only; reminders never carry it (FR-03).
    public var doseText: String?
    /// JSON array of "HH:MM" local wall-clock times, e.g. `["08:00","20:00"]`.
    public var timesJson: String
    /// JSON array of ISO weekday numbers 1=Mon..7=Sun; empty array = every day.
    public var weekdaysJson: String
    /// yyyy-MM-dd local day the plan starts.
    public var startDay: String
    /// yyyy-MM-dd last plan day; NULL runs until disabled/deleted.
    public var endDay: String?
    /// false = reminders paused, history kept (stored INTEGER 0/1).
    public var enabled: Bool
    public var createdAt: Int
    public var updatedAt: Int

    public init(
        id: String,
        deviceId: String,
        name: String,
        doseText: String? = nil,
        timesJson: String,
        weekdaysJson: String,
        startDay: String,
        endDay: String? = nil,
        enabled: Bool = true,
        createdAt: Int,
        updatedAt: Int
    ) {
        self.id = id
        self.deviceId = deviceId
        self.name = name
        self.doseText = doseText
        self.timesJson = timesJson
        self.weekdaysJson = weekdaysJson
        self.startDay = startDay
        self.endDay = endDay
        self.enabled = enabled
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// Decode a GRDB row (raw-Row idiom, matching `BodyWeightRow.decode`).
    static func decode(_ row: Row) -> MedicationRow {
        MedicationRow(
            id: row["id"],
            deviceId: row["deviceId"],
            name: row["name"],
            doseText: row["doseText"],
            timesJson: row["timesJson"],
            weekdaysJson: row["weekdaysJson"],
            startDay: row["startDay"],
            endDay: row["endDay"],
            enabled: (row["enabled"] as Int) != 0,
            createdAt: row["createdAt"],
            updatedAt: row["updatedAt"]
        )
    }
}

/// One materialized dose instant — `pending` until the user marks it taken/skipped.
///
/// Kotlin counterpart: the `MedicationDose` Room entity in `com.mova.data`.
public struct MedicationDoseRow: Equatable, Codable, Sendable {
    /// Stored status vocabulary. Kept as a string column (like `foodEntry.origin`) so a future
    /// status needs no migration; this enum is the vocabulary callers should use.
    /// Kotlin twin: `MedicationDose.status` storage tokens.
    public enum Status: String, Equatable, Sendable, Codable, CaseIterable {
        case pending, taken, skipped
    }

    public var id: String
    public var deviceId: String
    public var medicationId: String
    /// The instant the dose was due (epoch seconds).
    public var scheduledFor: Int
    /// When the user confirmed it taken; NULL while pending/skipped.
    public var takenAt: Int?
    public var status: String
    public var createdTs: Int

    public init(
        id: String,
        deviceId: String,
        medicationId: String,
        scheduledFor: Int,
        takenAt: Int? = nil,
        status: String,
        createdTs: Int
    ) {
        self.id = id
        self.deviceId = deviceId
        self.medicationId = medicationId
        self.scheduledFor = scheduledFor
        self.takenAt = takenAt
        self.status = status
        self.createdTs = createdTs
    }

    static func decode(_ row: Row) -> MedicationDoseRow {
        MedicationDoseRow(
            id: row["id"],
            deviceId: row["deviceId"],
            medicationId: row["medicationId"],
            scheduledFor: row["scheduledFor"],
            takenAt: row["takenAt"],
            status: row["status"],
            createdTs: row["createdTs"]
        )
    }
}

extension WhoopStore {

    /// The constant device-id MOVA's own medication plans + dose rows are written under (the
    /// `mova-food` / `mova-journal` idiom — phone-authored, never strap-sourced).
    /// Kotlin twin: `MedicationDao.MEDICATION_DEVICE_ID`.
    public static let medicationDeviceId = "mova-medication"

    // MARK: - Plan writes

    /// Insert or replace a plan row (PK-keyed REPLACE, the labMarker idiom).
    /// Kotlin twin: `MedicationDao.upsertMedications`.
    public func upsertMedication(_ row: MedicationRow) async throws {
        try syncWrite { db in
            try db.execute(sql: """
                INSERT OR REPLACE INTO medication
                    (id, deviceId, name, doseText, timesJson, weekdaysJson,
                     startDay, endDay, enabled, createdAt, updatedAt)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """, arguments: [
                row.id, row.deviceId, row.name, row.doseText, row.timesJson,
                row.weekdaysJson, row.startDay, row.endDay, row.enabled ? 1 : 0,
                row.createdAt, row.updatedAt,
            ])
        }
    }

    /// Pause/resume reminders without touching history; `updatedAt` moves so sync propagates.
    /// Kotlin twin: `MedicationDao.setMedicationEnabled`.
    public func setMedicationEnabled(id: String, enabled: Bool, updatedAt: Int) async throws {
        try syncWrite { db in
            try db.execute(sql: """
                UPDATE medication SET enabled = ?, updatedAt = ? WHERE id = ?
                """, arguments: [enabled ? 1 : 0, updatedAt, id])
        }
    }

    /// Delete the PLAN only — dose rows survive by design (FR-07).
    /// Kotlin twin: `MedicationDao.deleteMedication`.
    public func deleteMedication(id: String) async throws {
        try syncWrite { db in
            _ = try db.execute(sql: "DELETE FROM medication WHERE id = ?", arguments: [id])
        }
    }

    // MARK: - Plan reads

    /// Every plan for a device, enabled first then alphabetical — the Medications page order.
    /// Kotlin twin: `MedicationDao.medications`.
    public func medications(deviceId: String) async throws -> [MedicationRow] {
        try syncRead { db in
            try Row.fetchAll(db, sql: """
                SELECT * FROM medication
                WHERE deviceId = ?
                ORDER BY enabled DESC, name COLLATE NOCASE ASC
                """, arguments: [deviceId]).map(MedicationRow.decode)
        }
    }

    /// Enabled plans only — the reminder scheduler's read set.
    /// Kotlin twin: `MedicationDao.enabledMedications`.
    public func enabledMedications(deviceId: String) async throws -> [MedicationRow] {
        try syncRead { db in
            try Row.fetchAll(db, sql: """
                SELECT * FROM medication WHERE deviceId = ? AND enabled = 1
                """, arguments: [deviceId]).map(MedicationRow.decode)
        }
    }

    /// One plan by id. Kotlin twin: `MedicationDao.medicationById`.
    public func medicationById(id: String) async throws -> MedicationRow? {
        try syncRead { db in
            try Row.fetchOne(db, sql: "SELECT * FROM medication WHERE id = ?",
                             arguments: [id]).map(MedicationRow.decode)
        }
    }

    // MARK: - Dose book

    /// Materialize `pending` rows for each scheduled instant; IGNORE on the
    /// (medicationId, scheduledFor) natural key means replaying a window can never duplicate a
    /// dose or resurrect a confirmed one. Returns the inserted rows' ids.
    /// Kotlin twin: `MedicationDao.materializeDoses`.
    @discardableResult
    public func materializeDoses(medication: MedicationRow, scheduledForList: [Int], now: Int) async throws -> Int {
        guard !scheduledForList.isEmpty else { return 0 }
        return try syncWrite { db in
            var written = 0
            for ts in scheduledForList {
                try db.execute(sql: """
                    INSERT OR IGNORE INTO medicationDose
                        (id, deviceId, medicationId, scheduledFor, takenAt, status, createdTs)
                    VALUES (?, ?, ?, ?, NULL, 'pending', ?)
                    """, arguments: [
                    UUID().uuidString, medication.deviceId, medication.id,
                    ts, now,
                ])
                written += db.changesCount
            }
            return written
        }
    }

    /// Mark a dose taken, stamping the confirmation instant.
    /// Kotlin twin: `MedicationDao.markDoseTaken`.
    public func markDoseTaken(id: String, takenAt: Int) async throws {
        try syncWrite { db in
            try db.execute(sql: """
                UPDATE medicationDose SET status = 'taken', takenAt = ? WHERE id = ?
                """, arguments: [takenAt, id])
        }
    }

    /// Kotlin twin: `MedicationDao.markDoseSkipped`.
    public func markDoseSkipped(id: String) async throws {
        try syncWrite { db in
            try db.execute(sql: """
                UPDATE medicationDose SET status = 'skipped', takenAt = NULL WHERE id = ?
                """, arguments: [id])
        }
    }

    /// A device's doses in [from, to) — the "today" and recent-adherence reads.
    /// Kotlin twin: `MedicationDao.dosesInRange`.
    public func medicationDoses(deviceId: String, from: Int, to: Int) async throws -> [MedicationDoseRow] {
        try syncRead { db in
            try Row.fetchAll(db, sql: """
                SELECT * FROM medicationDose
                WHERE deviceId = ? AND scheduledFor >= ? AND scheduledFor < ?
                ORDER BY scheduledFor ASC
                """, arguments: [deviceId, from, to]).map(MedicationDoseRow.decode)
        }
    }

    /// A plan's dose history (kept after plan delete, FR-07), newest first.
    /// Kotlin twin: `MedicationDao.recentDoses`.
    public func recentMedicationDoses(medicationId: String, limit: Int) async throws -> [MedicationDoseRow] {
        try syncRead { db in
            try Row.fetchAll(db, sql: """
                SELECT * FROM medicationDose
                WHERE medicationId = ?
                ORDER BY scheduledFor DESC
                LIMIT ?
                """, arguments: [medicationId, limit]).map(MedicationDoseRow.decode)
        }
    }
}
