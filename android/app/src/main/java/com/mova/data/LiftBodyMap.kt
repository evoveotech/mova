package com.mova.data

// MARK: - The body figure the Muscles screen draws
//
// Kotlin mirror of `Packages/WhoopStore/Sources/WhoopStore/LiftBodyMap.swift` — the
// normalised coordinate table for the stylised segmented humanoid a muscle's share of
// recent work is painted onto. THE TABLE IS A PARITY CONTRACT: regions(on) must return
// identical geometry on both platforms. Presentation scaffolding, never stored.
//
// COORDINATE SPACE: x and y are fractions of the figure's own box (0..1); aspect is the
// caller's choice (the intended figure is tall, ~1:2.1). `dx` is a shape's OFFSET FROM THE
// CENTRE LINE: a shape with dx > 0 draws twice, mirrored about x = 0.5 with `rot` negated;
// dx = 0 draws once on the midline. `rot` is degrees counter-clockwise of the long axis.

enum class LiftBodySide { front, back }

object LiftBodyMap {

    /** One rotated ellipse in figure space; see the header for how dx/rot mirror. */
    data class Shape(
        val dx: Double,
        val cy: Double,
        val rx: Double,
        val ry: Double,
        val rot: Double = 0.0,
    )

    /** A shape and what it belongs to. Null muscle = structural base (never lights). */
    data class Region(val muscle: LiftMuscle?, val shape: Shape)

    /** Every region on one side, base shapes first — draw order is the list order. */
    fun regions(side: LiftBodySide): List<Region> = when (side) {
        LiftBodySide.front -> FRONT
        LiftBodySide.back -> BACK
    }

    /** The muscles the side can light, in LiftMuscle declaration order. */
    fun muscles(side: LiftBodySide): List<LiftMuscle> {
        val present = regions(side).mapNotNull { it.muscle }.toSet()
        return LiftMuscle.entries.filter { it in present }
    }

    private val FRONT: List<Region> = listOf(
        // Structural — always base.
        Region(null, Shape(0.0, 0.062, 0.068, 0.052)),          // head
        Region(null, Shape(0.200, 0.495, 0.020, 0.034)),        // hands
        Region(null, Shape(0.055, 0.800, 0.033, 0.026)),        // knees
        Region(null, Shape(0.057, 0.945, 0.021, 0.040)),        // shins
        Region(null, Shape(0.062, 0.978, 0.038, 0.020)),        // feet
        // Neck + shoulder girdle.
        Region(LiftMuscle.neck, Shape(0.0, 0.128, 0.030, 0.028)),
        Region(LiftMuscle.traps, Shape(0.062, 0.150, 0.048, 0.028, 38.0)),
        // Torso.
        Region(LiftMuscle.chest, Shape(0.062, 0.188, 0.058, 0.046)),
        Region(LiftMuscle.abs, Shape(0.030, 0.300, 0.028, 0.040)),
        Region(LiftMuscle.abs, Shape(0.030, 0.348, 0.028, 0.040)),
        Region(LiftMuscle.abs, Shape(0.028, 0.392, 0.026, 0.034)),
        Region(LiftMuscle.obliques, Shape(0.090, 0.330, 0.019, 0.036, -18.0)),
        Region(LiftMuscle.obliques, Shape(0.092, 0.370, 0.018, 0.032, -18.0)),
        // Arms.
        Region(LiftMuscle.frontDelts, Shape(0.138, 0.160, 0.032, 0.030, 15.0)),
        Region(LiftMuscle.sideDelts, Shape(0.170, 0.205, 0.030, 0.050, 8.0)),
        Region(LiftMuscle.biceps, Shape(0.183, 0.292, 0.029, 0.058)),
        Region(LiftMuscle.forearms, Shape(0.196, 0.402, 0.026, 0.060, -8.0)),
        // Legs.
        Region(LiftMuscle.quads, Shape(0.058, 0.585, 0.047, 0.078)),
        Region(LiftMuscle.quads, Shape(0.056, 0.700, 0.043, 0.065)),
        Region(LiftMuscle.adductors, Shape(0.024, 0.655, 0.016, 0.055, -6.0)),
        Region(LiftMuscle.abductors, Shape(0.118, 0.550, 0.017, 0.040, 12.0)),
        Region(LiftMuscle.calves, Shape(0.062, 0.870, 0.031, 0.055)),
    )

    private val BACK: List<Region> = listOf(
        // Structural — always base.
        Region(null, Shape(0.0, 0.062, 0.068, 0.052)),          // head
        Region(null, Shape(0.200, 0.495, 0.020, 0.034)),        // hands
        Region(null, Shape(0.055, 0.790, 0.032, 0.026)),        // back of knees
        Region(null, Shape(0.056, 0.938, 0.018, 0.036)),        // achilles
        Region(null, Shape(0.062, 0.978, 0.038, 0.020)),        // feet
        // Neck + shoulder girdle.
        Region(LiftMuscle.neck, Shape(0.0, 0.122, 0.028, 0.026)),
        Region(LiftMuscle.traps, Shape(0.0, 0.150, 0.042, 0.042)),
        Region(LiftMuscle.traps, Shape(0.058, 0.155, 0.050, 0.040, 30.0)),
        // Torso.
        Region(LiftMuscle.upperBack, Shape(0.0, 0.252, 0.072, 0.036)),
        Region(LiftMuscle.lats, Shape(0.098, 0.315, 0.048, 0.078, 18.0)),
        Region(LiftMuscle.lowerBack, Shape(0.0, 0.370, 0.055, 0.042)),
        Region(LiftMuscle.obliques, Shape(0.096, 0.395, 0.015, 0.030, -15.0)),
        Region(LiftMuscle.glutes, Shape(0.055, 0.482, 0.050, 0.058)),
        Region(LiftMuscle.abductors, Shape(0.114, 0.462, 0.016, 0.032, 12.0)),
        // Arms.
        Region(LiftMuscle.rearDelts, Shape(0.150, 0.168, 0.032, 0.030, 10.0)),
        Region(LiftMuscle.triceps, Shape(0.185, 0.285, 0.029, 0.058)),
        Region(LiftMuscle.forearms, Shape(0.196, 0.402, 0.026, 0.060, -8.0)),
        // Legs.
        Region(LiftMuscle.hamstrings, Shape(0.058, 0.628, 0.042, 0.072)),
        Region(LiftMuscle.hamstrings, Shape(0.055, 0.718, 0.038, 0.056)),
        Region(LiftMuscle.calves, Shape(0.062, 0.862, 0.034, 0.058)),
    )
}
