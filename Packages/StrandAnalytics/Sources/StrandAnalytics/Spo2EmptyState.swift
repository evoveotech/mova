import Foundation
import WhoopProtocol

/// WHY a SpO₂ surface has nothing to show — resolved from DEVICE facts, never from the data, so a
/// tile/card can say the honest reason instead of a bare "—" or a generic "No data".
///
/// The four outcomes and the rule each encodes:
///
///  - `strapCannotReport` — a POSITIVELY-identified WHOOP 4.0. The v24 layout carries the raw
///    red/IR pair (`spo2_red@68` / `spo2_ir@70`), but those channels are `ir = red + k` locked (the
///    #1617 census: corr +1.000 across 1172 consecutive transitions on a 22 h capture), so a
///    ratio-of-ratios has no second independent signal to work on — and WHOOP computes the %
///    server-side regardless. Waiting CANNOT help; an import is the only path.
///  - `estimateAvailableOff` — the device banks a candidate (a 5/MG's `spo2_candidate_82` byte, or
///    an Oura ring's own `0x6F`) but the opt-in display toggle is OFF. Naming the switch beats
///    implying more nights (#1617).
///  - `estimateOnNoReading` — same devices with the toggle ON: genuinely just needs a night MOVA
///    can read, so the copy stays a data statement, not a capability claim.
///  - `generic` — family not established. `DeviceFamily` cannot represent "not a WHOOP", and a
///    null/unknown device must never be handed generation-specific copy (#171/#1086), so this is
///    the safe fall-through that keeps the previous neutral wording.
///
/// Byte-parity twin of the Kotlin `Spo2EmptyState` (`com.mova.analytics`): same inputs, same four
/// outcomes, same precedence. Copy lives in the app layer — this returns the REASON, each surface
/// maps it to localized text.
public enum Spo2EmptyReason: String, Sendable, Equatable {
    case strapCannotReport
    case estimateAvailableOff
    case estimateOnNoReading
    case generic
}

public enum Spo2EmptyState {

    /// The Blood Oxygen (calibrated %) reason. `whoopFamily` must be POSITIVE evidence only —
    /// `DeviceFamily.confirmedRegistryFamily` or the connection-identified `selectedWhoopModel`
    /// pref — never the `forRegistryDevice` coalescing answer, which reads `.whoop5` for unknown
    /// labels and would hand a 4.0-of-unknown-labelling the "enable the estimate" switch that
    /// does nothing on its hardware. `activeIsOura` is separate because the ring IS an estimate
    /// source while `forRegistryDevice` returns nil for it (#1086).
    /// Kotlin twin: `Spo2EmptyState.reason`.
    public static func reason(whoopFamily: DeviceFamily?, activeIsOura: Bool,
                              candidateDisplayOn: Bool) -> Spo2EmptyReason {
        if whoopFamily == .whoop4 { return .strapCannotReport }
        if whoopFamily == .whoop5 || activeIsOura {
            return candidateDisplayOn ? .estimateOnNoReading : .estimateAvailableOff
        }
        return .generic
    }

    /// Whether the Raw SpO₂ ((red + IR) / 2 ADC) tile can EVER hold a value on this device —
    /// three answers, not two, because "unknown" must not claim a generation:
    ///
    ///  - `true`  — WHOOP 4.0. Its v24 records carry the `spo2_red`/`spo2_ir` pair.
    ///  - `false` — positively cannot: a 5/MG's v18 layout has no such fields (the
    ///    `testHistoricalV18OpticalFieldsAreNotNamedPhysiologically` guard asserts they decode as
    ///    nil), and an Oura ring's `0x6F` samples never land in the `spo2Red`/`spo2Ir` columns.
    ///  - `nil`   — family not established (legacy "WHOOP" label, no registry row, no identified
    ///    pref). Could still be a 4.0, so the data-state caption stands.
    ///
    /// Byte-parity twin of the Kotlin `Spo2EmptyState.rawCarriedByDevice`.
    public static func rawCarriedByDevice(whoopFamily: DeviceFamily?, activeIsOura: Bool) -> Bool? {
        if whoopFamily == .whoop4 { return true }
        if whoopFamily == .whoop5 || activeIsOura { return false }
        return nil
    }
}
