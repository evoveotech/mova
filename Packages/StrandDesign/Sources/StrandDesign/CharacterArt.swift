import SwiftUI
import CoreGraphics

// MARK: - MOVA characters: artwork
//
// The illustrations as data: outlines and paints, grouped into the pieces that move independently. Each
// piece is rasterised ONCE to an image and then only ever transformed, so a moving character costs no
// drawing. CoreGraphics only (no UIKit/AppKit), so it builds everywhere the package does.

/// One filled or stroked shape.
public struct ArtShape {
    enum Outline {
        /// SVG path data using M, L, H, V, C, Q, Z (upper or lower case).
        case path(String)
        case ellipse(CGFloat, CGFloat, CGFloat, CGFloat)
        case box(CGRect, radius: CGFloat, degrees: CGFloat)
    }

    enum Paint {
        case solid(String, opacity: CGFloat = 1)
        /// Vertical across fixed artboard heights, so separate pieces shade as one body.
        case body(stops: [(CGFloat, String)], top: CGFloat, bottom: CGFloat)
        /// Relative to the shape's own bounds, 0...1.
        case linear(stops: [(CGFloat, String)], from: CGPoint, to: CGPoint)
        case radial(stops: [(CGFloat, String)], center: CGPoint, radius: CGFloat)
    }

    let outline: Outline
    var fill: Paint?
    var stroke: (hex: String, width: CGFloat)?

    static func fill(_ d: String, _ paint: Paint) -> ArtShape { .init(outline: .path(d), fill: paint) }
    static func fill(_ d: String, _ hex: String) -> ArtShape { .init(outline: .path(d), fill: .solid(hex)) }
    static func line(_ d: String, _ hex: String, _ width: CGFloat) -> ArtShape {
        .init(outline: .path(d), fill: nil, stroke: (hex, width))
    }
    static func oval(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat, _ paint: Paint) -> ArtShape {
        .init(outline: .ellipse(x, y, rx, ry), fill: paint)
    }
    static func oval(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat, _ hex: String) -> ArtShape {
        oval(x, y, rx, ry, .solid(hex))
    }
    static func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ hex: String,
                    degrees: CGFloat = 0) -> ArtShape {
        .init(outline: .box(CGRect(x: x, y: y, width: w, height: h), radius: r, degrees: degrees), fill: .solid(hex))
    }

    var cgPath: CGPath {
        switch outline {
        case .path(let d): return ArtPath.parse(d)
        case .ellipse(let x, let y, let rx, let ry):
            return CGPath(ellipseIn: CGRect(x: x - rx, y: y - ry, width: rx * 2, height: ry * 2), transform: nil)
        case .box(let rect, let radius, let degrees):
            var t = CGAffineTransform(translationX: rect.minX, y: rect.minY)
                .rotated(by: degrees * .pi / 180).translatedBy(x: -rect.minX, y: -rect.minY)
            return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: &t)
        }
    }
}

/// A group of shapes that moves as one, with the rectangle it occupies.
public struct ArtPiece {
    let shapes: [ArtShape]
    public let bounds: CGRect

    init(_ shapes: [ArtShape]) {
        self.shapes = shapes
        bounds = shapes.reduce(CGRect.null) { box, shape in
            let pad = (shape.stroke?.width ?? 0) / 2 + 1
            return box.union(shape.cgPath.boundingBoxOfPath.insetBy(dx: -pad, dy: -pad))
        }.integral
    }

    /// The piece as a bitmap at `scale` pixels per artboard point.
    public func image(scale: CGFloat) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: Int((bounds.width * scale).rounded(.up)),
                                  height: Int((bounds.height * scale).rounded(.up)), bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(ctx.height))
        ctx.scaleBy(x: scale, y: -scale)
        ctx.translateBy(x: -bounds.minX, y: -bounds.minY)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        for shape in shapes { Self.draw(shape, in: ctx, space: space) }
        return ctx.makeImage()
    }

    private static func draw(_ shape: ArtShape, in ctx: CGContext, space: CGColorSpace) {
        let path = shape.cgPath
        if let fill = shape.fill {
            ctx.saveGState()
            ctx.addPath(path)
            switch fill {
            case .solid(let hex, let opacity):
                ctx.setFillColor(ArtPath.color(hex, opacity))
                ctx.fillPath()
            case .body(let stops, let top, let bottom):
                ctx.clip()
                ctx.drawLinearGradient(gradient(stops, space), start: CGPoint(x: 0, y: top),
                                       end: CGPoint(x: 0, y: bottom), options: both)
            case .linear(let stops, let from, let to):
                ctx.clip()
                unit(path, ctx)
                ctx.drawLinearGradient(gradient(stops, space), start: from, end: to, options: both)
            case .radial(let stops, let center, let radius):
                ctx.clip()
                unit(path, ctx)
                ctx.drawRadialGradient(gradient(stops, space), startCenter: center, startRadius: 0,
                                       endCenter: center, endRadius: radius, options: both)
            }
            ctx.restoreGState()
        }
        if let stroke = shape.stroke {
            ctx.setStrokeColor(ArtPath.color(stroke.hex))
            ctx.setLineWidth(stroke.width)
            ctx.addPath(path)
            ctx.strokePath()
        }
    }

    private static let both: CGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]

    private static func unit(_ path: CGPath, _ ctx: CGContext) {
        let box = path.boundingBoxOfPath
        ctx.translateBy(x: box.minX, y: box.minY)
        ctx.scaleBy(x: box.width, y: box.height)
    }

    private static func gradient(_ stops: [(CGFloat, String)], _ space: CGColorSpace) -> CGGradient {
        CGGradient(colorsSpace: space, colors: stops.map { ArtPath.color($0.1) } as CFArray,
                   locations: stops.map(\.0))!
    }
}

/// Path data and colour parsing for the artwork.
public enum ArtPath {
    public static func color(_ hex: String, _ opacity: CGFloat = 1) -> CGColor {
        let c = Color.sRGBComponents(hex: hex)
        return CGColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: c.a * opacity)
    }

    public static func parse(_ d: String) -> CGPath {
        let path = CGMutablePath()
        var command: Character = "M", numbers: [CGFloat] = [], token = ""
        func endNumber() {
            if let v = Double(token) { numbers.append(CGFloat(v)) }
            token = ""
        }
        func run() {
            let relative = command.isLowercase
            let base = relative && !path.isEmpty ? path.currentPoint : .zero
            func pt(_ i: Int) -> CGPoint { CGPoint(x: base.x + numbers[i], y: base.y + numbers[i + 1]) }
            var i = 0
            switch Character(command.uppercased()) {
            case "M": if numbers.count >= 2 { path.move(to: pt(0)) }
            case "L": while i + 1 < numbers.count { path.addLine(to: pt(i)); i += 2 }
            case "H": if let x = numbers.first {
                path.addLine(to: CGPoint(x: (relative ? base.x : 0) + x, y: path.currentPoint.y)) }
            case "V": if let y = numbers.first {
                path.addLine(to: CGPoint(x: path.currentPoint.x, y: (relative ? base.y : 0) + y)) }
            case "C": while i + 5 < numbers.count {
                path.addCurve(to: pt(i + 4), control1: pt(i), control2: pt(i + 2)); i += 6 }
            case "Q": while i + 3 < numbers.count {
                path.addQuadCurve(to: pt(i + 2), control: pt(i)); i += 4 }
            case "Z": path.closeSubpath()
            default: break
            }
            numbers = []
        }
        var started = false
        for ch in d {
            if ch.isLetter {
                endNumber()
                if started { run() }
                command = ch; started = true
            } else if ch == " " || ch == "," || ch == "\n" {
                endNumber()
            } else {
                if ch == "-" { endNumber() }
                token.append(ch)
            }
        }
        endNumber()
        if started { run() }
        return path
    }
}

// MARK: - The cast

/// Colours and pieces for each character.
public enum CharacterArt {
    /// Eyes, lids and mouths.
    public static let ink = ArtPath.color("#1B2030")
    public static let white = ArtPath.color("#FFFFFF")
    public static let snore = ArtPath.color("#C9D0F5")
    public static let shadow = ArtPath.color("#101828", 0.16)

    private static let red = "#FF5A5F", yellow = "#FFD55E", capLight = "#7E75EA", capDark = "#6D63DB"
    private static let scarfLight = "#3F78E0", scarfDark = "#2F62C4"

    // MARK: MOVA

    /// Shared by the body image and the live neck, so the two shade as one shape.
    public static let neoBodyStops: [(CGFloat, String)] = [(0, "#FFFFFF"), (0.55, "#FBFCFE"), (1, "#C6D1E3")]
    public static let neoBodyTop: CGFloat = 60, neoBodyBottom: CGFloat = 226
    private static let neoWing = ArtShape.Paint.linear(stops: [(0, "#FFFFFF"), (1, "#BCC9DE")],
                                                        from: CGPoint(x: 0.2, y: 0), to: CGPoint(x: 0.5, y: 1))
    private static let beakPaint = ArtShape.Paint.linear(stops: [(0, "#FFB547"), (1, "#F58A1F")],
                                                        from: .zero, to: CGPoint(x: 0, y: 1))

    public enum Figure {
        public static func leg(_ x: Int) -> ArtPiece {
            ArtPiece([
                .line("M\(x) 204 V238", "#F0861C", 8),
                .fill("M\(x - 5) 236 C\(x + 6) 230 \(x + 22) 238 \(x + 27) 246 C\(x + 28) 250 \(x + 23) 250 \(x + 19) 249 L\(x - 6) 249 C\(x - 13) 249 \(x - 11) 240 \(x - 5) 236 Z", beakPaint),
            ])
        }
        public static let tailAndBody = ArtPiece([
            .fill("M62 158 C44 148 30 130 22 112 C36 114 44 118 52 124 C50 116 50 110 52 102 C70 114 84 128 96 142 Z", neoWing),
            .fill("M46 150 C58 126 92 114 126 116 C172 118 206 140 206 172 C206 206 172 224 128 224 C82 224 44 196 46 150 Z",
                  .body(stops: neoBodyStops, top: neoBodyTop, bottom: neoBodyBottom)),
        ])
        /// Fills the notch the folded neck leaves when asleep.
        public static let shoulder = ArtPiece([.oval(182, 128, 24, 22, "#FCFDFE")])
        public static let scarf = ArtPiece([
            .fill("M8 4 C20 14 16 34 24 46 L8 50 C2 36 0 18 -2 6 Z", scarfDark),
            .box(-28, -10, 56, 19, 9.5, scarfLight),
            .line("M-14 -9 L-18 8 M0 -9 L-4 8 M14 -9 L10 8", "#BCD2FA", 3),
        ])
        public static let jaw = ArtPiece([.fill("M20 10 L50 14 C47 23 32 25 20 20 Z", "#D96F12")])
        public static let head = ArtPiece([
            .fill("M20 -8 C36 -10 56 0 63 11 C66 17 58 18 48 17 C38 16 30 17 20 17 Z", beakPaint),
            .line("M29 -2 C38 -3 47 1 53 6", "#FFD99B", 3),
            .oval(36, 5, 3, 1.7, "#B95A0C"),
            .oval(0, 0, 30, 28, .radial(stops: [(0.6, "#FFFFFF"), (1, "#E4EAF4")], center: CGPoint(x: 0.55, y: 0.35), radius: 0.7)),
            .oval(7, 13, 8, 5, .solid("#FF9C8F", opacity: 0.55)),
        ])
        public static let worry = ArtPiece([.line("M-5 -13 Q3 -23 15 -25", "#8C99B3", 3)])
        public static let band = ArtPiece([
            .fill("M-29.5 -9 C-14 -19 14 -23 25 -17 L22 -26 C10 -33 -18 -30 -27 -18 Z", red),
            .line("M-27 -13 C-12 -23 10 -27 23 -22", "#FFFFFF", 2.6),
        ])
        public static let cap = ArtPiece([
            .fill("M-28 -12 C-34 -34 -58 -40 -66 -14 C-52 -22 -40 -12 -30 -8 Z", capDark),
            .fill("M-30 -8 C-31 -40 15 -48 28 -13 C12 -20 -14 -17 -30 -8 Z", capLight),
            .line("M-29 -8 C-14 -17 12 -20 27 -13", "#FFFFFF", 9),
            .oval(-66, -11, 8, 8, "#FFFFFF"),
        ])
        public static let hat = ArtPiece([
            .fill("M-17 -23 L-4 -58 L15 -25 C5 -31 -8 -31 -17 -23 Z", red),
            .line("M-12 -36 H8 M-8 -46 H2", yellow, 4),
            .oval(-4, -59, 6, 6, yellow),
        ])
        public static let wing = ArtPiece([
            .fill("M160 148 C142 128 96 130 58 154 C66 160 72 162 78 163 C73 167 70 169 67 174 C77 178 84 178 91 178 C88 183 87 185 87 190 C120 202 172 192 160 148 Z", neoWing),
            .line("M96 162 C110 159 122 158 134 160 M104 177 C116 175 126 174 136 174", "#A9B8CF", 3),
        ])
    }

    // MARK: Upright characters

    public struct Upright {
        public let legs: [ArtPiece]
        public let tail: ArtPiece?
        public let torso: ArtPiece
        public let arms: [ArtPiece]
        /// Hair behind the head and ears.
        public let mane: ArtPiece?
        public let ears: [ArtPiece]
        /// How far an ear folds when `CharacterPose.ears` is 1, and the point it folds about (right ear).
        public let earFold: Double
        public let earPivot: CGPoint
        public let head: ArtPiece
        /// The penguin's open beak; nil for characters with a mouth line.
        public let jaw: ArtPiece?
        public let nose: ArtPiece
        /// Shut eyes are drawn pale where they sit on dark fur.
        public let lid: CGColor
    }

    public static let quilt = ArtPiece([
        .fill("M88 197 C112 185 188 185 212 197 C224 212 222 232 208 234 L92 234 C78 232 76 212 86 196 Z",
              .linear(stops: [(0, "#8F87F2"), (1, "#5F55CC")], from: .zero, to: CGPoint(x: 0, y: 1))),
        .line("M92 196 C112 186 188 186 208 196", "#FFFFFF", 9),
    ])
    public static let scarf = ArtPiece([
        .fill("M172 150 C184 160 180 180 186 194 L168 198 C164 182 162 168 160 156 Z", scarfDark),
        .box(108, 143, 84, 20, 10, scarfLight),
    ])
    public static let band = ArtPiece([
        .fill("M-54.5 -17 C-30 -29 30 -29 54.5 -17 L46 -31 C24 -42 -24 -42 -46 -31 Z", red),
        .line("M-50 -24 C-26 -36 26 -36 50 -24", "#FFFFFF", 3),
    ])
    public static let cap = ArtPiece([
        .fill("M20 -46 C60 -66 84 -44 82 -16 C70 -30 56 -28 40 -26 Z", capDark),
        .fill("M-52 -23 C-46 -70 42 -76 53 -23 C26 -34 -26 -34 -52 -23 Z", capLight),
        .line("M-50 -23 C-26 -35 26 -35 50 -23", "#FFFFFF", 12),
        .oval(82, -14, 9, 9, "#FFFFFF"),
    ])
    public static let hat = ArtPiece([
        .fill("M-20 -44 L0 -88 L20 -44 C8 -50 -8 -50 -20 -44 Z", red),
        .line("M-11 -58 H11 M-6 -70 H6", yellow, 5),
        .oval(0, -89, 7, 7, yellow),
    ])

    private struct Coat {
        let light: String, dark: String, belly: String, foot: String
        var bellyEdge: String?, limb: String?, arm: String?, armWidth: CGFloat = 19
        var fur: ArtShape.Paint {
            .radial(stops: [(0.35, light), (1, dark)], center: CGPoint(x: 0.4, y: 0.3), radius: 0.85)
        }
        var front: ArtShape.Paint {
            .radial(stops: [(0.35, belly), (1, bellyEdge ?? belly)], center: CGPoint(x: 0.4, y: 0.3), radius: 0.85)
        }
    }

    private static func coat(_ c: NeoCharacter) -> Coat {
        switch c {
        case .bunny: return Coat(light: "#FFFFFF", dark: "#D9CFE8", belly: "#FFF6FA", foot: "#E3D9F0")
        case .bear: return Coat(light: "#B9835A", dark: "#875636", belly: "#EBCBA5", foot: "#7A4C2F")
        case .cat: return Coat(light: "#8E9BB3", dark: "#5F6C87", belly: "#EEF2F8", foot: "#EEF2F8")
        case .penguin: return Coat(light: "#46537A", dark: "#263053", belly: "#FFFFFF", foot: "#F58A1F",
                                   bellyEdge: "#D5DDEC", arm: "#2E3960", armWidth: 17)
        case .dog: return Coat(light: "#F7CF97", dark: "#D9985A", belly: "#FFF6E8", foot: "#FFF6E8")
        case .panda: return Coat(light: "#FFFFFF", dark: "#D8DDE8", belly: "#FFFFFF", foot: "#323949",
                                 bellyEdge: "#E6EAF2", limb: "#323949", arm: "#323949", armWidth: 21)
        case .koala: return Coat(light: "#BCC4D2", dark: "#8893A8", belly: "#F3F5FA", foot: "#7C879C")
        case .lion: return Coat(light: "#FFCF75", dark: "#E39A35", belly: "#FFF1D6", foot: "#FFE0A3")
        case .owl: return Coat(light: "#B28F70", dark: "#7C5B43", belly: "#F6E8D3", foot: "#F58A1F",
                               limb: "#F0861C", arm: "#8A684D", armWidth: 21)
        case .raccoon: return Coat(light: "#A2ABBD", dark: "#6E788D", belly: "#E9EDF4", foot: "#454D61",
                                   limb: "#454D61", arm: "#565F74")
        case .fox, .goose: return Coat(light: "#FF9A4D", dark: "#DE6420", belly: "#FFF3E6", foot: "#4A2B22",
                                       limb: "#4A2B22", arm: "#4A2B22")
        }
    }

    /// Mirrors right-hand path data to the left by negating x, for symmetrical ears.
    private static func side(_ s: Int, _ points: [[Int]], _ letters: [Character]) -> String {
        zip(letters, points).map { letter, p in
            "\(letter)" + p.enumerated().map { "\($0.offset % 2 == 0 ? $0.element * s : $0.element)" }.joined(separator: " ")
        }.joined(separator: " ") + " Z"
    }

    public static func upright(_ character: NeoCharacter) -> Upright {
        let c = coat(character)
        func ear(_ s: Int) -> ArtPiece {
            switch character {
            case .bunny: return ArtPiece([
                .fill(side(s, [[12, -34], [4, -72, 10, -100, 25, -98], [42, -95, 44, -60, 38, -30]], ["M", "C", "C"]), c.fur),
                .fill(side(s, [[19, -44], [14, -68, 18, -86, 26, -85], [34, -82, 35, -62, 32, -42]], ["M", "C", "C"]), "#FFC2D0")])
            case .bear: return ArtPiece([.oval(CGFloat(s) * 42, -38, 19, 19, c.fur),
                                         .oval(CGFloat(s) * 42, -37, 10, 10, c.belly)])
            case .dog: return ArtPiece([
                .fill(side(s, [[30, -44], [56, -52, 80, -26, 73, 12], [68, 28, 52, 22, 47, 2], [44, -14, 40, -28, 30, -44]],
                           ["M", "C", "C", "C"]), "#A8683C")])
            case .panda: return ArtPiece([.oval(CGFloat(s) * 42, -38, 19, 19, "#323949"),
                                          .oval(CGFloat(s) * 42, -36, 9, 9, "#4C556A")])
            case .koala: return ArtPiece([.oval(CGFloat(s) * 56, -24, 28, 27, c.fur),
                                          .oval(CGFloat(s) * 57, -21, 17, 16, "#F8D5DE")])
            case .lion: return ArtPiece([.oval(CGFloat(s) * 46, -48, 17, 17, c.fur),
                                         .oval(CGFloat(s) * 46, -47, 9, 9, "#F3A9A0")])
            case .owl: return ArtPiece([
                .fill(side(s, [[14, -40], [26, -52, 40, -70, 56, -76], [58, -56, 56, -36, 50, -16]], ["M", "C", "C"]), "#6B4D38")])
            case .raccoon: return ArtPiece([
                .fill(side(s, [[14, -40], [24, -62, 40, -74, 50, -70], [60, -62, 58, -36, 54, -14]], ["M", "C", "C"]), c.fur),
                .fill(side(s, [[27, -44], [34, -56, 42, -62, 46, -58], [51, -52, 50, -40, 48, -30]], ["M", "C", "C"]), c.belly)])
            case .cat: return ArtPiece([
                .fill(side(s, [[12, -40], [42, -72], [48, -76, 52, -72, 53, -66], [56, -14]], ["M", "L", "C", "L"]), c.fur),
                .fill(side(s, [[27, -45], [44, -60], [48, -32]], ["M", "L", "L"]), "#F6B9C6")])
            default: return ArtPiece([
                .fill(side(s, [[10, -40], [22, -62, 38, -78, 46, -78], [54, -76, 58, -44, 54, -12]], ["M", "C", "C"]), c.fur),
                .fill(side(s, [[24, -44], [32, -56, 39, -63, 43, -63], [47, -58, 48, -42, 47, -28]], ["M", "C", "C"]), "#4A2B22")])
            }
        }
        var face: [ArtShape] = [], tail: ArtPiece?, jaw: ArtPiece?, mane: ArtPiece?, chest: [ArtShape] = []
        let darkNose: [NeoCharacter] = [.dog, .panda, .raccoon]
        var nose = ArtPiece([.fill("M-7 12 C-4 9 4 9 7 12 C7 17 3 20 0 20 C-3 20 -7 17 -7 12 Z",
                                   character == .bear ? "#3A2418" : character == .fox || darkNose.contains(character) ? "#2A2430" : "#F27C93")])
        switch character {
        case .fox, .goose:
            face = [.fill("M0 8 C-10 -2 -34 4 -57 8 C-54 34 -30 49 0 49 C30 49 54 34 57 8 C34 4 10 -2 0 8 Z", "#FFF3E6")]
            tail = ArtPiece([
                .fill("M180 214 C214 224 254 204 250 158 C248 138 236 126 226 128 C230 148 212 166 186 182 Z", c.fur),
                .fill("M250 158 C248 138 236 126 226 128 C228 140 223 150 214 160 C226 158 238 160 250 166 Z", "#FFF3E6")])
        case .bear: face = [.oval(0, 24, 25, 18, c.belly)]
        case .cat:
            face = [.line("M-9 -49 V-34 M0 -51 V-31 M9 -49 V-34", "#4B566E", 5),
                    .oval(-10, 24, 15, 12, c.belly), .oval(10, 24, 15, 12, c.belly),
                    .line("M-32 20 L-62 14 M-32 27 L-62 29 M32 20 L62 14 M32 27 L62 29", c.belly, 2.4)]
            tail = ArtPiece([.line("M182 214 C232 222 244 186 226 166 C216 154 222 140 236 142", "#6E7B96", 15)])
        case .penguin:
            face = [.fill("M0 -20 C-14 -38 -48 -30 -48 4 C-48 32 -26 46 0 46 C26 46 48 32 48 4 C48 -30 14 -38 0 -20 Z", "#FFFFFF")]
            jaw = ArtPiece([.fill("M-11 17 C-6 30 6 30 11 17 Z", "#D96F12")])
            nose = ArtPiece([.fill("M-15 15 C-8 6 8 6 15 15 C8 22 -8 22 -15 15 Z", "#FFA63A")])
        case .dog:
            face = [.oval(24, 0, 18, 20, .solid("#C07C47", opacity: 0.75)),
                    .fill("M-7 -49 C-3 -30 -4 -12 -9 4 L9 4 C4 -12 3 -30 7 -49 C2 -51 -2 -51 -7 -49 Z", c.belly),
                    .oval(0, 24, 27, 19, c.belly)]
            tail = ArtPiece([.line("M184 212 C214 214 230 196 222 170", "#E0A566", 19),
                             .line("M224 184 C225 178 224 174 222 170", c.belly, 19)])
        case .panda:
            face = [.fill("M-14 -8 C-22 -18 -42 -10 -44 8 C-44 22 -30 24 -20 16 C-12 10 -8 0 -14 -8 Z", "#3E465A"),
                    .fill("M14 -8 C22 -18 42 -10 44 8 C44 22 30 24 20 16 C12 10 8 0 14 -8 Z", "#3E465A")]
            tail = ArtPiece([.oval(196, 210, 12, 12, "#FFFFFF")])
        case .koala:
            face = [.fill("M-24 38 C-20 28 20 28 24 38 C16 48 -16 48 -24 38 Z", c.belly)]
            nose = ArtPiece([.fill("M0 -3 C9 -3 11 6 11 13 C11 20 6 22 0 22 C-6 22 -11 20 -11 13 C-11 6 -9 -3 0 -3 Z", "#343B4D"),
                             .oval(-3, 5, 2.6, 4, .solid("#FFFFFF", opacity: 0.35))])
        case .lion:
            face = [.oval(-11, 24, 16, 13, c.belly), .oval(11, 24, 16, 13, c.belly),
                    .oval(-15, 25, 1.4, 1.4, "#D29A55"), .oval(-20, 21, 1.4, 1.4, "#D29A55"),
                    .oval(15, 25, 1.4, 1.4, "#D29A55"), .oval(20, 21, 1.4, 1.4, "#D29A55")]
            nose = ArtPiece([.fill("M-9 11 C-5 8 5 8 9 11 C9 17 3 20 0 20 C-3 20 -9 17 -9 11 Z", "#B5563C")])
            tail = ArtPiece([.line("M184 214 C226 222 246 194 234 166", "#EBAA48", 10),
                             .fill("M234 174 C220 166 222 146 238 138 C250 150 250 168 234 174 Z", "#A9552A")])
            let locks: [ArtShape] = (0..<14).map { i in
                let a = CGFloat(i) / 14 * 2 * .pi
                return .oval(cos(a) * 56, -9 + sin(a) * 47, 20, 19, i % 2 == 0 ? "#B5602F" : "#C66F37")
            }
            mane = ArtPiece(locks + [.oval(0, -9, 58, 50, "#B5602F")])
        case .owl:
            face = [.oval(-23, 3, 25, 26, c.belly), .oval(23, 3, 25, 26, c.belly),
                    .oval(-24, 3, 16, 17, "#FFFFFF"), .oval(24, 3, 16, 17, "#FFFFFF")]
            jaw = ArtPiece([.fill("M-6 20 C-4 32 4 32 6 20 Z", "#D96F12")])
            nose = ArtPiece([.fill("M0 8 C7 10 10 15 8 20 C6 25 2 28 0 30 C-2 28 -6 25 -8 20 C-10 15 -7 10 0 8 Z", "#FFA63A")])
            chest = [.line("M130 176 Q136 183 142 176 M158 176 Q164 183 170 176 M144 190 Q150 197 156 190 M130 202 Q136 209 142 202 M158 202 Q164 209 170 202", "#CDAE8A", 3)]
        case .raccoon:
            face = [.oval(0, 26, 22, 16, c.belly),
                    .fill("M-56 6 C-50 -16 -16 -16 0 -1 C16 -16 50 -16 56 6 C48 26 18 20 0 9 C-18 20 -48 26 -56 6 Z", "#454D61"),
                    .line("M-44 -17 C-34 -25 -21 -24 -11 -16 M44 -17 C34 -25 21 -24 11 -16", c.belly, 6)]
            tail = ArtPiece([.line("M184 212 C222 220 244 192 232 160", "#A2ABBD", 25),
                             .line("M206 206 L208 221 M223 197 L235 207 M228 181 L243 183", "#454D61", 8),
                             .line("M233 164 L232 160", "#454D61", 25)])
        case .bunny: break
        }
        // The penguin's tuft sits behind its head rather than being a pair of ears.
        let tuft: [ArtShape] = character == .penguin
            ? [.fill("M-6 -46 C-14 -64 -4 -70 2 -60 C6 -70 18 -66 8 -46 Z", "#38446A")] : []
        let head = tuft + [.oval(0, 0, 58, 50, c.fur)] + face
            + [.oval(-36, 17, 8, 5, .solid("#FF8F86", opacity: 0.6)), .oval(36, 17, 8, 5, .solid("#FF8F86", opacity: 0.6))]
        func arm(_ x: Int, _ s: Int) -> ArtPiece {
            ArtPiece([.line("M\(x) 162 C\(x + s * 10) 172 \(x + s * 12) 186 \(x + s * 9) 198", c.arm ?? c.dark, c.armWidth)])
        }
        return Upright(
            legs: [130, 170].map { x in
                ArtPiece([.line("M\(x) 208 V238", c.limb ?? c.dark, 20), .oval(CGFloat(x), 243, 20, 8.5, c.foot)])
            },
            tail: tail,
            torso: ArtPiece([
                .fill("M150 132 C186 132 200 168 198 194 C196 220 178 230 150 230 C122 230 104 220 102 194 C100 168 114 132 150 132 Z", c.fur),
                .fill("M150 148 C174 148 182 172 181 194 C180 214 168 223 150 223 C132 223 120 214 119 194 C118 172 126 148 150 148 Z", c.front)] + chest),
            arms: [arm(116, -1), arm(184, 1)],
            mane: mane,
            ears: character == .penguin ? [] : [ear(-1), ear(1)],
            earFold: character == .bunny ? 62 : 26,
            earPivot: character == .bunny ? CGPoint(x: 26, y: -36) : CGPoint(x: 30, y: -20),
            head: ArtPiece(head), jaw: jaw, nose: nose,
            lid: character == .panda || character == .raccoon ? white : ink)
    }

    // MARK: Props

    /// Small shapes that float up when the character is happy, centred on the origin.
    public static let heart = ArtPiece([.fill("M0 9 C-14 -1 -11 -11 -5 -11 C-2 -11 0 -9 0 -6 C0 -9 2 -11 5 -11 C11 -11 14 -1 0 9 Z", red)])
    public static let spark = ArtPiece([.fill("M0 -10 Q2 -2 10 0 Q2 2 0 10 Q-2 2 -10 0 Q-2 -2 0 -10 Z", yellow)])

    public static let sweat = ArtPiece([
        .fill("M66 46 C60 56 62 61 66 61 C70 61 72 56 66 46 Z M48 74 C43 82 45 86 48 86 C51 86 53 82 48 74 Z", "#FFFFFF")])
    public static let speed = ArtPiece([.line("M6 150 H30 M-8 178 H22 M8 206 H34", "#FFFFFF", 5)])
    public static let snores = ["M54 82 h16 l-16 17 h16", "M34 52 h12 l-12 13 h12", "M60 28 h9 l-9 10 h9"]
        .map { ArtPiece([.line($0, "#C9D0F5", 4)]) }
    public static let confetti: [ArtPiece] = [
        (40, 40, red, 20), (84, 14, "#FFFFFF", -30), (112, 48, yellow, 40), (250, 24, "#2F7DE1", 15),
        (276, 92, "#FFFFFF", 50), (20, 86, scarfLight, -20), (262, 140, red, -35),
    ].map { (x: CGFloat, y: CGFloat, hex: String, turn: CGFloat) in ArtPiece([.box(x, y, 8, 12, 2, hex, degrees: turn)]) }
}
