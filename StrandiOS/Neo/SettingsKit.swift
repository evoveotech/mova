import SwiftUI
import UIKit
import StrandDesign

// MARK: - MOVA settings: the shared rows
//
// Every settings page is built from these: a page with its own round Back button, blocks of joined rows,
// switches that light their row up, a value that opens a menu, and minus and plus buttons.

/// Everywhere a settings page can lead.
enum SettingsGroup: Hashable {
    case you, strap, look, units, lockScreen, extras, scores, backup
    case storage, backupSync, appleWatch
}

/// Catalogue copy under the app's present name. The catalogue still says MOVA in every language, so swapping
/// the name here keeps all of its translations.
func settingsText(_ text: String.LocalizationValue) -> String { String(localized: text).neoNamed }

extension String {
    /// The app's present name, and a sentence break where the older copy has a dash.
    var neoNamed: String {
        let named = replacingOccurrences(of: "MOVA", with: "MOVA")
        let halves = named.components(separatedBy: " — ")
        guard halves.count == 2 else { return named }
        return halves[0] + ". " + halves[1].prefix(1).uppercased() + halves[1].dropFirst()
    }
}

// MARK: Page

struct SettingsPage<Content: View>: View {
    let title: String
    let content: Content
    @Environment(\.dismiss) private var dismiss

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        ScreenScaffold(title: nil, topBackground: liquidScaffoldSky()) {
            VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                HStack(spacing: MovaMetrics.space3) {
                    // Pops a pushed page, and closes the sheet when Settings was opened as one.
                    NeoIconButton(symbol: "chevron.left", label: "Back") { dismiss() }
                    Text(title).font(NeoStyle.headline).foregroundStyle(StrandPalette.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                }
                content
            }
        }
        .background(SettingsSwipeBack())
        .toolbar(.hidden, for: .navigationBar)
    }
}

/// UIKit switches off the swipe from the left edge when the navigation bar is hidden. This switches it back on
/// for as long as the page is showing, and hands the gesture back afterwards.
private struct SettingsSwipeBack: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Host { Host() }
    func updateUIViewController(_ host: Host, context: Context) {}

    final class Host: UIViewController, UIGestureRecognizerDelegate {
        private weak var previous: UIGestureRecognizerDelegate?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard let pop = navigationController?.interactivePopGestureRecognizer, pop.delegate !== self else { return }
            previous = pop.delegate
            pop.delegate = self
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            guard let pop = navigationController?.interactivePopGestureRecognizer, pop.delegate === self else { return }
            pop.delegate = previous
        }

        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            (navigationController?.viewControllers.count ?? 0) > 1
        }
    }
}

// MARK: Rows

/// Rows joined into one rounded block, a sliver of canvas between them.
struct SettingsRows<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        VStack(spacing: 3) { content }
            .clipShape(RoundedRectangle(cornerRadius: NeoStyle.blockRadius, style: .continuous))
    }
}

extension View {
    /// One row's padding and colour, for a custom row inside `SettingsRows`.
    func settingsRow(_ hue: NeoHue = .plain) -> some View {
        self.padding(.horizontal, MovaMetrics.space4)
            .padding(.vertical, MovaMetrics.space3)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .background(hue.pale)
            .contentShape(Rectangle())
    }

    /// Reads a value with its minus and plus as one adjustable control.
    func settingsAdjustable(_ label: String, value: String, up: @escaping () -> Void,
                            down: @escaping () -> Void) -> some View {
        self.accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityValue(value)
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: up()
                case .decrement: down()
                @unknown default: break
                }
            }
    }
}

/// A row's title with its quiet explanation.
struct SettingsWords: View {
    let title: String
    var note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
            if let note {
                Text(note).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
            }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A row that leads somewhere. The label only: wrap it in a link or a button.
struct SettingsGoRow: View {
    let title: String
    var note: String?
    var symbol: String?
    /// nil draws the quiet grey spot.
    var hue: NeoHue?
    var trailing = "chevron.right"

    var body: some View {
        HStack(spacing: MovaMetrics.space3) {
            if let symbol {
                if let hue { NeoSpot(symbol, hue: hue, size: 44) } else { SettingsQuietSpot(symbol: symbol) }
            }
            SettingsWords(title: title, note: note)
            Image(systemName: trailing).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                .accessibilityHidden(true)
        }
        .settingsRow()
        .accessibilityElement(children: .combine)
    }
}

private struct SettingsQuietSpot: View {
    let symbol: String
    var body: some View {
        Image(systemName: symbol).font(.system(size: 18, weight: .semibold))
            .foregroundStyle(StrandPalette.textPrimary)
            .frame(width: 44, height: 44)
            .background(NeoStyle.track, in: Circle())
            .accessibilityHidden(true)
    }
}

/// A switch whose whole row takes on a colour while it is on.
struct SettingsSwitch: View {
    let title: String
    var note: String?
    @Binding var isOn: Bool
    var hue: NeoHue = .charge
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Toggle(isOn: $isOn) {
            SettingsWords(title: title, note: note).opacity(isEnabled ? 1 : 0.5)
        }
        .toggleStyle(.switch)
        .tint(NeoHue.charge.strong)
        .settingsRow(isOn && isEnabled ? hue : .plain)
    }
}

/// A setting whose value opens a menu of choices.
struct SettingsPick<Value: Hashable>: View {
    let title: String
    var note: String?
    let options: [(Value, String)]
    @Binding var selection: Value
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let chosen = options.first { $0.0 == selection }?.1 ?? "–"
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: MovaMetrics.space2))
            : AnyLayout(HStackLayout(spacing: MovaMetrics.space3))
        layout {
            SettingsWords(title: title, note: note)
            Menu {
                Picker(title, selection: $selection) {
                    ForEach(options, id: \.0) { Text($0.1).tag($0.0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                HStack(spacing: 6) {
                    Text(chosen).font(NeoStyle.name).lineLimit(1)
                    Image(systemName: "chevron.down").font(NeoStyle.noteStrong)
                }
                .foregroundStyle(StrandPalette.textPrimary)
                .padding(.leading, MovaMetrics.space4)
                .padding(.trailing, MovaMetrics.space3)
                .frame(minHeight: NeoStyle.minHitTarget)
                .background(NeoStyle.track, in: Capsule())
                .contentShape(Capsule())
            }
            .layoutPriority(1)
            .accessibilityLabel(title)
            .accessibilityValue(chosen)
        }
        .settingsRow()
    }
}

/// A few short choices side by side, the chosen one filled.
struct SettingsPills<Value: Hashable>: View {
    let label: String
    let options: [(Value, String)]
    @Binding var selection: Value
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 2))
        layout {
            ForEach(options, id: \.0) { value, name in
                let on = value == selection
                Button { selection = value } label: {
                    Text(name).font(NeoStyle.button).lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(on ? StrandPalette.surfaceRaised : StrandPalette.textSecondary)
                        .padding(.horizontal, MovaMetrics.space2)
                        .frame(maxWidth: .infinity, minHeight: NeoStyle.minHitTarget)
                        .background(on ? StrandPalette.textPrimary : Color.clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(MovaMetrics.space1)
        .background(StrandPalette.surfaceRaised, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

// MARK: Buttons

struct SettingsButtonStyle: ButtonStyle {
    enum Tone { case dark, white, grey }
    var tone: Tone = .dark
    var wide = true
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(NeoStyle.button)
            .multilineTextAlignment(.center)
            .foregroundStyle(tone == .dark ? StrandPalette.surfaceRaised : StrandPalette.textPrimary)
            .padding(.horizontal, MovaMetrics.space4)
            .padding(.vertical, MovaMetrics.space1)
            .frame(maxWidth: wide ? .infinity : nil, minHeight: 48)
            .background(fill, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .opacity(!isEnabled ? 0.45 : configuration.isPressed ? 0.75 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var fill: Color {
        switch tone {
        case .dark:  return StrandPalette.textPrimary
        case .white: return StrandPalette.surfaceRaised
        case .grey:  return NeoStyle.track
        }
    }
}

/// A press that dims without moving, so a row inside a joined block does not pull away from its neighbours.
struct SettingsPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// Buttons side by side, stacked when the text is large.
struct SettingsButtons<Content: View>: View {
    let content: Content
    @Environment(\.dynamicTypeSize) private var textSize
    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        layout { content }
    }
}

// MARK: Minus and plus

/// One end of a stepper. Holding it repeats, as the system stepper does.
struct SettingsStepButton: View {
    let symbol: String
    var fill: Color = NeoStyle.track
    var wide = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 17, weight: .semibold))
                .foregroundStyle(StrandPalette.textPrimary)
                .frame(minWidth: NeoStyle.minHitTarget, maxWidth: wide ? .infinity : NeoStyle.minHitTarget,
                       minHeight: NeoStyle.minHitTarget)
                .background(fill, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(SettingsPressStyle())
        .buttonRepeatBehavior(.enabled)
    }
}

/// A measurement on its own white tile, minus and plus underneath.
struct SettingsStepTile: View {
    let title: String
    let value: String
    var unit: String?
    let spoken: String
    let down: () -> Void
    let up: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
            NeoNumber(value, unit: unit, font: NeoStyle.blockNumber)
            HStack(spacing: MovaMetrics.space2) {
                SettingsStepButton(symbol: "minus", wide: true, action: down)
                SettingsStepButton(symbol: "plus", wide: true, action: up)
            }
            .padding(.top, 10)
        }
        .neoBlock(radius: NeoStyle.readingRadius, padding: 14)
        .settingsAdjustable(title, value: spoken, up: up, down: down)
    }
}

/// A number with minus and plus beside it.
struct SettingsStepLine: View {
    let title: String
    let value: String
    var unit: String?
    var font: Font = NeoStyle.blockNumber
    var fill: Color = StrandPalette.surfaceRaised
    let spoken: String
    let down: () -> Void
    let up: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                NeoNumber(value, unit: unit, font: font)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            SettingsStepButton(symbol: "minus", fill: fill, action: down)
            SettingsStepButton(symbol: "plus", fill: fill, action: up)
        }
        .settingsAdjustable(title, value: spoken, up: up, down: down)
    }
}

// MARK: Words

/// A quiet line under a block.
struct SettingsNote: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 6)
    }
}

/// Something to know before going on, on its own colour.
struct SettingsWarning: View {
    let title: String
    let text: String
    let symbol: String
    var hue: NeoHue = .warm

    var body: some View {
        HStack(alignment: .top, spacing: MovaMetrics.space3) {
            NeoSpot(symbol, hue: hue, size: 44)
            SettingsWords(title: title, note: text)
        }
        .neoBlock(hue, padding: MovaMetrics.space4)
        .accessibilityElement(children: .combine)
    }
}

/// Text inside a coloured block.
struct SettingsBody: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The alert every data action ends on, and the question an over-sized backup asks first.
struct SettingsDataAlerts: ViewModifier {
    @ObservedObject var data: SettingsDataActions

    func body(content: Content) -> some View {
        content
            .alert(data.alertTitle, isPresented: $data.showAlert) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(data.alertMessage.neoNamed)
            }
            .alert("Backup problem", isPresented: $data.showOversizeConfirm) {
                Button("Restore") { data.runImport(allowOversize: true) }
                Button("Cancel", role: .cancel) { }
            } message: {
                Text(data.oversizeMessage.neoNamed)
            }
    }
}
