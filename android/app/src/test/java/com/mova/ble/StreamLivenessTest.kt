package com.mova.ble

import com.mova.ble.WhoopBleClient.Companion.frameFeedsStreamLiveness
import com.mova.ble.WhoopBleClient.Companion.shouldBounceForStreamSilence
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * #2413: the keep-alive stall fuse ("bounce a link that streams nothing") used to key on
 * `lastDataAtMs`, which `onInbound` refreshed for EVERY inbound value — including replies to our
 * own reads and command acks. A strap whose push path was dead but which still answered commands
 * (the 2027-01-02 field capture: 5.5 h of `nothing-banked` timeouts while battery reads and
 * command acks kept landing) therefore refreshed the fuse's clock on every poll and never got
 * bounced. These pin the two halves of the fix: which inbound traffic feeds the stream clock,
 * and when the bounce is allowed to fire.
 *
 * Swift twin: `BLEManagerStreamLivenessTests` — the decisions are required to agree.
 */
class StreamLivenessTest {

    // MARK: Feed rule — what counts as strap-pushed traffic

    // A command reply — the exact traffic a wedged strap kept producing — must NOT feed the
    // clock, or the fuse eats its own maintenance chatter and can never fire.
    @Test fun commandResponseDoesNotFeedTheStreamClock() {
        assertFalse(frameFeedsStreamLiveness("COMMAND_RESPONSE"))
    }

    // Every real data frame proves the push path works: offload records, events, realtime,
    // metadata, console narration.
    @Test fun dataFramesFeedTheStreamClock() {
        for (type in listOf(
            "HISTORICAL_DATA", "METADATA", "EVENT", "REALTIME_DATA",
            "REALTIME_RAW_DATA", "CONSOLE_LOGS",
        )) {
            assertTrue("$type should feed the stream clock", frameFeedsStreamLiveness(type))
        }
    }

    // An unclassifiable frame is still bytes the strap transmitted — it counts.
    @Test fun unclassifiableFrameStillFeedsTheStreamClock() {
        assertTrue(frameFeedsStreamLiveness(null))
        assertTrue(frameFeedsStreamLiveness("type99"))
    }

    // MARK: Bounce decision

    // The incident itself: stream silent past the fuse, no prior bounce -> bounce.
    @Test fun silencePastTheFuseBounces() {
        assertTrue(
            shouldBounceForStreamSilence(
                backfilling = false, streamSilentMs = 601_000, bounceFuseMs = 600_000,
                sinceLastBounceMs = null, minBounceIntervalMs = 900_000,
            ),
        )
        assertTrue(
            shouldBounceForStreamSilence(
                backfilling = false, streamSilentMs = 121_000, bounceFuseMs = 120_000,
                sinceLastBounceMs = null, minBounceIntervalMs = 900_000,
            ),
        )
    }

    // Inside the fuse window the link is left alone — the at-rest HR lull #580/#1414 widened
    // the 5/MG fuse for.
    @Test fun silenceInsideTheFuseDoesNotBounce() {
        assertFalse(
            shouldBounceForStreamSilence(
                backfilling = false, streamSilentMs = 600_000, bounceFuseMs = 600_000,
                sinceLastBounceMs = null, minBounceIntervalMs = 900_000,
            ),
        )
        assertFalse(
            shouldBounceForStreamSilence(
                backfilling = false, streamSilentMs = 119_000, bounceFuseMs = 120_000,
                sinceLastBounceMs = null, minBounceIntervalMs = 900_000,
            ),
        )
    }

    // Never bounce mid-offload — the session's own idle watchdog owns the link while it runs.
    @Test fun neverBouncesMidOffload() {
        assertFalse(
            shouldBounceForStreamSilence(
                backfilling = true, streamSilentMs = 10_000_000, bounceFuseMs = 120_000,
                sinceLastBounceMs = null, minBounceIntervalMs = 900_000,
            ),
        )
    }

    // A strap that stays wedged after a re-bond is retried, not thrashed: inside the throttle
    // window no second bounce fires…
    @Test fun rebounceIsThrottled() {
        assertFalse(
            shouldBounceForStreamSilence(
                backfilling = false, streamSilentMs = 700_000, bounceFuseMs = 600_000,
                sinceLastBounceMs = 899_000, minBounceIntervalMs = 900_000,
            ),
        )
    }

    // …but once the throttle window has elapsed the fuse may fire again — a permanently wedged
    // strap still gets a bounce every 15 min rather than never.
    @Test fun bounceRefiresAfterTheThrottleWindow() {
        assertTrue(
            shouldBounceForStreamSilence(
                backfilling = false, streamSilentMs = 700_000, bounceFuseMs = 600_000,
                sinceLastBounceMs = 900_000, minBounceIntervalMs = 900_000,
            ),
        )
    }
}
