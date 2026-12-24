import SwiftUI
import StrandDesign

// MARK: - Apple Watch pages (iPhone)

/// A title with plain paragraphs under it.
private struct DataStory: View {
    let symbol: String
    let hue: NeoHue
    let title: String
    let paragraphs: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            DataHead(symbol: symbol, hue: hue, title: title)
            ForEach(paragraphs, id: \.self) { words in
                Text(words).font(NeoStyle.body).foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .neoBlock(hue)
    }
}

private struct DataWatchPoint: View {
    let symbol: String
    let title: String
    let note: String
    let hue: NeoHue

    var body: some View {
        HStack(alignment: .top, spacing: MovaMetrics.space3) {
            Image(systemName: symbol).font(.system(.body, weight: .semibold)).foregroundStyle(hue.strong)
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)
            SettingsWords(title: title, note: note)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: About

struct DataWatchAbout: View {
    let metrics: [WatchMetric]
    let onStartSetup: (() -> Void)?

    var body: some View {
        DataPage(title: "About Apple Watch data",
                 note: "What your watch is great at, where it's lighter than a chest strap, and how sure MOVA is.") {
            DataStory(symbol: "applewatch", hue: .charge, title: String(localized: "Your Apple Watch as a device"),
                      paragraphs: [
                settingsText("MOVA can run off only an Apple Watch, no chest strap needed. The watch is the sensor; MOVA does the thinking on your phone, computing Charge, Rest, Effort and your Fitness Age from your Health data, all on-device."),
                settingsText("The honest catch: a watch isn't a chest strap. It's brilliant at sleep, steps, workouts and fitness, and lighter on the dense heart-rate-variability a strap measures all night. So recovery takes about a week to calibrate, and a couple of metrics depend on your watch model. MOVA is upfront about all of it. Every watch-derived number carries a confidence, and where the watch can't be honest, MOVA shows nothing instead of a made-up figure.")
            ])
            NeoSectionTitle("What the watch can do")
            VStack(alignment: .leading, spacing: MovaMetrics.space4) {
                ForEach(metrics) { row($0) }
            }
            .neoBlock()
            DataStory(symbol: "waveform.path.ecg", hue: .rest,
                      title: String(localized: "Why recovery calibrates over about a week"), paragraphs: [
                settingsText("Recovery, MOVA's Charge score, is led by your heart-rate variability measured against your own personal baseline. A chest strap streams beat-to-beat data densely all night, so it can learn that baseline fast. An Apple Watch instead samples HRV, a handful of readings through the day plus overnight, so the signal is real but sparser."),
                settingsText("That's why a watch-only Charge starts out \u{201C}Calibrating\u{201D}. MOVA needs about seven nights of your HRV to learn what normal looks like for you. Until it has them it withholds the score rather than guess. Once the baseline is set, your Charge appears with its confidence, on the same 0-100 scale as a strap's.")
            ])
            DataStory(symbol: "drop.degreesign", hue: .oxygen,
                      title: String(localized: "A note on blood oxygen and your model"), paragraphs: [
                String(localized: "A couple of metrics depend on which Apple Watch you wear. Wrist temperature, which feeds skin temp, arrived with Series 8, so older watches don't report it. Blood oxygen is the bigger one: Apple removed the SpO₂ sensor from the newest US units over a patent dispute, so those simply don't measure it."),
                settingsText("Where a sensor isn't on your watch, MOVA reads \u{201C}not available\u{201D} for that metric, never a zero, never an invented number. Everything else keeps working.")
            ])
            if let onStartSetup {
                VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                    SettingsWords(title: String(localized: "Ready to connect your watch?"),
                                  note: settingsText("MOVA reads your Apple Watch data through Apple Health, on your phone, nothing leaves the device. You choose exactly what to share."))
                    Button("Set up Apple Watch", action: onStartSetup)
                        .buttonStyle(SettingsButtonStyle(tone: .dark))
                        .accessibilityHint("Opens the Apple Watch setup and Health permission")
                }
                .neoBlock()
            }
            SettingsNote(settingsText("These are independent estimates computed on your device from your Apple Health data, not medical advice. Confidence labels are honest about how much MOVA knows so far."))
        }
    }

    private func row(_ item: WatchMetric) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: item.icon).font(.system(.body, weight: .semibold))
                    .foregroundStyle(StrandPalette.textPrimary).frame(width: 28)
                    .accessibilityHidden(true)
                Text(item.metric).font(NeoStyle.cardTitle).foregroundStyle(StrandPalette.textPrimary)
                Spacer(minLength: MovaMetrics.space2)
                tag(item.confidence)
            }
            SettingsBody(item.detail.neoNamed)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.metric). \(item.confidence.pillLabel). \(item.detail.neoNamed)")
    }

    private func tag(_ confidence: WatchMetric.Confidence) -> DataTag {
        switch confidence {
        case .great:       return DataTag(confidence.pillLabel, fill: NeoHue.charge.solid, ink: .white)
        case .good:        return DataTag(confidence.pillLabel, fill: NeoHue.charge.pale)
        case .calibrating: return DataTag(confidence.pillLabel, fill: NeoHue.warm.mid)
        case .unavailable: return DataTag(confidence.pillLabel, fill: NeoStyle.track)
        }
    }
}

// MARK: Setup

struct DataWatchSetup: View {
    /// False on the first page, what to expect. True on the Health permission page.
    let asksHealth: Bool
    let auth: HealthKitBridge.AuthState
    let syncing: Bool
    let problem: String?
    let onAllow: () -> Void
    let onStep: (Bool) -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: MovaMetrics.space3) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Use MOVA with your watch").font(NeoStyle.sectionTitle)
                        .foregroundStyle(StrandPalette.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    Text(asksHealth ? "Connect Apple Health" : "What to expect").font(NeoStyle.caption)
                        .foregroundStyle(StrandPalette.textSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                NeoIconButton(symbol: "xmark", label: "Close", action: onClose)
            }
            .padding(MovaMetrics.space4)
            ScrollView {
                VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                    if asksHealth { permission } else { intro }
                }
                .padding(.horizontal, MovaMetrics.space4)
                .padding(.bottom, MovaMetrics.space4)
            }
            .id(asksHealth)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            footer.padding(MovaMetrics.space4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(StrandPalette.surfaceBase.ignoresSafeArea())
    }

    @ViewBuilder private var footer: some View {
        if asksHealth {
            SettingsButtons {
                Button("Back") { onStep(false) }.buttonStyle(SettingsButtonStyle(tone: .grey))
                if auth == .authorized {
                    Button("Done", action: onClose).buttonStyle(SettingsButtonStyle(tone: .dark))
                } else {
                    Button("Not now", action: onClose).buttonStyle(SettingsButtonStyle(tone: .white))
                }
            }
        } else {
            Button("Continue") { onStep(true) }.buttonStyle(SettingsButtonStyle(tone: .dark))
                .accessibilityHint("Goes to the Apple Health permission step")
        }
    }

    @ViewBuilder private var intro: some View {
        DataStory(symbol: "applewatch", hue: .charge, title: settingsText("Your watch, MOVA's brain"), paragraphs: [
            settingsText("No chest strap? No problem. MOVA can run off only your Apple Watch. It reads your watch's data through Apple Health and works out your Charge, Rest, Effort and Fitness Age right here on your phone. Everything stays on the device.")
        ])
        NeoSectionTitle("What it's great at")
        VStack(alignment: .leading, spacing: MovaMetrics.space4) {
            DataWatchPoint(symbol: "bed.double.fill", title: String(localized: "Sleep & Rest"),
                           note: String(localized: "Apple's sleep stages are strong, and they drive your Rest score directly."), hue: .rest)
            DataWatchPoint(symbol: "figure.walk", title: String(localized: "Steps & workouts"),
                           note: String(localized: "Steps, active energy and logged workouts feed your Effort. Dense and reliable."), hue: .effort)
            DataWatchPoint(symbol: "bolt.heart.fill", title: String(localized: "Fitness Age"),
                           note: String(localized: "Built from the watch's cardio-fitness VO₂ max, the same number the Fitness app shows."), hue: .heart)
        }
        .neoBlock()
        NeoSectionTitle("Where it's lighter than a strap")
        VStack(alignment: .leading, spacing: MovaMetrics.space4) {
            DataWatchPoint(symbol: "heart.fill", title: String(localized: "Recovery takes about a week"),
                           note: settingsText("A watch samples your heart-rate variability rather than streaming it all night, so your Charge score needs roughly seven nights to calibrate. Until then MOVA shows \u{201C}needs more data\u{201D}, never a guessed number."), hue: .warm)
            DataWatchPoint(symbol: "drop.degreesign", title: String(localized: "A couple of metrics depend on your model"),
                           note: settingsText("Wrist temperature needs Series 8 or later, and the newest US units dropped the blood-oxygen sensor. Where a sensor isn't there, MOVA reads \u{201C}not available\u{201D} instead of zero."), hue: .warm)
        }
        .neoBlock(.warm)
        SettingsNote(settingsText("Want the full breakdown of every metric and how sure MOVA is about each one? The \u{201C}About Apple Watch data\u{201D} page in Settings has the honest table."))
    }

    private var permission: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            DataHead(symbol: "heart", hue: .heart, title: String(localized: "Connect Apple Health")) {
                if auth == .authorized {
                    DataTag(syncing ? String(localized: "Syncing") : String(localized: "Connected"),
                            fill: NeoHue.charge.solid, ink: .white)
                }
            }
            switch auth {
            case .unavailable:
                words(String(localized: "Apple Health isn't available on this device, so there's nothing to connect here."))
            case .entitlementMissing:
                words(String(localized: "This install can't connect to Apple Health directly. It was signed with a profile that doesn't include Apple's Health permission, so there's nothing to grant here."))
                SettingsBody(String(localized: "You can still bring your data in by importing a Health export from Data Sources. A build from the App Store, or one signed with a paid Apple Developer account, connects directly."))
            case .unknown, .denied:
                words(settingsText("MOVA reads your heart rate, HRV, resting heart rate, sleep, steps, energy and VO₂ max from Apple Health to compute your scores. It all stays on this iPhone, and you pick exactly what to share on the next screen."))
                Button("Allow Apple Health access", action: onAllow).buttonStyle(SettingsButtonStyle(tone: .dark))
                    .accessibilityHint("Shows the Apple Health permission sheet")
                if auth == .denied {
                    SettingsBody(settingsText("If you don't see the prompt, turn MOVA on under Settings › Health › Data Access & Devices."))
                }
            case .authorized:
                words(settingsText("You're connected. MOVA is reading your Apple Watch data now. Your Charge score will spend its first week or so calibrating, then settle in."))
                SettingsBody(String(localized: "You can change what you share any time in Settings › Health › Data Access & Devices."))
            }
            if let problem {
                Text(problem).font(NeoStyle.noteStrong).foregroundStyle(NeoHue.heart.strong)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .neoBlock(.heart)
    }

    private func words(_ text: String) -> some View {
        Text(text).font(NeoStyle.body).foregroundStyle(StrandPalette.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
