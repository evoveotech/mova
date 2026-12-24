import SwiftUI
import UIKit
import StrandDesign

// MARK: - CharacterView
//
// SwiftUI's handle on a `CharacterRig`. It passes a pose down and otherwise stays out of the way: SwiftUI
// never re-renders for the character's motion, only when the pose, mood or character actually changes.

struct CharacterView: View {
    let character: NeoCharacter
    let pose: CharacterPose
    let mood: CharacterMood
    /// False for thumbnails, which are drawn once and left alone.
    var lively = true
    /// Set where the character is the star: it then acts on its own, watches a finger, can be stroked, and
    /// reports what happened. Elsewhere it only answers a tap.
    var onMoment: ((CharacterMoment) -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var motion = MovaMotionState.shared
    @State private var onScreen = true
    /// Counts VoiceOver's "Pet" action, which has no finger to follow.
    @State private var nudges = 0

    /// The character for a mood, in that mood's own pose.
    init(_ character: NeoCharacter, mood: CharacterMood, lively: Bool = true) {
        self.init(character, pose: .named(mood, for: character), mood: mood, lively: lively)
    }

    init(_ character: NeoCharacter, pose: CharacterPose, mood: CharacterMood, lively: Bool = true,
         onMoment: ((CharacterMoment) -> Void)? = nil) {
        self.character = character
        self.pose = pose
        self.mood = mood
        self.lively = lively
        self.onMoment = onMoment
    }

    var body: some View {
        let layer = CharacterLayerView(character: character, pose: pose, mood: mood,
                                       motion: !lively || motion.poseStill(reduceMotion) ? .still : onScreen ? .playing : .paused,
                                       nudges: nudges, onMoment: onMoment)
            .aspectRatio(NeoCharacter.artboard, contentMode: .fit)
            .modifier(ScrollVisibility(onScreen: $onScreen))
            .accessibilityElement()
            .accessibilityLabel(character.describe(mood))
            .accessibilityAddTraits(.isImage)
        if onMoment == nil { layer } else {
            layer.accessibilityAction(named: Text("Pet")) { nudges += 1 }
        }
    }
}

/// Reports when the character has been scrolled out of sight, so it can pause.
private struct ScrollVisibility: ViewModifier {
    @Binding var onScreen: Bool

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollVisibilityChange(threshold: 0.05) { onScreen = $0 }
        } else {
            content
        }
    }
}

private struct CharacterLayerView: UIViewRepresentable {
    let character: NeoCharacter
    let pose: CharacterPose
    let mood: CharacterMood
    let motion: CharacterRig.Motion
    let nudges: Int
    let onMoment: ((CharacterMoment) -> Void)?

    func makeUIView(context: Context) -> CharacterHostView { CharacterHostView() }

    func updateUIView(_ view: CharacterHostView, context: Context) {
        view.onMoment = onMoment
        view.show(character, pose: pose, mood: mood, motion: motion)
        view.nudge(nudges)
    }
}

/// Hosts the layer tree, scales it to fit, and pauses it whenever nobody can see it.
final class CharacterHostView: UIView, UIGestureRecognizerDelegate {
    /// When any character was last being stroked. A stroke is also a sideways drag, so the swipes that
    /// change day or tab check this first.
    private(set) static var lastStroke: CFTimeInterval = 0
    static var wasJustStroked: Bool { CACurrentMediaTime() - lastStroke < 0.6 }

    var onMoment: ((CharacterMoment) -> Void)?
    private var habit: Timer?
    private var taps: [CFTimeInterval] = []
    private var seenNudges = 0
    private let hum = UIImpactFeedbackGenerator(style: .soft)
    private var lastHum: CFTimeInterval = 0
    /// Greets once per launch, so moving between pages does not repeat it.
    private static var greeted = false

    private var rig: CharacterRig?
    private var density: CGFloat = 0
    private var wanted: (character: NeoCharacter, pose: CharacterPose, mood: CharacterMood, motion: CharacterRig.Motion)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        // Hold, then stroke. The short hold leaves flicks to the page underneath.
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(stroked))
        hold.minimumPressDuration = 0.15
        hold.delegate = self
        addGestureRecognizer(hold)
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(refreshMotion),
                           name: UIApplication.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(refreshMotion),
                           name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit { habit?.invalidate() }

    func show(_ character: NeoCharacter, pose: CharacterPose, mood: CharacterMood, motion: CharacterRig.Motion) {
        wanted = (character, pose, mood, motion)
        isUserInteractionEnabled = motion != .still
        if let rig, rig.character == character {
            rig.set(pose: pose, mood: mood, animated: window != nil)
            refreshMotion()
        } else {
            build()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let scale = bounds.width / NeoCharacter.artboard.width
        guard scale > 0 else { return }
        let needed = scale * traitCollection.displayScale
        if rig == nil || abs(needed - density) > 0.05 {
            density = needed
            build()
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        refreshMotion()
    }

    private func build() {
        guard density > 0, let wanted else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rig?.root.removeFromSuperlayer()
        let new = CharacterRig(wanted.character, pose: wanted.pose, mood: wanted.mood, density: density)
        new.spontaneous = onMoment != nil
        let scale = bounds.width / NeoCharacter.artboard.width
        new.root.transform = CATransform3DMakeScale(scale, scale, 1)
        layer.addSublayer(new.root)
        rig = new
        CATransaction.commit()
        refreshMotion()
    }

    @objc private func refreshMotion() {
        guard let rig, let wanted else { return }
        let hidden = window == nil || UIApplication.shared.applicationState == .background
        rig.set(motion: wanted.motion == .playing && hidden ? .paused : wanted.motion)
        rig.resumeIfNeeded()
        if wanted.motion == .playing, !hidden, onMoment != nil { live() } else { rest() }
    }

    // MARK: A life of its own

    private var personality: CharacterPersonality? { wanted?.character.personality }

    private func live() {
        guard habit == nil else { return }
        if !Self.greeted, wanted?.mood != .asleep {
            Self.greeted = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                guard let self, self.window != nil else { return }
                self.rig?.perform(.wave)
                self.onMoment?(.hello)
            }
        }
        plan()
    }

    private func rest() {
        habit?.invalidate()
        habit = nil
    }

    /// One act at a time, at an uneven pace. A one-shot timer with slack costs next to nothing.
    private func plan() {
        guard let personality else { return }
        let next = Timer(timeInterval: .random(in: personality.restlessness), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.habit = nil
                if let rig = self.rig, !rig.isBusy, let act = self.nextHabit { rig.perform(act) }
                self.plan()
            }
        }
        next.tolerance = 0.5
        RunLoop.main.add(next, forMode: .common)
        habit = next
    }

    private var nextHabit: CharacterAct? {
        let hour = Calendar.current.component(.hour, from: Date())
        if hour >= 22 || hour < 5, Int.random(in: 0..<3) == 0 { return .yawn }
        if wanted?.mood == .ready, Int.random(in: 0..<3) == 0 { return Bool.random() ? .wave : .hop }
        return personality?.habits.randomElement()
    }

    // MARK: Touch

    private func artboardPoint(_ gesture: UIGestureRecognizer) -> CGPoint {
        let scale = max(0.01, bounds.width / NeoCharacter.artboard.width), p = gesture.location(in: self)
        return CGPoint(x: p.x / scale, y: p.y / scale)
    }

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        guard let rig, let personality else { return }
        guard onMoment != nil else { return rig.perform(.hop) }
        hum.impactOccurred(intensity: 0.8)
        if wanted?.mood == .asleep {
            rig.perform(.nod)
            onMoment?(.stirred)
            return
        }
        let now = CACurrentMediaTime()
        taps = taps.filter { now - $0 < 2.2 } + [now]
        if taps.count >= 5 {
            taps = []
            rig.perform(.spin)
            rig.float(CharacterArt.spark, count: 6)
            onMoment?(.dizzy)
            return
        }
        rig.look(at: artboardPoint(gesture))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in self?.rig?.look(at: nil) }
        rig.perform(personality.tapActs.randomElement() ?? .hop)
        rig.float(CharacterArt.spark, count: 2)
        onMoment?(.tapped)
    }

    @objc private func stroked(_ gesture: UILongPressGestureRecognizer) {
        guard let rig else { return }
        Self.lastStroke = CACurrentMediaTime()
        switch gesture.state {
        case .began:
            hum.prepare()
            rig.pet(at: artboardPoint(gesture))
            onMoment?(.petted)
        case .changed:
            rig.pet(at: artboardPoint(gesture))
            if CACurrentMediaTime() - lastHum > 0.16 {
                lastHum = CACurrentMediaTime()
                hum.impactOccurred(intensity: 0.45)
            }
        default:
            rig.endPetting()
        }
    }

    override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        !(gesture is UILongPressGestureRecognizer) || onMoment != nil
    }

    func nudge(_ count: Int) {
        guard count != seenNudges else { return }
        seenNudges = count
        // After SwiftUI has finished updating, since this changes the bubble's state.
        DispatchQueue.main.async { [weak self] in
            self?.rig?.perform(.wiggle)
            self?.rig?.float(CharacterArt.heart, count: 3)
            self?.onMoment?(.petted)
        }
    }
}

// MARK: - Words

extension NeoCharacter {
    var displayName: String {
        switch self {
        case .goose:   return String(localized: "MOVA")
        case .bunny:   return String(localized: "Bunny")
        case .fox:     return String(localized: "Fox")
        case .bear:    return String(localized: "Bear")
        case .cat:     return String(localized: "Cat")
        case .penguin: return String(localized: "Penguin")
        case .dog:     return String(localized: "Dog")
        case .panda:   return String(localized: "Panda")
        case .koala:   return String(localized: "Koala")
        case .lion:    return String(localized: "Lion")
        case .owl:     return String(localized: "Owl")
        case .raccoon: return String(localized: "Raccoon")
        }
    }

    func describe(_ mood: CharacterMood) -> String {
        switch mood {
        case .ready:  return String(localized: "\(displayName), full of energy")
        case .steady: return String(localized: "\(displayName), standing calmly")
        case .low:    return String(localized: "\(displayName), tired and wearing a scarf")
        case .asleep: return String(localized: "\(displayName), asleep in a nightcap")
        case .train:  return String(localized: "\(displayName), running in a headband")
        case .party:  return String(localized: "\(displayName), celebrating in a party hat")
        }
    }
}
