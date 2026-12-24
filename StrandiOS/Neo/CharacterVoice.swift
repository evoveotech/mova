import SwiftUI
import StrandDesign
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - What the character says
//
// One cheerful line on Today, written by Apple's on-device model. It only rewords advice the app has
// already decided on, nothing leaves the iPhone, and when the model is unavailable nothing is shown.

enum CharacterVoice {
    private static let cacheKey = "goose.voice.cache"

    /// The line for this advice, or nil. Cached, so it is written once per change rather than per visit.
    static func line(for advice: TodayAdvice, as character: NeoCharacter) async -> String? {
        let source = "\(advice.headline). \(advice.reason) \(advice.tip)"
        let stamp = "\(character.rawValue)|\(source)"
        let cached = UserDefaults.standard.stringArray(forKey: cacheKey)
        if cached?.count == 2, cached?[0] == stamp { return cached?[1] }
        guard AppleIntelligence.onDeviceProblem == nil else { return nil }
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            let session = LanguageModelSession(instructions: """
                You are \(character.voice) who keeps the reader company in a fitness app. \
                Let that personality show in the wording. Say the given advice in your own words as one short sentence of at most 16 words, speaking \
                to the reader as "you". Keep its meaning exactly: never suggest more effort than it does. \
                Do not add numbers, health claims, diagnoses, emoji or quotation marks. Reply in the same \
                language as the advice.
                """)
            guard let reply = try? await session.respond(to: source, options: GenerationOptions(temperature: 0.6))
            else { return nil }
            let text = reply.content.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.init(charactersIn: "\"“”")))
            // Anything long or carrying a figure of its own is dropped rather than shown.
            guard !text.isEmpty, text.count <= 140, !text.contains(where: \.isNumber) else { return nil }
            UserDefaults.standard.set([stamp, text], forKey: cacheKey)
            return text
        }
        #endif
        return nil
    }
}

/// The line in a speech bubble, on the character's card.
struct CharacterSpeech: View {
    let advice: TodayAdvice
    let character: NeoCharacter
    @State private var line: String?

    var body: some View {
        Group {
            if let line {
                Text(line).font(NeoStyle.body).foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(NeoStyle.track, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .padding(.top, 8)
                    .transition(.opacity)
            }
        }
        .task(id: "\(character.rawValue)|\(advice.headline)|\(advice.reason)|\(advice.tip)") {
            let next = await CharacterVoice.line(for: advice, as: character)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) { line = next }
        }
    }
}
