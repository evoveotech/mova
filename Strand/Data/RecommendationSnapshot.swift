import Foundation
import Combine
import StrandAnalytics

/// Device-private evidence that can be rebuilt from a WHOOP export.
/// Kotlin twin: `com.mova.data.RecommendationSnapshot` (spec 019, ported for
/// spec 029 / roadmap F3).
///
/// A small JSON document (`format: 1`, ≤31 newest nights) in the no-backup
/// app-support area. `withMutation` serializes the WHOOP import's
/// clear→upsert→replace sequence; `expectedRevision` guards keep a stale
/// import pass from clobbering a newer one. Not synced, not in `.movabak` —
/// derived state by design.
enum RecommendationSnapshot {
    static let FORMAT = 1
    static let MAX_NIGHTS = 31

    /// Kotlin `changes` / `revision` — increments on EVERY replace or clear
    /// (even a failed write), so readers re-validate. Combine subject so the
    /// Today card re-evaluates without polling the file.
    private static let revisionSubject = CurrentValueSubject<Int, Never>(0)
    static var revision: Int { revisionSubject.value }
    static var revisionPublisher: AnyPublisher<Int, Never> { revisionSubject.eraseToAnyPublisher() }

    /// Kotlin `withMutation` — serializes the whole import pass (the Kotlin
    /// `Mutex`). Actor isolation gives the same suspend-aware semantics.
    static func withMutation<T>(_ body: () async throws -> T) async rethrows -> T {
        try await gate.withMutation(body)
    }

    /// Kotlin `readable` — a failed write flips the snapshot unreadable until
    /// the next successful replace (never a partial document).
    private(set) static var readable = true
    private static let lock = NSLock()

    private static var fileURL: URL? {
        testFileURL ?? (try? StorePaths.recommendationSnapshotFile())
    }

    /// XCTest seam (`@testable`): point the snapshot at a temp file so tests
    /// never touch the real device evidence document.
    static var testFileURL: URL? = nil

    /// Kotlin `replace`. Writes newest-first-trimmed nights sorted by wakeDay,
    /// `acceptedAt` (epoch ms) and `dailyDeliveryAllowed` (spec 030 — stamped from
    /// `DailyGuidanceAlerts.allowedAtAcceptance()`, like the Kotlin call).
    static func replace(_ nights: [DailyRecommendations.Night], expectedRevision: Int? = nil) {
        lock.lock(); defer { lock.unlock() }
        if let expectedRevision, expectedRevision != revisionSubject.value { return }
        let rows: [[String: Any]] = nights
            .sorted { $0.wakeDay < $1.wakeDay }
            .suffix(MAX_NIGHTS)
            .map { night in
                [
                    "source": night.sourceId,
                    "day": night.wakeDay,
                    "start": night.startedAt,
                    "end": night.endedAt,
                    "asleep": night.asleepMinutes as Any,
                    "need": night.needMinutes as Any,
                    "hrv": night.hrv as Any,
                    "rhr": night.restingHr as Any,
                ]
            }
        let document: [String: Any] = [
            "format": FORMAT,
            "nights": rows,
            "acceptedAt": Int(Date().timeIntervalSince1970 * 1000),
            // Kotlin `DailyGuidanceAlerts.allowedAtAcceptance(context)` — the opt-in +
            // authorization answer at the moment the nights were accepted (spec 030).
            "dailyDeliveryAllowed": DailyGuidanceAlerts.allowedAtAcceptance(),
        ]
        var ok = false
        if let url = fileURL {
            do {
                let data = try JSONSerialization.data(withJSONObject: document)
                try data.write(to: url, options: .atomic)
                var mutable = url
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try? mutable.setResourceValues(values)
                ok = true
            } catch {
                try? FileManager.default.removeItem(at: url)
            }
        }
        readable = ok
        revisionSubject.value += 1
        // Kotlin `if (readable) DailyGuidanceAlerts.recheck(context)` — a successful
        // replace kicks the delivery gate; the recheck itself re-reads the store.
        if readable { DailyGuidanceAlerts.recheck() }
    }

    /// Kotlin `clear` — deletes the document; returns the new revision, or nil
    /// when the guard rejects.
    @discardableResult
    static func clear(expectedRevision: Int? = nil) -> Int? {
        lock.lock(); defer { lock.unlock() }
        if let expectedRevision, expectedRevision != revisionSubject.value { return nil }
        if let url = fileURL { try? FileManager.default.removeItem(at: url) }
        readable = !(fileURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false)
        revisionSubject.value += 1
        return revisionSubject.value
    }

    /// Kotlin `read`.
    static func read() -> [DailyRecommendations.Night] { document().nights }

    /// Kotlin `Document` — the parsed snapshot.
    struct Document {
        let nights: [DailyRecommendations.Night]
        var acceptedAt: Date? = nil
        var dailyDeliveryAllowed = false
    }

    /// Kotlin `document` — fail-closed: unreadable file, unreadable JSON,
    /// wrong format or over-cap rows all yield an empty document.
    static func document() -> Document {
        lock.lock(); defer { lock.unlock() }
        guard readable, let url = fileURL,
              let data = try? Data(contentsOf: url),
              let document = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              document["format"] as? Int == FORMAT,
              let rows = document["nights"] as? [[String: Any]],
              rows.count <= MAX_NIGHTS else { return Document(nights: []) }
        let nights = rows.map { row -> DailyRecommendations.Night in
            DailyRecommendations.Night(
                sourceId: row["source"] as? String ?? "",
                wakeDay: row["day"] as? String ?? "",
                startedAt: (row["start"] as? NSNumber)?.intValue ?? 0,
                endedAt: (row["end"] as? NSNumber)?.intValue ?? 0,
                asleepMinutes: finite(row["asleep"]),
                needMinutes: finite(row["need"]),
                hrv: finite(row["hrv"]),
                restingHr: (row["rhr"] as? NSNumber).flatMap { $0.intValue > 0 ? $0.intValue : nil })
        }
        let acceptedAt = (document["acceptedAt"] as? NSNumber)
            .flatMap { $0.int64Value >= 0 ? Date(timeIntervalSince1970: Double($0.int64Value) / 1000) : nil }
        return Document(nights: nights, acceptedAt: acceptedAt,
                        dailyDeliveryAllowed: document["dailyDeliveryAllowed"] as? Bool ?? false)
    }

    /// Kotlin `row.optDouble(k).takeIf(Double::isFinite)` — absent/NaN/NSNull
    /// all become nil.
    private static func finite(_ any: Any?) -> Double? {
        (any as? NSNumber).flatMap { $0.doubleValue.isFinite ? $0.doubleValue : nil }
    }
}

/// Kotlin `RecommendationSnapshot.mutation` (the Mutex): serializes the
/// import's clear→replace sequence across concurrent passes. An actor gives
/// the same semantics without holding a thread across `await`.
private actor SnapshotMutationGate {
    func withMutation<T>(_ body: () async throws -> T) async rethrows -> T {
        try await body()
    }
}

private let gate = SnapshotMutationGate()
