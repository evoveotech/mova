import SwiftUI
import StrandDesign

// MARK: - Siri and Shortcuts
//
// The phrases registered in `MOVAShortcuts`, drawn as a chat: what to say, and what happens next.

struct SiriPage: View {
    @AppStorage(NeoCharacter.storageKey) private var characterRaw = NeoCharacter.goose.rawValue
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var shortcutsMissing = false

    /// Siri matches the name under the app's icon, so the phrases print that name.
    private static let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "MOVA"

    var body: some View {
        ScreenScaffold(title: "Siri and Shortcuts") {
            VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                hero
                NeoSectionTitle("Say this")
                SiriExchange(phrase: "\u{201C}Sync my \(Self.appName) strap\u{201D}", reply: "Syncing your strap.",
                             symbol: "icloud", hue: .charge)
                SiriExchange(phrase: "\u{201C}Buzz my \(Self.appName) strap\u{201D}", reply: "MOVA opens and your wrist buzzes.",
                             symbol: "applewatch.radiowaves.left.and.right", hue: .effort)
                SiriExchange(phrase: "\u{201C}Mark a moment in \(Self.appName)\u{201D}", reply: "Moment marked.",
                             symbol: "mappin.and.ellipse", hue: .rest)
                NeoSectionTitle("Build your own")
                recipe
            }
        }
    }

    private var hero: some View {
        let character = NeoCharacter.resolve(characterRaw)
        return VStack(alignment: .leading, spacing: 0) {
            CharacterScene(character: character, pose: .named(.ready, for: character), mood: .ready,
                           height: 172, characterWidth: 184)
            VStack(alignment: .leading, spacing: 2) {
                Text("Just ask").font(NeoStyle.headline).foregroundStyle(StrandPalette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text("Sync your strap, buzz it or mark a moment from Siri, Spotlight, the Shortcuts app, or a Back Tap or automation. No setup needed.")
                    .font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, NeoStyle.blockPadding)
            .padding(.top, 14)
            .padding(.bottom, NeoStyle.blockPadding)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(StrandPalette.surfaceRaised)
        .clipShape(RoundedRectangle(cornerRadius: NeoStyle.heroRadius, style: .continuous))
    }

    private var recipe: some View {
        let steps = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: MovaMetrics.space3))
                                                 : AnyLayout(HStackLayout(alignment: .top, spacing: 0))
        return VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            steps {
                step("iphone", "Double-tap your iPhone")
                arrow
                step("link", "Your Shortcut")
                arrow
                step("applewatch.radiowaves.left.and.right", "Strap buzzes")
            }
            .accessibilityElement(children: .combine)
            Text("Wire these actions into a Back Tap, a Focus automation, or a longer Shortcut. For example, double-tap the back of your iPhone to buzz the strap.")
                .font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                guard let url = URL(string: "shortcuts://") else { return }
                openURL(url) { opened in shortcutsMissing = !opened }
            } label: {
                Text("Open Shortcuts").frame(maxWidth: .infinity)
            }
            .buttonStyle(NeoButtonStyle())
            if shortcutsMissing {
                Text("The Shortcuts app didn't open. It may have been removed from this iPhone. You can get it again from the App Store.")
                    .font(NeoStyle.caption).foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .neoBlock(.warm, radius: NeoStyle.heroRadius)
    }

    private func step(_ symbol: String, _ title: LocalizedStringKey) -> some View {
        VStack(spacing: MovaMetrics.space2) {
            NeoSpot(symbol, hue: .warm, size: 64)
            Text(title).font(NeoStyle.label).foregroundStyle(StrandPalette.textPrimary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
    }

    private var arrow: some View {
        Image(systemName: textSize.isAccessibilitySize ? "chevron.down" : "chevron.right")
            .font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
            .frame(minHeight: textSize.isAccessibilitySize ? 0 : 64)
            .accessibilityHidden(true)
    }
}

private struct SiriExchange: View {
    let phrase: LocalizedStringKey
    let reply: LocalizedStringKey
    let symbol: String
    let hue: NeoHue

    var body: some View {
        VStack(spacing: 6) {
            Text(phrase).font(NeoStyle.number).foregroundStyle(Color.white)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, NeoStyle.blockPadding).padding(.vertical, 14)
                .background(hue.solid, in: bubble(trailing: 8))
                .padding(.leading, MovaMetrics.space10)
                .frame(maxWidth: .infinity, alignment: .trailing)
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(hue.strong)
                    .frame(width: 36, height: 36)
                    .background(NeoStyle.trackOnHue, in: Circle())
                    .accessibilityHidden(true)
                Text(reply).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, 10).padding(.trailing, MovaMetrics.space4).padding(.vertical, 10)
            .background(hue.pale, in: bubble(leading: 8))
            .padding(.trailing, MovaMetrics.space10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    /// Round everywhere but the corner the bubble is spoken from.
    private func bubble(leading: CGFloat = NeoStyle.blockRadius,
                        trailing: CGFloat = NeoStyle.blockRadius) -> UnevenRoundedRectangle {
        let r = NeoStyle.blockRadius
        return UnevenRoundedRectangle(topLeadingRadius: r, bottomLeadingRadius: leading,
                                      bottomTrailingRadius: trailing, topTrailingRadius: r, style: .continuous)
    }
}
