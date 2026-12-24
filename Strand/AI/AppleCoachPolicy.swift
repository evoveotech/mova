import Foundation

// MARK: - Apple Intelligence: the rules
//
// Everything about Apple's models that can be decided without them: which one starts, what may be sent,
// how a conversation is cut to fit, and what each failure says. No FoundationModels here, so it is testable
// on any machine.

/// The two Apple models. The raw values are stored in `ai.model`.
enum AppleCoachModel: String, CaseIterable {
    case onDevice = "apple-on-device"
    case privateServers = "apple-private-cloud"

    var displayName: String {
        switch self {
        case .onDevice:       return String(localized: "On \(Platform.deviceNounPhrase)")
        case .privateServers: return String(localized: "Apple's private servers")
        }
    }
}

/// Why an Apple model could not answer.
enum AppleCoachFailure: Equatable {
    case systemTooOld, unsupportedDevice, switchedOff, notDownloaded, unsupportedLanguage
    case tooLong, declined, busy, rateLimited
    case quotaReached(resets: Date?)
    case offline, serversUnavailable, needsPermission, failed

    /// What happened and what to do about it.
    func message(on model: AppleCoachModel) -> String {
        switch self {
        case .systemTooOld:
            return String(localized: "Apple Intelligence needs a newer system version. Update \(Platform.deviceNounPhrase), or pick another provider.")
        case .unsupportedDevice:
            return String(localized: "Apple Intelligence doesn't run on \(Platform.deviceNounPhrase). Pick another provider from the Coach menu.")
        case .switchedOff:
            return String(localized: "Apple Intelligence is switched off. Turn it on in the Settings app under Apple Intelligence & Siri, then ask again.")
        case .notDownloaded:
            return String(localized: "Apple's model is still downloading. Stay on Wi-Fi with \(Platform.deviceNounPhrase) charging, then ask again later.")
        case .unsupportedLanguage:
            return String(localized: "Apple's model doesn't support this language yet. Ask in a language it supports, or pick another provider.")
        case .tooLong:
            return model == .onDevice
                ? String(localized: "This is too long for the model on \(Platform.deviceNounPhrase). Ask something shorter, or clear the conversation and start again.")
                : String(localized: "This is too long for Apple's model. Ask something shorter, or clear the conversation and start again.")
        case .declined:
            return String(localized: "Apple's model declined to answer that. Try asking it another way. For a health concern, speak to a professional.")
        case .busy:
            return String(localized: "Apple's model is still working on something else. Wait a moment, then ask again.")
        case .rateLimited:
            return String(localized: "Apple's model has had too many requests. Wait a few minutes, then ask again.")
        case .quotaReached(let resets):
            guard let resets else {
                return String(localized: "You've reached Apple's daily limit for its private servers. Ask the model on \(Platform.deviceNounPhrase) instead, or try again tomorrow.")
            }
            let when = resets.formatted(date: .abbreviated, time: .shortened)
            return String(localized: "You've reached Apple's daily limit for its private servers. It resets \(when). Until then, ask the model on \(Platform.deviceNounPhrase).")
        case .offline:
            return String(localized: "Couldn't reach Apple's private servers. Check your internet connection, or ask the model on \(Platform.deviceNounPhrase).")
        case .serversUnavailable:
            return String(localized: "Apple's private servers aren't available right now. Try again later, or ask the model on \(Platform.deviceNounPhrase).")
        case .needsPermission:
            return String(localized: "Nothing was sent. Apple's private servers need your permission first. Pick them again in Coach settings to give it.")
        case .failed:
            return String(localized: "Apple's model couldn't finish that answer. Try again, or ask something shorter.")
        }
    }

    /// Whether the bigger model could do better. A declined question is not taken elsewhere, and a problem
    /// with Apple Intelligence itself stops both models.
    var biggerModelCouldHelp: Bool {
        switch self {
        case .tooLong, .rateLimited, .busy, .failed: return true
        default: return false
        }
    }
}

enum AppleCoachPolicy {

    // MARK: What a fresh install starts with

    /// A provider someone chose always wins. A key or server saved before a provider was recorded belongs to
    /// the old default. Only someone with nothing set up starts on Apple's model.
    static func startingProvider(stored: AIProvider?, hasKey: Bool, customConnected: Bool,
                                 onDeviceAvailable: @autoclosure () -> Bool) -> AIProvider {
        if let stored { return stored }
        if hasKey || customConnected { return .openAI }
        return onDeviceAvailable() ? .appleIntelligence : .openAI
    }

    /// The saved model, unless it belongs to the other side of the Apple / not Apple line. A saved choice of
    /// the private servers falls back to the device when they are gone, never the other way round.
    static func startingModel(stored: String?, provider: AIProvider,
                              privateServersAvailable: @autoclosure () -> Bool) -> String {
        guard let stored, !stored.isEmpty else { return provider.defaultModel }
        let apple = AppleCoachModel(rawValue: stored)
        guard (apple != nil) == (provider == .appleIntelligence) else { return provider.defaultModel }
        if apple == .privateServers, !privateServersAvailable() { return provider.defaultModel }
        return stored
    }

    // MARK: Consent

    /// Whether a request may be made. The device needs no permission: nothing leaves it.
    static func maySend(to model: AppleCoachModel, consent: Bool) -> Bool {
        model == .onDevice || consent
    }

    // MARK: Fitting the model's memory

    /// A deliberately high guess: Apple gives 3 to 4 characters a token for Latin text, and about one a token
    /// for scripts such as Chinese or Japanese.
    static func tokens(in text: String) -> Int {
        var ascii = 0, other = 0
        for scalar in text.unicodeScalars { if scalar.isASCII { ascii += 1 } else { other += 1 } }
        return (ascii + 2) / 3 + other
    }

    /// Room kept free for the answer.
    static func replyRoom(window: Int) -> Int { min(1500, max(400, window / 5)) }

    /// The conversation cut to fit `window`, oldest turns first. The instructions, the figures and the latest
    /// question always stay; nil means those alone do not fit.
    static func fit(turns: [(role: ChatMessage.Role, content: String)], instructions: String, context: String,
                    window: Int) -> [(role: ChatMessage.Role, content: String)]? {
        guard let question = turns.last else { return nil }
        // A turn costs a few tokens of its own around the text.
        let perTurn = 8
        var left = window - replyRoom(window: window) - tokens(in: instructions) - tokens(in: context)
            - tokens(in: question.content) - perTurn * 3
        guard left >= 0 else { return nil }
        var kept = [question]
        for turn in turns.dropLast().reversed() {
            let cost = tokens(in: turn.content) + perTurn
            guard cost <= left else { break }
            left -= cost
            kept.insert(turn, at: 0)
        }
        // A chat that opens with Coach's own brief still needs its figures first, in a turn of their own.
        if kept[0].role == .assistant {
            kept.insert((.user, context), at: 0)
        } else {
            kept[0].content = context + "\n\n---\n\nQuestion: " + kept[0].content
        }
        return kept
    }

    // MARK: Instructions

    /// Sent after the coach instructions, edited or not, so no edit can remove them.
    static let rules = """
    RULES THAT ALWAYS APPLY:
    - The app has already calculated every figure. Only explain figures that appear in the user's data or \
    in this conversation, exactly as written. Never calculate, estimate, average, convert or invent one.
    - A dash means the value was NOT MEASURED. If a figure you need is missing, say so.
    - You are NOT a doctor. Never diagnose or suggest medication; suggest a professional for genuine \
    health concerns.
    - Keep replies under 200 words.
    """

    static func instructions(systemPrompt: String, locale: Locale = .current) -> String {
        var text = systemPrompt + "\n\n" + rules
        // The exact phrase Apple's documentation gives for any locale but U.S. English.
        if locale.identifier != "en_US" { text += "\nThe person's locale is \(locale.identifier)." }
        return text
    }
}
