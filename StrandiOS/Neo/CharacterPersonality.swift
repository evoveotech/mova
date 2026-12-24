import Foundation
import StrandDesign

// MARK: - Who each character is
//
// What makes one character feel different from another: the little things it does on its own, how it takes
// a tap or a stroke, and what it says. None of it reads or comments on the wearer's data.

/// Something that happened between the wearer and the character.
enum CharacterMoment: Equatable { case hello, tapped, petted, dizzy, stirred }

/// One small performance.
enum CharacterAct: CaseIterable {
    case hop, bounce, wave, wiggle, spin, nod, shake, peek, stretch, yawn, dance, earFlick, tailWag
}

struct CharacterPersonality {
    /// One line for the picker.
    let trait: String
    /// What it does unprompted, and how it takes a tap. Repeats make an act more likely.
    let habits: [CharacterAct], tapActs: [CharacterAct]
    /// Seconds between unprompted acts: small is restless.
    let restlessness: ClosedRange<Double>
    let tapLines: [String], petLines: [String]

    func lines(for moment: CharacterMoment, hour: Int) -> [String] {
        switch moment {
        case .tapped: return tapLines
        case .petted: return petLines
        case .dizzy: return [String(localized: "Whoa, dizzy!"), String(localized: "Everything's spinning!")]
        case .stirred: return [String(localized: "Five more minutes…"), String(localized: "Mmf… zzz")]
        case .hello:
            switch hour {
            case 5..<12: return [String(localized: "Good morning!"), String(localized: "Morning, you!")]
            case 12..<18: return [String(localized: "Hey, you!"), String(localized: "You're back!")]
            case 18..<22: return [String(localized: "Good evening!"), String(localized: "Hello again!")]
            default: return [String(localized: "Still up?"), String(localized: "*yawn* Hi…")]
            }
        }
    }
}

extension NeoCharacter {
    var personality: CharacterPersonality {
        switch self {
        case .goose: return .init(
            trait: String(localized: "Cheeky, loud and proud of it"),
            habits: [.wave, .shake, .peek, .hop], tapActs: [.wave, .hop, .shake], restlessness: 4...8,
            tapLines: [String(localized: "HONK!"), String(localized: "Watch the feathers!"), String(localized: "Got any bread?")],
            petLines: [String(localized: "Honk… more, please"), String(localized: "Mind the neck. Ahh.")])
        case .bunny: return .init(
            trait: String(localized: "Bouncy and can't sit still"),
            habits: [.hop, .bounce, .earFlick, .earFlick], tapActs: [.bounce, .hop, .spin], restlessness: 3...6,
            tapLines: [String(localized: "Boing!"), String(localized: "Again! Again!"), String(localized: "Race you!")],
            petLines: [String(localized: "So soft, right?"), String(localized: "Ears too, please")])
        case .fox: return .init(
            trait: String(localized: "Clever, with a plan for everything"),
            habits: [.peek, .peek, .tailWag, .earFlick], tapActs: [.spin, .wiggle, .nod], restlessness: 4...8,
            tapLines: [String(localized: "Saw that coming"), String(localized: "Sneaky!"), String(localized: "I have a plan")],
            petLines: [String(localized: "Okay, you win"), String(localized: "Tell no one")])
        case .bear: return .init(
            trait: String(localized: "A big softie who loves hugs"),
            habits: [.stretch, .yawn, .nod, .wave], tapActs: [.wiggle, .wave, .dance], restlessness: 6...11,
            tapLines: [String(localized: "Bear hug?"), String(localized: "Hehe, my tummy!"), String(localized: "Is it snack time?")],
            petLines: [String(localized: "Best day ever"), String(localized: "Mmm, cosy")])
        case .cat: return .init(
            trait: String(localized: "Pretends not to care. Does."),
            habits: [.peek, .stretch, .tailWag, .earFlick], tapActs: [.shake, .peek, .nod], restlessness: 6...12,
            tapLines: [String(localized: "Excuse me?"), String(localized: "Meow."), String(localized: "I was busy")],
            petLines: [String(localized: "Purrrr…"), String(localized: "Fine. Continue.")])
        case .penguin: return .init(
            trait: String(localized: "Clumsy, cheerful, dances badly"),
            habits: [.dance, .wiggle, .wave, .hop], tapActs: [.dance, .wiggle, .spin], restlessness: 4...8,
            tapLines: [String(localized: "Waddle waddle!"), String(localized: "Slippery!"), String(localized: "Dance break!")],
            petLines: [String(localized: "Warm hands!"), String(localized: "Cosy huddle")])
        case .dog: return .init(
            trait: String(localized: "Your biggest fan, always"),
            habits: [.tailWag, .tailWag, .hop, .nod], tapActs: [.bounce, .tailWag, .spin], restlessness: 3...6,
            tapLines: [String(localized: "Woof! Hi!"), String(localized: "Play? Play!"), String(localized: "You're my favourite")],
            petLines: [String(localized: "Don't ever stop"), String(localized: "Yes! Right there!")])
        case .panda: return .init(
            trait: String(localized: "Sleepy, snacky, never in a rush"),
            habits: [.yawn, .stretch, .wiggle, .nod], tapActs: [.wiggle, .nod, .dance], restlessness: 7...12,
            tapLines: [String(localized: "Got bamboo?"), String(localized: "Oh! Hello"), String(localized: "Roly-poly!")],
            petLines: [String(localized: "Softer than bamboo"), String(localized: "Nap here? Okay")])
        case .koala: return .init(
            trait: String(localized: "Calm, cuddly and very relaxed"),
            habits: [.yawn, .nod, .peek, .stretch], tapActs: [.nod, .wave, .wiggle], restlessness: 8...13,
            tapLines: [String(localized: "No worries"), String(localized: "G'day!"), String(localized: "Easy does it")],
            petLines: [String(localized: "Cuddle time"), String(localized: "Never let go")])
        case .lion: return .init(
            trait: String(localized: "Brave, with great hair"),
            habits: [.shake, .stretch, .tailWag, .nod], tapActs: [.shake, .hop, .bounce], restlessness: 5...9,
            tapLines: [String(localized: "ROAR!"), String(localized: "Mind the mane!"), String(localized: "Be brave!")],
            petLines: [String(localized: "I'm still fierce"), String(localized: "Purr. I mean, roar")])
        case .owl: return .init(
            trait: String(localized: "Wise, curious, up far too late"),
            habits: [.peek, .peek, .nod, .wave], tapActs: [.nod, .spin, .wave], restlessness: 5...10,
            tapLines: [String(localized: "Hoo's there?"), String(localized: "How curious!"), String(localized: "Hoo-ray!")],
            petLines: [String(localized: "Hoo, that's nice"), String(localized: "Feathers approved")])
        case .raccoon: return .init(
            trait: String(localized: "Up to something. Always."),
            habits: [.peek, .wiggle, .tailWag, .shake], tapActs: [.spin, .dance, .peek], restlessness: 4...7,
            tapLines: [String(localized: "Wasn't me!"), String(localized: "You saw nothing"), String(localized: "Ooh, shiny!")],
            petLines: [String(localized: "Okay, one cuddle"), String(localized: "Best friends?")])
        }
    }

    /// How the on-device model should sound when it speaks as this character.
    var voice: String {
        switch self {
        case .goose: return "a cheeky, confident goose"
        case .bunny: return "a bouncy, excitable bunny"
        case .fox: return "a clever, playful fox"
        case .bear: return "a warm, gentle bear"
        case .cat: return "a dry, aloof cat who secretly cares"
        case .penguin: return "a cheerful, clumsy penguin"
        case .dog: return "a loyal, delighted dog"
        case .panda: return "a sleepy, easy-going panda"
        case .koala: return "a very relaxed koala"
        case .lion: return "a brave, encouraging lion"
        case .owl: return "a wise, curious owl"
        case .raccoon: return "a mischievous raccoon"
        }
    }
}
