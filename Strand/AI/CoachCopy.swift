import Foundation

/// What Coach says about who answers and where the data goes. One place, so each sentence is true for the
/// provider in use on every screen that shows it.
struct CoachCopy {
    let provider: AIProvider
    let model: String
    let dataConsent: Bool

    private var device: String { Platform.deviceNounPhrase }
    private var onDevice: Bool { provider == .appleIntelligence && model != AppleCoachModel.privateServers.rawValue }

    /// "Anthropic, claude-sonnet-4-6"
    var connection: String { "\(provider.displayName), \(provider.modelName(model))" }

    // MARK: Privacy

    var privacy: String {
        if onDevice {
            return String(localized: "Coach answers on \(device). Your questions and your data are not sent anywhere.")
        }
        // With data access on, Coach also writes a brief unasked, when an empty chat opens.
        let when = dataConsent
            ? String(localized: "Requests are made when you ask, when you open an empty chat, and for the morning brief if it is on.")
            : String(localized: "Nothing is sent until you ask.")
        let what: String
        switch provider {
        case .appleIntelligence:
            what = dataConsent
                ? String(localized: "Coach sends your questions, this conversation and a summary of your metrics to Apple's private servers. Apple says it uses them only to answer and does not keep them.")
                : String(localized: "Coach sends your questions and this conversation to Apple's private servers. Apple says it uses them only to answer and does not keep them.")
        case .custom:
            what = String(localized: "Coach talks only to the server URL you set. Point it at a local model (Ollama, LM Studio, llama.cpp) to keep everything on your own machine.")
        default:
            what = dataConsent
                ? String(localized: "Coach sends your questions, this conversation and a summary of your metrics from \(device) to \(provider.displayName), using your own key.")
                : String(localized: "Coach sends your questions and this conversation from \(device) to \(provider.displayName), using your own key.")
        }
        return what + " " + when
    }

    // MARK: Setting up

    var setup: String {
        switch provider {
        case .appleIntelligence:
            return String(localized: "Apple Intelligence needs no key and no account. The model on \(device) answers without sending anything.")
        case .custom:
            return String(localized: "Coach can use a model server you run yourself. Its key is optional, and is stored securely in the Keychain.")
        default:
            return String(localized: "Coach uses your own API key. Pick a provider, paste a key, and choose a model. Your key is stored securely in the Keychain and never leaves \(device) except as the request you make.")
        }
    }

    static var serverNote: String {
        String(localized: "Any OpenAI-compatible server: Ollama, LM Studio, llama.cpp, or your own gateway. Your questions go to that server, so on your own network they stay there.")
    }

    // MARK: What it may read

    var dataNote: String {
        guard dataConsent else {
            return onDevice
                ? String(localized: "Off: the coach answers generally and reads none of your metrics.")
                : String(localized: "Off: the coach answers generally and sends none of your metrics.")
        }
        return onDevice
            ? String(localized: "On: your charge, rest, HRV and workouts are read on \(device), each workout with its sport, duration, distance and heart rate. Nothing is sent.")
            : String(localized: "On: your charge, rest, HRV and workouts are sent to the provider, each workout with its sport, duration, distance and heart rate.")
    }

    /// Under "Ask your first question".
    var firstQuestion: String {
        guard dataConsent else {
            return String(localized: "Coach answers generally for now. Turn on \"Let the coach use my data\" in Coach settings for answers about your own numbers.")
        }
        return onDevice
            ? String(localized: "Coach reads a summary of your last few days plus 30-day averages and recent workouts, then answers in plain language. Try a suggestion below.")
            : String(localized: "Coach reads a summary of your last two weeks plus 30-day averages and recent workouts, then answers in plain language. Try a suggestion below.")
    }

    // MARK: Morning brief

    func briefNote(enabled: Bool) -> String {
        guard enabled else { return String(localized: "Off: nothing is generated or sent on a schedule.") }
        return onDevice
            ? String(localized: "A local notification with today's readiness + training plan, generated on-device each morning.")
            : String(localized: "A notification with today's readiness and training plan. \(provider.displayName) writes it from a summary of your metrics.")
    }

    /// The device decides when a background app wakes, and may hold Apple's on-device model back while it does.
    var briefTiming: String {
        #if os(iOS)
        let when = String(localized: "Written at this time or soon after: \(device) decides exactly when.")
        #else
        let when = String(localized: "Written at this time while the app is running, or the next time you open it.")
        #endif
        let how: String
        switch provider {
        case .appleIntelligence:
            how = onDevice
                ? String(localized: "It is written on \(device), with no key. If the model can't run in the background that morning, Coach writes it when you next open the app.")
                : String(localized: "It uses Apple's private servers, with no key.")
        case .custom:
            how = String(localized: "It uses the server you set.")
        default:
            how = String(localized: "It uses your key.")
        }
        return when + " " + how
    }

    var briefFailed: String {
        switch provider {
        case .appleIntelligence:
            return String(localized: "Couldn't generate a brief right now. Check that data access is on.")
        case .custom:
            return String(localized: "Couldn't generate a brief right now. Check your server and data access.")
        default:
            return String(localized: "Couldn't generate a brief right now. Check your key and data access.")
        }
    }

    // MARK: Permission for Apple's private servers

    static let privateServersTitle = String(localized: "Use Apple's private servers?")

    var privateServersQuestion: String {
        dataConsent
            ? String(localized: "Your question, this conversation and a summary of your metrics and workouts will leave \(device) and go to Apple's private servers. Apple says it uses them only to answer and does not keep them. You are asked once, and can take this back in Coach settings.")
            : String(localized: "Your question and this conversation will leave \(device) and go to Apple's private servers. None of your metrics are sent while \"Let the coach use my data\" is off. Apple says it uses them only to answer and does not keep them. You are asked once, and can take this back in Coach settings.")
    }
}
