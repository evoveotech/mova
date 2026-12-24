import SwiftUI
import StrandDesign

// MARK: - Add a device (iPhone)
//
// What each step looks like. The steps themselves, the scans and every gate stay in AddDeviceWizard.

/// Title, close button and the four-part progress bar, above one step at a time.
struct DeviceAddPage<Content: View>: View {
    let step: Int
    let onBack: (() -> Void)?
    let onClose: () -> Void
    @ViewBuilder var content: () -> Content

    var body: some View {
        // One container, so what the wizard attaches to this page is attached once.
        VStack(spacing: 0) {
            VStack(spacing: MovaMetrics.space3) {
                HStack(spacing: MovaMetrics.space3) {
                    if let onBack { NeoIconButton(symbol: "chevron.left", label: "Back", action: onBack) }
                    Text("Add a device").font(NeoStyle.sectionTitle).foregroundStyle(StrandPalette.textPrimary)
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    NeoIconButton(symbol: "xmark", label: "Close", action: onClose)
                }
                DeviceAddProgress(step: step)
            }
            .padding([.horizontal, .top], MovaMetrics.space4)
            .padding(.bottom, MovaMetrics.space2)
            .frame(maxWidth: .infinity)
            .background(StrandPalette.surfaceBase)
            ScrollView {
                VStack(alignment: .leading, spacing: MovaMetrics.space3) { content() }
                    .padding(.horizontal, MovaMetrics.space4)
                    .padding(.bottom, MovaMetrics.space6)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(step)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .scrollDismissesKeyboard(.interactively)
            .background(StrandPalette.surfaceBase.ignoresSafeArea())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(StrandPalette.surfaceBase.ignoresSafeArea())
    }
}

private struct DeviceAddProgress: View {
    let step: Int
    private let names = [String(localized: "Choose"), String(localized: "Get ready"),
                         String(localized: "Pick"), String(localized: "Name")]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(names.indices, id: \.self) { index in
                VStack(spacing: 5) {
                    Capsule().fill(index <= step ? NeoHue.charge.strong : NeoHue.charge.mid).frame(height: 12)
                    Text(names[index]).font(NeoStyle.label)
                        .foregroundStyle(index == step ? StrandPalette.textPrimary : StrandPalette.textSecondary)
                        .lineLimit(1).minimumScaleFactor(0.5)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(step + 1) of 4, \(names[step])")
    }
}

/// The step's big number with its title.
struct DeviceAddHeading: View {
    let step: Int
    let title: LocalizedStringKey
    let note: String?

    var body: some View {
        HStack(spacing: MovaMetrics.space3) {
            Text("\(step + 1)").font(NeoStyle.blockNumber).foregroundStyle(NeoHue.charge.strong)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(NeoStyle.sectionTitle).foregroundStyle(StrandPalette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                if let note {
                    Text(note).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, MovaMetrics.space1)
        .padding(.top, MovaMetrics.space3)
    }
}

// MARK: Choose

struct DeviceTypePicker: View {
    let chosen: AddDeviceWizard.DeviceType?
    let onPick: (AddDeviceWizard.DeviceType) -> Void

    var body: some View {
        DataGrid {
            tile(.whoop5mg, "applewatch.side.right", .charge, "WHOOP 5.0 / MG",
                 String(localized: "Newer WHOOP band with live data and history sync"))
            tile(.whoop4, "applewatch.side.right", .oxygen, "WHOOP 4.0",
                 settingsText("MOVA's primary, fully-supported band"))
            tile(.hrStrap, "heart", .heart, String(localized: "Heart-rate strap"),
                 String(localized: "Polar, Wahoo, Coospo, Garmin HRM, Amazfit Helio broadcast"))
            tile(.gymEquipment, "figure.run.treadmill", .effort, String(localized: "Gym equipment"),
                 String(localized: "Treadmill, indoor bike, rower or cross-trainer (Bluetooth FTMS)"))
        }
        // MOVA's add-device list carries no experimental DeviceType today (upstream gates Oura/Amazfit/
        // Mi Band/Garmin rows here; MOVA surfaces unlisted brands inside the strap scan instead).
        SettingsNote(settingsText("WHOOP is MOVA's primary, fully-supported band. Other heart-rate straps stream live heart rate and HRV, but not WHOOP's deeper sleep and recovery data."))
    }

    private func tile(_ type: AddDeviceWizard.DeviceType, _ symbol: String, _ hue: NeoHue, _ title: String,
                      _ note: String) -> some View {
        let on = chosen == type
        return Button { onPick(type) } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .top) {
                    Image(systemName: symbol).font(.system(.title2, weight: .semibold))
                        .foregroundStyle(on ? Color.white : hue.strong)
                        .accessibilityHidden(true)
                    Spacer(minLength: 0)
                    if on { DataTag(String(localized: "Chosen")) }
                }
                .frame(minHeight: 30)
                Spacer(minLength: MovaMetrics.space3)
                Text(title).font(NeoStyle.cardTitle).foregroundStyle(on ? Color.white : StrandPalette.textPrimary)
                Text(note).font(NeoStyle.caption).foregroundStyle(on ? Color.white : StrandPalette.textSecondary)
            }
            .multilineTextAlignment(.leading)
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 160, maxHeight: .infinity, alignment: .topLeading)
            .background(on ? hue.solid : hue.pale,
                        in: RoundedRectangle(cornerRadius: NeoStyle.readingRadius, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: NeoStyle.readingRadius, style: .continuous))
        }
        .buttonStyle(LiquidPressStyle())
        .accessibilityLabel("\(title). \(note)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

}

// MARK: Get ready

struct DevicePrepBlock: View {
    let steps: [String]
    var hue: NeoHue = .charge
    let scan: LocalizedStringKey
    let spoken: String
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space4) {
            DataSteps(steps: steps.map(\.neoNamed), hue: hue)
            Button(action: action) { Label(scan, systemImage: "dot.radiowaves.left.and.right") }
                .buttonStyle(SettingsButtonStyle(tone: .dark))
                .accessibilityLabel(spoken)
        }
        .neoBlock()
    }
}

// MARK: Pick

/// One thing the scan heard. Its strength is all that is known about where it is.
struct DeviceFound: Identifiable {
    let id: String
    let name: String
    let note: String
    let rssi: Int
    let onPick: () -> Void
}

struct DeviceFinder: View {
    let searching: Bool
    let found: [DeviceFound]
    var hint: String?
    var hue: NeoHue = .charge
    let onRescan: () -> Void

    var body: some View {
        let ordered = found.sorted { $0.rssi > $1.rssi }
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            HStack {
                DataTag(searching ? String(localized: "Searching…") : String(localized: "Idle"),
                        fill: searching ? hue.solid : NeoStyle.track,
                        ink: searching ? .white : StrandPalette.textPrimary)
                Spacer()
                Button("Rescan", action: onRescan).buttonStyle(DataShortButton(fill: NeoStyle.track))
            }
            DeviceRadar(found: ordered, hue: hue)
            if ordered.isEmpty {
                SettingsBody(searching ? String(localized: "Nothing found yet.") : String(localized: "Nothing found."))
            } else {
                ForEach(ordered) { DeviceFoundRow(found: $0, hue: hue) }
                SettingsBody(String(localized: "A dot nearer the middle has a stronger signal. Which side it is on means nothing."))
            }
            SettingsBody(String(localized: "Make sure it's awake and not connected elsewhere."))
            if let hint { SettingsBody(hint) }
        }
        .neoBlock()
    }
}

/// Rings around the character, with a dot for each device: closer in for a stronger signal, always at the same
/// angle for the same device. Bluetooth gives no direction.
private struct DeviceRadar: View {
    let found: [DeviceFound]
    let hue: NeoHue
    @AppStorage(NeoCharacter.storageKey) private var characterRaw = NeoCharacter.goose.rawValue

    var body: some View {
        let character = NeoCharacter.resolve(characterRaw)
        ZStack {
            Circle().fill(hue.pale).frame(width: 232, height: 232)
            Circle().fill(hue.mid).frame(width: 166, height: 166)
            Circle().fill(StrandPalette.surfaceRaised).frame(width: 100, height: 100)
            CharacterView(character, pose: .named(.steady, for: character), mood: .steady)
                .frame(width: 88, height: 88)
            ForEach(found) { device in
                let angle = Self.angle(device.id)
                let reach = Self.reach(device.rssi)
                let strongest = device.id == found.first?.id
                Circle().fill(hue.strong)
                    .overlay(Circle().strokeBorder(StrandPalette.surfaceRaised, lineWidth: 2))
                    .frame(width: strongest ? 26 : 18, height: strongest ? 26 : 18)
                    .offset(x: cos(angle) * reach, y: sin(angle) * reach)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
    }

    /// From the edge of the middle ring at -40 dBm to the outside at -100.
    static func reach(_ rssi: Int) -> CGFloat {
        let weak = min(1, max(0, Double(-40 - rssi) / 60))
        return 60 + 46 * weak
    }

    static func angle(_ id: String) -> CGFloat {
        let hash = id.utf8.reduce(UInt32(2_166_136_261)) { ($0 ^ UInt32($1)) &* 16_777_619 }
        return CGFloat(hash % 360) * .pi / 180
    }
}

private struct DeviceFoundRow: View {
    let found: DeviceFound
    let hue: NeoHue

    var body: some View {
        Button(action: found.onPick) {
            HStack(spacing: 14) {
                DeviceSignal(rssi: found.rssi, hue: hue)
                SettingsWords(title: found.name, note: found.note)
                Image(systemName: "chevron.right").font(.system(.footnote, weight: .bold))
                    .foregroundStyle(StrandPalette.textPrimary)
            }
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(SettingsPressStyle())
        .accessibilityLabel("\(found.name), signal \(SignalBars.level(for: found.rssi)) of 4")
    }
}

private struct DeviceSignal: View {
    let rssi: Int
    var hue: NeoHue = .charge

    var body: some View {
        let level = SignalBars.level(for: rssi)
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<4, id: \.self) { index in
                Capsule().fill(index < level ? hue.strong : NeoStyle.track)
                    .frame(width: 6, height: 8 + CGFloat(index) * 6)
            }
        }
        .frame(height: 26, alignment: .bottom)
        .accessibilityHidden(true)
    }
}

// MARK: Name

struct DeviceNameField: View {
    var hint: LocalizedStringKey = "Device name"
    @Binding var name: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Name").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary).accessibilityHidden(true)
            TextField(hint, text: $name).textFieldStyle(.plain)
                .font(NeoStyle.bodyStrong).foregroundStyle(StrandPalette.textPrimary)
                .padding(.horizontal, MovaMetrics.space4)
                .frame(minHeight: 50)
                .background(NeoStyle.track, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .accessibilityLabel("Device name")
        }
    }
}

struct DeviceNameBlock: View {
    let found: String
    let brand: String
    let rssi: Int
    @Binding var name: String
    let onAdd: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space4) {
            HStack(spacing: 14) {
                DeviceSignal(rssi: rssi)
                SettingsWords(title: found, note: brand)
            }
            .accessibilityElement(children: .combine)
            DeviceNameField(name: $name)
            Button("Add", action: onAdd).buttonStyle(SettingsButtonStyle(tone: .dark))
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .neoBlock()
    }
}
