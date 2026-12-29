import Foundation
import StrandAnalytics

/// Join the raw rows before the importer projects them into date-keyed tables.
/// Kotlin twin: `com.mova.ingest.recommendationNights` (spec 019, ported for
/// spec 029 / roadmap F3).
///
/// The WHOOP export splits a physiological cycle's sleep facts across
/// `physiological_cycles.csv` (need, HRV, resting HR) and `sleeps.csv`
/// (onset attribution). The evaluator only trusts a night when both files
/// tell the SAME story: one non-nap sleep row whose (cycle start, wake)
/// pair identifies the cycle uniquely, its declared `sleep_onset` agreeing
/// when the cycle row carries one, and the cycle's `asleep_duration_min`
/// agreeing with the sleep row's when both are present. Anything ambiguous
/// yields no `Night` — evidence is never guessed.
internal func recommendationNights(
    cycles: CSVTable, sleeps: CSVTable, sourceId: String
) -> [DailyRecommendations.Night] {
    struct SleepKey: Hashable {
        let cycle: Int
        let wake: Int
    }
    struct SleepMatch: Equatable {
        let start: Int
        let asleep: Double?
    }
    /// Kotlin's `Triple(day, cycle, night)` — kept as a named struct because
    /// tuples carry no `Equatable` conformance for the `distinct()` step.
    struct CycleNight: Equatable {
        let day: String
        let cycle: Int?
        let night: DailyRecommendations.Night?
    }

    var mainSleeps: [SleepKey: [SleepMatch]] = [:]
    for row in sleeps.rows {
        // Kotlin `row.bool("nap") != false` rejects nil too — a sleep row must
        // carry an explicit non-nap marker to feed guidance evidence.
        guard row.bool("nap") == false else { continue }
        guard let start = row.evidenceTime("sleep_onset"),
              let cycle = row.evidenceTime("cycle_start_time"),
              let wake = row.evidenceTime("wake_onset"), start.seconds < wake.seconds else { continue }
        mainSleeps[SleepKey(cycle: cycle.seconds, wake: wake.seconds), default: []]
            .append(SleepMatch(start: start.seconds, asleep: row.double("asleep_duration_min")))
    }

    var cycleNights: [CycleNight] = []
    for row in cycles.rows {
        guard let wake = row.evidenceTime("wake_onset") else { continue }
        let day = wake.localDay
        let end = wake.seconds
        let cycle = row.evidenceTime("cycle_start_time")?.seconds
        let candidates = cycle.flatMap { mainSleeps[SleepKey(cycle: $0, wake: end)] }
        let match = candidates?.uniqued.single
        let minutes = row.double("asleep_duration_min").positiveEvidence
        let sleepMinutes = match?.asleep.positiveEvidence
        let expectedStart = row.cell("sleep_onset") != nil
            ? row.evidenceTime("sleep_onset")?.seconds : nil
        var night: DailyRecommendations.Night?
        if let match, row.cell("sleep_onset") == nil || expectedStart == match.start {
            night = DailyRecommendations.Night(
                sourceId: sourceId,
                wakeDay: day,
                startedAt: match.start,
                endedAt: end,
                asleepMinutes: minutes.flatMap {
                    sleepMinutes == nil || sleepMinutes == $0 ? $0 : nil
                },
                needMinutes: row.double("sleep_need_min").positiveEvidence,
                hrv: row.double("heart_rate_variability_ms", "heart_rate_variability_rmssd_ms")
                    .positiveEvidence,
                restingHr: row.double("resting_heart_rate_bpm", "resting_heart_rate")
                    .positiveEvidence.map { Int(($0 + 0.5).rounded(.down)) }
            )
        }
        cycleNights.append(CycleNight(day: day, cycle: cycle, night: night))
    }
    // Per wake day, a single distinct cycle row may emit a night; competing
    // cycle attributions make the day ambiguous and yield nothing. Kotlin
    // `groupBy` is insertion-ordered — keep first-encounter day order.
    var byDay: [String: [CycleNight]] = [:]
    var dayOrder: [String] = []
    for cn in cycleNights.uniqued {
        if byDay[cn.day] == nil { dayOrder.append(cn.day) }
        byDay[cn.day, default: []].append(cn)
    }
    return dayOrder.compactMap { byDay[$0]?.single?.night }
}

// MARK: - Evidence timestamp parsing (Kotlin `evidenceTime` twin)

/// A parsed evidence timestamp: the instant (epoch seconds) plus the offset it
/// was read in — `cycle_timezone` when present, else the timestamp's own
/// embedded offset. Kotlin `OffsetDateTime` after `withOffsetSameInstant`.
/// Offsets keep SECOND precision: `ZoneOffset.of` accepts `±hh:mm:ss`.
private struct EvidenceTime: Equatable {
    let seconds: Int
    let offsetSeconds: Int

    /// Kotlin `OffsetDateTime.toLocalDate()` — the calendar day in this
    /// timestamp's offset, `yyyy-MM-dd`.
    var localDay: String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: offsetSeconds)
            ?? TimeZone(identifier: "UTC")!
        let c = calendar.dateComponents(
            [.year, .month, .day], from: Date(timeIntervalSince1970: TimeInterval(seconds)))
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}

private extension Dictionary where Key == String, Value == String {

    /// Kotlin `recommendationNights.evidenceTime`. NOT `WhoopTime.parse` — the
    /// twin semantics differ deliberately:
    ///   • no `cycle_timezone` cell → no offset, so a zoneless timestamp fails;
    ///   • an unparseable `cycle_timezone` fails the cell entirely (never
    ///     silently UTC, unlike `tzOffsetMinutes`);
    ///   • only ISO `yyyy-MM-ddTHH:mm[:ss[.frac]]` local times parse — no
    ///     `HH:mm`-less or date-only fallbacks.
    /// Kotlin twin: `Map.evidenceTime`
    func evidenceTime(_ key: String) -> EvidenceTime? {
        guard let raw = cell(key)?.replacingOccurrences(of: " ", with: "T") else { return nil }
        var offset: Int?
        if let zoneRaw = cell("cycle_timezone")?.uppercased() {
            if zoneRaw == "UTC" || zoneRaw == "GMT" || zoneRaw == "Z" {
                offset = 0
            } else {
                let stripped = zoneRaw.hasPrefix("UTC") ? String(zoneRaw.dropFirst(3))
                    : zoneRaw.hasPrefix("GMT") ? String(zoneRaw.dropFirst(3)) : zoneRaw
                guard let parsed = ImportTimeParse.zoneOffsetSeconds(stripped) else { return nil }
                offset = parsed
            }
        }
        // `OffsetDateTime.parse` — the embedded-offset path.
        if let (seconds, embedded) = ImportTimeParse.parseOffsetDateTime(raw) {
            return EvidenceTime(seconds: seconds, offsetSeconds: offset ?? embedded)
        }
        // `LocalDateTime.parse(raw).atOffset(offset)` — requires an offset.
        guard let offset, let seconds = ImportTimeParse.parseLocalDateTime(raw, offsetSeconds: offset) else {
            return nil
        }
        return EvidenceTime(seconds: seconds, offsetSeconds: offset)
    }
}

/// Kotlin java.time parse helpers, kept inside an enum so their `let` locals
/// stay out of the parity scanner's file-scope constant sweep (the same
/// namespacing move spec 027 used on `Goals`).
private enum ImportTimeParse {

    /// Kotlin `ZoneOffset.of` — `±h`, `±hh`, `±hhmm`, `±hh:mm`, `±hhmmss`,
    /// `±hh:mm:ss`; total must not exceed ±18:00:00. Returns total SECONDS.
    static func zoneOffsetSeconds(_ raw: String) -> Int? {
        var s = raw
        var sign = 1
        if s.hasPrefix("+") { s.removeFirst() }
        else if s.hasPrefix("-") { sign = -1; s.removeFirst() }
        else { return nil }
        var hours = 0, minutes = 0, seconds = 0
        func digits(_ str: Substring) -> Int? {
            guard !str.isEmpty, str.allSatisfy({ $0.isNumber }) else { return nil }
            return Int(str)
        }
        if s.contains(":") {
            let parts = s.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count >= 2, parts.count <= 3,
                  parts.allSatisfy({ $0.count == 2 }),
                  let h = digits(parts[0]), let m = digits(parts[1]) else { return nil }
            hours = h; minutes = m
            if parts.count == 3 {
                guard let sec = digits(parts[2]) else { return nil }
                seconds = sec
            }
        } else {
            switch s.count {
            case 1, 2: guard let h = digits(Substring(s)) else { return nil }; hours = h
            case 4:
                guard let h = digits(s.prefix(2)), let m = digits(s.suffix(2))
                else { return nil }
                hours = h; minutes = m
            case 6:
                guard let h = digits(s.prefix(2)),
                      let m = digits(s.dropFirst(2).prefix(2)),
                      let sec = digits(s.suffix(2)) else { return nil }
                hours = h; minutes = m; seconds = sec
            default: return nil
            }
        }
        guard minutes < 60, seconds < 60 else { return nil }
        let total = sign * (hours * 3600 + minutes * 60 + seconds)
        return abs(total) <= 18 * 3600 ? total : nil
    }

    /// `OffsetDateTime.parse` for `yyyy-MM-ddTHH:mm[:ss[.frac]](Z|±hh[:mm[:ss]])`.
    /// Returns (epochSeconds, embeddedOffsetSeconds).
    static func parseOffsetDateTime(_ raw: String) -> (Int, Int)? {
        var body = Substring(raw)
        var offsetPart: String
        if body.hasSuffix("Z") { offsetPart = "Z"; body = body.dropLast() }
        else if let idx = body.dropFirst(10).lastIndex(where: { $0 == "+" || $0 == "-" }) {
            offsetPart = String(body[idx...]); body = body[..<idx]
        } else { return nil }
        let offset = offsetPart == "Z" ? 0 : zoneOffsetSeconds(offsetPart)
        guard let offset, let seconds = parseLocalDateTime(String(body), offsetSeconds: offset) else {
            return nil
        }
        return (seconds, offset)
    }

    /// `LocalDateTime.parse` for `yyyy-MM-ddTHH:mm[:ss[.frac]]` at a fixed offset.
    static func parseLocalDateTime(_ raw: String, offsetSeconds: Int) -> Int? {
        let parts = raw.split(separator: "T", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let dateParts = parts[0].split(separator: "-", omittingEmptySubsequences: false)
        guard dateParts.count == 3, dateParts[0].count == 4, dateParts[1].count == 2,
              dateParts[2].count == 2,
              let year = Int(dateParts[0]), let month = Int(dateParts[1]), let day = Int(dateParts[2])
        else { return nil }
        var time = Substring(parts[1])
        // Optional fraction seconds: truncate — Kotlin keeps nanos but the
        // snapshot stores `Instant.epochSecond`.
        if let dot = time.firstIndex(of: ".") { time = time[..<dot] }
        let timeParts = time.split(separator: ":", omittingEmptySubsequences: false)
        guard timeParts.count >= 2, timeParts.count <= 3,
              timeParts[0].count == 2, timeParts[1].count == 2,
              let hour = Int(timeParts[0]), let minute = Int(timeParts[1]) else { return nil }
        var second = 0
        if timeParts.count == 3 {
            guard timeParts[2].count == 2, let sec = Int(timeParts[2]) else { return nil }
            second = sec
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: offsetSeconds)
            ?? TimeZone(identifier: "UTC")!
        var c = DateComponents()
        c.year = year; c.month = month; c.day = day
        c.hour = hour; c.minute = minute; c.second = second
        guard let date = calendar.date(from: c) else { return nil }
        return Int(date.timeIntervalSince1970)
    }
}

// MARK: - Helpers

private extension Optional where Wrapped == Double {
    /// Kotlin `Double?.positiveEvidence()` — finite and strictly positive.
    var positiveEvidence: Double? {
        flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    }
}

private extension Array where Element: Equatable {
    /// Kotlin `List<T>.distinct()` — first occurrence wins, order preserved.
    var uniqued: [Element] {
        var out: [Element] = []
        for e in self where !out.contains(e) { out.append(e) }
        return out
    }

    /// Kotlin `singleOrNull()` — the element only when exactly one exists.
    var single: Element? { count == 1 ? self[0] : nil }
}
