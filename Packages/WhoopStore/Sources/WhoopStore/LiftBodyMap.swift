import Foundation

// MARK: - The body figure the Muscles screen draws (v47+)
//
// A normalised coordinate table for a stylised, segmented humanoid — the map a muscle's
// share of recent work is painted onto. One figure per side (front/back), built from
// rotated ellipses, because a body map drawn as primitives stays pure data: no image
// assets, no platform types, and the SAME numbers can drive SwiftUI `Canvas` and Compose
// `Canvas` alike.
//
// THE TABLE IS A PARITY CONTRACT, NOT STORED DATA. `LiftBodyMap.regions(on:)` must return
// identical geometry on both platforms; the Kotlin twin is
// `android/app/src/main/java/com/mova/data/LiftBodyMap.kt`. The shapes are presentation
// scaffolding like `LiftMuscle.Region` — free to reshape, but change the twins together.
//
// COORDINATE SPACE: x and y are fractions of the figure's own box (0…1), so a renderer
// can scale them onto any rect — aspect is the caller's choice (the intended figure is
// tall, ~1:2.1). `dx` is a shape's OFFSET FROM THE CENTRE LINE: a shape with dx > 0 draws
// twice, mirrored about x = 0.5 with `rot` negated; dx = 0 draws once on the midline.
// `rot` is degrees counter-clockwise of the ellipse's long axis.

/// Front or back of the figure. Raw values double as the segment key.
public enum LiftBodySide: String, CaseIterable, Sendable {
    case front, back
}

public enum LiftBodyMap {

    /// One rotated ellipse in figure space. `dx` is the distance off the centre line —
    /// rendered at `x = 0.5 ± dx` (once when dx == 0), `rot` mirrored on the right half.
    public struct Shape: Equatable, Sendable {
        public let dx: Double
        public let cy: Double
        public let rx: Double
        public let ry: Double
        public let rot: Double

        public init(dx: Double, cy: Double, rx: Double, ry: Double, rot: Double = 0) {
            self.dx = dx
            self.cy = cy
            self.rx = rx
            self.ry = ry
            self.rot = rot
        }
    }

    /// A shape and what it belongs to. A nil `muscle` is STRUCTURAL — head, hands, knees,
    /// shins, feet: it draws in the base colour and can never light up.
    public struct Region: Equatable, Sendable {
        public let muscle: LiftMuscle?
        public let shape: Shape

        public init(_ muscle: LiftMuscle?, _ shape: Shape) {
            self.muscle = muscle
            self.shape = shape
        }
    }

    /// Every region on one side, base shapes first — draw order is the list order, so a
    /// muscle shape is never covered by a structural one it sits near.
    public static func regions(on side: LiftBodySide) -> [Region] {
        switch side {
        case .front: return frontRegions
        case .back: return backRegions
        }
    }

    /// The muscles the side can light, in `LiftMuscle.ordered` order.
    public static func muscles(on side: LiftBodySide) -> [LiftMuscle] {
        let present = Set(regions(on: side).compactMap(\.muscle))
        return LiftMuscle.ordered.filter(present.contains)
    }

    // MARK: - Front

    private static let frontRegions: [Region] = [
        // Structural — always base.
        Region(nil, Shape(dx: 0, cy: 0.062, rx: 0.068, ry: 0.052)),       // head
        Region(nil, Shape(dx: 0.200, cy: 0.495, rx: 0.020, ry: 0.034)),   // hands
        Region(nil, Shape(dx: 0.055, cy: 0.800, rx: 0.033, ry: 0.026)),   // knees
        Region(nil, Shape(dx: 0.057, cy: 0.945, rx: 0.021, ry: 0.040)),   // shins
        Region(nil, Shape(dx: 0.062, cy: 0.978, rx: 0.038, ry: 0.020)),   // feet
        // Neck + shoulder girdle.
        Region(.neck, Shape(dx: 0, cy: 0.128, rx: 0.030, ry: 0.028)),
        Region(.traps, Shape(dx: 0.062, cy: 0.150, rx: 0.048, ry: 0.028, rot: 38)),
        // Torso.
        Region(.chest, Shape(dx: 0.062, cy: 0.188, rx: 0.058, ry: 0.046)),
        Region(.abs, Shape(dx: 0.030, cy: 0.300, rx: 0.028, ry: 0.040)),
        Region(.abs, Shape(dx: 0.030, cy: 0.348, rx: 0.028, ry: 0.040)),
        Region(.abs, Shape(dx: 0.028, cy: 0.392, rx: 0.026, ry: 0.034)),
        Region(.obliques, Shape(dx: 0.090, cy: 0.330, rx: 0.019, ry: 0.036, rot: -18)),
        Region(.obliques, Shape(dx: 0.092, cy: 0.370, rx: 0.018, ry: 0.032, rot: -18)),
        // Arms.
        Region(.frontDelts, Shape(dx: 0.138, cy: 0.160, rx: 0.032, ry: 0.030, rot: 15)),
        Region(.sideDelts, Shape(dx: 0.170, cy: 0.205, rx: 0.030, ry: 0.050, rot: 8)),
        Region(.biceps, Shape(dx: 0.183, cy: 0.292, rx: 0.029, ry: 0.058)),
        Region(.forearms, Shape(dx: 0.196, cy: 0.402, rx: 0.026, ry: 0.060, rot: -8)),
        // Legs.
        Region(.quads, Shape(dx: 0.058, cy: 0.585, rx: 0.047, ry: 0.078)),
        Region(.quads, Shape(dx: 0.056, cy: 0.700, rx: 0.043, ry: 0.065)),
        Region(.adductors, Shape(dx: 0.024, cy: 0.655, rx: 0.016, ry: 0.055, rot: -6)),
        Region(.abductors, Shape(dx: 0.118, cy: 0.550, rx: 0.017, ry: 0.040, rot: 12)),
        Region(.calves, Shape(dx: 0.062, cy: 0.870, rx: 0.031, ry: 0.055)),
    ]

    // MARK: - Back

    private static let backRegions: [Region] = [
        // Structural — always base.
        Region(nil, Shape(dx: 0, cy: 0.062, rx: 0.068, ry: 0.052)),       // head
        Region(nil, Shape(dx: 0.200, cy: 0.495, rx: 0.020, ry: 0.034)),   // hands
        Region(nil, Shape(dx: 0.055, cy: 0.790, rx: 0.032, ry: 0.026)),   // back of knees
        Region(nil, Shape(dx: 0.056, cy: 0.938, rx: 0.018, ry: 0.036)),   // achilles
        Region(nil, Shape(dx: 0.062, cy: 0.978, rx: 0.038, ry: 0.020)),   // feet
        // Neck + shoulder girdle.
        Region(.neck, Shape(dx: 0, cy: 0.122, rx: 0.028, ry: 0.026)),
        Region(.traps, Shape(dx: 0, cy: 0.150, rx: 0.042, ry: 0.042)),
        Region(.traps, Shape(dx: 0.058, cy: 0.155, rx: 0.050, ry: 0.040, rot: 30)),
        // Torso.
        Region(.upperBack, Shape(dx: 0, cy: 0.252, rx: 0.072, ry: 0.036)),
        Region(.lats, Shape(dx: 0.098, cy: 0.315, rx: 0.048, ry: 0.078, rot: 18)),
        Region(.lowerBack, Shape(dx: 0, cy: 0.370, rx: 0.055, ry: 0.042)),
        Region(.obliques, Shape(dx: 0.096, cy: 0.395, rx: 0.015, ry: 0.030, rot: -15)),
        Region(.glutes, Shape(dx: 0.055, cy: 0.482, rx: 0.050, ry: 0.058)),
        Region(.abductors, Shape(dx: 0.114, cy: 0.462, rx: 0.016, ry: 0.032, rot: 12)),
        // Arms.
        Region(.rearDelts, Shape(dx: 0.150, cy: 0.168, rx: 0.032, ry: 0.030, rot: 10)),
        Region(.triceps, Shape(dx: 0.185, cy: 0.285, rx: 0.029, ry: 0.058)),
        Region(.forearms, Shape(dx: 0.196, cy: 0.402, rx: 0.026, ry: 0.060, rot: -8)),
        // Legs.
        Region(.hamstrings, Shape(dx: 0.058, cy: 0.628, rx: 0.042, ry: 0.072)),
        Region(.hamstrings, Shape(dx: 0.055, cy: 0.718, rx: 0.038, ry: 0.056)),
        Region(.calves, Shape(dx: 0.062, cy: 0.862, rx: 0.034, ry: 0.058)),
    ]
}
