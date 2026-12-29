import Foundation

// MARK: - ChargeBand — the ONE definition of what a Charge score means
//
// The canonical banding for a 0...100 Charge score, shared by the ring colour, the state word and the
// score explanations so they cannot disagree about the same number. The thresholds are the ones already
// shipped (25 / 50 / 70 / 88), deliberately NOT WHOOP's 33 / 66: the five words are already translated
// in the catalog and quoted by the Charge explanation, so moving the boundaries would silently change
// what existing, already-translated sentences mean.
//
// The band is split from the colour lookup on purpose: a SwiftUI `Color` wraps a dynamic catalog colour
// in a fresh provider per access, so two reads of one palette token are not `==` and a test asserting on
// the colour would compare identities rather than the banding it means to check. So the BAND is what is
// pinned by tests; the colour hangs off it.
//
// Lives in StrandDesign rather than StrandAnalytics because StrandDesign is deliberately
// dependency-free and watchOS-safe, and it is the only module every Charge surface imports. Pure
// Foundation: no SwiftUI, no clock, no I/O.
public enum ChargeBand: String, CaseIterable, Equatable, Sendable {
    case depleted
    case low
    case moderate
    case primed
    case peak

    /// The band a 0...100 Charge score falls in. A boundary belongs to the band ABOVE it (a score of
    /// exactly 70 reads `primed`, not `moderate`), matching the `..<` cases the state words shipped with.
    public static func of(score: Double) -> ChargeBand {
        switch score {
        case ..<25: return .depleted
        case ..<50: return .low
        case ..<70: return .moderate
        case ..<88: return .primed
        default:    return .peak
        }
    }

    /// The uppercase state word for this band: DEPLETED · LOW · MODERATE · PRIMED · PEAK, the same words
    /// `StrandPalette.recoveryState(_:)` returns. Localized from the package catalog, which is why every
    /// caller must go through the package bundle.
    public var word: String {
        switch self {
        case .depleted: return String(localized: "DEPLETED", bundle: .module)
        case .low:      return String(localized: "LOW", bundle: .module)
        case .moderate: return String(localized: "MODERATE", bundle: .module)
        case .primed:   return String(localized: "PRIMED", bundle: .module)
        case .peak:     return String(localized: "PEAK", bundle: .module)
        }
    }
}
