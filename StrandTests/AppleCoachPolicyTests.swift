import XCTest
@testable import Strand

/// The rules for Apple's models that need no model: who starts on one, what may be sent, how a chat is cut to
/// fit, and what each failure tells the reader.
final class AppleCoachPolicyTests: XCTestCase {

    // MARK: Starting provider and model

    private func start(_ stored: AIProvider?, key: Bool = false, custom: Bool = false,
                       available: Bool = true) -> AIProvider {
        AppleCoachPolicy.startingProvider(stored: stored, hasKey: key, customConnected: custom,
                                          onDeviceAvailable: available)
    }

    func testOnlySomeoneWithNothingSetUpStartsOnApple() {
        XCTAssertEqual(start(nil), .appleIntelligence)
        XCTAssertEqual(start(nil, available: false), .openAI)
        XCTAssertEqual(start(nil, key: true), .openAI)
        XCTAssertEqual(start(nil, custom: true), .openAI)
    }

    func testAChosenProviderIsNeverChanged() {
        for provider in AIProvider.allCases {
            XCTAssertEqual(start(provider), provider)
            XCTAssertEqual(start(provider, available: false), provider)
        }
    }

    func testStoredProviderValuesAreStable() {
        XCTAssertEqual(AIProvider.allCases.map(\.rawValue),
                       ["openAI", "anthropic", "gemini", "custom", "appleIntelligence"])
    }

    private func model(_ stored: String?, _ provider: AIProvider, servers: Bool = true) -> String {
        AppleCoachPolicy.startingModel(stored: stored, provider: provider, privateServersAvailable: servers)
    }

    func testModelsNeverCrossBetweenAppleAndOthers() {
        XCTAssertEqual(model("gpt-5", .appleIntelligence), "apple-on-device")
        XCTAssertEqual(model("apple-on-device", .anthropic), AIProvider.anthropic.defaultModel)
        XCTAssertEqual(model("my-own-model", .custom), "my-own-model")
        XCTAssertEqual(model(nil, .gemini), AIProvider.gemini.defaultModel)
    }

    func testPrivateServersFallBackToTheDeviceAndNotTheReverse() {
        XCTAssertEqual(model("apple-private-cloud", .appleIntelligence), "apple-private-cloud")
        XCTAssertEqual(model("apple-private-cloud", .appleIntelligence, servers: false), "apple-on-device")
        XCTAssertEqual(model("apple-on-device", .appleIntelligence), "apple-on-device")
    }

    // MARK: Consent

    func testOnlyThePrivateServersNeedAYes() {
        XCTAssertTrue(AppleCoachPolicy.maySend(to: .onDevice, consent: false))
        XCTAssertFalse(AppleCoachPolicy.maySend(to: .privateServers, consent: false))
        XCTAssertTrue(AppleCoachPolicy.maySend(to: .privateServers, consent: true))
    }

    // MARK: Fitting

    private func fit(_ turns: [(role: ChatMessage.Role, content: String)], context: String = "DATA",
                     window: Int = 4096) -> [(role: ChatMessage.Role, content: String)]? {
        AppleCoachPolicy.fit(turns: turns, instructions: "Rules", context: context, window: window)
    }

    func testAShortChatIsKeptWholeWithTheFiguresFirst() throws {
        let wire = try XCTUnwrap(fit([(.user, "One"), (.assistant, "Two"), (.user, "Three")]))
        XCTAssertEqual(wire.map(\.content), ["DATA\n\n---\n\nQuestion: One", "Two", "Three"])
    }

    func testTheOldestTurnsGoFirst() throws {
        let long = String(repeating: "word ", count: 400)
        let turns: [(role: ChatMessage.Role, content: String)] =
            [(.user, "OLDEST " + long), (.assistant, long), (.user, "MIDDLE " + long), (.assistant, long), (.user, "LATEST")]
        let wire = try XCTUnwrap(fit(turns, window: 2600))
        XCTAssertTrue(wire[0].content.hasPrefix("DATA"))
        XCTAssertFalse(wire.contains { $0.content.contains("OLDEST") })
        XCTAssertTrue(try XCTUnwrap(wire.last).content.hasSuffix("LATEST"))
        let used = wire.reduce(0) { $0 + AppleCoachPolicy.tokens(in: $1.content) }
        XCTAssertLessThanOrEqual(used + AppleCoachPolicy.replyRoom(window: 2600), 2600)
    }

    func testAChatOpeningWithABriefKeepsTheBriefAndLeadsWithTheFigures() throws {
        let wire = try XCTUnwrap(fit([(.assistant, "Today's brief"), (.user, "Tell me more")]))
        XCTAssertEqual(wire.map(\.role), [.user, .assistant, .user])
        XCTAssertEqual(wire[0].content, "DATA")
    }

    func testAQuestionThatCannotFitIsRefusedRatherThanCut() {
        XCTAssertNil(fit([(.user, String(repeating: "a", count: 20_000))]))
        XCTAssertNil(fit([]))
    }

    func testTokensAreCountedHigherForScriptsWithoutSpaces() {
        XCTAssertEqual(AppleCoachPolicy.tokens(in: "abcdef"), 2)
        XCTAssertEqual(AppleCoachPolicy.tokens(in: "心拍数"), 3)
    }

    // MARK: Instructions

    func testAnEditedPromptCannotRemoveTheRules() {
        let text = AppleCoachPolicy.instructions(systemPrompt: "Be brief.", locale: Locale(identifier: "en_AU"))
        XCTAssertTrue(text.hasPrefix("Be brief."))
        XCTAssertTrue(text.contains("Never calculate"))
        XCTAssertTrue(text.contains("NOT a doctor"))
        XCTAssertTrue(text.contains("The person's locale is en_AU."))
        XCTAssertFalse(AppleCoachPolicy.instructions(systemPrompt: "", locale: Locale(identifier: "en_US"))
            .contains("locale"))
    }

    // MARK: Messages

    private let failures: [AppleCoachFailure] = [
        .systemTooOld, .unsupportedDevice, .switchedOff, .notDownloaded, .unsupportedLanguage, .tooLong, .declined,
        .busy, .rateLimited, .quotaReached(resets: nil), .offline, .serversUnavailable, .needsPermission, .failed,
    ]

    func testEveryFailureHasItsOwnMessageAndNoneBlamesAKey() {
        let messages = failures.map { $0.message(on: .onDevice) }
        XCTAssertEqual(Set(messages).count, failures.count)
        XCTAssertFalse(messages.contains { $0.localizedCaseInsensitiveContains("API key") })
        XCTAssertEqual(AICoachError.apple(.switchedOff, .onDevice).errorDescription,
                       AppleCoachFailure.switchedOff.message(on: .onDevice))
    }

    func testTheBiggerModelIsOnlyOfferedWhereItCouldHelp() {
        XCTAssertEqual(failures.filter(\.biggerModelCouldHelp), [.tooLong, .busy, .rateLimited, .failed])
    }

    func testPrivacyWordingMatchesWhoAnswers() {
        func privacy(_ provider: AIProvider, _ model: String) -> String {
            CoachCopy(provider: provider, model: model, dataConsent: true).privacy
        }
        XCTAssertTrue(privacy(.appleIntelligence, "apple-on-device").contains("not sent anywhere"))
        XCTAssertTrue(privacy(.appleIntelligence, "apple-private-cloud").contains("Apple's private servers"))
        XCTAssertTrue(privacy(.anthropic, "x").contains("Anthropic"))
    }
}
