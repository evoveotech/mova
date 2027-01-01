import Foundation

// MARK: - Lifting import (Hevy CSV / Liftosaur JSON / Strong CSV / FitNotes CSV) — source "lifting"
//
// Strength-training history from a lifting tracker, mapped onto the existing workout/Sport model
// as one "Strength Training" session per workout. The headline figure is a TRANSPARENT volume-load
// estimate — Σ(weight × reps) across the working sets — surfaced honestly as a training-volume
// estimate, NOT a measured cardiovascular strain. It deliberately does NOT feed the HR-based Effort
// score (the imported rows carry no `strain`), so lifting volume never double-counts as cardio load.
//
// Four on-device, fully-offline formats are recognised (no account, no API):
//   • Hevy CSV export        — one row per set (title, start_time, exercise_title, weight_kg, reps…),
//                              grouped into a session by (title + start_time).
//   • Liftosaur JSON export  — a `history` array of records, each with `startTime`/`endTime` (ms) and
//                              nested `entries[].sets[]` carrying weight + reps.
//   • Strong CSV export      — one row per set (Date, Workout Name, Exercise Name, Set Order,
//                              Weight, Reps), grouped by (workout name + start); `Duration` gives
//                              the session its end. The `Weight` column carries NO unit: a
//                              unit-bearing header (`Weight (lb)` …) wins when present, otherwise
//                              the caller's `strongWeightUnit` assumption applies — and is named
//                              in the result so the summary can say what was assumed.
//   • FitNotes CSV export    — one row per set (Date, Exercise, Category, Weight (kg|lbs), Reps).
//                              The export has no workout boundary, so all sets of one calendar day
//                              fold into ONE session anchored at local noon (a deliberately neutral
//                              time — the export records no clock time at all).
//
// Weights are normalised to **kilograms** (Hevy's `weight_kg` is already kg; `weight_lb`/lbs columns
// and Liftosaur's `lb` unit convert). The parser is tolerant in the house style: a malformed set or
// record is skipped and counted, never fatal.

/// One imported strength session — the shape the app layer maps 1:1 onto a `WorkoutRow`
/// (sport "Strength Training", source "lifting"). All weights are kilograms.
public struct LiftingSession: Sendable, Equatable {
    /// Session start (UTC). Primary key component for the workout row.
    public var start: Date
    /// Session end (UTC). Falls back to `start` when the export has no end.
    public var end: Date
    /// Transparent volume load = Σ(weight_kg × reps) across counted (non-warmup) sets.
    public var volumeLoadKg: Double
    /// Number of counted sets contributing to the volume load.
    public var setCount: Int
    /// Distinct exercise count in the session (surfaced in the note for context).
    public var exerciseCount: Int
    /// Total reps across counted sets.
    public var totalReps: Int
    /// Heaviest single-set weight seen (kg), for an honest "top set" note. nil when no weighted set.
    public var topSetKg: Double?
    /// Optional workout title from the export (e.g. "Push Day"). Surfaced in the note, never the sport.
    public var title: String?

    public init(
        start: Date,
        end: Date,
        volumeLoadKg: Double,
        setCount: Int,
        exerciseCount: Int,
        totalReps: Int,
        topSetKg: Double?,
        title: String?
    ) {
        self.start = start
        self.end = end
        self.volumeLoadKg = volumeLoadKg
        self.setCount = setCount
        self.exerciseCount = exerciseCount
        self.totalReps = totalReps
        self.topSetKg = topSetKg
        self.title = title
    }

    /// Duration in seconds, or nil when start == end (no real interval to claim).
    public var durationS: Double? {
        let d = end.timeIntervalSince(start)
        return d > 0 ? d : nil
    }
}

/// Result of parsing a lifting export: the sessions (oldest first), plus how many rows/records were
/// skipped and the date span. Mirrors the tolerant-summary ethos of the WHOOP / Apple importers.
public struct LiftingImportResult: Sendable, Equatable {
    /// Parsed sessions, oldest first.
    public var sessions: [LiftingSession]
    /// Source rows (Hevy) or records (Liftosaur) dropped: unparseable date, or no countable set.
    public var skipped: Int
    public var earliest: Date?
    public var latest: Date?
    /// The weight unit the caller's assumption supplied — set ONLY when a Strong export carried no
    /// unit-bearing weight header, so the summary can name the assumption ("weights read as lb").
    /// nil for every other format and for a Strong export whose header named its own unit.
    public var strongAssumedUnit: LiftingImporter.StrongWeightUnit?

    public init(sessions: [LiftingSession], skipped: Int, earliest: Date?, latest: Date?,
                strongAssumedUnit: LiftingImporter.StrongWeightUnit? = nil) {
        self.sessions = sessions
        self.skipped = skipped
        self.earliest = earliest
        self.latest = latest
        self.strongAssumedUnit = strongAssumedUnit
    }

    public var sessionCount: Int { sessions.count }
}

public enum LiftingImporter {

    /// Provenance/source id the app uses as the workout `source` column — classified as `.lifting`
    /// so the Workouts list shows an honest "Lifting" badge distinct from WHOOP/Apple/manual.
    public static let sourceId = "lifting"

    /// The sport name every imported lifting session is filed under (maps to the dumbbell icon).
    public static let sport = "Strength Training"

    /// Pounds → kilograms (exact avoirdupois definition), shared by the Hevy lb column and the
    /// Liftosaur `lb` unit.
    static let lbToKg = 0.45359237

    // MARK: - Format detection + dispatch

    /// The weight unit a Strong export's bare `Weight` column is read as when the file itself names
    /// no unit. Strong writes the user's display unit unlabeled, so the honest answer is the caller's
    /// assumption — surfaced back out via `LiftingImportResult.strongAssumedUnit`.
    public enum StrongWeightUnit: String, Sendable, Equatable { case kg, lb }

    public enum Format: Sendable, Equatable { case hevyCsv, liftosaurJson, strongCsv, fitnotesCsv }

    /// Best-effort format sniff from raw bytes: a leading `{`/`[` (after whitespace) reads as JSON
    /// (Liftosaur); otherwise the CSV header line decides — a `Category` column marks FitNotes, a
    /// `Workout Name` + `Set Order` pair marks Strong, everything else stays a Hevy CSV. Callers that
    /// already know the format can skip this and call the typed entry points.
    public static func detectFormat(data: Data) -> Format {
        for byte in data.prefix(64) {
            switch byte {
            case 0x20, 0x09, 0x0A, 0x0D, 0xEF, 0xBB, 0xBF: continue   // whitespace / UTF-8 BOM
            case UInt8(ascii: "{"), UInt8(ascii: "["): return .liftosaurJson
            default: return csvFormat(headers: CSVTable(data: data).normalizedHeaders)
            }
        }
        return .hevyCsv
    }

    /// Which CSV lane a header row belongs to. FitNotes is the only format with a `category`
    /// column; Strong is the only one naming both `workout_name` and `set_order`; Hevy keeps the
    /// default so an unrecognised CSV still lands in the most tolerant lane.
    /// Kotlin twin: `LiftingImporter.csvFormat`.
    static func csvFormat(headers: [String]) -> Format {
        let set = Set(headers)
        if set.contains("category"), !set.intersection(["weight_kg", "weight_lbs", "weight_lb", "weight"]).isEmpty {
            return .fitnotesCsv
        }
        if set.contains("workout_name"), set.contains("set_order") {
            return .strongCsv
        }
        return .hevyCsv
    }

    /// Does the header row carry a unit-bearing weight column? Shared by the parser and the UIs,
    /// which ask kg-vs-lb only when this is false.
    /// Kotlin twin: `LiftingImporter.strongHeaderUnit`.
    static func strongHeaderUnit(headers: [String]) -> StrongWeightUnit? {
        let set = Set(headers)
        if set.contains("weight_lb") || set.contains("weight_lbs") { return .lb }
        if set.contains("weight_kg") { return .kg }
        return nil
    }

    /// True when `data` is a Strong export whose weight column names no unit — i.e. the caller's
    /// assumption is the only unit information available, so the UI should ask before importing.
    /// Kotlin twin: `LiftingImporter.strongNeedsUnitChoice`.
    public static func strongNeedsUnitChoice(data: Data) -> Bool {
        guard detectFormat(data: data) == .strongCsv else { return false }
        return strongHeaderUnit(headers: CSVTable(data: data).normalizedHeaders) == nil
    }

    /// Parse raw bytes, auto-detecting the format.
    ///
    /// `zone` interprets zoneless local wall-clock timestamps (#649) — Hevy's "12 Jun 2026, 18:30"
    /// and Strong's "2026-06-12 18:30:00"; defaults to the device timezone. Liftosaur stamps are
    /// absolute epoch ms and FitNotes days are local-midday anchored, both zone-agnostic.
    /// `strongWeightUnit` is the assumed unit for a Strong export whose `Weight` column names no
    /// unit (see `parseStrong`).
    /// Kotlin twin: `LiftingImporter.parse`.
    public static func parse(data: Data, zone: TimeZone = .current,
                             strongWeightUnit: StrongWeightUnit = .kg) -> LiftingImportResult {
        switch detectFormat(data: data) {
        case .hevyCsv:        return parseHevy(data: data, zone: zone)
        case .liftosaurJson:  return parseLiftosaur(data: data)
        case .strongCsv:      return parseStrong(table: CSVTable(data: data), zone: zone,
                                                 weightUnit: strongWeightUnit)
        case .fitnotesCsv:    return parseFitNotes(table: CSVTable(data: data), zone: zone)
        }
    }

    // MARK: - Hevy CSV

    /// Parse a Hevy CSV export (one row per set) into one session per workout.
    ///
    /// Hevy writes zoneless **local wall-clock** timestamps (e.g. "12 Jun 2026, 18:30"), so a
    /// session logged at 18:30 must land at 18:30 in `zone`, not 18:30 UTC (#649). The export carries
    /// no offset, so the device timezone is the honest interpretation; it defaults to `.current` and
    /// is injectable for deterministic tests.
    public static func parseHevy(data: Data, zone: TimeZone = .current) -> LiftingImportResult {
        parseHevy(table: CSVTable(data: data), zone: zone)
    }

    /// Parse Hevy CSV text. See `parseHevy(data:zone:)` for the timezone contract.
    public static func parseHevy(text: String, zone: TimeZone = .current) -> LiftingImportResult {
        parseHevy(table: CSVTable(text: text), zone: zone)
    }

    private static func parseHevy(table: CSVTable, zone: TimeZone) -> LiftingImportResult {
        // A Hevy row is grouped into a session by (title, start_time). The start_time string is a
        // stable grouping key on its own; title disambiguates the rare same-second back-to-back logs.
        var order: [String] = []
        var byKey: [String: HevyAccumulator] = [:]
        var skipped = 0

        for row in table.rows {
            let startRaw = row.cell("start_time", "start", "date")
            guard let startRaw, let start = parseDate(startRaw, zone: zone) else { skipped += 1; continue }

            let title = row.cell("title", "workout_name", "name")
            let exercise = row.cell("exercise_title", "exercise_name", "exercise") ?? ""
            let setType = (row.cell("set_type", "type") ?? "").lowercased()

            // Weight: prefer kg; fall back to a lb column (convert). Bodyweight sets have no weight.
            // Non-finite is rejected here for the same reason reps are bounded: `Double("1e9999")` is
            // infinity, and an infinite top set would ride all the way out to the session note while
            // poisoning the volume total. Kotlin's twin already dropped it at this point.
            let weightKg: Double? = (row.double("weight_kg", "weight", "weight_kgs")
                ?? row.double("weight_lb", "weight_lbs", "weight_lbf").map { $0 * lbToKg })
                .flatMap { $0.isFinite ? $0 : nil }
            let reps = boundedReps(row.double("reps", "rep_count"))

            let key = "\(title ?? "")|\(startRaw)"
            if byKey[key] == nil {
                byKey[key] = HevyAccumulator(start: start, title: title, zone: zone)
                order.append(key)
            }
            byKey[key]?.endRaw = row.cell("end_time", "end") ?? byKey[key]?.endRaw
            byKey[key]?.add(exercise: exercise, setType: setType, weightKg: weightKg, reps: reps)
        }

        return finish(order.compactMap { byKey[$0] }, skipped: skipped)
    }

    /// Fold ONE workout object from the Hevy API into an accumulator, or nil when it carries no
    /// usable start (no start means no window to attach a session to).
    ///
    /// Shared by `parseHevyAPI` and the workout-events lane, which receives the SAME `Workout` shape
    /// wrapped in an `updated` event. Factored out so an edit arriving over events cannot fold
    /// differently from the same workout arriving over a page.
    static func hevyAccumulator(from w: [String: Any], zone: TimeZone) -> HevyAccumulator? {
        guard let startStr = w["start_time"] as? String,
              let start = parseDate(startStr, zone: zone) else { return nil }
        let rawTitle = (w["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let acc = HevyAccumulator(start: start,
                                  title: (rawTitle?.isEmpty == false) ? rawTitle : nil,
                                  zone: zone)
        // The accessor resolves this through the same `parseDate`, so the API and CSV paths cannot
        // disagree about an end time.
        acc.endRaw = w["end_time"] as? String
        for e in (w["exercises"] as? [Any]) ?? [] {
            guard let ex = e as? [String: Any] else { continue }
            let title = (ex["title"] as? String) ?? ""
            for st in (ex["sets"] as? [Any]) ?? [] {
                guard let set = st as? [String: Any] else { continue }
                acc.add(
                    exercise: title,
                    setType: ((set["type"] as? String) ?? "normal").lowercased(),
                    weightKg: jsonDouble(set["weight_kg"]),
                    reps: boundedReps(jsonDouble(set["reps"]))
                )
            }
        }
        return acc
    }

    /// Mutable per-session tally while folding Hevy set rows.
    final class HevyAccumulator {
        let start: Date
        let title: String?
        /// Device timezone used to resolve the zoneless Hevy end-time, matching the start (#649).
        let zone: TimeZone
        var endRaw: String?
        /// An absolute end supplied directly (Strong's `Duration` column resolves to one) — wins over
        /// `endRaw`, which stays the zoneless-string lane Hevy uses.
        var endOverride: Date?
        var volume = 0.0
        var sets = 0
        var reps = 0
        var top: Double?
        var exercises = Set<String>()

        init(start: Date, title: String?, zone: TimeZone) {
            self.start = start
            self.title = title
            self.zone = zone
        }

        /// Count a set into the volume load. Warm-up sets are excluded from the working-volume figure
        /// (Hevy marks them `set_type = "warmup"`); a set needs a positive weight AND reps to add
        /// volume, but a completed bodyweight/duration set still increments the set count for context.
        func add(exercise: String, setType: String, weightKg: Double?, reps: Int?) {
            if !exercise.isEmpty { exercises.insert(exercise.lowercased()) }
            if setType == "warmup" || setType == "warm_up" || setType == "warm-up" { return }
            sets += 1
            if let r = reps, r > 0 { self.reps += r }
            if let w = weightKg, w > 0 {
                top = max(top ?? 0, w)
                if let r = reps, r > 0 { volume += w * Double(r) }
            }
        }

        var session: LiftingSession? {
            guard sets > 0 else { return nil }
            let end = endOverride ?? endRaw.flatMap { LiftingImporter.parseDate($0, zone: zone) } ?? start
            return LiftingSession(
                start: start,
                end: end >= start ? end : start,
                volumeLoadKg: volume,
                setCount: sets,
                exerciseCount: exercises.count,
                totalReps: reps,
                topSetKg: top,
                title: title
            )
        }
    }

    // MARK: - Strong CSV

    /// Parse a Strong CSV export (one row per set) into one session per workout.
    ///
    /// Strong writes `Date` as zoneless `yyyy-MM-dd HH:mm:ss` — resolved in `zone` through the same
    /// `parseDate` the Hevy lane uses (#649). A session groups by (workout name + start); the
    /// `Duration` column (`H:MM:SS` or `MM:SS`) supplies the end, since the export stamps no per-row
    /// end time. A row with no positive `Reps` — a duration/distance set Strong logged without reps —
    /// is skipped and counted.
    ///
    /// `Weight` carries NO unit in a stock Strong export: a unit-bearing header (`Weight (lb)`,
    /// `Weight (kg)` …) wins when present; otherwise `weightUnit` is assumed and reported back on the
    /// result as `strongAssumedUnit` so the summary can name it.
    public static func parseStrong(data: Data, zone: TimeZone = .current,
                                   weightUnit: StrongWeightUnit) -> LiftingImportResult {
        parseStrong(table: CSVTable(data: data), zone: zone, weightUnit: weightUnit)
    }

    /// Kotlin twin: `LiftingImporter.parseStrong`.
    static func parseStrong(table: CSVTable, zone: TimeZone,
                            weightUnit: StrongWeightUnit) -> LiftingImportResult {
        // Unit-bearing headers win over the caller's assumption — normalized keys mean
        // `Weight (lb)` / `Weight (lbs)` land as `weight_lb` / `weight_lbs` and `Weight (kg)` as
        // `weight_kg`, the same aliases the Hevy lane reads.
        let headerUnit = strongHeaderUnit(headers: table.normalizedHeaders)
        let effectiveUnit = headerUnit ?? weightUnit

        var order: [String] = []
        var byKey: [String: HevyAccumulator] = [:]
        var skipped = 0

        for row in table.rows {
            let startRaw = row.cell("date", "start_time", "start")
            guard let startRaw, let start = parseDate(startRaw, zone: zone) else { skipped += 1; continue }

            let title = row.cell("workout_name", "title", "name")
            let exercise = row.cell("exercise_name", "exercise_title", "exercise") ?? ""
            let reps = boundedReps(row.double("reps", "rep_count"))
            // A set row without positive reps is a duration/distance set — skipped and counted, same
            // as a malformed row: it contributes nothing to a volume-load session either way.
            guard let reps, reps > 0 else { skipped += 1; continue }

            let weightKg = strongWeightKg(row: row, fallbackUnit: effectiveUnit)

            let key = "\(title ?? "")|\(startRaw)"
            if byKey[key] == nil {
                let acc = HevyAccumulator(start: start, title: title, zone: zone)
                acc.endOverride = row.cell("duration", "duration_s").flatMap { parseStrongDuration($0) }
                    .map { start.addingTimeInterval($0) }
                byKey[key] = acc
                order.append(key)
            }
            byKey[key]?.add(exercise: exercise, setType: "", weightKg: weightKg, reps: reps)
        }

        var result = finish(order.compactMap { byKey[$0] }, skipped: skipped)
        result.strongAssumedUnit = headerUnit == nil ? weightUnit : nil
        return result
    }

    /// A Strong set's weight in kg: prefer a unit-bearing column; else read bare `Weight` under the
    /// effective unit (header-named or caller-assumed). Non-finite is rejected exactly as the Hevy
    /// lane rejects it.
    /// Kotlin twin: `LiftingImporter.strongWeightKg`.
    private static func strongWeightKg(row: [String: String],
                                       fallbackUnit: StrongWeightUnit) -> Double? {
        if let kg = row.double("weight_kg", "weight_kgs") { return kg.isFinite ? kg : nil }
        if let lb = row.double("weight_lb", "weight_lbs", "weight_lbf") {
            let kg = lb * lbToKg
            return kg.isFinite ? kg : nil
        }
        guard let raw = row.double("weight"), raw.isFinite else { return nil }
        return fallbackUnit == .lb ? raw * lbToKg : raw
    }

    /// Strong's `Duration` column: `H:MM:SS` or `MM:SS` → seconds. nil when absent or unparseable —
    /// the session then keeps start == end, same as every other end-less lane.
    /// Kotlin twin: `LiftingImporter.parseStrongDuration`.
    public static func parseStrongDuration(_ raw: String) -> Double? {
        let parts = raw.split(separator: ":").map { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count == 2 || parts.count == 3, parts.allSatisfy({ $0 != nil && $0! >= 0 && $0!.isFinite })
        else { return nil }
        let v = parts.compactMap { $0 }
        return parts.count == 3 ? v[0] * 3600 + v[1] * 60 + v[2] : v[0] * 60 + v[1]
    }

    // MARK: - FitNotes CSV

    /// Parse a FitNotes CSV export (one row per set) into one session per day.
    ///
    /// FitNotes exports no workout boundary and no clock time — only a `Date` — so all sets of one
    /// calendar day fold into ONE session anchored at local **noon** in `zone` (a neutral placement;
    /// any fixed hour would be as unverifiable). The session's end equals its start (no duration to
    /// claim). A row without positive `Reps` — a cardio/distance row — is skipped and counted.
    ///
    /// The weight column names its own unit: `Weight (kg)` and `Weight (lbs)`/`Weight (lb)` are both
    /// honoured; a bare `Weight` column reads as kg — FitNotes' own default display unit.
    public static func parseFitNotes(data: Data, zone: TimeZone = .current) -> LiftingImportResult {
        parseFitNotes(table: CSVTable(data: data), zone: zone)
    }

    /// Kotlin twin: `LiftingImporter.parseFitNotes`.
    static func parseFitNotes(table: CSVTable, zone: TimeZone) -> LiftingImportResult {
        var order: [String] = []
        var byKey: [String: HevyAccumulator] = [:]
        var skipped = 0

        for row in table.rows {
            let dayRaw = row.cell("date", "day")
            guard let dayRaw, let noon = fitnotesNoon(dayRaw, zone: zone) else { skipped += 1; continue }

            let exercise = row.cell("exercise", "exercise_name") ?? ""
            let reps = boundedReps(row.double("reps", "rep_count"))
            guard let reps, reps > 0 else { skipped += 1; continue }

            // Unit-bearing columns win; a bare `weight` column is kg (FitNotes' default).
            let weightKg: Double? =
                (row.double("weight_kg", "weight_kgs")
                    ?? row.double("weight_lb", "weight_lbs", "weight_lbf").map { $0 * lbToKg }
                    ?? row.double("weight"))
                .flatMap { $0.isFinite ? $0 : nil }

            if byKey[dayRaw] == nil {
                byKey[dayRaw] = HevyAccumulator(start: noon, title: nil, zone: zone)
                order.append(dayRaw)
            }
            byKey[dayRaw]?.add(exercise: exercise, setType: "", weightKg: weightKg, reps: reps)
        }

        return finish(order.compactMap { byKey[$0] }, skipped: skipped)
    }

    /// FitNotes `Date` at local noon in `zone`. The export's date-only stamp (`dd/MM/yyyy` is its
    /// stock form; `dd-MM-yyyy` and ISO `yyyy-MM-dd` are tolerated) is parsed WITH the noon hour so
    /// the formatter resolves the day and the placement in one step — no manual component math that
    /// a DST-gap day could make ambiguous.
    /// Kotlin twin: `LiftingImporter.fitnotesNoon`.
    public static func fitnotesNoon(_ raw: String, zone: TimeZone) -> Date? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        let fmt = hevyFormatter
        fmt.timeZone = zone
        for pattern in fitnotesDayPatterns {
            fmt.dateFormat = pattern + " HH:mm"
            if let d = fmt.date(from: t + " 12:00") { return d }
        }
        return nil
    }

    private static let fitnotesDayPatterns = ["dd/MM/yyyy", "dd-MM-yyyy", "yyyy-MM-dd"]

    // MARK: - Liftosaur JSON

    /// Parse a Liftosaur JSON export into one session per history record.
    /// Parse a Hevy **API** workouts page into the same sessions the CSV export yields.
    ///
    /// A third sibling of [parseHevy] and [parseLiftosaur], deliberately not a lane of its own: the
    /// API describes the same workouts the CSV export does, so it must produce the same
    /// `LiftingSession`, through the same accumulator, with the same warm-up exclusion and volume-load
    /// arithmetic and the same `sourceId`. A parallel model would import one session twice under two
    /// provenances, and would let the two drift about what a set is worth.
    ///
    /// Dates go through [parseDate] for the same reason. It honours an embedded ISO offset first and
    /// only falls back to zoneless wall-clock, so the API's stamped offsets are respected and the
    /// #649 device-zone interpretation stays available if the API ever omits one. `zone` is carried
    /// through rather than assumed.
    ///
    /// The envelope is VERIFIED against Hevy's published OpenAPI spec (api.hevyapp.com/docs):
    /// `GET /v1/workouts` returns `{ page, page_count, workouts[] }`; a workout carries `id`, `title`,
    /// `description`, `start_time`, `end_time`; an exercise carries `title` and `sets[]`; a set
    /// carries `type`, `weight_kg`, `reps` (and `distance_meters`, `duration_seconds`, `rpe`, which
    /// this lane has nowhere to put).
    ///
    /// `type` is one of `normal`, `warmup`, `dropset`, `failure`. Only `warmup` is excluded from the
    /// volume load — a dropset and a set taken to failure are working sets, and the shared
    /// accumulator already treats them that way, which is why this path needs no rule of its own.
    public static func parseHevyAPI(data: Data, zone: TimeZone = .current) -> LiftingImportResult {
        let empty = LiftingImportResult(sessions: [], skipped: 0, earliest: nil, latest: nil)
        guard let root = try? JSONSerialization.jsonObject(with: BOM.stripUTF8(data)) else { return empty }
        let raw: [Any]
        if let obj = root as? [String: Any], let list = obj["workouts"] as? [Any] {
            raw = list
        } else if let list = root as? [Any] {
            raw = list
        } else {
            return empty
        }

        var accumulators: [HevyAccumulator] = []
        var skipped = 0
        for element in raw {
            guard let w = element as? [String: Any],
                  let acc = hevyAccumulator(from: w, zone: zone) else { skipped += 1; continue }
            accumulators.append(acc)
        }
        // The shared tail, so a workout whose sets all folded away counts as skipped and the reported
        // range is derived exactly as the CSV lane derives it.
        return finish(accumulators, skipped: skipped)
    }

    /// Bound a rep count before `Int(_:)`, which TRAPS on a non-finite or out-of-range Double rather
    /// than saturating. Both Hevy lanes route through this so they cannot drift apart, and so a
    /// `{"reps": 1e9999}` in a response body is skipped rather than crashing the app — a network
    /// payload deserves the guard more than a file the user picked does.
    static func boundedReps(_ d: Double?) -> Int? {
        guard let d, d.isFinite, d >= 0, d < 1e6 else { return nil }
        return Int(d)
    }

    public static func parseLiftosaur(data: Data) -> LiftingImportResult {
        // JSONSerialization rejects a leading UTF-8 BOM, so strip it (the shared CSV helper).
        guard let obj = try? JSONSerialization.jsonObject(with: BOM.stripUTF8(data)) else {
            return LiftingImportResult(sessions: [], skipped: 0, earliest: nil, latest: nil)
        }
        // The export can be the storage object `{ "history": [...] }`, a wrapper `{ "storage": { … } }`,
        // or a bare array of records. Locate the history array wherever it sits.
        let history = liftosaurHistory(in: obj)

        var sessions: [LiftingSession] = []
        var skipped = 0
        for element in history {
            guard let record = element as? [String: Any] else { skipped += 1; continue }
            if let s = liftosaurSession(record) { sessions.append(s) } else { skipped += 1 }
        }
        return finish(sessions, skipped: skipped)
    }

    /// Dig the `history` array out of a Liftosaur export, tolerating a couple of wrapper shapes.
    private static func liftosaurHistory(in obj: Any) -> [Any] {
        if let arr = obj as? [Any] { return arr }
        guard let dict = obj as? [String: Any] else { return [] }
        if let h = dict["history"] as? [Any] { return h }
        if let storage = dict["storage"] as? [String: Any], let h = storage["history"] as? [Any] { return h }
        return []
    }

    private static func liftosaurSession(_ record: [String: Any]) -> LiftingSession? {
        guard let start = liftosaurDate(record["startTime"] ?? record["date"] ?? record["ts"]) else { return nil }
        let end = liftosaurDate(record["endTime"]) ?? start

        var volume = 0.0
        var sets = 0
        var reps = 0
        var top: Double?
        var exercises = 0

        let entries = (record["entries"] as? [Any]) ?? []
        for case let entry as [String: Any] in entries {
            exercises += 1
            // Liftosaur entries carry a default unit; individual sets may override it.
            let entryUnit = (entry["unit"] as? String)?.lowercased()
            let setList = (entry["sets"] as? [Any]) ?? []
            for case let set as [String: Any] in setList {
                // A LOGGED set carries `completedReps`; a template/planned set has only `reps` and is
                // skipped (don't import work that wasn't done). No fallback to `reps` — that was
                // counting template sets into the volume load.
                guard let r = liftosaurInt(set["completedReps"]), r > 0 else { continue }
                sets += 1
                reps += r
                if let w = liftosaurWeightKg(set, entryUnit: entryUnit), w > 0 {
                    top = max(top ?? 0, w)
                    volume += w * Double(r)
                }
            }
        }

        guard sets > 0 else { return nil }
        return LiftingSession(
            start: start,
            end: end >= start ? end : start,
            volumeLoadKg: volume,
            setCount: sets,
            exerciseCount: exercises,
            totalReps: reps,
            topSetKg: top,
            title: (record["programName"] as? String) ?? (record["dayName"] as? String)
        )
    }

    /// Resolve a Liftosaur set's weight to kilograms. The weight may be a bare number or an object
    /// `{ "value": 100, "unit": "lb" }`; `lb` converts, everything else (kg / blank) is taken as kg.
    private static func liftosaurWeightKg(_ set: [String: Any], entryUnit: String?) -> Double? {
        let raw = set["weight"] ?? set["weightValue"]
        if let obj = raw as? [String: Any] {
            guard let v = jsonDouble(obj["value"]) else { return nil }
            let unit = (obj["unit"] as? String)?.lowercased() ?? entryUnit
            return unit == "lb" || unit == "lbs" ? v * lbToKg : v
        }
        guard let v = jsonDouble(raw) else { return nil }
        return entryUnit == "lb" || entryUnit == "lbs" ? v * lbToKg : v
    }

    // MARK: - JSON scalar coercion

    /// A JSON number arrives as a `Double`, an `NSNumber` or a quoted string depending on the
    /// encoder. Accept all three and reject anything else, so a nulled weight stays absent rather
    /// than becoming zero volume. Shared by the Liftosaur, Hevy CSV and Hevy API lanes.
    static func jsonDouble(_ any: Any?) -> Double? {
        let raw: Double?
        if let d = any as? Double { raw = d }
        else if let n = any as? NSNumber { raw = n.doubleValue }
        else if let s = any as? String { raw = Double(s) }
        else { raw = nil }
        // Reject a non-finite result rather than carrying it into the volume load: `Double("1e9999")`
        // is `+infinity`, and an infinite volume would print as "0 kg" via the safeInt fallback while
        // poisoning the session total. Kotlin's twin rejects at the same point.
        guard let raw, raw.isFinite else { return nil }
        return raw
    }

    private static func liftosaurInt(_ any: Any?) -> Int? {
        if let i = any as? Int { return i }
        if let n = any as? NSNumber { return n.intValue }
        // Crafted-import-crash guard: Int(d) traps on non-finite or out-of-range
        // Doubles (e.g. "1e9999" parses to +inf). Drop-and-skip instead.
        if let d = any as? Double { return safeInt(d) }
        if let s = any as? String { return Int(s) ?? Double(s).flatMap(safeInt) }
        return nil
    }

    /// Finite + Int-range checked Double→Int conversion. Returns nil rather than
    /// trapping on attacker-supplied values (NaN/inf/|x|>Int.max).
    private static func safeInt(_ d: Double) -> Int? {
        guard d.isFinite, d >= -9e18, d <= 9e18 else { return nil }
        return Int(d)
    }

    /// Liftosaur timestamps are epoch milliseconds (number or numeric string). A plain ISO string is
    /// tolerated as a fallback.
    private static func liftosaurDate(_ any: Any?) -> Date? {
        if let ms = jsonDouble(any), ms > 0 {
            // Heuristic: a 13-digit value is ms; a 10-digit value is seconds.
            return ms > 1_000_000_000_000 ? Date(timeIntervalSince1970: ms / 1000)
                                           : Date(timeIntervalSince1970: ms)
        }
        // Rare ISO-string fallback: an embedded offset wins; a zoneless string falls back to the
        // device zone (Liftosaur's primary path is absolute epoch ms, so this is an edge case).
        if let s = any as? String { return parseDate(s, zone: .current) }
        return nil
    }

    // MARK: - Shared helpers

    /// Parse a Hevy date string in `zone`. Hevy exports an English `d MMM yyyy, HH:mm` form
    /// (e.g. "12 Jun 2026, 18:30") as well as plain `yyyy-MM-dd HH:mm:ss`; both are **zoneless local
    /// wall-clock** and so are resolved against `zone` (the device timezone), not UTC (#649) — a set
    /// logged at 18:30 lands at 18:30 local, not 18:30 UTC. A timestamp that DOES carry an explicit
    /// offset (ISO-8601 `…Z` / `…+01:00`) keeps its own offset and ignores `zone`.
    static func parseDate(_ raw: String, zone: TimeZone) -> Date? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        // ISO-8601 with an embedded offset: the offset is authoritative, so honour it directly and
        // do NOT shift it by the device zone.
        if let d = WhoopTime.parseISOWithOffset(t) { return d }
        // Everything else is zoneless wall-clock → interpret it in the device timezone.
        let fmt = hevyFormatter
        fmt.timeZone = zone
        for pattern in hevyPatterns {
            fmt.dateFormat = pattern
            if let d = fmt.date(from: t) { return d }
        }
        return nil
    }

    /// Hevy's zoneless, English-only timestamp formats. They carry no offset, so they are parsed in
    /// the device timezone (see `parseDate(_:zone:)`) — the honest interpretation of a wall-clock log.
    private static let hevyPatterns = ["d MMM yyyy, HH:mm", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy/MM/dd HH:mm:ss", "MM/dd/yyyy HH:mm:ss"]

    /// Single reusable formatter; `timeZone`/`dateFormat` are set per parse. Imports run single-threaded
    /// (mirrors the WhoopTime pattern), so the shared mutable formatter is safe.
    private static let hevyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.isLenient = false
        return f
    }()

    /// Build sessions from accumulators (Hevy) or finish a list (Liftosaur): sort oldest-first and
    /// compute the date span. Sessions with no countable set were already dropped/counted by callers.
    private static func finish(_ raw: [HevyAccumulator], skipped: Int) -> LiftingImportResult {
        var sessions = raw.compactMap { $0.session }
        let extraSkipped = raw.count - sessions.count
        sessions.sort { $0.start < $1.start }
        return LiftingImportResult(
            sessions: sessions,
            skipped: skipped + extraSkipped,
            earliest: sessions.first?.start,
            latest: sessions.last?.start
        )
    }

    /// Liftosaur overload: sessions are already built, just sort + span.
    private static func finish(_ raw: [LiftingSession], skipped: Int) -> LiftingImportResult {
        let sessions = raw.sorted { $0.start < $1.start }
        return LiftingImportResult(
            sessions: sessions,
            skipped: skipped,
            earliest: sessions.first?.start,
            latest: sessions.last?.start
        )
    }
}

// MARK: - Volume-load note

public extension LiftingSession {
    /// The honest one-line note stored on the workout row, e.g.
    /// "Strength · volume load 12,400 kg · 18 sets · 5 exercises". Explicitly a training-VOLUME
    /// estimate, not a measured strain — the workout row carries no `strain`, so it never feeds Effort.
    func volumeLoadNote(title includeTitle: Bool = true) -> String {
        var parts: [String] = []
        if volumeLoadKg > 0 {
            parts.append("volume load \(LiftingImporter.groupedKg(volumeLoadKg)) kg")
        }
        parts.append("\(setCount) set\(setCount == 1 ? "" : "s")")
        if exerciseCount > 0 { parts.append("\(exerciseCount) exercise\(exerciseCount == 1 ? "" : "s")") }
        var note = "Strength · " + parts.joined(separator: " · ")
        if includeTitle, let title, !title.isEmpty { note = "\(title): " + note }
        return note
    }
}

extension LiftingImporter {
    /// Group an integer-kg figure with thousands separators for the note (e.g. 12400 → "12,400").
    public static func groupedKg(_ kg: Double) -> String {
        // Crafted-import-crash guard: accumulated volume can overflow to inf/nan
        // from a hostile file; Int(inf.rounded()) would trap. Fall back to "0".
        guard let n = safeInt(kg.rounded()) else { return "0" }
        return groupedFormatter.string(from: NSNumber(value: n)) ?? "\(n)"
    }
    private static let groupedFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "en_US_POSIX")
        // POSIX locale doesn't group by default — enable a deterministic comma separator so the note
        // reads "12,400 kg" on every runner/device (was printing a bare "12400").
        f.usesGroupingSeparator = true
        f.groupingSeparator = ","
        f.groupingSize = 3
        f.maximumFractionDigits = 0
        return f
    }()
}
