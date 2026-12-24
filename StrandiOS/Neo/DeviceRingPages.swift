import SwiftUI
import StrandDesign

// MARK: - Taking over an Oura ring (iPhone)
//
// The warnings keep the app's full wording. Nothing here talks to the ring: each button only calls back.

/// What is gained and lost, then the box that must be ticked before anything else can happen.
struct DeviceRingGate: View {
    @Binding var agreed: Bool
    let onContinue: () -> Void
    let onImport: () -> Void
    let onKey: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space4) {
            VStack(alignment: .leading, spacing: MovaMetrics.space1) {
                Text("Beta. Read this first.").font(NeoStyle.cardTitle).accessibilityAddTraits(.isHeader)
                Text(settingsText("Local Oura support is new and we cannot test every ring here. It may not connect on your ring, and it can change between updates. MOVA never makes up a number. If something does not work, it will tell you plainly."))
                    .font(NeoStyle.body)
            }
            list("What you get", "checkmark", .rest, [
                settingsText("Your ring talks to MOVA only, fully offline, no Oura account."),
                String(localized: "Live heart rate, and HRV when the ring can measure it."),
                String(localized: "Overnight sleep staging, resting heart rate, skin-temperature trend, motion and battery, read straight off the ring."),
                settingsText("MOVA's own Charge, Effort and Rest, computed on your device from published methods.")
            ])
            list("What you lose", "xmark", .heart, [
                String(localized: "The Oura app and your Oura account stop working with this ring. This is the point. You are replacing Oura."),
                settingsText("Oura's own Readiness and Sleep scores. MOVA does not copy them. It computes its own."),
                String(localized: "Anything that needs Oura's cloud (web dashboard, Oura's coaching, shared circles)."),
                String(localized: "Likely your Oura warranty and support, because the ring is no longer paired to Oura. Treat this as permanent.")
            ])
            Button { agreed.toggle() } label: {
                HStack(alignment: .top, spacing: MovaMetrics.space3) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(agreed ? NeoHue.heart.solid : NeoStyle.track)
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(NeoHue.heart.strong, lineWidth: 2))
                        .overlay {
                            if agreed {
                                Image(systemName: "checkmark").font(.system(.footnote, weight: .bold))
                                    .foregroundStyle(Color.white)
                            }
                        }
                        .frame(width: 30, height: 30)
                    Text(settingsText("I understand this disconnects the ring from Oura and that MOVA cannot undo it for me. To go back to Oura I would factory-reset the ring again and set it up in the Oura app."))
                        .font(NeoStyle.body).foregroundStyle(StrandPalette.textPrimary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .neoBlock(radius: NeoStyle.factRadius, padding: 14)
            }
            .buttonStyle(SettingsPressStyle())
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(agreed ? .isSelected : [])
            Button("Continue", action: onContinue).buttonStyle(SettingsButtonStyle(tone: .dark))
                .disabled(!agreed)
                .accessibilityHint("Continue to get your ring ready")
        }
        .foregroundStyle(StrandPalette.textPrimary)
        .neoBlock(.rest)
        Button("Keep the Oura app instead (import a file)", action: onImport)
            .buttonStyle(SettingsButtonStyle(tone: .white))
        Button("Advanced: I already have my ring's key", action: onKey)
            .buttonStyle(SettingsButtonStyle(tone: .grey))
    }

    private func list(_ title: LocalizedStringKey, _ symbol: String, _ hue: NeoHue, _ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space2) {
            Text(title).font(NeoStyle.name).accessibilityAddTraits(.isHeader)
            ForEach(lines, id: \.self) { line in
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Image(systemName: symbol).font(.system(.footnote, weight: .bold)).foregroundStyle(hue.strong)
                        .frame(width: 18)
                        .accessibilityHidden(true)
                    Text(line).font(NeoStyle.body).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// For someone who already holds the ring's key. No reset and no takeover.
struct DeviceRingKey: View {
    @Binding var key: String
    let valid: Bool
    let onScan: () -> Void
    let onStandard: () -> Void

    var body: some View {
        SettingsWarning(title: String(localized: "Only if you already have the key"),
                        text: settingsText("If you extracted your ring's 16-byte key from a previous Oura setup, MOVA can talk to the ring with that key without resetting it, so the Oura app keeps working too. MOVA does not extract keys for you and cannot help you find one. If you do not know what this means, go back and use the standard setup or file import."),
                        symbol: "key.horizontal")
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            Text("Ring key (32 hex characters)").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                .accessibilityHidden(true)
            TextField("0123456789abcdef0123456789abcdef", text: $key).textFieldStyle(.plain)
                .font(StrandFont.mono).foregroundStyle(StrandPalette.textPrimary)
                .autocorrectionDisabled(true).textInputAutocapitalization(.never)
                .padding(.horizontal, MovaMetrics.space4)
                .frame(minHeight: 50)
                .background(NeoStyle.track, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .accessibilityLabel("Ring key, 32 hexadecimal characters")
            if !key.isEmpty && !valid {
                Text("That is not a 32-character hex key.").font(NeoStyle.noteStrong)
                    .foregroundStyle(NeoHue.heart.strong)
            }
            SettingsBody(settingsText("MOVA stores this key only on this device, in the same place it stores your paired bands."))
            Button(action: onScan) { Label("Scan for your ring", systemImage: "dot.radiowaves.left.and.right") }
                .buttonStyle(SettingsButtonStyle(tone: .dark))
                .disabled(!valid)
                .accessibilityLabel("Scan for your Oura ring")
        }
        .neoBlock()
        Button("Back to standard setup", action: onStandard).buttonStyle(SettingsButtonStyle(tone: .grey))
    }
}

/// What this ring can give, its name, then the last button before the final question.
struct DeviceRingConfirm: View {
    let ring: String
    let reads: [(mark: String, label: String)]
    @Binding var name: String
    let ownKey: Bool
    let onConnect: () -> Void
    let onTakeOver: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            DataHead(symbol: "circle.circle", hue: .rest, title: ring) {
                DataTag(String(localized: "Beta"), fill: NeoHue.warm.mid)
            }
            CustomiseFlow(spacing: 6) {
                ForEach(reads.filter { $0.mark != "-" }, id: \.label) { read in
                    DataTag(read.mark == "*" ? read.label + "*" : read.label, fill: StrandPalette.surfaceRaised)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Not from the ring").font(NeoStyle.name)
                Text(reads.filter { $0.mark == "-" }.map(\.label).joined(separator: ", ")).font(NeoStyle.body)
            }
            .foregroundStyle(StrandPalette.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            SettingsBody(String(localized: "Beta. * is an on-device estimate. Skin temp is a trend versus your own baseline, steps are a raw motion count, and HRV needs you to be still. No Oura Readiness or SpO2 percentage comes off the ring (import an Oura file for those)."))
        }
        .neoBlock(.rest)
        VStack(alignment: .leading, spacing: MovaMetrics.space4) {
            DeviceNameField(hint: "Oura ring", name: $name)
            if ownKey {
                Button("Connect to this ring", action: onConnect).buttonStyle(SettingsButtonStyle(tone: .dark))
                SettingsBody(settingsText("Both MOVA and the Oura app can use a ring you own by key, but only one can hold the Bluetooth link at a time."))
            } else {
                Button("Take over this ring", action: onTakeOver)
                    .buttonStyle(DataShortButton(fill: NeoHue.heart.solid, ink: .white, wide: true))
            }
        }
        .neoBlock()
    }
}

struct DeviceRingWorking: View {
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            ProgressView().tint(NeoHue.rest.strong).frame(width: 30, height: 30)
            SettingsBody(settingsText("Installing MOVA's key and confirming the ring answers only to MOVA. Keep the ring close and do not open the Oura app."))
        }
        .neoBlock(.rest)
        .accessibilityElement(children: .combine)
    }
}

struct DeviceRingFailed: View {
    let reason: String?
    let onRetry: () -> Void
    let onImport: () -> Void

    var body: some View {
        SettingsWarning(title: String(localized: "We could not take over this ring."),
                        text: reason?.neoNamed ?? settingsText("The most common cause is the ring was not fully reset in the Oura app, or the Oura app is still running. Reset the ring again, force-quit Oura, then try once more. If it keeps failing, your ring may be a generation MOVA cannot adopt yet. The ring is not bricked: re-pair it in the Oura app to recover it. You can still use file import."),
                        symbol: "exclamationmark.triangle")
        SettingsButtons {
            Button("Try again", action: onRetry).buttonStyle(SettingsButtonStyle(tone: .dark))
            Button("Use file import", action: onImport).buttonStyle(SettingsButtonStyle(tone: .white))
        }
    }
}

/// The scan reached a ring that will not answer, usually because Oura still owns it.
struct DeviceRingRefused: View {
    let reason: String
    let searching: Bool
    let onRescan: () -> Void
    let onImport: () -> Void

    var body: some View {
        SettingsWarning(title: String(localized: "This ring is not ready"), text: reason.neoNamed,
                        symbol: "exclamationmark.triangle")
        SettingsButtons {
            Button(searching ? "Searching…" : "Rescan", action: onRescan)
                .buttonStyle(SettingsButtonStyle(tone: .dark))
            Button("Use file import", action: onImport).buttonStyle(SettingsButtonStyle(tone: .white))
                .accessibilityLabel("Use file import for Oura")
        }
    }
}
