import XCTest
import WhoopProtocol
@testable import StrandAnalytics

/// The SpO₂ empty-state reason decision — every cell of the (family × isOura × toggle) table,
/// pinned so the Kotlin twin's table cannot drift from it.
final class Spo2EmptyStateTests: XCTestCase {

    /// A positively-identified WHOOP 4.0 can never produce a % — the reason holds whichever way the
    /// toggle sits and whatever else the device is.
    func testWhoop4IsAlwaysStrapCannotReport() {
        for on in [false, true] {
            for oura in [false, true] {
                XCTAssertEqual(
                    Spo2EmptyState.reason(whoopFamily: .whoop4, activeIsOura: oura,
                                          candidateDisplayOn: on),
                    .strapCannotReport)
            }
        }
    }

    /// A 5/MG with the toggle OFF is told the estimate exists — naming the switch beats implying
    /// more nights (#1617).
    func testWhoop5ToggleOffNamesTheSwitch() {
        XCTAssertEqual(
            Spo2EmptyState.reason(whoopFamily: .whoop5, activeIsOura: false,
                                  candidateDisplayOn: false),
            .estimateAvailableOff)
    }

    /// Same device, toggle ON: it is a data gap now, not a capability claim.
    func testWhoop5ToggleOnIsADataGap() {
        XCTAssertEqual(
            Spo2EmptyState.reason(whoopFamily: .whoop5, activeIsOura: false,
                                  candidateDisplayOn: true),
            .estimateOnNoReading)
    }

    /// An Oura ring IS an estimate source (`nightlySpo2CeilingMean`'s ceiling@100 `0x6F` mean) even
    /// though `forRegistryDevice` returns nil for it — the flag, not the family, carries that fact.
    func testOuraIsAnEstimateSource() {
        XCTAssertEqual(
            Spo2EmptyState.reason(whoopFamily: nil, activeIsOura: true,
                                  candidateDisplayOn: false),
            .estimateAvailableOff)
        XCTAssertEqual(
            Spo2EmptyState.reason(whoopFamily: nil, activeIsOura: true,
                                  candidateDisplayOn: true),
            .estimateOnNoReading)
    }

    /// An unestablished family must NEVER get generation copy (#171/#1086): no claim a 4.0 can't
    /// produce, no promise of an estimate that may not exist.
    func testUnknownFamilyStaysGeneric() {
        for on in [false, true] {
            XCTAssertEqual(
                Spo2EmptyState.reason(whoopFamily: nil, activeIsOura: false,
                                      candidateDisplayOn: on),
                .generic)
        }
    }

    /// The raw red/IR pair is a v24 (WHOOP 4.0) decode ONLY: the 5/MG v18 layout has no such fields
    /// and Oura's `0x6F` never lands in those columns. Unknown stays unknown — a legacy "WHOOP"
    /// install could still be a 4.0.
    func testRawPairIsWhoop4Only() {
        XCTAssertEqual(Spo2EmptyState.rawCarriedByDevice(whoopFamily: .whoop4, activeIsOura: false), true)
        XCTAssertEqual(Spo2EmptyState.rawCarriedByDevice(whoopFamily: .whoop4, activeIsOura: true), true)
        XCTAssertEqual(Spo2EmptyState.rawCarriedByDevice(whoopFamily: .whoop5, activeIsOura: false), false)
        XCTAssertEqual(Spo2EmptyState.rawCarriedByDevice(whoopFamily: nil, activeIsOura: true), false)
        XCTAssertNil(Spo2EmptyState.rawCarriedByDevice(whoopFamily: nil, activeIsOura: false))
    }
}
