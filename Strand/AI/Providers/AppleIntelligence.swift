import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif
#if os(macOS)
import Security
#endif

// MARK: - Apple Intelligence client
//
// Apple's own models. "On this iPhone" runs on the device and sends nothing. "Apple's private servers" is
// Private Cloud Compute, which Apple only opens to apps carrying a managed entitlement, so it stays hidden
// in a build that lacks it.

/// What Apple's models can do here and now.
enum AppleIntelligence {

    /// Why the on-device model cannot answer, or nil when it can.
    static var onDeviceProblem: AppleCoachFailure? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return SystemLanguageModel.default.supportsLocale() ? nil : .unsupportedLanguage
            case .unavailable(.deviceNotEligible):            return .unsupportedDevice
            case .unavailable(.appleIntelligenceNotEnabled): return .switchedOff
            case .unavailable(.modelNotReady):                return .notDownloaded
            case .unavailable:                                return .failed
            }
        }
        #endif
        return .systemTooOld
    }

    /// Whether the private servers can be offered at all.
    static var privateServersAvailable: Bool {
        guard hasPrivateServersEntitlement else { return false }
        // PrivateCloudComputeLanguageModel ships in the iOS 27 / macOS 27 SDK; older toolchains (Swift < 6.4)
        // cannot name it, so builds on them never offer the servers.
        #if canImport(FoundationModels) && compiler(>=6.4)
        if #available(iOS 27.0, macOS 27.0, *) { return PrivateCloudComputeLanguageModel().isAvailable }
        #endif
        return false
    }

    static func problem(with model: AppleCoachModel) -> AppleCoachFailure? {
        switch model {
        case .onDevice:       return onDeviceProblem
        case .privateServers: return privateServersAvailable ? nil : .serversUnavailable
        }
    }

    /// How many tokens the model holds, question and answer together.
    static func window(of model: AppleCoachModel) async -> Int {
        #if canImport(FoundationModels)
        switch model {
        case .onDevice:
            if #available(iOS 26.0, macOS 26.0, *) { return SystemLanguageModel.default.contextSize }
        case .privateServers:
            #if compiler(>=6.4)
            if #available(iOS 27.0, macOS 27.0, *),
               let size = try? await PrivateCloudComputeLanguageModel().contextSize { return size }
            #endif
        }
        #endif
        return 4096
    }

    /// Apple does not say what availability reports without the entitlement, so a build whose signature shows
    /// it is missing never offers the servers. An App Store build carries no profile to read and is left to
    /// the availability check.
    private static let hasPrivateServersEntitlement: Bool = {
        let key = "com.apple.developer.private-cloud-compute"
        #if os(macOS)
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        return SecTaskCopyValueForEntitlement(task, key as CFString, nil) as? Bool == true
        #else
        guard let profile = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: profile) else { return true }
        return data.range(of: Data(key.utf8)) != nil
        #endif
    }()
}

struct AppleIntelligenceClient: AIProviderClient {

    /// Low, so the model stays with the figures it was given.
    private static let temperature = 0.2

    func fetchModels(key: String, session: URLSession) async throws -> [String] {
        AIProvider.appleIntelligence.modelOptions
    }

    func send(key: String, model: String, systemPrompt: String,
              messages: [(role: ChatMessage.Role, content: String)], session: URLSession) async throws -> String {
        var reply = ""
        try await stream(key: key, model: model, systemPrompt: systemPrompt, messages: messages,
                         session: session) { reply += $0 }
        return reply
    }

    /// On the main actor because each piece goes straight into the conversation; the model itself runs in
    /// another process.
    @MainActor
    func stream(key: String, model: String, systemPrompt: String,
                messages: [(role: ChatMessage.Role, content: String)], session: URLSession,
                onDelta: (String) -> Void) async throws {
        let model = AppleCoachModel(rawValue: model) ?? .onDevice
        if let problem = AppleIntelligence.problem(with: model) { throw AICoachError.apple(problem, model) }
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            guard let question = messages.last else { throw AICoachError.emptyQuestion }
            let transcript = Self.transcript(instructions: systemPrompt, history: messages.dropLast())
            let chat: LanguageModelSession
            switch model {
            case .onDevice:
                chat = LanguageModelSession(model: SystemLanguageModel.default, transcript: transcript)
            case .privateServers:
                #if compiler(>=6.4)
                guard #available(iOS 27.0, macOS 27.0, *) else { throw AICoachError.apple(.systemTooOld, model) }
                chat = LanguageModelSession(model: PrivateCloudComputeLanguageModel(), transcript: transcript)
                #else
                throw AICoachError.apple(.serversUnavailable, model)
                #endif
            }
            let room = AppleCoachPolicy.replyRoom(window: await AppleIntelligence.window(of: model))
            let options = GenerationOptions(temperature: Self.temperature, maximumResponseTokens: room)
            do {
                var sent = 0
                for try await snapshot in chat.streamResponse(to: question.content, options: options) {
                    // Each snapshot holds the whole answer so far.
                    let text = snapshot.content
                    guard text.count > sent else { continue }
                    onDelta(String(text.dropFirst(sent)))
                    sent = text.count
                }
            } catch {
                throw AICoachError.apple(Self.failure(error), model)
            }
            return
        }
        #endif
        throw AICoachError.apple(.systemTooOld, model)
    }

    #if canImport(FoundationModels)
    @available(iOS 26.0, macOS 26.0, *)
    private static func transcript(instructions: String,
                                   history: ArraySlice<(role: ChatMessage.Role, content: String)>) -> Transcript {
        func text(_ content: String) -> [Transcript.Segment] { [.text(Transcript.TextSegment(content: content))] }
        var entries: [Transcript.Entry] = [
            .instructions(Transcript.Instructions(segments: text(instructions), toolDefinitions: []))
        ]
        for turn in history {
            switch turn.role {
            case .user:      entries.append(.prompt(Transcript.Prompt(segments: text(turn.content))))
            case .assistant: entries.append(.response(Transcript.Response(assetIDs: [], segments: text(turn.content))))
            }
        }
        return Transcript(entries: entries)
    }

    @available(iOS 26.0, macOS 26.0, *)
    private static func failure(_ error: Error) -> AppleCoachFailure {
        #if compiler(>=6.4)
        if #available(iOS 27.0, macOS 27.0, *) {
            if let error = error as? LanguageModelError {
                switch error {
                case .contextSizeExceeded:           return .tooLong
                case .rateLimited:                   return .rateLimited
                case .guardrailViolation, .refusal:  return .declined
                case .unsupportedLanguageOrLocale:   return .unsupportedLanguage
                default:                             return .failed
                }
            }
            if let error = error as? PrivateCloudComputeLanguageModel.Error {
                switch error {
                case .networkFailure:                return .offline
                case .quotaLimitReached(let limit):  return .quotaReached(resets: limit.resetDate)
                case .serviceUnavailable:            return .serversUnavailable
                @unknown default:                    return .failed
                }
            }
            if error is SystemLanguageModel.Error { return .notDownloaded }
            if let error = error as? LanguageModelSession.Error, case .concurrentRequests = error { return .busy }
        }
        #endif
        guard let error = error as? LanguageModelSession.GenerationError else { return .failed }
        switch error {
        case .exceededContextWindowSize:    return .tooLong
        case .assetsUnavailable:            return .notDownloaded
        case .guardrailViolation, .refusal: return .declined
        case .unsupportedLanguageOrLocale:  return .unsupportedLanguage
        case .rateLimited:                  return .rateLimited
        case .concurrentRequests:           return .busy
        default:                            return .failed
        }
    }
    #endif
}
