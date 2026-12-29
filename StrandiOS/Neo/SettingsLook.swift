import SwiftUI
import PhotosUI
import UIKit
import StrandDesign

// MARK: - MOVA settings: Look

struct SettingsLookPage: View {
    @AppStorage(AppearanceMode.storageKey) private var appearanceRaw = AppearanceMode.system.rawValue
    @AppStorage(ChartStyle.storageKey) private var chartStyleRaw = ChartStyle.titanium.rawValue
    @AppStorage(SleepChartStyle.storageKey) private var sleepChartStyleRaw = SleepChartStyle.classic.rawValue
    @AppStorage(UnitPrefs.trendChartStyleKey) private var trendChartStyleRaw = TrendChartStyle.bar.rawValue
    @AppStorage(AccentColor.storageKey) private var accentRaw = AccentColor.mint.rawValue
    @AppStorage(AccentColor.customHexKey) private var accentCustomHex = AccentColor.defaultCustomHex
    @AppStorage("appIcon.alt") private var useNavyIcon = false
    @AppStorage("mova.bottomBarAutoHide") private var bottomBarAutoHide = false
    @AppStorage(QuietMotionPrefs.enabledKey) private var quietMotion = false
    @AppStorage(LivingRingsPrefs.enabledKey) private var livingRings = LivingRingsPrefs.defaultEnabled
    @AppStorage(OrganicScoreMotionPrefs.reactsToMovementKey)
    private var reactsToMovement = OrganicScoreMotionPrefs.reactsToMovementDefault
    @AppStorage(SceneBackgroundPrefs.enabledKey) private var showDayCycleBackground = true
    @AppStorage(SkyBehindCardsPrefs.enabledKey) private var skyBehindCards = true
    @AppStorage(CardAppearancePrefs.opacityKey) private var cardOpacityPercent = CardAppearancePrefs.defaultPercent
    @AppStorage(NeoDesign.storageKey) private var neoDesign = true

    @State private var iconError = ""
    @State private var showIconError = false

    var body: some View {
        SettingsPage(settingsText("Look")) {
            presets
            NeoSectionTitle("Theme")
            SettingsPills(label: settingsText("Theme"),
                          options: AppearanceMode.allCases.map { ($0.rawValue, $0.label) }, selection: $appearanceRaw)
            SettingsNote(settingsText("Choose Light, Dark, or follow your system."))
            NeoSectionTitle("App design")
            SettingsPills(label: settingsText("App design"),
                          options: [(true, settingsText("Neo")), (false, settingsText("Classic"))],
                          selection: $neoDesign)
            SettingsNote(settingsText("Neo is the new character-led look. Classic brings back the earlier screens."))
            NeoSectionTitle("Colours and charts")
            colours
            NeoSectionTitle("App")
            app
            NeoSectionTitle("Background")
            background
            transparency
            NeoSectionTitle("Your own photo")
            SettingsBackgroundPhoto()
        }
        .alert("Couldn't change the app icon", isPresented: $showIconError) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(iconError)
        }
    }

    // MARK: Presets. Nothing stores the preset itself: it is read back from the four settings it writes.

    private var preset: ThemePreset {
        ThemePreset.matching(accent: .resolve(accentRaw), chart: .resolve(chartStyleRaw),
                             backdrop: showDayCycleBackground, cardOpacity: cardOpacityPercent)
    }

    private var presets: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            Text("Preset").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: MovaMetrics.space2)], spacing: MovaMetrics.space2) {
                ForEach(preset == .custom ? ThemePreset.allCases : ThemePreset.selectable) { presetTile($0) }
            }
            SettingsBody(settingsText("Sets the accent, chart colours, background and card transparency together. Change any of them below and this becomes Custom."))
        }
        .neoBlock(.rest, radius: NeoStyle.heroRadius)
    }

    private func presetTile(_ item: ThemePreset) -> some View {
        let on = item == preset
        return Button {
            guard let recipe = item.recipe else { return }
            accentRaw = recipe.accent.rawValue
            chartStyleRaw = recipe.chart.rawValue
            showDayCycleBackground = recipe.backdrop
            cardOpacityPercent = recipe.cardOpacity
        } label: {
            VStack(spacing: 6) {
                Circle().fill((item.recipe?.accent ?? .resolve(accentRaw)).accent).frame(width: 26, height: 26)
                    .overlay(Circle().strokeBorder(on ? StrandPalette.surfaceRaised : Color.clear, lineWidth: 2))
                Text(item.label).font(NeoStyle.button).lineLimit(1).minimumScaleFactor(0.7)
                    .foregroundStyle(on ? StrandPalette.surfaceRaised : StrandPalette.textPrimary)
            }
            .padding(MovaMetrics.space2)
            .frame(maxWidth: .infinity, minHeight: 74)
            .background(on ? StrandPalette.textPrimary : StrandPalette.surfaceRaised,
                        in: RoundedRectangle(cornerRadius: NeoStyle.factRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(SettingsPressStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: Colours

    private var colours: some View {
        SettingsRows {
            SettingsPick(title: settingsText("Chart colours"),
                         note: settingsText("Classic is the older red, amber and green scale."),
                         options: ChartStyle.allCases.map { ($0.rawValue, $0.label) }, selection: $chartStyleRaw)
            SettingsPick(title: settingsText("Sleep chart"),
                         note: settingsText("The same stages, drawn as rows or as one stepped line."),
                         options: SleepChartStyle.allCases.map { ($0.rawValue, $0.label) }, selection: $sleepChartStyleRaw)
            SettingsPick(title: settingsText("Trend charts"),
                         options: TrendChartStyle.allCases.map { ($0.rawValue, $0.label) }, selection: $trendChartStyleRaw)
            SettingsPick(title: settingsText("Accent"),
                         note: settingsText("For links, buttons and selections. Your data keeps its own colours."),
                         options: AccentColor.allCases.map { ($0.rawValue, $0.label) }, selection: $accentRaw)
            if AccentColor.resolve(accentRaw) == .custom {
                ColorPicker(selection: Binding(get: { Color(hex: accentCustomHex) },
                                               set: { accentCustomHex = $0.movaAccentHex ?? AccentColor.defaultCustomHex }),
                            supportsOpacity: false) {
                    SettingsWords(title: settingsText("Custom colour"))
                }
                .settingsRow()
            }
        }
    }

    // MARK: App

    private var app: some View {
        SettingsRows {
            SettingsPick(title: settingsText("App icon"),
                         options: [(false, settingsText("Default")), (true, settingsText("Dark"))], selection: $useNavyIcon)
                .onChange(of: useNavyIcon) { _, navy in applyAppIcon(navy) }
            // The tab bar can only shrink from iOS 26, so the switch would do nothing before it.
            if #available(iOS 26.0, *) {
                SettingsSwitch(title: settingsText("Hide bar when scrolling"), isOn: $bottomBarAutoHide, hue: .rest)
            }
            SettingsSwitch(title: settingsText("Reduce motion in MOVA"),
                           note: settingsText("Holds the liquid gauges, the sky and the tilt response still, and turns off the motion sensor that drives them. Saves battery. Low Power Mode and the system Reduce Motion setting already do this."),
                           isOn: $quietMotion, hue: .rest)
            SettingsSwitch(title: settingsText("Living score rings"),
                           note: settingsText("Draws the Charge, Effort and Rest score rings as softly breathing, glowing rings. Turn it off for the still rings."),
                           isOn: $livingRings, hue: .rest)
            if livingRings {
                SettingsSwitch(title: settingsText("React to device movement"),
                               note: settingsText("Lets the living rings lean and shimmer as you tilt the phone. The rings still breathe on their own with this off; it only stops reading the motion sensor."),
                               isOn: $reactsToMovement, hue: .rest)
            }
        }
    }

    /// Puts the switch back if iOS refuses, so it never disagrees with the Home Screen.
    private func applyAppIcon(_ navy: Bool) {
        Task { @MainActor in
            let target = navy ? "AppIcon-Navy" : nil
            guard UIApplication.shared.supportsAlternateIcons,
                  UIApplication.shared.alternateIconName != target else { return }
            do {
                try await UIApplication.shared.setAlternateIconName(target)
            } catch {
                useNavyIcon = !navy
                iconError = error.localizedDescription
                showIconError = true
            }
        }
    }

    // MARK: Background

    private var background: some View {
        SettingsRows {
            SettingsSwitch(title: settingsText("Day-cycle background"),
                           note: settingsText("Shows a soft sunrise, day, dusk and night scene behind the Today screen. Turn it off for a plain canvas. Your cards stay exactly as readable."),
                           isOn: $showDayCycleBackground, hue: .rest)
            SettingsSwitch(title: settingsText("Sky behind cards"),
                           note: settingsText("Extends the sky behind the whole Today screen, so lowering Card transparency lets it show through every card. Needs the day-cycle background on."),
                           isOn: $skyBehindCards, hue: .rest)
                .disabled(!showDayCycleBackground)
            // The same stored percentage as the slider below, so the two can never disagree.
            SettingsSwitch(title: settingsText("Transparent cards"),
                           note: settingsText("Let the background show through every card. Tune how much just below."),
                           isOn: Binding(get: { cardOpacityPercent < 100 }, set: { on in
                               cardOpacityPercent = on ? (cardOpacityPercent >= 100 ? 70 : cardOpacityPercent) : 100
                           }), hue: .rest)
        }
    }

    /// The slider shows transparency; the stored number is opacity.
    private var transparency: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Card transparency").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
            NeoNumber("\(100 - cardOpacityPercent)", unit: "%")
            Slider(value: Binding(get: { Double(100 - cardOpacityPercent) },
                                  set: { cardOpacityPercent = 100 - Int($0.rounded()) }), in: 0...100, step: 1) {
                Text("Card transparency")
            } minimumValueLabel: {
                Text("Solid").font(NeoStyle.label).foregroundStyle(StrandPalette.textSecondary)
            } maximumValueLabel: {
                Text("Clear").font(NeoStyle.label).foregroundStyle(StrandPalette.textSecondary)
            }
            .tint(NeoHue.rest.strong)
            .accessibilityValue("\(100 - cardOpacityPercent)%")
            SettingsCardPreview(opacity: Double(cardOpacityPercent) / 100)
            SettingsBody(settingsText("How see-through the cards (Heart Rate, Key Metrics, Recovery Vitals, …) are. Left = solid, right = clear."))
        }
        .neoBlock(.rest, radius: NeoStyle.heroRadius)
    }
}

/// One card on the wearer's photo, or on a plain sky without one, at the chosen transparency.
private struct SettingsCardPreview: View {
    let opacity: Double
    @ObservedObject private var store = BackgroundImageStore.shared

    var body: some View {
        Text("A card on your background").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
            .padding(MovaMetrics.space4)
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(StrandPalette.surfaceRaised.opacity(opacity),
                        in: RoundedRectangle(cornerRadius: NeoStyle.factRadius, style: .continuous))
            .padding(MovaMetrics.space4)
            .background {
                if store.isActive, let image = store.thumbnails.first ?? nil {
                    image.resizable().scaledToFill()
                } else {
                    NeoStyle.scene(.ready).sky
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: NeoStyle.readingRadius, style: .continuous))
            .accessibilityHidden(true)
    }
}

// MARK: Own photo

private struct SettingsBackgroundPhoto: View {
    @ObservedObject private var store = BackgroundImageStore.shared
    @State private var picked: PhotosPickerItem?
    @State private var browsing = false

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            VStack(alignment: .leading, spacing: 14) {
                if store.hasImage, !store.recents.isEmpty { recents }
                SettingsButtons {
                    PhotosPicker(selection: $picked, matching: .images) {
                        Text(store.hasImage ? "Replace from Photos" : "Choose from Photos")
                    }
                    .buttonStyle(SettingsButtonStyle())
                    Button("Browse files") { browsing = true }.buttonStyle(SettingsButtonStyle(tone: .white))
                }
                SettingsBody(settingsText("Optional. Use your own photo behind every tab, in place of the day-cycle sky. It stays on \(Platform.deviceNounPhrase) and is never uploaded. Pair it with Transparent cards above to let it show through."))
            }
            .neoBlock(.oxygen, radius: NeoStyle.heroRadius)

            if store.hasImage {
                SettingsRows {
                    SettingsSwitch(title: settingsText("Show custom background"), isOn: $store.enabled, hue: .oxygen)
                    SettingsPick(title: settingsText("Scaling"),
                                 options: BackgroundFillMode.allCases.map { ($0, $0.label) },
                                 selection: Binding(get: { store.fillMode }, set: { store.setFillMode($0) }))
                    Button("Remove image") { store.clearImage() }
                        .buttonStyle(SettingsButtonStyle(tone: .grey))
                        .accessibilityHint("Removes the custom background and restores the day-cycle sky")
                        .settingsRow()
                }
            }
        }
        .onChange(of: picked) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) { store.setImage(from: data) }
                picked = nil
            }
        }
        // A picked file sits outside the sandbox, so it is read once, inside its access window, and copied.
        .fileImporter(isPresented: $browsing, allowedContentTypes: [.image]) { result in
            guard case .success(let url) = result else { return }
            let didAccess = url.startAccessingSecurityScopedResource()
            defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url) { store.setImage(from: data) }
        }
    }

    /// The last few photos with the scaling each was shown with. The first is the one in use.
    private var recents: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space2) {
            Text("Recent").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
            HStack(alignment: .top, spacing: 10) {
                ForEach(store.recents.indices, id: \.self) { index in
                    thumbnail(store.thumbnails.indices.contains(index) ? store.thumbnails[index] : nil,
                              mode: store.recents[index].fillMode, index: index)
                }
                // Holds a lone thumbnail to a third of the width.
                ForEach(store.recents.count..<max(store.recents.count, BackgroundImageStore.maxRecents), id: \.self) { _ in
                    Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                }
            }
        }
    }

    private func thumbnail(_ image: Image?, mode: BackgroundFillMode, index: Int) -> some View {
        let shape = RoundedRectangle(cornerRadius: NeoStyle.factRadius, style: .continuous)
        let active = index == 0
        return Button { store.applyRecent(index) } label: {
            VStack(spacing: 4) {
                StrandPalette.surfaceRaised
                    .frame(maxWidth: .infinity).frame(height: 104)
                    .overlay { if let image { image.resizable().scaledToFill() } }
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(StrandPalette.textPrimary, lineWidth: active ? 3 : 0))
                Text(mode.label).font(active ? NeoStyle.noteStrong : NeoStyle.note)
                    .foregroundStyle(StrandPalette.textPrimary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(SettingsPressStyle())
        .accessibilityLabel(active ? String(localized: "Current background, \(mode.label)")
                                   : String(localized: "Recent background \(index + 1), \(mode.label)"))
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}
