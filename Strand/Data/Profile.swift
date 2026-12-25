import Foundation
import Combine
import SwiftUI
import StrandAnalytics

/// User profile (age/sex/body metrics/HR-max) persisted in UserDefaults.
/// Powers HR zones, calories and recovery baselines.
@MainActor
final class ProfileStore: ObservableObject {
    /// Canonical source of truth for age (#146): a date of birth, so age advances on its own instead
    /// of silently going stale until the user remembers to bump a number. `age` is derived from this.
    ///
    /// Spec 022 FR-01: stored as a civil `YYYY-MM-DD` string, NOT a Date/instant. The pre-#022
    /// build persisted a `Date` (local-midnight at pick time); re-formatting that instant in a
    /// different timezone shifted the wire day by one — a travelling user's birthday drifted.
    @Published var dateOfBirthISO: String {
        didSet {
            d.set(dateOfBirthISO, forKey: K.dateOfBirth)
            // Mirror the DERIVED age under the legacy `profile.age` key so the `.movabak` backup
            // whitelist (which carries an Int age) keeps exporting a correct value for readers of
            // older files. `BackupSettings.apply` clears `profile.dateOfBirth` on an age-only
            // restore so the restored Int age re-derives the DOB here.
            d.set(age, forKey: K.legacyAge)
            stampSyncedEdit("dateOfBirth")
        }
    }

    /// Date-presentation shim for the pickers (`DatePicker` binds a `Date`): local-midnight on the
    /// civil day. All reads come FROM the canonical ISO string and all writes go through it, so a
    /// timezone change can never shift the stored birthday. The `Date` this returns is display
    /// material only — `syncDocument` serializes `dateOfBirthISO` directly.
    var dateOfBirth: Date {
        get { ProfileDateStamp.date(fromISO: dateOfBirthISO) ?? Self.dateOfBirth(forAge: 30) }
        set { dateOfBirthISO = ProfileDateStamp.iso(newValue) }
    }
    @Published var sex: String { didSet { d.set(sex, forKey: K.sex); stampSyncedEdit("sex") } }          // "male" | "female" | "nonbinary"
    @Published var weightKg: Double { didSet { d.set(weightKg, forKey: K.weight); stampSyncedEdit("weightKg") } }
    @Published var heightCm: Double { didSet { d.set(heightCm, forKey: K.height); stampSyncedEdit("heightCm") } }
    /// Optional waist circumference (cm); 0 = not set. Only used to ALSO show an estimated VO₂max
    /// alongside Fitness Age — the Fitness Age itself does not need it (the body term cancels).
    @Published var waistCm: Double { didSet { d.set(waistCm, forKey: K.waist); stampSyncedEdit("waistCm") } }
    /// 0 = auto-estimate from age.
    @Published var hrMaxOverride: Int { didSet { d.set(hrMaxOverride, forKey: K.hrMax); stampSyncedEdit("hrMaxOverride") } }
    /// Five personalized inclusive zone starts in BPM; empty = conventional %HRmax zones.
    @Published var hrZoneThresholds: [Int] {
        didSet {
            if hrZoneThresholds.isEmpty { d.removeObject(forKey: K.hrZoneThresholds) }
            else { d.set(hrZoneThresholds.map(String.init).joined(separator: ","), forKey: K.hrZoneThresholds) }
            stampSyncedEdit("hrZoneThresholds")
        }
    }
    /// Step-calibration divisor (#139/#132): counter ticks per real step for the @57 motion
    /// counter. 1.0 = raw pass-through (default — no behavior change). Clamped 0.5–30.0
    /// (WHOOP 5/MG motion-counter overcount can reach ~24×, so the ceiling has to be high).
    /// Written by the Settings stepper AND by `IntelligenceEngine`'s auto-fit (which fits the
    /// divisor from days carrying both strap ticks and a phone step count) — the auto-fit only
    /// ever writes while `stepTicksPerStepManual` is false.
    @Published var stepTicksPerStep: Double {
        didSet { d.set(min(max(stepTicksPerStep, 0.5), 30.0), forKey: K.stepScale) }
    }
    /// True when the user set `stepTicksPerStep` by hand — the engine's ticks-per-step auto-fit
    /// never overwrites a manual value. Migration: installs that predate the flag have no stored
    /// Bool, so init seeds it from whether the stored divisor differs from the 1.0 default — a
    /// non-default value could only have been hand-calibrated. The engine writes the flag
    /// explicitly (false) on every auto-fit, so the fallback only answers for genuinely-old
    /// installs.
    @Published var stepTicksPerStepManual: Bool { didSet { d.set(stepTicksPerStepManual, forKey: K.stepScaleManual) } }
    /// How many overlapping strap+phone days fed the last ticks-per-step fit. The engine writes
    /// the usable-day count even below the fit threshold, so the Settings caption can report
    /// progress ("auto-fit needs 3 days, have 1") rather than going silent.
    @Published var stepTicksPerStepSampleDays: Int { didSet { d.set(stepTicksPerStepSampleDays, forKey: K.stepScaleDays) } }

    // ── Steps ESTIMATE calibration (WHOOP 4.0; StepsEstimateEngine) ─────────────────────────────
    // Written by IntelligenceEngine each analytics pass from the auto-fit against phone steps, and
    // read by the Settings/Steps screen to display + adjust the calibration. `stepsManualCoefficient`
    // is the ONLY user-settable field (0 = auto-fit; > 0 = manual override fed into calibrate()); the
    // other three are fitted outputs, surfaced read-only.
    /// Fitted (or manually-set) steps-per-unit-of-motion coefficient last persisted by the engine.
    @Published var stepsCalibrationCoefficient: Double { didSet { d.set(stepsCalibrationCoefficient, forKey: K.stepsCoeff) } }
    /// How many calibration days fed the last auto-fit (0 when purely manual / not yet fit).
    @Published var stepsCalibrationSampleDays: Int { didSet { d.set(stepsCalibrationSampleDays, forKey: K.stepsSampleDays) } }
    /// 0–1 trust in the last fit (1.0 for a manual coefficient).
    @Published var stepsCalibrationConfidence: Double { didSet { d.set(stepsCalibrationConfidence, forKey: K.stepsConfidence) } }
    /// True when the persisted coefficient came from the user's manual override, not an auto-fit.
    @Published var stepsCalibrationManual: Bool { didSet { d.set(stepsCalibrationManual, forKey: K.stepsManualFlag) } }
    /// User-set manual coefficient. 0 = auto-fit (nil to the engine); > 0 = manual override.
    @Published var stepsManualCoefficient: Double { didSet { d.set(max(0, stepsManualCoefficient), forKey: K.stepsManualCoeff); stampSyncedEdit("stepsManualCoefficient") } }
    /// #1816: true when the strap has banked ANY motion (gravity samples → `dayMotionIntensity > 0`)
    /// in the calibration scan window. Written by `IntelligenceEngine` on every analytics pass so it
    /// tracks a fresh strap's first sync without a separate query. The Today tile reads this to decide
    /// whether "Need N more days where your phone also counted steps" is the honest caption or a lie:
    /// a step estimate is `motion * coefficient`, so with the motion half missing neither the estimate
    /// nor the fit moves however many phone-counted days the user collects. The caption that names only
    /// the phone half is actively misleading — it sent a field reporter to enter Apple Health steps by
    /// hand expecting calibration to start, which it cannot without strap motion. Twin of Android's
    /// `ProfileStore.stepsHasBankedMotion`.
    @Published var stepsHasBankedMotion: Bool { didSet { d.set(stepsHasBankedMotion, forKey: K.stepsHasMotion) } }

    // ── Profile picture (optional, on-device only) ──────────────────────────────────────────────
    /// The user's chosen profile photo as JPEG bytes, or nil for the default SF-Symbol fallback.
    /// LOCAL-ONLY — like every other field here it lives in UserDefaults on this device; MOVA is
    /// fully offline so this is never uploaded anywhere. Always set via ``setAvatar(_:)`` (which
    /// downscales) rather than written directly, so the persisted blob stays small (~256px).
    @Published var avatarImageData: Data? {
        didSet {
            if let avatarImageData { d.set(avatarImageData, forKey: K.avatar) }
            else { d.removeObject(forKey: K.avatar) }
        }
    }

    // ── Unified-profile sync (docs/proposals/unified-profile-sync.md) ────────────────────────────
    /// Per-field wall-clock (epoch seconds) of the last LOCAL edit for each synced profile field
    /// (§3.2's `fieldTimestamps`, stored in seconds and converted to epoch-ms on the wire). Stamped
    /// by each synced field's `didSet` on user edits — including while signed out, so the merge's
    /// per-field LWW has a real local edit time to compare when the user later signs in.
    /// JSON-persisted under `profile.fieldTimestamps`; merge-applied writes do NOT re-stamp
    /// (see `isApplyingRemote`).
    private(set) var fieldTimestamps: [String: TimeInterval] = [:]
    /// True only while `apply(_:)` writes merge-winning values. Guards the didSet stamps: without
    /// it every pull would look like a fresh local edit and a stale remote field could never win.
    private(set) var isApplyingRemote = false

    private let d = UserDefaults.standard
    private enum K {
        static let dateOfBirth = "profile.dateOfBirth"
        /// Pre-#146 age key. No longer the source of truth; kept mirrored from `dateOfBirth` so the
        /// cross-platform `.movabak` whitelist keeps round-tripping an Int age unchanged.
        static let legacyAge = "profile.age"
        static let sex = "profile.sex", weight = "profile.weightKg"
        static let height = "profile.heightCm", hrMax = "profile.hrMaxOverride"
        static let hrZoneThresholds = "profile.hrZoneThresholds"
        static let stepScale = "profile.stepTicksPerStep"
        static let stepScaleManual = "profile.stepTicksPerStepManual"
        static let stepScaleDays = "profile.stepTicksPerStepSampleDays"
        static let waist = "profile.waistCm"
        static let stepsCoeff = "profile.stepsCalibrationCoefficient"
        static let stepsSampleDays = "profile.stepsCalibrationSampleDays"
        static let stepsConfidence = "profile.stepsCalibrationConfidence"
        static let stepsManualFlag = "profile.stepsCalibrationManual"
        static let stepsManualCoeff = "profile.stepsManualCoefficient"
        static let stepsHasMotion = "profile.stepsHasBankedMotion"
        static let avatar = "profile.avatarImageData"
        /// JSON `{field: epochSeconds}` — the per-field edit times the profile merge compares.
        static let fieldTimestamps = "profile.fieldTimestamps"
    }

    init() {
        // #146 age migration. `dateOfBirth` is authoritative whenever it exists, so age advances on
        // its own. A pre-#146 install — or a `.movabak` restore, which writes only the legacy Int age
        // and clears any stale DOB (see `BackupSettings.apply`) — has no DOB yet, so derive one from
        // the stored age. Nothing stored → the age-30 default. Deliberately NO equality heuristic: a
        // present DOB is never second-guessed against the mirrored age (doing so would re-freeze age
        // every birthday, the exact staleness #146 fixes).
        let resolvedISO: String
        if let iso = d.string(forKey: K.dateOfBirth), ProfileDateStamp.isValidISO(iso) {
            resolvedISO = iso
        } else if let legacy = d.object(forKey: K.dateOfBirth) as? Date {
            // Pre-#022 stored form: local-midnight instant. Format in the CURRENT calendar — the
            // same assumption the old export path made — to recover the picked day, then persist
            // the civil string so it never drifts again (spec 022 FR-06; idempotent re-run).
            resolvedISO = ProfileDateStamp.iso(legacy)
        } else if let legacyAge = d.object(forKey: K.legacyAge) as? Int {
            resolvedISO = Self.dateOfBirthISO(forAge: legacyAge)
        } else {
            resolvedISO = Self.dateOfBirthISO(forAge: 30)
        }
        dateOfBirthISO = resolvedISO
        // `didSet` doesn't fire for the initial assignment inside `init`, so persist the resolved DOB
        // and its mirrored age explicitly — otherwise a migrated/derived DOB never reaches storage
        // until the user next edits it. Written from the LOCAL (not `self.dateOfBirthISO`, which Swift
        // forbids reading before every stored property is initialized).
        d.set(resolvedISO, forKey: K.dateOfBirth)
        d.set(Self.years(fromISO: resolvedISO, to: Date()), forKey: K.legacyAge)
        sex = d.string(forKey: K.sex) ?? "male"
        weightKg = d.object(forKey: K.weight) as? Double ?? 75
        heightCm = d.object(forKey: K.height) as? Double ?? 178
        waistCm = d.object(forKey: K.waist) as? Double ?? 0
        hrMaxOverride = d.object(forKey: K.hrMax) as? Int ?? 0
        let storedThresholds = d.string(forKey: K.hrZoneThresholds)?
            .split(separator: ",").compactMap { Int($0) } ?? []
        hrZoneThresholds = Self.validZoneThresholds(storedThresholds) ? storedThresholds : []
        let storedStepScale = min(max(d.object(forKey: K.stepScale) as? Double ?? 1.0, 0.5), 30.0)
        stepTicksPerStep = storedStepScale
        // Migration: on installs that predate the flag, a stored divisor other than the 1.0
        // default was hand-calibrated — honour it as manual rather than letting the auto-fit
        // overwrite the user's tuning on the first pass. The engine stamps the flag explicitly
        // on every auto-fit, so this fallback only answers for genuinely-old installs.
        stepTicksPerStepManual = d.object(forKey: K.stepScaleManual) as? Bool ?? (storedStepScale != 1.0)
        stepTicksPerStepSampleDays = d.object(forKey: K.stepScaleDays) as? Int ?? 0
        stepsCalibrationCoefficient = d.object(forKey: K.stepsCoeff) as? Double ?? 0
        stepsCalibrationSampleDays = d.object(forKey: K.stepsSampleDays) as? Int ?? 0
        stepsCalibrationConfidence = d.object(forKey: K.stepsConfidence) as? Double ?? 0
        stepsCalibrationManual = d.object(forKey: K.stepsManualFlag) as? Bool ?? false
        stepsManualCoefficient = max(0, d.object(forKey: K.stepsManualCoeff) as? Double ?? 0)
        stepsHasBankedMotion = d.object(forKey: K.stepsHasMotion) as? Bool ?? false
        avatarImageData = d.data(forKey: K.avatar)
        fieldTimestamps = Self.loadFieldTimestamps(from: d)
    }

    // MARK: - Profile picture

    /// Whether a profile photo is set.
    var hasAvatar: Bool { avatarImageData != nil }

    /// Set the profile photo from raw image bytes (e.g. from a `PhotosPicker` / `NSOpenPanel`),
    /// downscaling to a small square so the persisted UserDefaults blob stays tiny. Passing nil
    /// clears it. If downscaling can't decode the bytes, the originals are stored as-is rather than
    /// dropping the user's pick. To remove a photo, pass nil or call ``clearAvatar()``.
    func setAvatar(_ data: Data?) {
        guard let data else { avatarImageData = nil; return }
        // Downscale to ~256px before persisting; fall back to the raw bytes if decoding fails so a
        // valid-but-unusual image still saves rather than silently dropping.
        avatarImageData = AvatarImage.downscaledJPEG(from: data, maxDimension: 256) ?? data
    }

    /// Remove the profile photo (reverts the header / Settings to the default icon).
    func clearAvatar() { avatarImageData = nil }

    /// The manual override to feed into `StepsEstimateEngine.calibrate(_:manualOverride:)`:
    /// nil when 0 (auto-fit), the positive value otherwise.
    var stepsManualOverride: Double? { stepsManualCoefficient > 0 ? stepsManualCoefficient : nil }

    /// Current age in whole years, derived from `dateOfBirthISO` (#146) rather than a number the user
    /// has to remember to update. Every existing caller (HR zones, calories, Fitness/Body Age) reads
    /// this unchanged.
    var age: Int { Self.years(fromISO: dateOfBirthISO, to: Date()) }

    /// Whole years elapsed `from`→`to` (floor — a birthday not yet reached this year doesn't count).
    nonisolated static func years(from: Date, to: Date) -> Int {
        Calendar.current.dateComponents([.year], from: from, to: to).year ?? 0
    }

    /// `years(from:to:)` over the canonical ISO day — parsed as components, never as an instant, so
    /// the result cannot shift with the device's timezone (spec 022).
    nonisolated static func years(fromISO iso: String, to date: Date) -> Int {
        let parts = iso.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else { return 0 }
        return Calendar.current.dateComponents(
            [.year],
            from: DateComponents(year: year, month: month, day: day),
            to: Calendar.current.dateComponents([.year, .month, .day], from: date)
        ).year ?? 0
    }

    /// A date of birth `age` whole years before today, anchored to today's month/day so the derived
    /// age is exactly `age`. Used to migrate a stored manual age and to seed the DOB picker.
    nonisolated static func dateOfBirth(forAge age: Int) -> Date {
        Calendar.current.date(byAdding: .year, value: -age, to: Date()) ?? Date()
    }

    /// `dateOfBirth(forAge:)` rendered straight to the canonical civil string — the form init and
    /// the age-restore path persist.
    nonisolated static func dateOfBirthISO(forAge age: Int) -> String {
        ProfileDateStamp.iso(dateOfBirth(forAge: age))
    }

    /// Bounds for the DOB picker, matching the old 13...100 age `Stepper` range so a pick can't derive
    /// an out-of-range age.
    nonisolated static var dateOfBirthRange: ClosedRange<Date> {
        dateOfBirth(forAge: 100)...dateOfBirth(forAge: 13)
    }

    /// The effective HRmax an EFFORT score is computed against, resolved exactly as `AnalyticsEngine`
    /// resolves it: the manual override when one is set, else Tanaka from age, else nil.
    ///
    /// Deliberately not `hrMax` below, which answers a different question and differs from this one in
    /// two ways: it rounds Tanaka to an Int, and for an age-less profile it returns 208 rather than nil.
    /// A day scored through it would not match the day the engine stored either.
    ///
    /// #2460: today's live Effort is computed in the Today views rather than read from the scored day,
    /// and both of them passed Tanaka here with no reference to the override. Because the ring shows
    /// `StrainScorer.effectiveEffort(live:stored:)`, which is `max(live, stored)`, and an override is
    /// normally set BECAUSE the real maximum is above the formula, the Tanaka value was not merely
    /// different, it was always the larger of the two and so always the one displayed. The setting
    /// therefore did nothing until the day stopped being today. Both views now read this, so the live
    /// value and the stored day are scored against one number.
    var effortHRmax: Double? {
        if hrMaxOverride > 0 { return Double(hrMaxOverride) }
        return age > 0 ? StrainScorer.tanakaHRmax(age: Double(age)) : nil
    }

    /// Tanaka estimate unless overridden.
    var hrMax: Int { hrMaxOverride > 0 ? hrMaxOverride : Int((208 - 0.7 * Double(age)).rounded()) }

    /// Personalized zone starts after enforcing the same five-value invariant as `HRZones`.
    var customHRZoneLowerBounds: [Double]? {
        guard Self.validZoneThresholds(hrZoneThresholds) else { return nil }
        return hrZoneThresholds.map(Double.init)
    }

    /// The single display-zone model used by live HR, workout splits, and haptic coaching.
    var hrZoneSet: HRZoneSet {
        HRZones.zones(maxHR: Double(hrMax), customLowerBounds: customHRZoneLowerBounds)
    }

    var hasCustomHRZones: Bool { customHRZoneLowerBounds != nil }

    /// Enable by seeding the editor with boundaries that classify integer BPM exactly like today's
    /// conventional percentages; disabling removes the override and immediately restores defaults.
    func setCustomHRZonesEnabled(_ enabled: Bool) {
        hrZoneThresholds = enabled ? HRZones.defaultLowerBounds(maxHR: Double(hrMax)) : []
    }

    /// Move one boundary while preserving strict ordering. Neighbour-aware clamps make it impossible
    /// for the stepper to create a gap, overlap, or invalid persisted state.
    func stepHRZoneThreshold(at index: Int, up: Bool) {
        guard hrZoneThresholds.indices.contains(index) else { return }
        var next = hrZoneThresholds
        let floor = index == 0 ? HRZones.customBPMRange.lowerBound : next[index - 1] + 1
        let ceiling = index == next.count - 1 ? HRZones.customBPMRange.upperBound : next[index + 1] - 1
        guard floor <= ceiling else { return }   // no room between neighbours -> no-op (parity w/ Kotlin)
        next[index] = min(max(next[index] + (up ? 1 : -1), floor), ceiling)
        hrZoneThresholds = next
    }

    nonisolated static func validZoneThresholds(_ values: [Int]) -> Bool {
        guard values.count == 5,
              values.allSatisfy(HRZones.customBPMRange.contains) else { return false }
        return zip(values, values.dropFirst()).allSatisfy(<)
    }

    /// Whether the cycle-awareness opt-in applies to this profile (#801). Cycle phase is read from the
    /// MENSTRUAL skin-temperature shift, so the opt-in (the Health card + the Automations toggle) is only
    /// offered to profiles it can apply to and is NOT shown for male profiles. `sex` is the free String
    /// "male" | "female" | "nonbinary"; we gate by excluding "male" (case-insensitive) so any non-male
    /// value, including unrecognised ones, still sees the opt-in rather than being silently excluded.
    var cycleAwarenessApplies: Bool { Self.cycleAwarenessApplies(sex: sex) }

    /// Pure form of ``cycleAwarenessApplies`` for the given `sex` token, so the gate can be unit-tested
    /// without a live store / UserDefaults. `nonisolated` because it is a pure function over its argument
    /// (no actor state), so the gate and its tests can call it from any context.
    nonisolated static func cycleAwarenessApplies(sex: String) -> Bool {
        sex.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() != "male"
    }

    /// Whether the cycle-awareness OFFER should be VISIBLE for a profile: eligible by sex AND not hidden
    /// by the user's "not for me" opt-out. `hidden` is USER-controlled and never age-derived — a
    /// respectful hide, not an assumption about menopause. Pure, so the combined gate is unit-testable.
    nonisolated static func cycleAwarenessVisible(sex: String, hidden: Bool) -> Bool {
        cycleAwarenessApplies(sex: sex) && !hidden
    }

    /// Allowed range for the step-calibration divisor (#132). 5/MG straps overcount by
    /// up to ~24×, so the old 4.0 ceiling could never reach the truth.
    static let stepScaleRange: ClosedRange<Double> = 0.5...30.0

    /// Variable step for the calibration stepper so high values stay reachable: fine near
    /// the 1.0 default (where most people land), coarse up at the 20s+ a 5/MG needs. A flat
    /// 0.1 step from 0.5 to 30 would be ~295 taps — unusable.
    /// - `< 2.0` → 0.1   (precision around the default)
    /// - `2.0–5.0` → 0.5
    /// - `≥ 5.0` → 1.0   (ballpark the ~24× overcount in ~19 taps)
    static func stepScaleIncrement(for value: Double) -> Double {
        switch value {
        case ..<2.0: return 0.1
        case ..<5.0: return 0.5
        default: return 1.0
        }
    }

    /// One increment/decrement of the calibration divisor, snapped to the increment grid and
    /// clamped to ``stepScaleRange``. Decrement uses the increment for the *target* band so the
    /// up/down sequence is symmetric at the band boundaries (e.g. 5.0 −1 → 4.0, 4.0 +0.5 → 4.5).
    static func steppedStepScale(_ value: Double, up: Bool) -> Double {
        let delta = up ? stepScaleIncrement(for: value)
                       : stepScaleIncrement(for: value - 0.0001)
        let next = ((value + (up ? delta : -delta)) / delta).rounded() * delta
        return min(max(next, stepScaleRange.lowerBound), stepScaleRange.upperBound)
    }

    // MARK: - Unified profile sync (docs/proposals/unified-profile-sync.md §3.2/§4)

    /// The local profile as a `/api/v1/profile` document. All eight synced fields are
    /// always present — every install has a full default profile, and a never-edited
    /// field simply carries no timestamp, so any remote edit still beats the default.
    /// NOT exported (§3.5): avatar, `stepTicksPerStep`, the `stepsCalibration*`
    /// engine outputs, `stepsHasBankedMotion`, display prefs.
    func syncDocument() -> ProfileDocument {
        var fields = ProfileFields()
        fields.dateOfBirth = dateOfBirthISO
        fields.sex = sex
        fields.weightKg = weightKg
        fields.heightCm = heightCm
        fields.waistCm = waistCm
        fields.hrMaxOverride = hrMaxOverride
        fields.hrZoneThresholds = hrZoneThresholds
        fields.stepsManualCoefficient = stepsManualCoefficient
        fields.dayCycleMode = d.string(forKey: DayCycleMode.storageKey)
            .flatMap(DayCycleMode.init(rawValue:))?.rawValue
        let ts = fieldTimestamps.mapValues { Int64(($0 * 1000).rounded()) }
        return ProfileDocument(fields: fields, fieldTimestamps: ts, updatedAt: ts.values.max() ?? 0)
    }

    /// Applies a merge-winning document (§3.3): writes each present field through the
    /// persisted setters under `isApplyingRemote` so the writes don't re-stamp, then
    /// adopts the document's per-field timestamps for the fields it carries (the winner's
    /// clock — the next merge must compare against the winning side's edit time).
    func apply(_ document: ProfileDocument) {
        isApplyingRemote = true
        defer { isApplyingRemote = false }
        let f = document.fields
        if let raw = f.dayCycleMode, let mode = DayCycleMode(rawValue: raw) {
            setDayCycleMode(mode)
        }
        if let dob = f.dateOfBirth, ProfileDateStamp.isValidISO(dob) { dateOfBirthISO = dob }
        if let sex = f.sex { self.sex = sex }
        if let weight = f.weightKg { weightKg = weight }
        if let height = f.heightCm { heightCm = height }
        if let waist = f.waistCm { waistCm = waist }
        if let hrMax = f.hrMaxOverride { hrMaxOverride = hrMax }
        // Empty = conventional zones; a malformed non-empty array is dropped rather
        // than persisted — the store's invariant only ever holds valid-or-empty.
        if let zones = f.hrZoneThresholds, zones.isEmpty || Self.validZoneThresholds(zones) {
            hrZoneThresholds = zones
        }
        if let coeff = f.stepsManualCoefficient { stepsManualCoefficient = max(0, coeff) }
        for (key, ms) in document.fieldTimestamps {
            fieldTimestamps[key] = TimeInterval(ms) / 1000
        }
        persistFieldTimestamps()
    }

    func setDayCycleMode(_ mode: DayCycleMode) {
        d.set(mode.rawValue, forKey: DayCycleMode.storageKey)
        stampSyncedEdit("dayCycleMode")
    }

    /// Stamps a synced field's local-edit time on a user write. Suppressed while a
    /// merge applies remote winners so a pull can't turn into phantom local edits.
    private func stampSyncedEdit(_ field: String) {
        guard !isApplyingRemote else { return }
        fieldTimestamps[field] = Date().timeIntervalSince1970
        persistFieldTimestamps()
    }

    private func persistFieldTimestamps() {
        // JSON object of Doubles only — the same primitive-kinds rule the `.movabak`
        // whitelist enforces (Int/Double/String cross the wire, nothing richer).
        guard let data = try? JSONSerialization.data(withJSONObject: fieldTimestamps) else { return }
        d.set(data, forKey: K.fieldTimestamps)
    }

    private static func loadFieldTimestamps(from defaults: UserDefaults) -> [String: TimeInterval] {
        guard let data = defaults.data(forKey: K.fieldTimestamps),
              let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return raw.compactMapValues { ($0 as? NSNumber)?.doubleValue }
    }
}
