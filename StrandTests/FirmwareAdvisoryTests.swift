import XCTest
@testable import Strand

/// Pins the strap-locking-firmware check. Kotlin twin: `FirmwareAdvisoryTest`.
///
/// 50.43.1.0/50.43.2.0 are the WHOOP builds reported to lock the strap to the official app and force
/// an auto-update; a user on either build needs the warning BEFORE they open the official app, which
/// is why the Devices card flags it rather than the release notes.
final class FirmwareAdvisoryTests: XCTestCase {

    func testTheTwoReportedBuildsAreFlagged() {
        XCTAssertTrue(FirmwareAdvisory.isLockRisk("50.43.1.0"))
        XCTAssertTrue(FirmwareAdvisory.isLockRisk("50.43.2.0"))
    }

    func testNeighbouringAndUnverifiedBuildsAreNotFlagged() {
        // A 50.43.x patch build we have no report on must NOT flag — the warning is only honest while
        // it names verified builds.
        XCTAssertFalse(FirmwareAdvisory.isLockRisk("50.43.3.0"))
        XCTAssertFalse(FirmwareAdvisory.isLockRisk("50.43.0.0"))
        XCTAssertFalse(FirmwareAdvisory.isLockRisk("50.42.1.0"))
        XCTAssertFalse(FirmwareAdvisory.isLockRisk("51.0.0.0"))
        XCTAssertFalse(FirmwareAdvisory.isLockRisk("41.17.6.0")) // the 4.0 build in FirmwareAttributionTests
    }

    func testUnknownOrBlankFirmwareNeverFlags() {
        XCTAssertFalse(FirmwareAdvisory.isLockRisk(nil))
        XCTAssertFalse(FirmwareAdvisory.isLockRisk(""))
        XCTAssertFalse(FirmwareAdvisory.isLockRisk("   "))
    }

    func testSurroundingWhitespaceStillMatches() {
        // DIS strings can arrive with edge whitespace; trimming must happen before the set lookup.
        XCTAssertTrue(FirmwareAdvisory.isLockRisk(" 50.43.1.0 "))
    }
}
