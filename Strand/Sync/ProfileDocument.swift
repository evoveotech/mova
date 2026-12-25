import Foundation

// MARK: - Profile document (hosted-sync wire shape)
//
// The `GET/PUT /api/v1/profile` payload from docs/proposals/unified-profile-sync.md
// §3.2: one body-profile document per account so the profile follows the user across
// devices while `ProfileStore` (UserDefaults) stays the local authority. This file is
// deliberately Foundation-only — the merge must compile standalone (`swiftc -O
// ProfileDocument.swift main.swift`) so its stdout can be pasted verbatim as the
// Kotlin oracle literal (AGENTS.md parity contract), and its Kotlin twin is
// `ProfileMerge` in the Android tree.

/// The profile document in both directions (§3.2). `fields` carries the eight synced
/// body-profile values; `fieldTimestamps` carries the per-field client wall-clock of
/// that field's last edit in **epoch milliseconds** (absent = epoch 0); `updatedAt` is
/// the max field timestamp.
struct ProfileDocument: Codable, Equatable {
    var fields: ProfileFields
    var fieldTimestamps: [String: Int64]
    var updatedAt: Int64
}

/// The synced field set (§3.2). Optionals encode via `encodeIfPresent`, so an unset
/// field is simply absent from the JSON. `dateOfBirth` is ISO-8601 `YYYY-MM-DD` (no
/// timezone); `sex` ∈ "male"|"female"|"nonbinary"; `waistCm`/`hrMaxOverride`/
/// `stepsManualCoefficient` use 0 = unset (matching `ProfileStore`);
/// `hrZoneThresholds` is a 5-element int array, empty = conventional %HRmax zones.
struct ProfileFields: Codable, Equatable {
    var dateOfBirth: String?
    var sex: String?
    var weightKg: Double?
    var heightCm: Double?
    var waistCm: Double?
    var hrMaxOverride: Int?
    var hrZoneThresholds: [Int]?
    var stepsManualCoefficient: Double?
    var dayCycleMode: String?
}

/// One profile field's value, tagged so the merge can treat strings, numbers and
/// arrays uniformly while still merging each field as a WHOLE value — never
/// element-wise (§5.1: a winning `hrZoneThresholds` of `[]` replaces the local array).
enum ProfileFieldValue: Equatable {
    case text(String)
    case number(Double)
    case integer(Int)
    case integers([Int])
}

extension ProfileFields {
    /// Reads one field by its wire key; nil for an unknown key or an unset field.
    func value(forKey key: String) -> ProfileFieldValue? {
        switch key {
        case "dateOfBirth": return dateOfBirth.map(ProfileFieldValue.text)
        case "sex": return sex.map(ProfileFieldValue.text)
        case "weightKg": return weightKg.map(ProfileFieldValue.number)
        case "heightCm": return heightCm.map(ProfileFieldValue.number)
        case "waistCm": return waistCm.map(ProfileFieldValue.number)
        case "hrMaxOverride": return hrMaxOverride.map(ProfileFieldValue.integer)
        case "hrZoneThresholds": return hrZoneThresholds.map(ProfileFieldValue.integers)
        case "stepsManualCoefficient": return stepsManualCoefficient.map(ProfileFieldValue.number)
        case "dayCycleMode": return dayCycleMode.map(ProfileFieldValue.text)
        default: return nil
        }
    }

    /// Writes one field by its wire key. Mismatched value kinds are dropped — the
    /// merge only ever produces values of the field's own kind.
    mutating func set(_ value: ProfileFieldValue, forKey key: String) {
        switch (key, value) {
        case ("dateOfBirth", .text(let v)): dateOfBirth = v
        case ("sex", .text(let v)): sex = v
        case ("weightKg", .number(let v)): weightKg = v
        case ("heightCm", .number(let v)): heightCm = v
        case ("waistCm", .number(let v)): waistCm = v
        case ("hrMaxOverride", .integer(let v)): hrMaxOverride = v
        case ("hrZoneThresholds", .integers(let v)): hrZoneThresholds = v
        case ("stepsManualCoefficient", .number(let v)): stepsManualCoefficient = v
        case ("dayCycleMode", .text(let v)): dayCycleMode = v
        default: break
        }
    }
}

// MARK: - Merge (§3.3 — identical in Java, Swift, Kotlin)

/// Per-field last-write-wins merge, pure over its inputs:
///
///     if remoteTs > localTs → take remote value + remoteTs
///     else                  → keep local value + localTs
///
/// An absent VALUE on a side means that side never had the field (effective
/// timestamp 0): a remote-only field fills in from remote even with no timestamp
/// contest; a local-only field is simply kept. Ties and absent timestamps keep
/// local — the device is never forced to accept a server value blindly (§2 local
/// authority). The returned `fieldTimestamps` carry the winning side's timestamp
/// per present field; `updatedAt` is their max.
enum ProfileMerge {
    /// The eight synced fields, in spec order — the merge iterates this list so the
    /// rule is applied identically for every field (§5.1 worked example: weightKg).
    static let fieldKeys = [
        "dateOfBirth", "sex", "weightKg", "heightCm", "waistCm",
        "hrMaxOverride", "hrZoneThresholds", "stepsManualCoefficient", "dayCycleMode",
    ]

    static func merge(local: ProfileDocument, remote: ProfileDocument) -> ProfileDocument {
        var fields = ProfileFields()
        var timestamps: [String: Int64] = [:]
        for key in fieldKeys {
            let localValue = local.fields.value(forKey: key)
            let remoteValue = remote.fields.value(forKey: key)
            // An absent value contributes no timestamp — it never "wins" a contest.
            let localTs = localValue == nil ? 0 : (local.fieldTimestamps[key] ?? 0)
            let remoteTs = remoteValue == nil ? 0 : (remote.fieldTimestamps[key] ?? 0)
            if let remoteValue, localValue == nil || remoteTs > localTs {
                // Remote is newer — or the field never existed locally (remote fills).
                fields.set(remoteValue, forKey: key)
                timestamps[key] = remoteTs
            } else if let localValue {
                // Local newer, tie, remote absent, or remote untimestamped: local keeps.
                fields.set(localValue, forKey: key)
                timestamps[key] = localTs
            }
        }
        return ProfileDocument(
            fields: fields,
            fieldTimestamps: timestamps,
            updatedAt: timestamps.values.max() ?? 0
        )
    }
}

// MARK: - ISO date stamp (§3.2)

/// `YYYY-MM-DD` (timezone-free) ↔ `Date` at local midnight. The DOB is a calendar
/// date, not an instant, so it formats/parses in the user's calendar — matching the
/// Android twin's LocalDate semantics.
enum ProfileDateStamp {
    static func iso(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func date(fromISO string: String, calendar: Calendar = .current) -> Date? {
        let parts = string.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              (1...12).contains(month), (1...31).contains(day) else { return nil }
        return calendar.date(from: DateComponents(year: year, month: month, day: day))
    }

    /// Strict shape+existence check: `Calendar.date(from:)` is lenient and would normalize
    /// `1990-02-31` into March, so validity is proven by the components round-tripping through
    /// the local-midnight Date back to the identical string (spec 022 FR-06).
    static func isValidISO(_ string: String, calendar: Calendar = .current) -> Bool {
        guard let d = date(fromISO: string, calendar: calendar) else { return false }
        return iso(d, calendar: calendar) == string
    }
}
