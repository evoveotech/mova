import Foundation
import CoreGraphics

// MARK: - MOVA characters: pose model
//
// The pure half of the character system: which character, which mood, and the numbers that describe how
// it is standing. No drawing and no UIKit, so `swift test` covers it. The art lives in
// `CharacterArt.swift`; the iOS renderer lives in `StrandiOS/MOVA/CharacterRig.swift`.
//
// All geometry is in one 300 × 260 artboard, y pointing down, angles in degrees and clockwise.

/// The character a wearer has chosen to live on their Today screen.
public enum NeoCharacter: String, CaseIterable, Identifiable, Sendable {
    case goose, bunny, fox, bear, cat, penguin, dog, panda, koala, lion, owl, raccoon

    public var id: String { rawValue }

    /// `@AppStorage` key for the wearer's choice.
    public static let storageKey = "goose.character"
    /// The drawing space every character shares.
    public static let artboard = CGSize(width: 300, height: 260)

    /// An unknown stored value (a newer build's character, say) falls back to the goose.
    public static func resolve(_ raw: String) -> NeoCharacter { NeoCharacter(rawValue: raw) ?? .goose }
}

/// How the character is behaving. Picks the looping motion, the scene colours and the props.
public enum CharacterMood: String, CaseIterable, Sendable {
    case ready, steady, low, asleep, train, party

    /// The mood for a Charge score, on the app's own Charge bands (<34, <67, 67 and up).
    /// No score is `.steady`: a missing reading must not look like a bad one.
    public static func forCharge(_ charge: Double?) -> CharacterMood {
        guard let charge else { return .steady }
        return charge < 34 ? .low : charge < 67 ? .steady : .ready
    }
}

/// Every number that places a character. One struct serves both skeletons; each reads the fields it needs.
public struct CharacterPose: Equatable, Sendable {
    // MOVA neck: a cubic from the shoulder through two controls to the head.
    public var neck1 = CGPoint(x: 186, y: 122)
    public var neck2 = CGPoint(x: 164, y: 104)
    public var neckTip = CGPoint(x: 194, y: 72)
    /// 1 looks forward, -1 tucks the head back.
    public var facing: Double = 1
    public var wing: Double = 0
    // Upright characters.
    public var headDrop: Double = 0
    public var arms: Double = 14
    /// 0 is ears up, 1 is ears fully down.
    public var ears: Double = 0
    /// -1 frown to 1 grin.
    public var smile: Double = 0.5
    public var quilt: Double = 0
    // Shared.
    public var headTilt: Double = 0
    public var eyeTilt: Double = 0
    /// 0 is open, 1 is shut.
    public var lid: Double = 0
    /// How far a shut eye curves upwards: 0 is asleep, 1 is a laughing arch.
    public var joy: Double = 0
    public var crouch: Double = 0
    public var lean: Double = 0
    public var band: Double = 0
    public var scarf: Double = 0
    public var cap: Double = 0
    public var hat: Double = 0
    public var legs: Double = 1

    public init() {}

    private init(_ edit: (inout CharacterPose) -> Void) { edit(&self) }

    // MARK: Named poses

    /// The pose for a character in a mood. When the mood comes from a score use `forCharge`, which is
    /// continuous: a small change in Charge is a small change in posture.
    public static func named(_ mood: CharacterMood, for character: NeoCharacter) -> CharacterPose {
        character == .goose ? goose(mood) : upright(mood)
    }

    public static func forCharge(_ charge: Double?, character: NeoCharacter) -> CharacterPose {
        let steady = named(.steady, for: character)
        guard let charge else { return steady }
        if charge < 50 { return named(.low, for: character).blended(to: steady, (charge - 20) / 30) }
        return steady.blended(to: named(.ready, for: character), (charge - 50) / 28)
    }

    private static func goose(_ mood: CharacterMood) -> CharacterPose {
        switch mood {
        case .steady: return CharacterPose()
        case .ready: return CharacterPose {
            $0.neck1.y = 112; $0.neck2 = CGPoint(x: 160, y: 94); $0.neckTip.y = 60
            $0.headTilt = -8; $0.wing = 30; $0.band = 1
        }
        case .low: return CharacterPose {
            $0.neck1 = CGPoint(x: 192, y: 126); $0.neck2 = CGPoint(x: 204, y: 98)
            $0.neckTip = CGPoint(x: 232, y: 130)
            $0.headTilt = 8; $0.eyeTilt = -30; $0.wing = -7; $0.lid = 0.3; $0.crouch = 12; $0.scarf = 1
        }
        case .asleep: return CharacterPose {
            $0.neck1 = CGPoint(x: 226, y: 106); $0.neck2 = CGPoint(x: 190, y: 96)
            $0.neckTip = CGPoint(x: 150, y: 122)
            $0.headTilt = -14; $0.facing = -1; $0.wing = 4; $0.lid = 1; $0.crouch = 24; $0.cap = 1; $0.legs = 0
        }
        case .train: return CharacterPose {
            $0.neck1 = CGPoint(x: 192, y: 118); $0.neck2 = CGPoint(x: 178, y: 96)
            $0.neckTip = CGPoint(x: 214, y: 74)
            $0.headTilt = -2; $0.wing = 16; $0.lean = 6; $0.band = 1
        }
        case .party: return CharacterPose {
            $0.neck1.y = 114; $0.neck2 = CGPoint(x: 160, y: 98); $0.neckTip = CGPoint(x: 192, y: 76)
            $0.headTilt = -12; $0.wing = 46; $0.hat = 1
        }
        }
    }

    private static func upright(_ mood: CharacterMood) -> CharacterPose {
        switch mood {
        case .steady: return CharacterPose()
        case .ready: return CharacterPose { $0.headDrop = -4; $0.arms = 118; $0.smile = 1; $0.band = 1 }
        case .low: return CharacterPose {
            $0.headDrop = 12; $0.headTilt = 7; $0.arms = 3; $0.ears = 1; $0.smile = -0.55
            $0.eyeTilt = 16; $0.lid = 0.4; $0.crouch = 8; $0.scarf = 1
        }
        case .asleep: return CharacterPose {
            $0.headDrop = 16; $0.headTilt = 10; $0.arms = 6; $0.ears = 0.35; $0.smile = 0.35
            $0.lid = 1; $0.crouch = 20; $0.cap = 1; $0.quilt = 1; $0.legs = 0
        }
        case .train: return CharacterPose { $0.headTilt = 3; $0.arms = 62; $0.smile = 0.8; $0.lean = 5; $0.band = 1 }
        case .party: return CharacterPose { $0.headDrop = 4; $0.arms = 112; $0.smile = 1; $0.hat = 1 }
        }
    }

    // MARK: Blending

    /// This pose moved `amount` of the way to `other`, clamped to 0...1.
    public func blended(to other: CharacterPose, _ amount: Double) -> CharacterPose {
        let t = min(1, max(0, amount))
        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * t }
        func mix(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: mix(a.x, b.x), y: mix(a.y, b.y)) }
        var p = CharacterPose()
        p.neck1 = mix(neck1, other.neck1); p.neck2 = mix(neck2, other.neck2); p.neckTip = mix(neckTip, other.neckTip)
        p.facing = mix(facing, other.facing); p.wing = mix(wing, other.wing)
        p.headDrop = mix(headDrop, other.headDrop); p.arms = mix(arms, other.arms); p.ears = mix(ears, other.ears)
        p.smile = mix(smile, other.smile); p.quilt = mix(quilt, other.quilt)
        p.headTilt = mix(headTilt, other.headTilt); p.eyeTilt = mix(eyeTilt, other.eyeTilt)
        p.lid = mix(lid, other.lid); p.joy = mix(joy, other.joy); p.crouch = mix(crouch, other.crouch); p.lean = mix(lean, other.lean)
        p.band = mix(band, other.band); p.scarf = mix(scarf, other.scarf); p.cap = mix(cap, other.cap)
        p.hat = mix(hat, other.hat); p.legs = mix(legs, other.legs)
        return p
    }

    // MARK: Derived geometry
    //
    // Every outline below keeps a FIXED number of points whatever the pose, which is what lets Core
    // Animation morph one into another without the app drawing any frames itself.

    private static let neckRoot = CGPoint(x: 167, y: 172)
    static let neckSamples = 29
    static let eyeSamples = 24

    /// A point on the neck's centre line and its direction, `t` from shoulder (0) to head (1).
    public func neckPoint(_ t: Double) -> (point: CGPoint, tangent: CGPoint) {
        let u = 1 - t
        func curve(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> (Double, Double) {
            (u * u * u * a + 3 * u * u * t * b + 3 * u * t * t * c + t * t * t * d,
             3 * u * u * (b - a) + 6 * u * t * (c - b) + 3 * t * t * (d - c))
        }
        let x = curve(Self.neckRoot.x, neck1.x, neck2.x, neckTip.x)
        let y = curve(Self.neckRoot.y, neck1.y, neck2.y, neckTip.y)
        return (CGPoint(x: x.0, y: y.0), CGPoint(x: x.1, y: y.1))
    }

    /// The neck's closed outline: up one side and down the other, thick at the shoulder.
    public func neckOutline() -> CGPath {
        var left: [CGPoint] = [], right: [CGPoint] = []
        for i in 0..<Self.neckSamples {
            let t = Double(i) / Double(Self.neckSamples - 1)
            let (p, d) = neckPoint(t)
            let length = max(0.001, (d.x * d.x + d.y * d.y).squareRoot())
            let half = 17 + 22 * pow(1 - t, 2.1)
            let nx = d.y / length * half, ny = d.x / length * half
            left.append(CGPoint(x: p.x + nx, y: p.y - ny))
            right.append(CGPoint(x: p.x - nx, y: p.y + ny))
        }
        let path = CGMutablePath()
        path.addLines(between: left + right.reversed())
        path.closeSubpath()
        return path
    }

    /// Where the goose's scarf sits, and the angle it is wrapped at (degrees).
    public func scarfAnchor() -> (point: CGPoint, angle: Double) {
        let (p, d) = neckPoint(0.52)
        return (p, atan2(d.y, d.x) * 180 / .pi + 90)
    }

    /// The visible part of an eye centred on `c`, cut off above by the lid.
    public func eyeOutline(at c: CGPoint) -> CGPath {
        let rx = 7.5, ry = 9.5
        let cut = -ry + 2 * ry * min(0.996, max(0.004, lid))
        let edge = asin(cut / ry)
        let path = CGMutablePath()
        path.addLines(between: (0..<Self.eyeSamples).map { i in
            let a = edge + (.pi - 2 * edge) * Double(i) / Double(Self.eyeSamples - 1)
            return CGPoint(x: c.x + rx * cos(a), y: c.y + ry * sin(a))
        })
        path.closeSubpath()
        return path
    }

    /// The lid line over an eye, which becomes the closed-eye curve when asleep.
    public func lidLine(at c: CGPoint) -> CGPath {
        let l = min(1, max(0, lid)), path = CGMutablePath()
        let y = c.y - 10.5 + 16 * l - 1.5 * joy
        path.move(to: CGPoint(x: c.x - 9, y: y))
        path.addQuadCurve(to: CGPoint(x: c.x + 9, y: y), control: CGPoint(x: c.x, y: c.y - 15.5 + 32 * l - 28 * joy))
        return path
    }

    public var lidOpacity: Double { min(1, max(0, (lid - 0.15) * 5)) }
    public var glintOpacity: Double { min(1, max(0, 1 - lid * 1.7)) }

    /// The mouth line shared by the upright characters.
    public func mouthLine() -> CGPath {
        let path = CGMutablePath(), y = 26 - 3 * smile
        path.move(to: CGPoint(x: -11, y: y))
        path.addQuadCurve(to: CGPoint(x: 11, y: y), control: CGPoint(x: 0, y: 26 + 13 * smile))
        return path
    }
}
