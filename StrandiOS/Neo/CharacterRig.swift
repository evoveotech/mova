import QuartzCore
import StrandDesign

// MARK: - CharacterRig
//
// A character as a tree of Core Animation layers. The app sets a pose; Core Animation glides there and
// plays the idle loops in the system's render process. The app draws nothing per frame: no `TimelineView`,
// no display link, no `Canvas`. That is what keeps scrolling free while the character moves.
//
// The loops are gated by the caller through `Motion`: `.still` for Reduce Motion, Low Power Mode and
// "Reduce motion in MOVA" (`MovaMotionState.poseStill`), `.paused` while off screen.

@MainActor
final class CharacterRig {
    enum Motion { case playing, paused, still }

    /// The whole figure, drawn in `NeoCharacter.artboard` space. The host scales it.
    let root = CALayer()
    let character: NeoCharacter

    private let density: CGFloat
    private var pose: CharacterPose
    private var mood: CharacterMood = .steady
    private var motion: Motion = .still

    // Posed joints. Each has one job, so gliding a pose never fights an idle loop.
    private let body: CALayer, headSpot = CALayer(), face = CALayer()
    /// Eyes, nose and mouth, which slide a little to look at something.
    private let features = CALayer()
    private let legs = CALayer()
    private let scarf = CALayer(), band = CALayer(), cap = CALayer(), hat = CALayer(), quilt = CALayer()
    private let worry = CALayer(), shoulder = CALayer()
    private var wing: CALayer?, armJoints: [CALayer] = [], earJoints: [CALayer] = []
    private var eyes: [Eye] = []
    private var neck: CAShapeLayer?, mouth: CAShapeLayer?

    // Looping joints, nested inside the posed ones.
    private let hop: CALayer, shadow: CALayer, breathe: CALayer, headBob: CALayer
    private var wingLoop: CALayer?, armLoops: [CALayer] = [], legLoops: [CALayer] = [], earLoops: [CALayer] = []
    private var tail: CALayer?, jaw: CALayer?
    private let sweat = CALayer(), speed = CALayer(), snores = CALayer(), confetti = CALayer()
    private var foldAngle = 0.0
    private var lidColor = CharacterArt.ink

    /// True where the character acts on its own now and then. A good day's hop-and-wave then comes from
    /// those acts at irregular moments, so it stops repeating on the beat.
    var spontaneous = false
    private var emotion: Task<Void, Never>?
    private var stroke: (lean: Double, lastHeart: CFTimeInterval)?
    private var busyUntil: CFTimeInterval = 0

    private struct Eye {
        let center: CGPoint, tiltSign: Double
        let tilt: CALayer, blink: CALayer, ball: CAShapeLayer, glints: CALayer, lid: CAShapeLayer
    }

    /// `density` is device pixels per artboard point at the size this will be shown.
    init(_ character: NeoCharacter, pose: CharacterPose, mood: CharacterMood, density: CGFloat) {
        self.character = character
        self.pose = pose
        self.mood = mood
        self.density = density
        let goose = character == .goose
        hop = Self.joint(140, 248)
        shadow = Self.joint(140, 250)
        body = goose ? Self.joint(130, 190) : Self.joint(150, 230)
        breathe = goose ? Self.joint(130, 224) : Self.joint(150, 230)
        headBob = Self.joint(0, 0)
        root.anchorPoint = .zero
        root.bounds = CGRect(origin: .zero, size: NeoCharacter.artboard)

        let blob = CAShapeLayer()
        blob.path = CGPath(ellipseIn: CGRect(x: (goose ? 132 : 150) - 78, y: 243, width: 156, height: 14), transform: nil)
        blob.fillColor = CharacterArt.shadow
        blob.contentsScale = density
        shadow.addSublayer(blob)
        root.addSublayer(shadow)
        buildProps()
        root.addSublayer(hop)
        hop.addSublayer(legs)
        hop.addSublayer(body)
        body.addSublayer(breathe)
        goose ? buildGoose() : buildUpright()
        apply(pose)
        showProps()
    }

    // MARK: Building

    /// A joint that turns and scales about (x, y) while its contents keep artboard coordinates.
    private static func joint(_ x: CGFloat, _ y: CGFloat) -> CALayer {
        let layer = CALayer()
        layer.bounds = CGRect(x: x, y: y, width: 0, height: 0)
        layer.position = CGPoint(x: x, y: y)
        return layer
    }

    private func sprite(_ piece: ArtPiece) -> CALayer {
        let layer = CALayer()
        layer.contents = piece.image(scale: density)
        layer.contentsScale = density
        layer.frame = piece.bounds
        return layer
    }

    private func put(_ piece: ArtPiece, in layer: CALayer) { layer.addSublayer(sprite(piece)) }

    private func buildGoose() {
        typealias Art = CharacterArt.Figure
        for x in [112, 146] {
            let leg = Self.joint(CGFloat(x), 206)
            put(Art.leg(x), in: leg)
            legs.addSublayer(leg)
            legLoops.append(leg)
        }
        put(Art.tailAndBody, in: breathe)
        put(Art.shoulder, in: shoulder)
        breathe.addSublayer(shoulder)

        // The neck is the one part that changes shape: the body's gradient seen through a morphing outline.
        let shade = CAGradientLayer(), outline = CAShapeLayer()
        shade.frame = CGRect(x: 60, y: CharacterArt.neoBodyTop, width: 220,
                             height: CharacterArt.neoBodyBottom - CharacterArt.neoBodyTop)
        shade.colors = CharacterArt.neoBodyStops.map { ArtPath.color($0.1) }
        shade.locations = CharacterArt.neoBodyStops.map { NSNumber(value: Double($0.0)) }
        shade.startPoint = CGPoint(x: 0.5, y: 0)
        shade.endPoint = CGPoint(x: 0.5, y: 1)
        // The head rides above the gradient's first stop, so let the outline reach past the layer's edge.
        let cover = CALayer()
        cover.frame = CGRect(x: 60, y: 0, width: 220, height: 260)
        cover.bounds.origin = CGPoint(x: 60, y: 0)
        let top = CALayer()
        top.frame = CGRect(x: 60, y: 0, width: 220, height: CharacterArt.neoBodyTop)
        top.backgroundColor = CharacterArt.white
        cover.addSublayer(top)
        cover.addSublayer(shade)
        outline.fillColor = CharacterArt.white
        outline.contentsScale = density
        cover.mask = outline
        breathe.addSublayer(cover)
        neck = outline

        put(Art.scarf, in: scarf)
        breathe.addSublayer(scarf)

        breathe.addSublayer(headSpot)
        headSpot.addSublayer(headBob)
        headBob.addSublayer(face)
        let beak = Self.joint(20, 14)
        put(Art.jaw, in: beak)
        face.addSublayer(beak)
        jaw = beak
        put(Art.head, in: face)
        face.addSublayer(features)
        eyes = [addEye(at: CGPoint(x: 10, y: -5), tiltSign: 1)]
        put(Art.worry, in: worry)
        put(Art.band, in: band)
        put(Art.cap, in: cap)
        put(Art.hat, in: hat)
        [worry, band, cap, hat].forEach(face.addSublayer)

        let shoulderJoint = Self.joint(150, 152), flap = Self.joint(150, 152)
        put(Art.wing, in: flap)
        shoulderJoint.addSublayer(flap)
        breathe.addSublayer(shoulderJoint)
        wing = shoulderJoint
        wingLoop = flap
    }

    private func buildUpright() {
        let art = CharacterArt.upright(character)
        for (piece, x) in zip(art.legs, [130.0, 170.0]) {
            let leg = Self.joint(x, 212)
            put(piece, in: leg)
            legs.addSublayer(leg)
            legLoops.append(leg)
        }
        if let piece = art.tail {
            let joint = Self.joint(186, 208)
            put(piece, in: joint)
            breathe.addSublayer(joint)
            tail = joint
        }
        put(art.torso, in: breathe)
        for (piece, x) in zip(art.arms, [116.0, 184.0]) {
            let joint = Self.joint(x, 160), swing = Self.joint(x, 160)
            put(piece, in: swing)
            joint.addSublayer(swing)
            breathe.addSublayer(joint)
            armJoints.append(joint)
            armLoops.append(swing)
        }
        put(CharacterArt.quilt, in: quilt)
        put(CharacterArt.scarf, in: scarf)
        breathe.addSublayer(quilt)
        breathe.addSublayer(scarf)

        breathe.addSublayer(headSpot)
        headSpot.addSublayer(headBob)
        headBob.addSublayer(face)
        foldAngle = art.earFold
        lidColor = art.lid
        if let piece = art.mane { put(piece, in: face) }
        for (piece, side) in zip(art.ears, [-1.0, 1.0]) {
            let joint = Self.joint(art.earPivot.x * side, art.earPivot.y), twitch = Self.joint(26 * side, -36)
            put(piece, in: twitch)
            joint.addSublayer(twitch)
            face.addSublayer(joint)
            earJoints.append(joint)
            earLoops.append(twitch)
        }
        put(art.head, in: face)
        face.addSublayer(features)
        eyes = [addEye(at: CGPoint(x: -24, y: 2), tiltSign: -1), addEye(at: CGPoint(x: 24, y: 2), tiltSign: 1)]
        if let piece = art.jaw {
            let joint = Self.joint(0, 16)
            put(piece, in: joint)
            features.addSublayer(joint)
            jaw = joint
        } else {
            let line = strokeLayer(3)
            features.addSublayer(line)
            mouth = line
        }
        put(art.nose, in: features)
        put(CharacterArt.band, in: band)
        put(CharacterArt.cap, in: cap)
        put(CharacterArt.hat, in: hat)
        [band, cap, hat].forEach(face.addSublayer)
    }

    private func strokeLayer(_ width: CGFloat) -> CAShapeLayer {
        let layer = CAShapeLayer()
        layer.strokeColor = CharacterArt.ink
        layer.fillColor = nil
        layer.lineWidth = width
        layer.lineCap = .round
        layer.contentsScale = density
        return layer
    }

    private func addEye(at c: CGPoint, tiltSign: Double) -> Eye {
        let tilt = Self.joint(c.x, c.y), blink = Self.joint(c.x, c.y)
        let ball = CAShapeLayer(), glints = CALayer(), lid = strokeLayer(3.2)
        lid.strokeColor = lidColor
        ball.fillColor = CharacterArt.ink
        ball.contentsScale = density
        for (dx, dy, r) in [(2.6, -4.0, 2.9), (-2.4, 4.0, 1.5)] {
            let dot = CAShapeLayer()
            dot.path = CGPath(ellipseIn: CGRect(x: c.x + dx - r, y: c.y + dy - r, width: r * 2, height: r * 2), transform: nil)
            dot.fillColor = CharacterArt.white
            dot.contentsScale = density
            glints.addSublayer(dot)
        }
        blink.addSublayer(ball)
        blink.addSublayer(glints)
        tilt.addSublayer(blink)
        tilt.addSublayer(lid)
        features.addSublayer(tilt)
        return Eye(center: c, tiltSign: tiltSign, tilt: tilt, blink: blink, ball: ball, glints: glints, lid: lid)
    }

    private func buildProps() {
        put(CharacterArt.sweat, in: sweat)
        put(CharacterArt.speed, in: speed)
        CharacterArt.snores.forEach { put($0, in: snores) }
        CharacterArt.confetti.forEach { put($0, in: confetti) }
        [speed, sweat, snores, confetti].forEach(root.addSublayer)
    }

    private func showProps() {
        sweat.opacity = mood == .train ? 1 : 0
        speed.opacity = mood == .train ? 1 : 0
        snores.opacity = mood == .asleep ? 1 : 0
        confetti.opacity = mood == .party ? 1 : 0
    }

    // MARK: Posing

    private static let glideSeconds = 0.55
    private static let expressionSeconds = 0.28
    private static let glideCurve = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)

    /// Move to a pose. Animated moves start from wherever the character is right now.
    func set(pose: CharacterPose, mood: CharacterMood, animated: Bool) {
        let moodChanged = mood != self.mood
        guard moodChanged || pose != self.pose else { return }
        self.pose = pose
        self.mood = mood
        emotion?.cancel()
        stroke = nil
        let glide = animated && motion != .still
        CATransaction.begin()
        if glide {
            CATransaction.setAnimationDuration(Self.glideSeconds)
            CATransaction.setAnimationTimingFunction(Self.glideCurve)
        } else {
            CATransaction.setDisableActions(true)
        }
        apply(pose, glide: glide)
        showProps()
        CATransaction.commit()
        if moodChanged { restartLoops(settle: glide) }
    }

    private func turn(_ degrees: Double) -> CATransform3D { CATransform3DMakeRotation(degrees * .pi / 180, 0, 0, 1) }

    private func apply(_ p: CharacterPose, glide: Bool = false, seconds: Double = CharacterRig.glideSeconds) {
        let goose = character == .goose
        body.position = CGPoint(x: goose ? 130 : 150, y: (goose ? 190 : 230) + p.crouch)
        body.transform = turn(p.lean)
        legs.opacity = Float(p.legs)
        scarf.opacity = Float(p.scarf)
        band.opacity = Float(p.band)
        cap.opacity = Float(p.cap)
        hat.opacity = Float(p.hat)
        if goose {
            headSpot.position = p.neckTip
            face.transform = CATransform3DScale(turn(p.headTilt), p.facing, 1, 1)
            wing?.transform = turn(p.wing)
            shoulder.opacity = Float(p.cap)
            worry.opacity = Float(p.scarf)
            let wrap = p.scarfAnchor()
            scarf.position = wrap.point
            scarf.transform = turn(wrap.angle)
            if let neck { morph(neck, to: p.neckOutline(), glide, seconds) }
        } else {
            headSpot.position = CGPoint(x: 150, y: 98 + p.headDrop)
            face.transform = turn(p.headTilt)
            quilt.opacity = Float(p.quilt)
            for (joint, side) in zip(armJoints, [1.0, -1.0]) { joint.transform = turn(p.arms * side) }
            for (joint, side) in zip(earJoints, [-1.0, 1.0]) { joint.transform = turn(p.ears * foldAngle * side) }
            if let mouth { morph(mouth, to: p.mouthLine(), glide, seconds) }
        }
        for eye in eyes {
            eye.tilt.transform = turn(p.eyeTilt * eye.tiltSign)
            eye.glints.opacity = Float(p.glintOpacity)
            eye.lid.opacity = Float(p.lidOpacity)
            morph(eye.ball, to: p.eyeOutline(at: eye.center), glide, seconds)
            morph(eye.lid, to: p.lidLine(at: eye.center), glide, seconds)
        }
    }

    /// `CAShapeLayer.path` has no implicit animation, so it needs an explicit one.
    private func morph(_ layer: CAShapeLayer, to path: CGPath, _ glide: Bool, _ seconds: Double) {
        if glide {
            let move = CABasicAnimation(keyPath: "path")
            move.fromValue = layer.presentation()?.path ?? layer.path
            move.duration = seconds
            move.timingFunction = Self.glideCurve
            layer.add(move, forKey: "path")
        } else {
            layer.removeAnimation(forKey: "path")
        }
        layer.path = path
    }

    // MARK: Motion

    func set(motion next: Motion) {
        guard next != motion else { return }
        let last = motion
        motion = next
        switch next {
        case .still:
            setPaused(false)
            stopLoops()
        case .paused:
            setPaused(true)
        case .playing:
            setPaused(false)
            if last == .still { restartLoops(settle: false) }
        }
    }

    /// The system can drop a background app's animations. Called when the app returns.
    func resumeIfNeeded() {
        if motion == .playing, breathe.animation(forKey: Self.loopKey) == nil { restartLoops(settle: false) }
    }

    // MARK: Acting
    //
    // One-off performances layered over the loops. Core Animation owns each of them, like everything else.

    var isBusy: Bool { stroke != nil || CACurrentMediaTime() < busyUntil }

    /// Play one act. A tired character only does the gentle ones, and a sleeping one just stirs.
    func perform(_ wanted: CharacterAct) {
        guard motion == .playing else { return }
        let rest = CATransform3DIdentity
        func swing(_ degrees: Double, _ times: Int = 3) -> [(Double, CATransform3D)] {
            let steps = times * 2
            let mid: [(Double, CATransform3D)] = (1..<steps).map { i in
                (Double(i) / Double(steps), turn(i % 2 == 1 ? degrees : -degrees * 0.7))
            }
            return [(0, rest)] + mid + [(1, rest)]
        }
        guard mood != .asleep else {
            once(headBob, 1.6, [(0, rest), (0.4, turn(-5)), (0.7, turn(3)), (1, rest)])
            return
        }
        let act: CharacterAct = mood == .low && ![.nod, .peek, .yawn, .stretch, .earFlick].contains(wanted)
            ? .nod : wanted
        let jump = [(0.0, rest), (0.18, scale(1.06, 0.91)), (0.5, up(-24, 0.97, 1.04)), (0.84, scale(1.05, 0.94)), (1.0, rest)]
        let airborne = [(0.0, rest), (0.18, rest), (0.5, scale(0.76, 0.76)), (0.84, rest), (1.0, rest)]
        switch act {
        case .hop:
            once(hop, 0.6, jump)
            once(shadow, 0.6, airborne)
            smile(0.9)
        case .bounce:
            once(hop, 0.46, jump, times: 3)
            once(shadow, 0.46, airborne, times: 3)
            smile(1.5)
        case .wave:
            let arm = wingLoop ?? armLoops.last
            once(arm, 1.5, [(0, rest), (0.2, turn(wingLoop == nil ? -100 : 38))]
                + [0.35, 0.5, 0.65, 0.8].enumerated().map { i, t in
                    (t, turn(wingLoop == nil ? (i % 2 == 0 ? -72 : -108) : (i % 2 == 0 ? 8 : 40)))
                } + [(1, rest)])
            once(jaw, 1.5, [(0, rest), (0.25, turn(12)), (0.7, turn(12)), (1, rest)])
            smile(1.6)
        case .wiggle:
            once(hop, 0.8, swing(6, 4))
            smile(1)
        case .spin:
            // Seen from the front a turn on the spot is a squeeze to nothing and back, twice.
            once(hop, 0.8, [(0, rest), (0.25, up(-14, 0.05)), (0.5, up(-20, -1)), (0.75, up(-14, 0.05)), (1, rest)])
            once(shadow, 0.8, [(0, rest), (0.5, scale(0.8, 0.8)), (1, rest)])
            smile(1.2)
        case .nod:
            once(headBob, 0.9, [(0, rest), (0.2, up(7)), (0.4, up(-2)), (0.6, up(6)), (1, rest)])
        case .shake:
            once(headBob, 0.7, swing(9, 4))
            for ear in earLoops { once(ear, 0.7, swing(12, 4)) }
        case .peek:
            let side = Bool.random() ? 1.0 : -1.0
            func glance(_ x: Double) -> CATransform3D { CATransform3DMakeTranslation(x * reach.x, 0, 0) }
            once(features, 2.4, [(0, rest), (0.12, glance(side)), (0.42, glance(side)), (0.55, glance(-side)), (0.85, glance(-side)), (1, rest)])
            once(headBob, 2.4, [(0, rest), (0.15, turn(side * 4)), (0.42, turn(side * 4)), (0.58, turn(-side * 4)), (0.85, turn(-side * 4)), (1, rest)])
        case .stretch:
            once(hop, 1.8, [(0, rest), (0.2, scale(1.05, 0.94)), (0.45, scale(0.95, 1.07)), (0.75, scale(0.95, 1.07)), (1, rest)])
            for (arm, side) in zip(armLoops, [1.0, -1.0]) { once(arm, 1.8, [(0, rest), (0.4, turn(95 * side)), (0.75, turn(95 * side)), (1, rest)]) }
            once(wingLoop, 1.8, [(0, rest), (0.4, turn(34)), (0.75, turn(34)), (1, rest)])
            emote(for: 1.3) { $0.lid = 1; $0.joy = 0 }
        case .yawn:
            once(headBob, 2.2, [(0, rest), (0.35, CATransform3DTranslate(turn(-7), 0, -5, 0)), (0.7, CATransform3DTranslate(turn(-7), 0, -5, 0)), (1, rest)])
            once(jaw, 2.2, [(0, rest), (0.35, CATransform3DScale(turn(16), 1, 1.5, 1)), (0.7, CATransform3DScale(turn(16), 1, 1.5, 1)), (1, rest)])
            once(mouth, 2.2, [(0, rest), (0.35, yawnMouth), (0.7, yawnMouth), (1, rest)])
            emote(for: 1.6) { $0.lid = 1; $0.joy = 0; $0.smile = 1 }
        case .dance:
            once(hop, 0.6, [(0, rest), (0.25, CATransform3DTranslate(turn(7), 7, -6, 0)), (0.5, rest), (0.75, CATransform3DTranslate(turn(-7), -7, -6, 0)), (1, rest)], times: 3)
            for (arm, side) in zip(armLoops, [1.0, -1.0]) { once(arm, 0.6, [(0, rest), (0.5, turn(70 * side)), (1, rest)], times: 3) }
            once(wingLoop, 0.6, [(0, rest), (0.5, turn(30)), (1, rest)], times: 3)
            smile(1.8)
        case .earFlick:
            guard let ear = earLoops.randomElement() else { return perform(.shake) }
            once(ear, 0.6, swing(15, 2))
        case .tailWag:
            guard tail != nil else { return perform(.wiggle) }
            once(tail, 0.32, [(0, rest), (0.25, turn(13)), (0.75, turn(-13)), (1, rest)], times: 5)
            once(hop, 0.32, [(0, rest), (0.25, turn(1.5)), (0.75, turn(-1.5)), (1, rest)], times: 5)
        }
    }

    /// Opens the mouth line into a round yawn about its own centre.
    private var yawnMouth: CATransform3D {
        CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(0, 32, 0), 0.7, 1.9, 1), 0, -31, 0)
    }

    /// How far the features can slide. The goose is drawn side on, so only its eye moves.
    private var reach: CGPoint { character == .goose ? CGPoint(x: 2.5, y: 2) : CGPoint(x: 6, y: 4) }

    private func once(_ layer: CALayer?, _ seconds: Double, _ frames: [(Double, CATransform3D)], times: Float = 1) {
        guard let layer else { return }
        let move = CAKeyframeAnimation(keyPath: "transform")
        move.values = frames.map { NSValue(caTransform3D: $0.1) }
        move.keyTimes = frames.map { NSNumber(value: $0.0) }
        move.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: frames.count - 1)
        move.duration = seconds
        move.repeatCount = times
        move.isAdditive = true
        layer.add(move, forKey: "act")
        busyUntil = max(busyUntil, CACurrentMediaTime() + seconds * Double(times))
    }

    private func smile(_ seconds: Double) {
        emote(for: seconds) { $0.lid = 1; $0.joy = 1; $0.smile = 1; $0.eyeTilt = 0 }
    }

    /// Wear an expression for a moment, then go back to the real pose.
    private func emote(for seconds: Double, _ edit: (inout CharacterPose) -> Void) {
        guard motion == .playing, mood != .asleep, stroke == nil else { return }
        var face = pose
        edit(&face)
        show(face)
        emotion?.cancel()
        emotion = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            self.show(self.pose)
        }
    }

    private func show(_ p: CharacterPose) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(Self.expressionSeconds)
        CATransaction.setAnimationTimingFunction(Self.glideCurve)
        apply(p, glide: true, seconds: Self.expressionSeconds)
        CATransaction.commit()
    }

    /// Turn the eyes towards a point on the artboard, or straight ahead again.
    func look(at point: CGPoint?) {
        guard motion == .playing, mood != .asleep else { return }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.25)
        if let point {
            let head = headSpot.position
            let dx = max(-1, min(1, (point.x - head.x) / 90)), dy = max(-1, min(1, (point.y - head.y) / 90))
            features.transform = CATransform3DMakeTranslation(dx * reach.x, dy * reach.y, 0)
        } else {
            features.transform = CATransform3DIdentity
        }
        CATransaction.commit()
    }

    /// A finger stroking the character: it shuts its eyes, leans into the hand and gives off hearts.
    func pet(at point: CGPoint) {
        guard motion == .playing else { return }
        let now = CACurrentMediaTime()
        let lean = max(-1, min(1, Double(point.x - headSpot.position.x) / 70))
        if stroke == nil {
            emotion?.cancel()
            once(tail, 0.4, [(0, CATransform3DIdentity), (0.25, turn(12)), (0.75, turn(-12)), (1, CATransform3DIdentity)], times: 4)
        }
        let last = stroke
        stroke = (last?.lean ?? .infinity, last?.lastHeart ?? 0)
        if abs(lean - (last?.lean ?? .infinity)) > 0.12 {
            stroke?.lean = lean
            var p = pose
            p.lid = 1; p.smile = 1; p.eyeTilt = 0
            p.headTilt += lean * 9
            p.ears = max(p.ears, 0.45)
            if mood != .asleep { p.joy = 1 }
            show(p)
        }
        if now - (last?.lastHeart ?? 0) > 0.32 {
            stroke?.lastHeart = now
            float(CharacterArt.heart, count: 1)
        }
    }

    func endPetting() {
        guard stroke != nil else { return }
        stroke = nil
        show(pose)
    }

    /// Hearts or sparks that drift up from the head and fade.
    func float(_ piece: ArtPiece, count: Int) {
        guard motion == .playing else { return }
        for i in 0..<count {
            let bit = sprite(piece), start = CACurrentMediaTime() + Double(i) * 0.08
            let from = CGPoint(x: headSpot.position.x + .random(in: -56...56), y: headSpot.position.y + .random(in: -40 ... -10))
            bit.position = from
            bit.opacity = 0
            root.addSublayer(bit)
            let rise = CABasicAnimation(keyPath: "position")
            rise.fromValue = NSValue(cgPoint: from)
            rise.toValue = NSValue(cgPoint: CGPoint(x: from.x + .random(in: -18...18), y: from.y - 62))
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0, 1, 1, 0]
            fade.keyTimes = [0, 0.15, 0.6, 1]
            let grow = CAKeyframeAnimation(keyPath: "transform.scale")
            grow.values = [0.3, 1.25, 1]
            grow.keyTimes = [0, 0.25, 0.4]
            let group = CAAnimationGroup()
            group.animations = [rise, fade, grow]
            group.animations?.forEach { $0.duration = 1.3 }
            group.duration = 1.3
            group.beginTime = root.convertTime(start, from: nil)
            CATransaction.begin()
            CATransaction.setCompletionBlock { bit.removeFromSuperlayer() }
            bit.add(group, forKey: "float")
            CATransaction.commit()
        }
    }

    private func setPaused(_ paused: Bool) {
        if paused, root.speed != 0 {
            let now = root.convertTime(CACurrentMediaTime(), from: nil)
            root.speed = 0
            root.timeOffset = now
        } else if !paused, root.speed == 0 {
            let held = root.timeOffset
            root.speed = 1
            root.timeOffset = 0
            root.beginTime = 0
            root.beginTime = root.convertTime(CACurrentMediaTime(), from: nil) - held
        }
    }

    private static let loopKey = "loop"

    private var loopLayers: [CALayer] {
        [hop, shadow, breathe, headBob, sweat, speed] + [wingLoop, tail, jaw].compactMap { $0 }
            + armLoops + legLoops + earLoops + eyes.map(\.blink) + (snores.sublayers ?? []) + (confetti.sublayers ?? [])
    }

    private func stopLoops() { loopLayers.forEach { $0.removeAnimation(forKey: Self.loopKey) } }

    private func scale(_ x: CGFloat, _ y: CGFloat) -> CATransform3D { CATransform3DMakeScale(x, y, 1) }
    private func up(_ y: CGFloat, _ sx: CGFloat = 1, _ sy: CGFloat = 1) -> CATransform3D {
        CATransform3DScale(CATransform3DMakeTranslation(0, y, 0), sx, sy, 1)
    }

    /// One endless loop on one joint. `frames` pairs a 0...1 time with a transform.
    private func loop(_ layer: CALayer?, _ seconds: Double, _ frames: [(Double, CATransform3D)],
                      fade: [Double]? = nil, delay: Double = 0, linear: Bool = false) {
        guard let layer else { return }
        let move = CAKeyframeAnimation(keyPath: "transform")
        move.values = frames.map { NSValue(caTransform3D: $0.1) }
        move.keyTimes = frames.map { NSNumber(value: $0.0) }
        let curve = CAMediaTimingFunction(name: linear ? .linear : .easeInEaseOut)
        move.timingFunctions = Array(repeating: curve, count: frames.count - 1)
        let group = CAAnimationGroup()
        group.animations = [move]
        if let fade {
            let dim = CAKeyframeAnimation(keyPath: "opacity")
            dim.values = fade
            dim.keyTimes = move.keyTimes
            group.animations?.append(dim)
        }
        group.animations?.forEach { $0.duration = seconds }
        group.duration = seconds
        group.repeatCount = .infinity
        group.isRemovedOnCompletion = false
        // These are gentle movements; asking for 120 Hz would only cost battery.
        group.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        // Negative delay starts part-way through, so paired limbs are out of step from the first frame.
        group.timeOffset = delay < 0 ? -delay : 0
        if delay > 0 { group.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + delay }
        layer.add(group, forKey: Self.loopKey)
    }

    private func restartLoops(settle: Bool) {
        // Where each joint is right now, so a mood change can ease out of the old loop.
        let held = settle ? loopLayers.compactMap { layer in
            layer.presentation().map { (layer, $0.transform) }
        }.filter { !CATransform3DIsIdentity($0.1) } : []
        stopLoops()
        guard motion != .still else { return }
        // Runs after the new loops are in place: an additive animation only adds to those added before it.
        defer { held.forEach(settleHome) }
        let rest = CATransform3DIdentity
        func sway(_ peak: CATransform3D) -> [(Double, CATransform3D)] { [(0, rest), (0.5, peak), (1, rest)] }
        let sleepy = mood == .low || mood == .asleep

        loop(breathe, sleepy ? 5.2 : 3.4, sway(scale(1.02, 0.975)))
        switch mood {
        case .asleep: break
        case .low: loop(headBob, 5.2, sway(CATransform3DTranslate(turn(3), 0, 4, 0)))
        default: loop(headBob, 5, [(0, rest), (0.3, turn(-3)), (0.65, turn(3)), (1, rest)])
        }
        for eye in eyes { loop(eye.blink, 4.6, [(0, rest), (0.93, rest), (0.96, scale(1, 0.08)), (1, rest)]) }
        if character != .bear {
            loop(earLoops.first, 4.2, sway(turn(-7)))
            loop(earLoops.last, 4.2, [(0, rest), (0.6, rest), (0.7, turn(9)), (0.8, turn(-3)), (1, rest)])
        }
        loop(tail, sleepy ? 6 : 2.4, sway(turn(12)))

        switch mood {
        case .ready: if !spontaneous { celebrate(every: 3.6) }
        case .party:
            celebrate(every: 1.5)
            for (i, piece) in (confetti.sublayers ?? []).enumerated() {
                loop(piece, 2.4, sway(up(14)), delay: -0.3 * Double(i))
            }
        case .asleep:
            for (i, z) in (snores.sublayers ?? []).enumerated() {
                loop(z, 3.6, [(0, up(5)), (0.5, up(-5)), (1, up(5))], fade: [0.35, 1, 0.35], delay: -0.6 * Double(i))
            }
        case .train:
            let stride = [(0.0, turn(30)), (0.5, turn(-30)), (1.0, turn(30))]
            loop(legLoops.first, 0.56, stride)
            loop(legLoops.last, 0.56, stride, delay: -0.28)
            loop(hop, 0.56, sway(up(-8)))
            let pump = [(0.0, turn(-16)), (0.5, turn(18)), (1.0, turn(-16))]
            ([wingLoop].compactMap { $0 } + armLoops).forEach { loop($0, 0.56, pump) }
            loop(speed, 0.7, sway(CATransform3DMakeTranslation(-14, 0, 0)), fade: [1, 0.3, 1], linear: true)
            loop(sweat, 0.9, [(0, rest), (1, CATransform3DMakeTranslation(-18, 8, 0))], fade: [1, 0])
        case .steady, .low: break
        }
    }

    private func settleHome(_ layer: CALayer, from old: CATransform3D) {
        let home = CABasicAnimation(keyPath: "transform")
        home.fromValue = NSValue(caTransform3D: old)
        home.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        home.isAdditive = true
        home.duration = 0.35
        home.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(home, forKey: "settle")
    }

    /// The hop-and-wave of a good day.
    private func celebrate(every seconds: Double) {
        let rest = CATransform3DIdentity
        func wave(_ s: Double) -> [(Double, CATransform3D)] {
            [(0, rest), (0.5, rest), (0.6, turn(22 * s)), (0.68, turn(-14 * s)), (0.76, turn(22 * s)), (0.84, turn(-14 * s)), (1, rest)]
        }
        loop(wingLoop, seconds, wave(1))
        loop(armLoops.first, seconds, wave(1))
        loop(armLoops.last, seconds, wave(-1))
        loop(hop, seconds, [(0, rest), (0.52, rest), (0.58, scale(1.05, 0.93)), (0.72, up(-18, 0.98, 1.03)),
                            (0.88, scale(1.04, 0.95)), (1, rest)])
        loop(shadow, seconds, [(0, rest), (0.58, rest), (0.72, scale(0.78, 0.78)), (0.88, rest), (1, rest)])
        loop(jaw, seconds, [(0, rest), (0.58, rest), (0.66, turn(12)), (0.78, turn(12)), (0.86, rest), (1, rest)])
    }
}
