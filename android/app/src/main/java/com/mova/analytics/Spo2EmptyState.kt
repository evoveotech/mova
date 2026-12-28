package com.mova.analytics

import com.mova.protocol.DeviceFamily

/**
 * WHY a SpO₂ surface has nothing to show — resolved from DEVICE facts, never from the data, so a
 * tile/card can say the honest reason instead of a bare "—" or a generic "No data".
 *
 * The four outcomes and the rule each encodes:
 *
 *  - [STRAP_CANNOT_REPORT] — a POSITIVELY-identified WHOOP 4.0. The v24 layout carries the raw
 *    red/IR pair (`spo2_red@68` / `spo2_ir@70`), but those channels are `ir = red + k` locked (the
 *    #1617 census: corr +1.000 across 1172 consecutive transitions on a 22 h capture), so a
 *    ratio-of-ratios has no second independent signal to work on — and WHOOP computes the %
 *    server-side regardless. Waiting CANNOT help; an import is the only path.
 *  - [ESTIMATE_AVAILABLE_OFF] — the device banks a candidate (a 5/MG's `spo2_candidate_82` byte, or
 *    an Oura ring's own `0x6F`) but the opt-in display toggle is OFF. Naming the switch beats
 *    implying more nights (#1617).
 *  - [ESTIMATE_ON_NO_READING] — same devices with the toggle ON: genuinely just needs a night MOVA
 *    can read, so the copy stays a data statement, not a capability claim.
 *  - [GENERIC] — family not established. `DeviceFamily` cannot represent "not a WHOOP", and a
 *    null/unknown device must never be handed generation-specific copy (#171/#1086), so this is
 *    the safe fall-through that keeps the previous neutral wording.
 *
 * Byte-parity twin of the Swift `Spo2EmptyState` (`StrandAnalytics`): same inputs, same four
 * outcomes, same precedence. Copy lives in the ui layer — this returns the REASON, each surface
 * maps it to localized text.
 */
enum class Spo2EmptyReason {
    STRAP_CANNOT_REPORT,
    ESTIMATE_AVAILABLE_OFF,
    ESTIMATE_ON_NO_READING,
    GENERIC,
}

object Spo2EmptyState {

    /**
     * The Blood Oxygen (calibrated %) reason. [whoopFamily] must be POSITIVE evidence only —
     * `DeviceFamily.confirmedRegistryFamily` or the connection-identified `selectedWhoopModel`
     * pref — never the `forRegistryDevice` coalescing answer, which reads [DeviceFamily.WHOOP5]
     * for unknown labels and would hand a 4.0-of-unknown-labelling the "enable the estimate"
     * switch that does nothing on its hardware. [activeIsOura] is separate because the ring IS an
     * estimate source while `forRegistryDevice` returns null for it (#1086).
     * Swift twin: `Spo2EmptyState.reason`.
     */
    fun reason(whoopFamily: DeviceFamily?, activeIsOura: Boolean,
               candidateDisplayOn: Boolean): Spo2EmptyReason {
        if (whoopFamily == DeviceFamily.WHOOP4) return Spo2EmptyReason.STRAP_CANNOT_REPORT
        if (whoopFamily == DeviceFamily.WHOOP5 || activeIsOura) {
            return if (candidateDisplayOn) Spo2EmptyReason.ESTIMATE_ON_NO_READING
                   else Spo2EmptyReason.ESTIMATE_AVAILABLE_OFF
        }
        return Spo2EmptyReason.GENERIC
    }

    /**
     * Whether the Raw SpO₂ ((red + IR) / 2 ADC) tile can EVER hold a value on this device —
     * three answers, not two, because "unknown" must not claim a generation:
     *
     *  - `true`  — WHOOP 4.0. Its v24 records carry the `spo2_red`/`spo2_ir` pair.
     *  - `false` — positively cannot: a 5/MG's v18 layout has no such fields (the
     *    `testHistoricalV18OpticalFieldsAreNotNamedPhysiologically` guard asserts they decode as
     *    null), and an Oura ring's `0x6F` samples never land in the `spo2Red`/`spo2Ir` columns.
     *  - `null`  — family not established (legacy "WHOOP" label, no registry row, no identified
     *    pref). Could still be a 4.0, so the data-state caption stands.
     *
     * Byte-parity twin of the Swift `Spo2EmptyState.rawCarriedByDevice`.
     */
    fun rawCarriedByDevice(whoopFamily: DeviceFamily?, activeIsOura: Boolean): Boolean? {
        if (whoopFamily == DeviceFamily.WHOOP4) return true
        if (whoopFamily == DeviceFamily.WHOOP5 || activeIsOura) return false
        return null
    }
}
