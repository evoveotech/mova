import Foundation
import WhoopStore
import StrandAnalytics

/// Kotlin twin: `com.mova.data.GuidanceEvidence` (spec 019, ported for spec 029).
///
/// The same source and intact-session checks serve Today and (on Android) the
/// background worker. The Kotlin flow re-emits on every `sleepSession` change;
/// the Swift side re-reads on the snapshot revision, the repository refresh
/// and the minute tick — the read itself is a single coherent snapshot.
struct GuidanceEvidence {
    let nights: [DailyRecommendations.Night]
    let acceptedAt: Date?
    /// Whether the snapshot carried nights for an imported source at all —
    /// distinct from `nights.isEmpty`, which also counts as empty after the
    /// intact-session filter drops invalidated rows.
    var hasSourceEvidence: Bool
    var dailyDeliveryAllowed = false

    /// Kotlin `evaluate` — pass-through to the versioned rule engine.
    func evaluate(now: Int, zone: TimeZone, day: String) -> DailyRecommendations.Result {
        DailyRecommendations.evaluate(asOf: now, zone: zone, guidanceDay: day, observations: nights)
    }

    /// Kotlin `eligibleAcceptance(optedIn, now)` — the acceptance stamp survives only
    /// when delivery was allowed at acceptance and it sits strictly inside
    /// `(optedIn, now]`. Stamps are epoch ms (Kotlin `Instant` precision).
    func eligibleAcceptance(optedIn: Int64, nowMs: Int64) -> Int64? {
        guard dailyDeliveryAllowed, let acceptedAt else { return nil }
        let ms = Int64(acceptedAt.timeIntervalSince1970 * 1000)
        return (ms > optedIn && ms <= nowMs) ? ms : nil
    }
}

/// Kotlin `intactGuidanceNights` — a snapshot night survives only while the
/// stored session it claims is still present, on the same device, unedited,
/// with an unadjusted onset and the same end. Any of those moving means the
/// evidence no longer describes reality.
func intactGuidanceNights(_ nights: [DailyRecommendations.Night],
                          sessions: [CachedSleepSession]) -> [DailyRecommendations.Night] {
    // Kotlin `associateBy` keeps the LAST row on a startTs collision.
    let byStart = Dictionary(sessions.map { ($0.startTs, $0) }, uniquingKeysWith: { _, b in b })
    return nights.filter { night in
        guard let stored = byStart[night.startedAt] else { return false }
        return stored.deviceId == night.sourceId && !stored.userEdited
            && stored.startTsAdjusted == nil && stored.endTs == night.endedAt
    }
}

/// Kotlin twin: `guidanceEvidence(context, repo, source)` as a one-shot read —
/// filter snapshot nights to the imported source set (`importedReadIds`, the
/// `importedSourceIdsFor` twin), then re-verify them against the stored sessions
/// in the span they claim. `hasSourceEvidence` distinguishes "no evidence for
/// this source" from "evidence was invalidated". Named `readGuidanceEvidence`
/// because `Repository.guidanceEvidence()` shadows a same-named free function.
func readGuidanceEvidence(store: WhoopStore, sourceIds: [String]) async -> GuidanceEvidence {
    let document = RecommendationSnapshot.document()
    let nights = document.nights.filter { sourceIds.contains($0.sourceId) }
    guard let first = nights.first else {
        return GuidanceEvidence(nights: [], acceptedAt: document.acceptedAt,
                                hasSourceEvidence: false,
                                dailyDeliveryAllowed: document.dailyDeliveryAllowed)
    }
    let sessions = (try? await store.recommendationSessions(
        deviceId: first.sourceId,
        from: nights.map(\.startedAt).min() ?? 0,
        to: nights.map(\.startedAt).max() ?? 0)) ?? []
    return GuidanceEvidence(nights: intactGuidanceNights(nights, sessions: sessions),
                            acceptedAt: document.acceptedAt,
                            hasSourceEvidence: true,
                            dailyDeliveryAllowed: document.dailyDeliveryAllowed)
}

// MARK: - Repository facade

extension Repository {

    /// One-shot evidence read for the Today card — Kotlin `guidanceEvidence(context, repo, source)`
    /// collected once. `importedReadIds` plays the Kotlin `activeDeviceId` +
    /// `importedSourceIdsFor` role: the active strap first, canonical `my-whoop` alongside.
    func guidanceEvidence() async -> GuidanceEvidence {
        guard let store = await storeHandle() else {
            return GuidanceEvidence(nights: [], acceptedAt: nil, hasSourceEvidence: false)
        }
        return await readGuidanceEvidence(store: store, sourceIds: importedReadIds)
    }
}
