import Foundation
import Combine
#if canImport(HealthKit)
import HealthKit
#endif

// MARK: - WatchLiveHR — the watch's own live heart rate
//
// This is the one number the watch measures itself rather than receiving from the phone: the wrist's
// current heart rate, read from HealthKit via a streaming HKAnchoredObjectQuery. It is GUARDED at every
// step. If HealthKit is unavailable or the user denied heart-rate read access, `bpm` stays nil and
// `denied` flips true so the glance can honestly show "HR unavailable" instead of a fake number.
//
// We deliberately keep this lightweight: an anchored query that delivers the newest samples while the app
// is foregrounded, no HKWorkoutSession. A full session (and the higher-fidelity in-workout stream) is M4.
final class WatchLiveHR: ObservableObject {

    /// The most recent heart rate in whole BPM, or nil if we have no reading yet.
    @Published private(set) var bpm: Int?
    /// True once we know HealthKit is unavailable or read access was denied. Drives "HR unavailable".
    @Published private(set) var denied: Bool = false

    /// The RETURN CHANNEL (watch → phone): every sample the stream delivers —
    /// not only the latest — is buffered here and handed to `onSamples` in
    /// batches. The phone writes them into `hrSample` under the apple-health
    /// source, where the day-owner resolver and `StrainScorer` pick them up:
    /// a watch-only user gets near-live Effort for today instead of waiting on
    /// HealthKit's hourly background delivery. Watch → phone only; the phone's
    /// snapshot push is unaffected.
    var onSamples: ([(ts: Int, bpm: Int)]) -> Void = { _ in }

    /// How many wrist samples must be pending before they are handed to the
    /// forwarder. Each `transferUserInfo` is a queued radio wake on the watch
    /// side, so individual samples are never forwarded alone.
    static let forwardBatchSize = 20
    private var pending: [(ts: Int, bpm: Int)] = []

    #if canImport(HealthKit)
    private let store = HKHealthStore()
    private let hrType = HKQuantityType.quantityType(forIdentifier: .heartRate)
    private var query: HKAnchoredObjectQuery?
    private let bpmUnit = HKUnit.count().unitDivided(by: .minute())
    #endif

    /// Ask for permission (idempotent) and start streaming. Call when the glance appears.
    func start() {
        #if canImport(HealthKit)
        guard HKHealthStore.isHealthDataAvailable(), let hrType else {
            denied = true
            return
        }
        // Read-only — we never write HR from the watch. If the user declines, the streaming query simply
        // returns no samples and we surface "HR unavailable".
        store.requestAuthorization(toShare: [], read: [hrType]) { [weak self] granted, _ in
            guard let self else { return }
            DispatchQueue.main.async {
                if granted {
                    self.beginStreaming()
                } else {
                    self.denied = true
                }
            }
        }
        #else
        denied = true
        #endif
    }

    /// Tear the query down when the glance disappears so we are not streaming HR in the background.
    /// The pending return-channel batch is flushed first — a half-full buffer
    /// is still real wrist data the phone never got.
    func stop() {
        #if canImport(HealthKit)
        if let query { store.stop(query) }
        query = nil
        #endif
        flushPending()
    }

    /// Hand the buffered samples to the forwarder and clear the buffer. Called
    /// on the main queue only (all mutation of `pending` funnels through the
    /// main-actor hop in `handle`).
    private func flushPending() {
        guard !pending.isEmpty else { return }
        let batch = pending
        pending.removeAll(keepingCapacity: true)
        onSamples(batch)
    }

    #if canImport(HealthKit)
    private func beginStreaming() {
        guard let hrType, query == nil else { return }
        // Anchored query: an initial results handler plus an updateHandler that fires as new samples land,
        // so the readout tracks the wrist live while the screen is on.
        //
        // spec 036 FR-17: `anchor: nil` + `HKObjectQueryNoLimit` made the INITIAL delivery decode the
        // whole HK heart-rate store per glance open — then `handle` mapped all of it into the phone
        // forward buffer. A limited anchored query returns the MOST RECENT `limit` samples and sets the
        // anchor after them, which is exactly what a live readout plus a forward batch wants: bound the
        // initial delivery to one batch and let the updateHandler stream from there.
        let q = HKAnchoredObjectQuery(type: hrType,
                                      predicate: nil,
                                      anchor: nil,
                                      limit: Self.forwardBatchSize) { [weak self] _, samples, _, _, _ in
            self?.handle(samples)
        }
        q.updateHandler = { [weak self] _, samples, _, _, _ in
            self?.handle(samples)
        }
        query = q
        store.execute(q)
    }

    /// Pull the newest sample out of a batch and publish its BPM; buffer EVERY
    /// sample for the phone-side forward. Reads can arrive on a background
    /// queue, so all state mutation happens on the main actor (the buffer is
    /// appended and flushed only there, so it needs no lock).
    private func handle(_ samples: [HKSample]?) {
        guard let batch = samples as? [HKQuantitySample], !batch.isEmpty else { return }
        let latest = batch.max(by: { $0.endDate < $1.endDate })
        let rounded = latest.map { Int($0.quantity.doubleValue(for: bpmUnit).rounded()) }
        let rows: [(ts: Int, bpm: Int)] = batch.compactMap { s in
            let v = s.quantity.doubleValue(for: bpmUnit)
            guard v >= 1, v <= 300 else { return nil }
            return (Int(s.startDate.timeIntervalSince1970), Int(v.rounded()))
        }
        DispatchQueue.main.async {
            if let rounded {
                self.bpm = rounded
                self.denied = false
            }
            self.pending.append(contentsOf: rows)
            if self.pending.count >= Self.forwardBatchSize { self.flushPending() }
        }
    }
    #endif
}
