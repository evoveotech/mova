package com.mova.ui

import androidx.annotation.StringRes
import com.mova.R
import com.mova.data.LiftMuscle

/**
 * Localized display names for the stored `LiftMuscle` vocabulary.
 *
 * The enum's `name` is a STORED-DATA CONTRACT — it lands in `liftSet.primaryMuscle` and crosses
 * `.movabak` — so the human-readable label lives at the app layer where it can be localized
 * without touching what is written to the database. Twin of `Strand/Data/LiftMuscleNames.swift`;
 * the names are the ones lifters use, not anatomical Latin.
 */
@StringRes
fun liftMuscleLabel(muscle: LiftMuscle): Int = when (muscle) {
    // Push
    LiftMuscle.chest -> R.string.lift_muscle_chest
    LiftMuscle.frontDelts -> R.string.lift_muscle_front_delts
    LiftMuscle.sideDelts -> R.string.lift_muscle_side_delts
    LiftMuscle.rearDelts -> R.string.lift_muscle_rear_delts
    LiftMuscle.triceps -> R.string.lift_muscle_triceps
    // Pull
    LiftMuscle.lats -> R.string.lift_muscle_lats
    LiftMuscle.upperBack -> R.string.lift_muscle_upper_back
    LiftMuscle.traps -> R.string.lift_muscle_traps
    LiftMuscle.biceps -> R.string.lift_muscle_biceps
    LiftMuscle.forearms -> R.string.lift_muscle_forearms
    // Legs
    LiftMuscle.quads -> R.string.lift_muscle_quads
    LiftMuscle.hamstrings -> R.string.lift_muscle_hamstrings
    LiftMuscle.glutes -> R.string.lift_muscle_glutes
    LiftMuscle.adductors -> R.string.lift_muscle_adductors
    LiftMuscle.abductors -> R.string.lift_muscle_abductors
    LiftMuscle.calves -> R.string.lift_muscle_calves
    // Trunk
    LiftMuscle.abs -> R.string.lift_muscle_abs
    LiftMuscle.obliques -> R.string.lift_muscle_obliques
    LiftMuscle.lowerBack -> R.string.lift_muscle_lower_back
    LiftMuscle.neck -> R.string.lift_muscle_neck
}
