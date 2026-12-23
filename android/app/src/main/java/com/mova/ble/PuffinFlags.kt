package com.mova.ble

import android.content.Context
import android.content.SharedPreferences

/**
 * Opt-in switch for the WHOOP 5.0/MG ("puffin") protocol probes.
 *
 * Direct port of the macOS `PuffinFlags` (Strand/BLE/PuffinFlags.swift). Live HR on a
 * 5/MG strap already works over the standard profile after CLIENT_HELLO. These probes go further —
 * sending puffin-framed commands (e.g. asking the strap to start its realtime stream) to learn what
 * a real 5/MG strap responds to. They are guesses, so they are OFF by default and only ever written
 * to the puffin command characteristic (fd4b0002). A 5/MG owner can flip this on under Settings →
 * Off by default; 5/MG owners can switch it on to help map the protocol. It never touches WHOOP 4.0.
 *
 * The macOS app stored this in `UserDefaults` under the key `movaPuffinFlagss`; the Android
 * equivalent is [SharedPreferences]. The same key name is reused for parity.
 */
class PuffinFlags(
    private val prefs: SharedPreferences,
) {
    /** True if the user opted in to "Sleep staging (V2)": detected nights are re-staged with
     *  [com.mova.analytics.SleepStagerV2] (the transparent cardiorespiratory recipe, reimplemented from
     *  contributor PR #600) instead of the older V1 [com.mova.analytics.SleepStager]. Pure analysis switch
     *  — it changes ONLY which staging engine runs over an already-detected sleep window; detection, scoring
     *  and the V1 code path itself are untouched. Model-agnostic (works on WHOOP 4 and 5). **Default true —
     *  V2, not V1, is what stages a normal user's nights**:
     *  V2 was promoted to the default staging engine after a 44-subject cross-subject benchmark (AAUWSS +
     *  Walch sleep-accel, leave-one-subject-out) showed V2 strictly dominates V1 (kappa 0.35 vs 0.03, deep
     *  recall 55% vs 1%) — the multi-subject validation this recipe originally lacked. V1 remains available.
     *  Mirrors the macOS `PuffinFlags.sleepStagerV2Key`. */
    var sleepStagerV2: Boolean
        get() = prefs.getBoolean(KEY_SLEEP_STAGER_V2, true)
        set(v) = prefs.edit().putBoolean(KEY_SLEEP_STAGER_V2, v).apply()

    /** True if the user opted in to "HR-from-PPG sub-lag interpolation" (default false): the v26 optical-PPG
     *  gap-fill HR estimator ([com.mova.protocol.PpgHr]) refines its integer autocorrelation lag with a
     *  parabolic (Variant A) interpolation of the ACF peak, removing the ~+-8 bpm lag-quantization near a
     *  high HR. Pure OPT-IN research variant: default OFF is byte-identical to the integer-lag estimate, and
     *  it only ever fills seconds the strap never reported an HR for (it NEVER overrides a WHOOP-stored HR).
     *  The pure [com.mova.protocol.PpgHr] package cannot read prefs, so this flag is read at the app-layer
     *  call site (the Backfiller / archive replay / capture import) and threaded into the estimator. Mirrors
     *  the macOS `PuffinFlags.ppgHrSubLagInterpKey`. */
    var ppgHrSubLagInterp: Boolean
        get() = prefs.getBoolean(KEY_PPG_HR_SUBLAG_INTERP, false)
        set(v) = prefs.edit().putBoolean(KEY_PPG_HR_SUBLAG_INTERP, v).apply()

    /** True if the user opted in to "Motion-aware wake refinement" (default false, #364 "Proposal 2"
     *  follow-up): a post-pass ([com.mova.analytics.WakeMotionRefinement]) over the already-staged
     *  hypnogram that reclassifies a scored WAKE segment to `light` when its per-minute step-tick cadence
     *  shows no locomotion AND its per-minute gravity posture stays stable outside a minority of isolated
     *  "turn-over" burst minutes (which are kept as wake). Targets the HR-led wake call misreading a
     *  hot-but-still/atonic stretch as an awakening. Self-gates on the OBSERVED gravity + step-sample
     *  density (never on strap family/model, per #345): a WHOOP 4.0 night (sparse gravity, no step stream
     *  at all) fails the gate and is left untouched every time; a WHOOP 5.0/MG night, which streams both
     *  densely, is the expected beneficiary. Pure analysis switch — it only ever SHRINKS an already-scored
     *  wake segment, never invents wake time; detection and the V1/V2 staging engines are untouched either
     *  way. Mirrors the macOS `PuffinFlags.motionAwareWakeKey`. */
    var motionAwareWake: Boolean
        get() = prefs.getBoolean(KEY_MOTION_AWARE_WAKE, false)
        set(v) = prefs.edit().putBoolean(KEY_MOTION_AWARE_WAKE, v).apply()
    companion object {
        /** Persisted preferences file. Internal so a UI screen can observe external writes to it. */
        internal const val PREFS = "mova_experiments"
        /** "Sleep staging (V2)" opt-in (mirrors macOS `PuffinFlags.sleepStagerV2Key`). */
        const val KEY_SLEEP_STAGER_V2 = "movaExperimentalSleepV2"

        /** "HR-from-PPG sub-lag interpolation" opt-in (mirrors macOS `PuffinFlags.ppgHrSubLagInterpKey`). */
        const val KEY_PPG_HR_SUBLAG_INTERP = "movaPpgHrSubLagInterp"

        /** "Motion-aware wake refinement" opt-in (mirrors macOS `PuffinFlags.motionAwareWakeKey`). */
        const val KEY_MOTION_AWARE_WAKE = "movaMotionAwareWake"

        fun from(context: Context): PuffinFlags =
            PuffinFlags(
                context.getSharedPreferences(PREFS, Context.MODE_PRIVATE),
            )
    }
}
