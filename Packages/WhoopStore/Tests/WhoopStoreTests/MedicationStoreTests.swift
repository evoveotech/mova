import XCTest
import GRDB
@testable import WhoopStore

/// Spec 044 — `medication`/`medicationDose` (v57) + `MedicationStore` ops. Mirrors the Kotlin
/// `MedicationDaoTest` cases: additive migration, plan CRUD, idempotent dose materialization,
/// taken/skipped confirmation, delete-keeps-doses, disable-pauses-only.
final class MedicationStoreTests: XCTestCase {

    private func makeMed(id: String = "med-1", deviceId: String = "dev-1", enabled: Bool = true) -> MedicationRow {
        MedicationRow(
            id: id, deviceId: deviceId, name: "Metformin", doseText: "500 mg",
            timesJson: "[\"08:00\",\"20:00\"]", weekdaysJson: "[]",
            startDay: "2025-01-06", endDay: nil, enabled: enabled,
            createdAt: 1_735_900_000, updatedAt: 1_735_900_000
        )
    }

    // MARK: - v57 migration (additive: two new tables + indexes, nothing else dropped)

    func testV57CreatesMedicationTables() async throws {
        let store = try await WhoopStore.inMemory()
        let tables = try await store.tableNames()
        XCTAssertTrue(tables.contains("medication"))
        XCTAssertTrue(tables.contains("medicationDose"))

        let medPk = try await store.primaryKeyColumns("medication")
        let dosePk = try await store.primaryKeyColumns("medicationDose")
        XCTAssertEqual(medPk, ["id"])
        XCTAssertEqual(dosePk, ["id"])

        let medCols = try await store.columnNamesForTest(table: "medication")
        for c in ["id", "deviceId", "name", "doseText", "timesJson", "weekdaysJson",
                  "startDay", "endDay", "enabled", "createdAt", "updatedAt"] {
            XCTAssertTrue(medCols.contains(c), "medication missing column \(c)")
        }
        let doseCols = try await store.columnNamesForTest(table: "medicationDose")
        for c in ["id", "deviceId", "medicationId", "scheduledFor", "takenAt",
                  "status", "createdTs"] {
            XCTAssertTrue(doseCols.contains(c), "medicationDose missing column \(c)")
        }

        let medIdx = try await store.indexNamesForTest(table: "medication")
        XCTAssertTrue(medIdx.contains("idx_medication_device"))
        let doseIdx = try await store.indexNamesForTest(table: "medicationDose")
        XCTAssertTrue(doseIdx.contains("idx_medicationDose_natural"))
        XCTAssertTrue(doseIdx.contains("idx_medicationDose_device_scheduled"))
    }

    func testV57IsAdditive() async throws {
        let store = try await WhoopStore.inMemory()
        let tables = try await store.tableNames()
        for t in ["device", "hrSample", "sleepSession", "dailyMetric", "metricSeries",
                  "labMarker", "bodyWeightEntry", "foodEntry", "fastingWindow"] {
            XCTAssertTrue(tables.contains(t), "v57 must not drop \(t)")
        }
    }

    // MARK: - Plan CRUD

    func testUpsertAndReadMedications() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertMedication(makeMed())
        try await store.upsertMedication(makeMed(id: "med-2", enabled: false).with(name: "Aspirin"))

        let all = try await store.medications(deviceId: "dev-1")
        XCTAssertEqual(all.count, 2)
        // enabled first, then name order
        XCTAssertEqual(all.first?.id, "med-1")

        let enabled = try await store.enabledMedications(deviceId: "dev-1")
        XCTAssertEqual(enabled.map(\.id), ["med-1"])

        let fetched = try await store.medications(deviceId: "dev-1").first { $0.id == "med-1" }
        XCTAssertEqual(fetched?.name, "Metformin")
        XCTAssertEqual(fetched?.doseText, "500 mg")
        XCTAssertTrue(fetched?.enabled ?? false)
    }

    func testSetEnabledPausesWithoutDeleting() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertMedication(makeMed())
        try await store.setMedicationEnabled(id: "med-1", enabled: false, updatedAt: 1_735_900_100)

        let enabled = try await store.enabledMedications(deviceId: "dev-1")
        XCTAssertTrue(enabled.isEmpty)
        let med = try await store.medications(deviceId: "dev-1").first { $0.id == "med-1" }
        XCTAssertEqual(med?.enabled, false)
        XCTAssertEqual(med?.updatedAt, 1_735_900_100)
        // row still listed — disable pauses, it does not delete
        let all = try await store.medications(deviceId: "dev-1")
        XCTAssertEqual(all.count, 1)
    }

    // MARK: - Dose materialization + confirmation (FR-05)

    func testMaterializeDosesIsIdempotent() async throws {
        let store = try await WhoopStore.inMemory()
        let med = makeMed()
        try await store.upsertMedication(med)

        let instants = [1_736_140_800, 1_736_227_200]  // two 08:00 instants, one day apart
        let first = try await store.materializeDoses(medication: med, scheduledForList: instants, now: 1_736_100_000)
        XCTAssertEqual(first, 2)
        // replaying the same window inserts nothing
        let replay = try await store.materializeDoses(medication: med, scheduledForList: instants, now: 1_736_200_000)
        XCTAssertEqual(replay, 0)

        let doses = try await store.medicationDoses(deviceId: "dev-1", from: 0, to: Int.max)
        XCTAssertEqual(doses.count, 2)
        XCTAssertTrue(doses.allSatisfy { $0.status == "pending" && $0.takenAt == nil })
    }

    func testMarkTakenAndSkipped() async throws {
        let store = try await WhoopStore.inMemory()
        let med = makeMed()
        try await store.upsertMedication(med)
        try await store.materializeDoses(medication: med, scheduledForList: [1_736_140_800, 1_736_227_200], now: 1_736_100_000)

        let doses = try await store.medicationDoses(deviceId: "dev-1", from: 0, to: Int.max)
        try await store.markDoseTaken(id: doses[0].id, takenAt: 1_736_142_000)
        try await store.markDoseSkipped(id: doses[1].id)

        let after = try await store.medicationDoses(deviceId: "dev-1", from: 0, to: Int.max)
        XCTAssertEqual(after[0].status, "taken")
        XCTAssertEqual(after[0].takenAt, 1_736_142_000)
        XCTAssertEqual(after[1].status, "skipped")
        XCTAssertNil(after[1].takenAt)
    }

    // MARK: - FR-07: delete keeps the dose history

    func testDeleteMedicationKeepsDoses() async throws {
        let store = try await WhoopStore.inMemory()
        let med = makeMed()
        try await store.upsertMedication(med)
        try await store.materializeDoses(medication: med, scheduledForList: [1_736_140_800], now: 1_736_100_000)

        try await store.deleteMedication(id: "med-1")
        let gone = try await store.medications(deviceId: "dev-1").first { $0.id == "med-1" }
        XCTAssertNil(gone)
        // the honest record outlives the plan
        let doses = try await store.recentMedicationDoses(medicationId: "med-1", limit: 10)
        XCTAssertEqual(doses.count, 1)
        XCTAssertEqual(doses.first?.scheduledFor, 1_736_140_800)
    }
}

private extension MedicationRow {
    func with(name: String) -> MedicationRow {
        var copy = self
        copy.name = name
        return copy
    }
}
