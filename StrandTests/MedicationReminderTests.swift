import XCTest
import WhoopStore
@testable import Strand

/// Spec 044, AC-03 + FR-04: the medication reminder's privacy contract, pinned in tests.
///
/// FR-03 is the feature's point: the notification the OS posts must contain NO medicine name,
/// dose, or count — whatever the stored plan says. `MedicationReminders.makeContent()` builds
/// the payload from two static literals and nothing else; this suite proves both halves — the
/// literal copy, and that a plan named "Warfarin 5 mg" cannot leak into the rendered text.
///
/// `plannedInstants` pins the FR-04/NFR-01 pipeline contract without standing up a
/// UNUserNotificationCenter (which needs a running app): ENABLED plans only, instants inside
/// the bounded horizon, soonest-first, capped.
@MainActor
final class MedicationReminderTests: XCTestCase {

    private func plan(
        id: String = "med-1", name: String = "Warfarin 5 mg", enabled: Bool = true,
        times: String = "[\"08:00\",\"20:00\"]", weekdays: String = "[]",
        startDay: String = "2000-01-01", endDay: String? = nil
    ) -> MedicationRow {
        MedicationRow(id: id, deviceId: WhoopStore.medicationDeviceId, name: name,
                      doseText: "5 mg", timesJson: times, weekdaysJson: weekdays,
                      startDay: startDay, endDay: endDay, enabled: enabled,
                      createdAt: 1, updatedAt: 1)
    }

    /// AC-03: the rendered payload is the two generic literals — nothing else. The plan's name
    /// and dose string must not appear in title or body.
    func testNotificationCopyIsGeneric() {
        let content = MedicationReminders.makeContent()
        XCTAssertEqual(content.title, "Medication reminder")
        XCTAssertEqual(content.body, "Time for your dose.")

        let med = plan()
        for secret in [med.name, med.doseText ?? ""] {
            XCTAssertFalse(content.title.contains(secret),
                           "notification title must never carry plan data (FR-03)")
            XCTAssertFalse(content.body.contains(secret),
                           "notification body must never carry plan data (FR-03)")
        }
        // The category routes the tap to the Medications page — never to a named-medication
        // deep link the lock screen could reveal.
        XCTAssertEqual(content.categoryIdentifier, "mova_medication")
    }

    /// FR-04/FR-07: a paused plan arms nothing; an enabled plan arms one request per scheduled
    /// instant inside the horizon, soonest-first.
    func testPlannedInstantsEnabledOnlySoonestFirst() {
        // `now` = one second after yesterday's local midnight → the 3-day walk covers
        // yesterday, today and tomorrow, and every 08:00/20:00 dose is still ahead of `now`:
        // deterministic 2×3 = 6 instants regardless of when the test runs.
        let yesterday = Calendar.current.date(byAdding: .day, value: -1,
                                              to: Calendar.current.startOfDay(for: Date()))!
        let now = Int(yesterday.timeIntervalSince1970) + 1
        let meds = [
            plan(id: "paused", enabled: false),
            plan(id: "on", times: "[\"08:00\",\"20:00\"]"),
        ]
        let instants = MedicationReminders.plannedInstants(medications: meds, now: now)
        XCTAssertEqual(instants.count, 6)
        XCTAssertTrue(instants.allSatisfy { $0.medicationId == "on" },
                      "a paused plan must arm nothing (FR-07)")
        XCTAssertTrue(instants.allSatisfy { $0.ts > now })
        XCTAssertEqual(instants.map(\.ts), instants.map(\.ts).sorted(),
                       "instants must be soonest-first so the pending cap clips far-future doses")
    }

    /// A plan whose [startDay, endDay] window has passed arms nothing — the reminder set and
    /// the dose materializer agree because both clip through `planOccurrences`.
    func testFinishedPlanArmsNothing() {
        let now = Int(Date().timeIntervalSince1970)
        let meds = [plan(startDay: "2000-01-01", endDay: "2000-01-02")]
        XCTAssertTrue(MedicationReminders.plannedInstants(medications: meds, now: now).isEmpty)
    }

    /// The base payload carries no plan id — the caller stamps it into `userInfo` (the silent
    /// deep-link payload FR-03 permits) per request; the shared copy itself stays plan-free.
    func testBaseContentCarriesNoPlanId() {
        // userInfo carries the plan id for the deep-link (FR-03 allows it — silent payload);
        // the RENDERED fields must not derive from it.
        let content = MedicationReminders.makeContent()
        XCTAssertNil(content.userInfo["medicationId"],
                     "userInfo starts empty — the caller stamps the id; the copy itself stays plan-free")
    }
}
