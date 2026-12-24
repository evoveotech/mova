import SwiftUI
import StrandDesign

/// Choose who lives on your Today screen. The big scene previews the character on a good day, a low day
/// and asleep; nothing is saved until the button at the bottom is pressed.
struct CharacterPicker: View {
    @AppStorage(NeoCharacter.storageKey) private var saved = NeoCharacter.goose.rawValue
    @Environment(\.dismiss) private var dismiss
    @State private var choice: NeoCharacter
    @State private var mood = CharacterMood.ready

    init(current: NeoCharacter) { _choice = State(initialValue: current) }

    private let columns = Array(repeating: GridItem(.flexible(), spacing: MovaMetrics.space2), count: 3)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                VStack(alignment: .leading, spacing: MovaMetrics.space1) {
                    Text("Choose your character").font(NeoStyle.screenTitle)
                        .foregroundStyle(StrandPalette.textPrimary).accessibilityAddTraits(.isHeader)
                    Text("They change with your scores. Swap any time.").font(NeoStyle.body)
                        .foregroundStyle(StrandPalette.textSecondary)
                }
                CharacterScene(character: choice, pose: .named(mood, for: choice), mood: mood,
                               height: 262, characterWidth: 270)
                    .clipShape(RoundedRectangle(cornerRadius: NeoStyle.heroRadius, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(choice.displayName).font(NeoStyle.cardTitle).foregroundStyle(StrandPalette.textPrimary)
                    Text(choice.personality.trait).font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
                    Text("Tap to say hi. Hold and stroke to pet.").font(NeoStyle.label)
                        .foregroundStyle(StrandPalette.textSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                HStack(spacing: MovaMetrics.space2) {
                    moodButton(.ready, "Good day")
                    moodButton(.low, "Low day")
                    moodButton(.asleep, "Asleep")
                }
                LazyVGrid(columns: columns, spacing: MovaMetrics.space2) {
                    ForEach(NeoCharacter.allCases) { tile($0) }
                }
            }
            .padding(.horizontal, MovaMetrics.screenHPadding)
            .padding(.vertical, MovaMetrics.space6)
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
        }
        .background(StrandPalette.surfaceBase.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            Button {
                saved = choice.rawValue
                dismiss()
            } label: {
                Text("Use the \(choice.displayName.lowercased())").frame(maxWidth: .infinity)
            }
            .buttonStyle(NeoButtonStyle())
            .padding(.horizontal, MovaMetrics.screenHPadding)
            .padding(.vertical, MovaMetrics.space2)
            .background(StrandPalette.surfaceBase)
        }
        .sensoryFeedback(.selection, trigger: choice)
    }

    private func moodButton(_ value: CharacterMood, _ title: LocalizedStringKey) -> some View {
        Button { mood = value } label: {
            Text(title).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity)
        }
        .buttonStyle(NeoButtonStyle(filled: mood == value))
        .accessibilityAddTraits(mood == value ? .isSelected : [])
    }

    private func tile(_ character: NeoCharacter) -> some View {
        Button { choice = character } label: {
            VStack(spacing: MovaMetrics.space1) {
                CharacterView(character, mood: .steady, lively: false).padding(.horizontal, MovaMetrics.space2)
                Text(character.displayName).font(NeoStyle.label).foregroundStyle(StrandPalette.textPrimary)
            }
            .padding(.vertical, MovaMetrics.space2)
            .frame(maxWidth: .infinity)
            .background(NeoStyle.pickerTile, in: RoundedRectangle(cornerRadius: NeoStyle.tileRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: NeoStyle.tileRadius, style: .continuous)
                .strokeBorder(StrandPalette.textPrimary, lineWidth: choice == character ? 3 : 0))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(character.displayName)
        .accessibilityAddTraits(choice == character ? [.isButton, .isSelected] : .isButton)
    }
}
