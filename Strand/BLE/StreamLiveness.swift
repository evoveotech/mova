import Foundation

/// #2413: the keep-alive liveness fuse exists to bounce a link that looks connected but delivers
/// no data — yet its clock was fed by EVERY inbound byte, including replies to work the app itself
/// requested. A strap wedged exactly as the 2027-01-02 field capture showed (all unsolicited
/// traffic dead — no HR notifications, no EVENTs, no console lines, no offload frames — while
/// command acks, battery reads and RSSI reads kept answering for 5.5 h) refreshed the fuse's
/// clock on every ~60 s poll, so the fuse could never fire and the link was held indefinitely.
///
/// The fix is a second clock, `lastStreamDataAt`, fed ONLY by traffic that proves the strap's
/// push path is alive. What feeds it:
///
///  - `0x2A37` heart-rate notifications — that characteristic is subscribed, never read, so every
///    callback on it is unsolicited;
///  - any complete routed frame that is NOT a `COMMAND_RESPONSE` (EVENT, REALTIME_DATA,
///    HISTORICAL_DATA, METADATA, CONSOLE_LOGS, the puffin aliases, …). Command responses are
///    replies to our own writes: they prove the link still answers, not that it streams.
///
/// What deliberately does NOT feed it:
///
///  - `0x2A19` battery and DIS values — those arrive as read RESPONSES to our own polls, and a
///    read response is indistinguishable from a notification in `didUpdateValueFor` without
///    pending-read bookkeeping the feed is not worth (HR + frames dominate the signal anyway);
///  - RSSI reads (a different callback, equally solicited);
///  - `COMMAND_RESPONSE` frames, including the puffin type-38 alias `canonicalTypeName` folds in.
///
/// Kotlin twin: `WhoopBleClient.noteStreamData` / `onInbound` — same two feed rules, same
/// exclusions, so both platforms see the same link as healthy or wedged.
func frameFeedsStreamLiveness(_ typeName: String?) -> Bool {
    // nil = type unclassifiable (below family minimum / no SOF) — still inbound bytes the strap
    // transmitted, so it counts; only a positively-identified command reply is excluded.
    typeName != "COMMAND_RESPONSE"
}

/// The keep-alive's bounce decision, pure so StrandTests can pin it without a radio.
///
/// Bounce when ALL of these hold:
///  - `backfilling` is false — never abandon an offload mid-session; a session whose strap stops
///    serving frames ends by its own idle timeout first, and only then does silence accrue here
///    (the Kotlin twin gates the bounce behind the same `!backfilling`);
///  - `streamSilentFor` exceeds `bounceFuse` — the same per-family fuses the old any-inbound
///    clock used (120 s WHOOP 4 / 600 s 5/MG, which already encode each family's quiet tolerance);
///  - at least `minBounceInterval` since the last silence-bounce — a strap wedged strap-side
///    survives re-bonds, so without the throttle it would be bounced every fuse window forever.
///    Throttled, it is retried at a fixed, battery-cheap cadence instead.
func shouldBounceForStreamSilence(
    backfilling: Bool,
    streamSilentFor: TimeInterval,
    bounceFuse: TimeInterval,
    secondsSinceLastBounce: TimeInterval?,
    minBounceInterval: TimeInterval
) -> Bool {
    guard !backfilling, streamSilentFor > bounceFuse else { return false }
    return secondsSinceLastBounce == nil || secondsSinceLastBounce! >= minBounceInterval
}
