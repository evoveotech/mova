import SwiftUI
import StrandDesign

// MARK: - Rows and switches for the Alarms, Automations and Power saving pages

/// The wide pill switch. VoiceOver, Switch Control and Voice Control see an ordinary system switch.
struct AutomationSwitchStyle: ToggleStyle {
    /// On a solid colour the track turns white instead.
    var onSolid = false
    /// False draws the pill alone. The label is still spoken.
    var showsLabel = true

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: MovaMetrics.space3) {
            if showsLabel {
                configuration.label.frame(maxWidth: .infinity, alignment: .leading)
            }
            Button { configuration.isOn.toggle() } label: {
                Capsule().fill(track(configuration.isOn))
                    .frame(width: 62, height: 36)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle().fill(onSolid && configuration.isOn ? NeoHue.charge.solid : Color.white)
                            .frame(width: 28, height: 28)
                            .padding(4)
                    }
                    .frame(minHeight: NeoStyle.minHitTarget)
                    .contentShape(Rectangle())
                    .animation(.easeOut(duration: 0.16), value: configuration.isOn)
            }
            .buttonStyle(.plain)
        }
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch)
        }
    }

    private func track(_ on: Bool) -> Color {
        guard on else { return NeoHue.plain.mid }
        return onSolid ? Color.white : NeoHue.charge.solid
    }
}

/// A row's name and the line under it.
struct AutomationText: View {
    let title: LocalizedStringKey
    var note: LocalizedStringKey?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
            if let note {
                Text(note).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .multilineTextAlignment(.leading)
    }
}

/// Rows stacked with a hairline gap, sharing one rounded outline.
struct AutomationGroup<Rows: View>: View {
    @ViewBuilder let rows: () -> Rows

    var body: some View {
        VStack(spacing: 3) { rows() }
            .clipShape(RoundedRectangle(cornerRadius: NeoStyle.blockRadius, style: .continuous))
    }
}

/// One row of a group, on its own colour.
struct AutomationRow<Content: View>: View {
    var hue: NeoHue = .plain
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: MovaMetrics.space3) { content() }
            .padding(.horizontal, MovaMetrics.space4)
            .padding(.vertical, MovaMetrics.space3)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .background(hue.pale)
    }
}

/// A row with a switch. It lights up in its colour while it is on.
struct AutomationSwitchRow: View {
    let title: LocalizedStringKey
    let note: LocalizedStringKey
    var hue: NeoHue = .charge
    var symbol: String?
    @Binding var isOn: Bool

    var body: some View {
        AutomationRow(hue: isOn ? hue : .plain) {
            if let symbol { AutomationSpot(symbol: symbol, hue: isOn ? hue : nil) }
            Toggle(isOn: $isOn) { AutomationText(title: title, note: note) }
                .toggleStyle(AutomationSwitchStyle())
        }
    }
}

/// A round icon: solid in its colour, or quiet grey when it has none.
struct AutomationSpot: View {
    let symbol: String
    let hue: NeoHue?

    var body: some View {
        if let hue { NeoSpot(symbol, hue: hue, size: 44) } else {
            Image(systemName: symbol).font(.system(size: 18, weight: .semibold))
                .foregroundStyle(StrandPalette.textPrimary)
                .frame(width: 44, height: 44)
                .background(NeoStyle.track, in: Circle())
                .accessibilityHidden(true)
        }
    }
}

/// Something the wearer needs to know now, on the warm colour.
struct AutomationWarning: View {
    let symbol: String
    let title: LocalizedStringKey
    let message: LocalizedStringKey

    var body: some View {
        HStack(alignment: .top, spacing: MovaMetrics.space3) {
            NeoSpot(symbol, hue: .warm, size: 44)
            AutomationText(title: title, note: message)
        }
        .neoBlock(.warm, padding: MovaMetrics.space4)
        .accessibilityElement(children: .combine)
    }
}

/// Clock times as this page writes them: one formatter, the reader's own 12 or 24 hour setting.
enum AutomationClock {
    /// Built on a fixed winter day, so a clock change today cannot shift the label.
    static func text(_ minutes: Int) -> String {
        let day = DateComponents(year: 2001, month: 1, day: 15, hour: minutes / 60, minute: minutes % 60)
        return AppClock.hourMinute(Calendar.current.date(from: day) ?? Date())
    }

    /// "7:00" and "am" apart, so the time can be large and the half of the day still shown.
    static func parts(_ minutes: Int) -> (time: String, half: String?) {
        let whole = text(minutes)
        let formatter = AppClock.hourMinuteFormatter()
        for symbol in [formatter.amSymbol, formatter.pmSymbol].compactMap({ $0 }) where !symbol.isEmpty {
            guard let range = whole.range(of: symbol) else { continue }
            var time = whole
            time.removeSubrange(range)
            return (time.trimmingCharacters(in: .whitespaces), symbol)
        }
        return (whole, nil)
    }
}
