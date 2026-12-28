import Foundation
import StrandAnalytics

/// Maps `Spo2EmptyReason` to the localized caption each SpO₂ surface shows instead of a bare "—".
/// One place so the Today tile, dashboard card, Liquid card, vitals tiles and the metric detail all
/// tell the same honest story — and the Kotlin `spo2EmptyCaption` twin mirrors it string-for-string.
enum Spo2EmptyCopy {

    /// Tile/card caption — short, fits under a stat value.
    static func caption(_ reason: Spo2EmptyReason) -> String {
        switch reason {
        case .strapCannotReport:    return String(localized: "Not measured by this strap")
        case .estimateAvailableOff: return String(localized: "Strap estimate available — enable in Settings")
        case .estimateOnNoReading:  return String(localized: "toggle ON · no estimate yet")
        case .generic:              return String(localized: "No SpO₂ import or Health value")
        }
    }

    /// Metric-detail line — the longer, actionable version for a full screen.
    static func detail(_ reason: Spo2EmptyReason) -> String {
        switch reason {
        case .strapCannotReport:
            return String(localized: "Your strap doesn't measure blood oxygen — an Apple Health or WHOOP export import fills this.")
        case .estimateAvailableOff:
            return String(localized: "Your strap banks a blood-oxygen estimate. Turn on \"Blood Oxygen: strap estimate\" in Settings to see it here.")
        case .estimateOnNoReading:
            return String(localized: "The strap estimate is on — no in-band reading yet. This fills after a night the strap banks.")
        case .generic:
            return String(localized: "Import your history first. A WHOOP export in Data Sources fills every metric you can explore here in about a minute.")
        }
    }
}
