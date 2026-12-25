import XCTest
@testable import Strand

/// spec 022: the date of birth is stored as the civil `YYYY-MM-DD` string itself, so a timezone
/// change can never re-anchor the birthday the way the pre-#022 `Date`/epoch-millis forms did
/// (reproduced as `1992-02-29` → `1992-02-28`). Covers the legacy-`Date` migration, the verbatim
/// wire export, strict ISO validation, and the legacy-age fallback. The Kotlin twin is
/// `ProfileStoreAgeMigrationTest`.
@MainActor
final class ProfileStoreDobMigrationTests: XCTestCase {

    /// Save/restore wrapper for the UserDefaults keys a `ProfileStore` init or write touches —
    /// the same isolation pattern `DetectedWorkoutReconciliationTests` uses.
    private func withProfileDefaults(_ body: () throws -> Void) throws {
        let defaults = UserDefaults.standard
        let keys = ["profile.dateOfBirth", "profile.age", "profile.fieldTimestamps"]
        let saved = keys.map { ($0, defaults.object(forKey: $0)) }
        defer {
            for (key, value) in saved {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
        }
        for key in keys { defaults.removeObject(forKey: key) }
        try body()
    }

    func testPre022DateDobMigratesToIsoString() throws {
        try withProfileDefaults {
            let defaults = UserDefaults.standard
            // The pre-#022 stored form: a `Date` at local-midnight pick time.
            let picked = Calendar.current.date(
                from: DateComponents(year: 1990, month: 5, day: 12))!
            defaults.set(picked, forKey: "profile.dateOfBirth")

            let store = ProfileStore()

            XCTAssertEqual(defaults.string(forKey: "profile.dateOfBirth"), "1990-05-12",
                           "The legacy Date must be rewritten as the civil ISO string")
            // Seamless-upgrade guarantee: the picker's day and the derived age are exactly what
            // the pre-#022 build would have shown.
            XCTAssertEqual(Calendar.current.dateComponents(
                [.year, .month, .day], from: store.dateOfBirth),
                DateComponents(year: 1990, month: 5, day: 12),
                "The picker must keep showing the day the user originally picked")
        }
    }

    func testMigrationStampsNoPhantomFieldEdit() throws {
        try withProfileDefaults {
            let defaults = UserDefaults.standard
            defaults.set(Calendar.current.date(
                from: DateComponents(year: 1990, month: 5, day: 12))!,
                forKey: "profile.dateOfBirth")

            let store = ProfileStore()

            XCTAssertNil(store.fieldTimestamps["dateOfBirth"],
                         "Rewriting the stored form is not a user edit — a phantom timestamp "
                         + "could win the next merge and overwrite a newer remote DOB")
            XCTAssertNil(defaults.data(forKey: "profile.fieldTimestamps"),
                         "Migration must not persist field timestamps at all")
        }
    }

    func testMigrationLeavesExistingFieldTimestampsUntouched() throws {
        try withProfileDefaults {
            let defaults = UserDefaults.standard
            defaults.set(Calendar.current.date(
                from: DateComponents(year: 1990, month: 5, day: 12))!,
                forKey: "profile.dateOfBirth")
            let stamps = try JSONSerialization.data(withJSONObject: ["weightKg": 1234.0])
            defaults.set(stamps, forKey: "profile.fieldTimestamps")

            let store = ProfileStore()

            XCTAssertEqual(store.fieldTimestamps["weightKg"], 1234.0)
            XCTAssertNil(store.fieldTimestamps["dateOfBirth"])
            XCTAssertEqual(defaults.data(forKey: "profile.fieldTimestamps"), stamps,
                           "Pre-existing edit stamps must reach the next merge byte-for-byte")
        }
    }

    func testStoredIsoExportsVerbatim_noZoneResampling() throws {
        try withProfileDefaults {
            UserDefaults.standard.set("1992-02-29", forKey: "profile.dateOfBirth")

            let doc = ProfileStore().syncDocument()

            XCTAssertEqual(doc.fields.dateOfBirth, "1992-02-29",
                           "The wire day is the stored civil string — a leap day most sensitive "
                           + "to the old millis re-anchor drift")
        }
    }

    func testPre146AgeOnlyDerivesIsoAndMirrorsAge() throws {
        try withProfileDefaults {
            let defaults = UserDefaults.standard
            defaults.set(40, forKey: "profile.age")

            let store = ProfileStore()

            XCTAssertEqual(store.age, 40)
            XCTAssertTrue(ProfileDateStamp.isValidISO(store.dateOfBirthISO))
            XCTAssertEqual(defaults.object(forKey: "profile.age") as? Int, 40,
                           "The legacy Int stays mirrored for readers of older backups")
        }
    }

    func testDateShimRoundTripsForPickers() throws {
        try withProfileDefaults {
            let store = ProfileStore()
            let picked = Calendar.current.date(
                from: DateComponents(year: 1985, month: 1, day: 1))!
            store.dateOfBirth = picked

            XCTAssertEqual(store.dateOfBirthISO, "1985-01-01")
            XCTAssertEqual(Calendar.current.dateComponents(
                [.year, .month, .day], from: store.dateOfBirth),
                DateComponents(year: 1985, month: 1, day: 1))
        }
    }

    func testApplyDropsImpossibleDay_validatesBeforeWriting() throws {
        try withProfileDefaults {
            let defaults = UserDefaults.standard
            defaults.set("1990-05-12", forKey: "profile.dateOfBirth")
            let store = ProfileStore()
            var doc = ProfileDocument(
                fields: ProfileFields(dateOfBirth: "1990-02-31"),
                fieldTimestamps: [:], updatedAt: 0)
            // `Calendar.date(from:)` would leniently normalize Feb 31 into March — the strict
            // round-trip validator must reject it before it reaches storage.
            store.apply(doc)
            XCTAssertEqual(store.dateOfBirthISO, "1990-05-12",
                           "An impossible day must never reach storage")

            doc = ProfileDocument(
                fields: ProfileFields(dateOfBirth: "1980-11-03"),
                fieldTimestamps: [:], updatedAt: 0)
            store.apply(doc)
            XCTAssertEqual(store.dateOfBirthISO, "1980-11-03")
        }
    }

    func testIsValidISO_strictShape() {
        XCTAssertTrue(ProfileDateStamp.isValidISO("1992-02-29"))
        XCTAssertTrue(ProfileDateStamp.isValidISO("1990-05-12"))
        XCTAssertFalse(ProfileDateStamp.isValidISO("1990-02-31"),
                       "A day that doesn't exist must fail, not normalize")
        XCTAssertFalse(ProfileDateStamp.isValidISO("1990-2-3"))
        XCTAssertFalse(ProfileDateStamp.isValidISO("not-a-date"))
        XCTAssertFalse(ProfileDateStamp.isValidISO(""))
    }
}
