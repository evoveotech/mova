import XCTest
@testable import StrandDesign

final class NeoKitTests: XCTestCase {
    func testFractionIsHeldInsideTheRange() {
        XCTAssertEqual(NeoGraph.fraction(5, in: 0...10), 0.5)
        XCTAssertEqual(NeoGraph.fraction(-3, in: 0...10), 0)
        XCTAssertEqual(NeoGraph.fraction(30, in: 0...10), 1)
        XCTAssertEqual(NeoGraph.fraction(7, in: 7...7), 0.5)
        XCTAssertEqual(NeoGraph.fraction(.nan, in: 0...10), 0)
    }

    func testScaleKeepsTheSmallestBarVisible() {
        let s = NeoGraph.scale([95, 97, 98])
        XCTAssertGreaterThan(NeoGraph.fraction(95, in: s), 0.2)
        XCTAssertEqual(NeoGraph.fraction(98, in: s), 1)
        XCTAssertEqual(NeoGraph.scale([4, 8], fromZero: true), 0...8)
        XCTAssertEqual(NeoGraph.scale([]), 0...1)
        XCTAssertGreaterThan(NeoGraph.scale([0, 0], fromZero: true).upperBound, 0)
    }

    func testThinningAveragesInOrderAndKeepsGaps() {
        XCTAssertEqual(NeoGraph.thin([1, 3, nil, nil, 5, 7], to: 3), [2, nil, 6])
        XCTAssertEqual(NeoGraph.thin([1, 2], to: 5), [1, 2])
        XCTAssertEqual(NeoGraph.thin(Array(repeating: 4, count: 365), to: 30).count, 30)
    }

    func testSliderPlacesValueAgainstTheUsualRange() {
        let above = NeoUsualSlider(value: 64, usual: 48...60, hue: .charge)
        XCTAssertGreaterThan(above.position, above.usual.upperBound)
        let inside = NeoUsualSlider(value: 52, usual: 50...56, hue: .heart)
        XCTAssertTrue(inside.usual.contains(inside.position))
        let far = NeoUsualSlider(value: 500, usual: 50...56, hue: .heart)
        XCTAssertLessThanOrEqual(far.position, 1)
    }
}
