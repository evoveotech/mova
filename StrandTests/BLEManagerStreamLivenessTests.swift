import XCTest
import WhoopProtocol
@testable import Strand

/// #2413: the keep-alive liveness fuse ("bounce a link that streams nothing") used to key on
/// `lastDataAt`, which `didUpdateValueFor` refreshed for EVERY inbound value — including replies
/// to our own reads and command acks. A strap whose push path was dead but which still answered
/// commands (the 2027-01-02 field capture: 5.5 h of `nothing-banked` timeouts while battery reads
/// and command acks kept landing) therefore refreshed the fuse's clock on every poll and never
/// got bounced. These pin the two halves of the fix: which inbound traffic feeds the stream
/// clock, and when the bounce is allowed to fire.
///
/// Kotlin twin: `StreamLivenessTest` — the decisions are required to agree.
final class BLEManagerStreamLivenessTests: XCTestCase {

    // MARK: - Feed rule: what counts as strap-pushed traffic

    /// A command reply — the exact traffic a wedged strap kept producing — must NOT feed the
    /// clock, or the fuse eats its own maintenance chatter and can never fire.
    func testCommandResponseDoesNotFeedTheStreamClock() {
        XCTAssertFalse(frameFeedsStreamLiveness("COMMAND_RESPONSE"))
    }

    /// Every real data frame proves the push path works: offload records, events, realtime,
    /// metadata, console narration.
    func testDataFramesFeedTheStreamClock() {
        for type in ["HISTORICAL_DATA", "METADATA", "EVENT", "REALTIME_DATA",
                     "REALTIME_RAW_DATA", "CONSOLE_LOGS"] {
            XCTAssertTrue(frameFeedsStreamLiveness(type), "\(type) should feed the stream clock")
        }
    }

    /// An unclassifiable frame is still bytes the strap transmitted — it counts.
    func testUnclassifiableFrameStillFeedsTheStreamClock() {
        XCTAssertTrue(frameFeedsStreamLiveness(nil))
        XCTAssertTrue(frameFeedsStreamLiveness("type99"))
    }

    /// The seam classification works on real bytes: a WHOOP4 COMMAND_RESPONSE (type 36 at [4])
    /// and a puffin COMMAND_RESPONSE (type 38 at [8]) are both recognised — the 5/MG wedge that
    /// prompted this fix answered commands on the puffin channel.
    func testFrameTypePeeksIdentifyCommandResponsesOnBothFamilies() {
        // WHOOP4: SOF + len(2) + crc8 + type36 + seq + cmd + pad to the 11-byte minimum + crc32(4).
        let w4Response: [UInt8] = [0xAA, 0x0B, 0x00, 0x00, 36, 0x00, 0x16, 0x00, 0x00, 0x00, 0x00]
        XCTAssertEqual(frameTypeName(w4Response, family: .whoop4), "COMMAND_RESPONSE")
        XCTAssertFalse(frameFeedsStreamLiveness(frameTypeName(w4Response, family: .whoop4)))
        // 5/MG: 8-byte puffin envelope + type38 + seq + cmd + pad to the 13-byte minimum + crc32(4).
        let mgResponse: [UInt8] = [0xAA, 0x11, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 38, 0x00, 0x16, 0x00, 0x00]
        XCTAssertEqual(frameTypeName(mgResponse, family: .whoop5), "COMMAND_RESPONSE")
        XCTAssertFalse(frameFeedsStreamLiveness(frameTypeName(mgResponse, family: .whoop5)))
        // …and a type-48 EVENT on each family does feed.
        var w4Event = w4Response; w4Event[4] = 48
        var mgEvent = mgResponse; mgEvent[8] = 48
        XCTAssertTrue(frameFeedsStreamLiveness(frameTypeName(w4Event, family: .whoop4)))
        XCTAssertTrue(frameFeedsStreamLiveness(frameTypeName(mgEvent, family: .whoop5)))
    }

    // MARK: - Bounce decision

    /// The incident itself: stream silent past the fuse, no prior bounce → bounce.
    func testSilencePastTheFuseBounces() {
        XCTAssertTrue(shouldBounceForStreamSilence(
            backfilling: false, streamSilentFor: 601, bounceFuse: 600,
            secondsSinceLastBounce: nil, minBounceInterval: 900))
        XCTAssertTrue(shouldBounceForStreamSilence(
            backfilling: false, streamSilentFor: 121, bounceFuse: 120,
            secondsSinceLastBounce: nil, minBounceInterval: 900))
    }

    /// Inside the fuse window the link is left alone — the at-rest HR lull #580/#1414 widened
    /// the 5/MG fuse for.
    func testSilenceInsideTheFuseDoesNotBounce() {
        XCTAssertFalse(shouldBounceForStreamSilence(
            backfilling: false, streamSilentFor: 600, bounceFuse: 600,
            secondsSinceLastBounce: nil, minBounceInterval: 900))
        XCTAssertFalse(shouldBounceForStreamSilence(
            backfilling: false, streamSilentFor: 119, bounceFuse: 120,
            secondsSinceLastBounce: nil, minBounceInterval: 900))
    }

    /// Never bounce mid-offload — the session's own idle watchdog owns the link while it runs.
    func testNeverBouncesMidOffload() {
        XCTAssertFalse(shouldBounceForStreamSilence(
            backfilling: true, streamSilentFor: 10_000, bounceFuse: 120,
            secondsSinceLastBounce: nil, minBounceInterval: 900))
    }

    /// A strap that stays wedged after a re-bond is retried, not thrashed: inside the throttle
    /// window no second bounce fires…
    func testRebounceIsThrottled() {
        XCTAssertFalse(shouldBounceForStreamSilence(
            backfilling: false, streamSilentFor: 700, bounceFuse: 600,
            secondsSinceLastBounce: 899, minBounceInterval: 900))
    }

    /// …but once the throttle window has elapsed the fuse may fire again — a permanently wedged
    /// strap still gets a bounce every 15 min rather than never.
    func testBounceRefiresAfterTheThrottleWindow() {
        XCTAssertTrue(shouldBounceForStreamSilence(
            backfilling: false, streamSilentFor: 700, bounceFuse: 600,
            secondsSinceLastBounce: 900, minBounceInterval: 900))
    }

    /// The production constant is the Kotlin twin's value — pin it so the two can't drift.
    func testThrottleConstantMatchesTheKotlinTwin() {
        XCTAssertEqual(BLEManager.streamBounceMinIntervalSeconds, 15 * 60)
    }
}
