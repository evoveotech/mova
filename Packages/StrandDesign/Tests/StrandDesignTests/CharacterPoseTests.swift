import XCTest
@testable import StrandDesign

final class CharacterPoseTests: XCTestCase {

    private func pointCount(_ path: CGPath) -> Int {
        var n = 0
        path.applyWithBlock { _ in n += 1 }
        return n
    }

    func testMoodFollowsTheChargeBands() {
        XCTAssertEqual(CharacterMood.forCharge(0), .low)
        XCTAssertEqual(CharacterMood.forCharge(33.9), .low)
        XCTAssertEqual(CharacterMood.forCharge(34), .steady)
        XCTAssertEqual(CharacterMood.forCharge(66.9), .steady)
        XCTAssertEqual(CharacterMood.forCharge(67), .ready)
        XCTAssertEqual(CharacterMood.forCharge(nil), .steady, "a missing score must not look like a bad one")
    }

    /// A small change in Charge must be a small change in posture: no jump anywhere on the scale.
    func testPostureIsContinuousAcrossCharge() {
        for c in NeoCharacter.allCases {
            var last = CharacterPose.forCharge(0, character: c)
            for step in 1...1000 {
                let next = CharacterPose.forCharge(Double(step) / 10, character: c)
                XCTAssertLessThan(abs(next.neckTip.x - last.neckTip.x), 0.3)
                XCTAssertLessThan(abs(next.neckTip.y - last.neckTip.y), 0.3)
                XCTAssertLessThan(abs(next.arms - last.arms), 0.5)
                last = next
            }
        }
    }

    func testChargeEndsReachTheNamedPoses() {
        for c in NeoCharacter.allCases {
            XCTAssertEqual(CharacterPose.forCharge(10, character: c), .named(.low, for: c))
            XCTAssertEqual(CharacterPose.forCharge(50, character: c), .named(.steady, for: c))
            XCTAssertEqual(CharacterPose.forCharge(100, character: c), .named(.ready, for: c))
        }
    }

    /// Core Animation can only morph outlines that keep the same number of points.
    func testOutlinesKeepTheirPointCountInEveryPose() {
        for c in NeoCharacter.allCases {
            let steady = CharacterPose.named(.steady, for: c)
            for mood in CharacterMood.allCases {
                let p = CharacterPose.named(mood, for: c)
                XCTAssertEqual(pointCount(p.neckOutline()), pointCount(steady.neckOutline()))
                XCTAssertEqual(pointCount(p.eyeOutline(at: .zero)), pointCount(steady.eyeOutline(at: .zero)))
                XCTAssertEqual(pointCount(p.lidLine(at: .zero)), pointCount(steady.lidLine(at: .zero)))
                XCTAssertEqual(pointCount(p.mouthLine()), pointCount(steady.mouthLine()))
                XCTAssertFalse(p.eyeOutline(at: .zero).boundingBox.width.isNaN)
            }
        }
    }

    func testEveryPieceOfArtDraws() {
        var pieces = [CharacterArt.Figure.leg(112), CharacterArt.Figure.tailAndBody, CharacterArt.Figure.shoulder,
                      CharacterArt.Figure.scarf, CharacterArt.Figure.jaw, CharacterArt.Figure.head, CharacterArt.Figure.worry,
                      CharacterArt.Figure.band, CharacterArt.Figure.cap, CharacterArt.Figure.hat, CharacterArt.Figure.wing,
                      CharacterArt.quilt, CharacterArt.scarf, CharacterArt.band, CharacterArt.cap, CharacterArt.hat,
                      CharacterArt.sweat, CharacterArt.speed, CharacterArt.heart, CharacterArt.spark] + CharacterArt.snores + CharacterArt.confetti
        for c in NeoCharacter.allCases where c != .goose {
            let u = CharacterArt.upright(c)
            pieces += u.legs + u.arms + u.ears + [u.torso, u.head, u.nose] + [u.tail, u.jaw, u.mane].compactMap { $0 }
        }
        for piece in pieces {
            XCTAssertFalse(piece.bounds.isNull || piece.bounds.isEmpty)
            XCTAssertNotNil(piece.image(scale: 2))
        }
    }

    /// A laughing eye arches up; a sleeping one hangs down. Both must morph from an open eye.
    func testHappyEyesArchUpwards() {
        var asleep = CharacterPose(), happy = CharacterPose()
        asleep.lid = 1
        happy.lid = 1; happy.joy = 1
        func middle(_ p: CharacterPose) -> CGFloat { p.lidLine(at: .zero).boundingBoxOfPath.midY }
        XCTAssertGreaterThan(middle(asleep), 5.5)
        XCTAssertLessThan(middle(happy), 4)
        XCTAssertEqual(pointCount(happy.lidLine(at: .zero)), pointCount(asleep.lidLine(at: .zero)))
    }

    func testPathParserHandlesRelativeAndShorthandCommands() {
        XCTAssertEqual(ArtPath.parse("M54 82 h16 l-16 17 h16").boundingBoxOfPath, CGRect(x: 54, y: 82, width: 16, height: 17))
        XCTAssertEqual(ArtPath.parse("M6 150 H30 M-8 178 H22").boundingBoxOfPath, CGRect(x: -8, y: 150, width: 38, height: 28))
    }

    func testUnknownStoredCharacterFallsBackToTheGoose() {
        XCTAssertEqual(NeoCharacter.resolve("dragon"), .goose)
        XCTAssertEqual(NeoCharacter.resolve("fox"), .fox)
    }
}
