import SwiftUI
import PhotosUI
import StrandDesign
import StrandAnalytics

// MARK: - MOVA settings: You

struct SettingsYouPage: View {
    let model: AppModel
    @EnvironmentObject private var profile: ProfileStore
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(DayCycleMode.storageKey) private var dayCycleModeRaw = DayCycleMode.sleepOnset.rawValue
    @State private var showStepsCalibration = false
    @Environment(\.dynamicTypeSize) private var textSize

    private var imperial: Bool { unitSystemRaw == UnitSystem.imperial.rawValue }

    var body: some View {
        SettingsPage(settingsText("You")) {
            SettingsPhotoBlock()
            SettingsPills(label: settingsText("Sex"),
                          options: [("male", settingsText("Male")), ("female", settingsText("Female")),
                                    ("nonbinary", settingsText("Non-binary"))],
                          selection: $profile.sex)
            SettingsRows { birthRow }
            measures
            waist
            NeoSectionTitle("Heart")
            SettingsHeartBlock()
            NeoSectionTitle("When your day starts")
            SettingsPills(label: settingsText("Day starts"),
                          options: [(DayCycleMode.sleepOnset, settingsText("Main sleep")),
                                    (DayCycleMode.midnight, AppClock.hourMinute(Calendar.current.startOfDay(for: Date())))],
                          selection: dayCycle)
            SettingsNote(dayCycle.wrappedValue == .midnight
                         ? settingsText("Uses an ordinary calendar day, from midnight to midnight.")
                         : settingsText("Default. Steps and in-progress Effort restart at the beginning of detected main sleep. Naps do not start a new day; missing sleep falls back to local midnight."))
            NeoSectionTitle("Steps")
            stepCalibration
            stepsEstimate
            SettingsNote(settingsText("These power your heart-rate zones, calorie estimates and recovery baselines. Keep them accurate."))
            NeoSectionTitle("Account & sync")
            SettingsAccountBlock(model: model)
        }
        .sheet(isPresented: $showStepsCalibration) {
            StepsCalibrationSheet(repo: model.repo, onClose: { showStepsCalibration = false })
                .environmentObject(profile)
        }
    }

    private var birthRow: some View {
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: MovaMetrics.space2))
            : AnyLayout(HStackLayout(spacing: MovaMetrics.space3))
        return layout {
            SettingsWords(title: settingsText("Date of birth"), note: String(localized: "You are \(profile.age)"))
            DatePicker("Date of birth", selection: $profile.dateOfBirth, in: ProfileStore.dateOfBirthRange,
                       displayedComponents: .date)
                .labelsHidden()
                .tint(NeoHue.charge.strong)
                .accessibilityLabel("Date of birth, age \(profile.age) years")
        }
        .settingsRow()
    }

    // MARK: Measurements. Stored in kg and cm; imperial steps in whole pounds and inches.

    private var measures: some View {
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            if imperial {
                SettingsStepTile(title: settingsText("Weight"),
                                 value: String(format: "%.0f", UnitFormatter.kgToPounds(profile.weightKg)), unit: "lb",
                                 spoken: SettingsMeasure.weight(profile.weightKg, imperial: true),
                                 down: { stepPounds(-1) }, up: { stepPounds(1) })
            } else {
                SettingsStepTile(title: settingsText("Weight"), value: String(format: "%.1f", profile.weightKg), unit: "kg",
                                 spoken: SettingsMeasure.weight(profile.weightKg, imperial: false),
                                 down: { profile.weightKg = max(30, profile.weightKg - 0.5) },
                                 up: { profile.weightKg = min(250, profile.weightKg + 0.5) })
            }
            if imperial {
                SettingsStepTile(title: settingsText("Height"),
                                 value: SettingsMeasure.height(profile.heightCm, imperial: true),
                                 spoken: SettingsMeasure.height(profile.heightCm, imperial: true),
                                 down: { stepInches(-1) }, up: { stepInches(1) })
            } else {
                SettingsStepTile(title: settingsText("Height"), value: String(format: "%.0f", profile.heightCm), unit: "cm",
                                 spoken: SettingsMeasure.height(profile.heightCm, imperial: false),
                                 down: { profile.heightCm = max(120, profile.heightCm - 1) },
                                 up: { profile.heightCm = min(230, profile.heightCm + 1) })
            }
        }
    }

    private func stepPounds(_ by: Double) {
        let pounds = min(551, max(66, UnitFormatter.kgToPounds(profile.weightKg) + by))
        profile.weightKg = pounds / UnitFormatter.poundsPerKilogram
    }

    private func stepInches(_ by: Double) {
        let inches = min(91, max(47, UnitFormatter.cmToInches(profile.heightCm).rounded() + by))
        profile.heightCm = inches * UnitFormatter.centimetersPerInch
    }

    /// 0 means not set. The first plus lands on 80 cm or 31 inches; stepping below 60 cm or 24 inches clears it.
    private var waist: some View {
        let set = profile.waistCm > 0
        let inches = set ? UnitFormatter.cmToInches(profile.waistCm).rounded() : 0
        let value = !set ? settingsText("Not set")
            : imperial ? "\(Int(inches))" : String(format: "%.0f", profile.waistCm)
        let unit = set ? (imperial ? "in" : "cm") : nil
        return VStack(alignment: .leading, spacing: 6) {
            SettingsStepLine(title: settingsText("Waist (optional)"), value: value, unit: unit,
                             fill: NeoStyle.track, spoken: [value, unit].compactMap { $0 }.joined(separator: " "),
                             down: {
                                 if imperial {
                                     profile.waistCm = inches - 1 < 24 ? 0 : (inches - 1) * UnitFormatter.centimetersPerInch
                                 } else {
                                     profile.waistCm = profile.waistCm - 1 < 60 ? 0 : profile.waistCm - 1
                                 }
                             },
                             up: {
                                 if imperial {
                                     profile.waistCm = min(160, ((set ? inches : 30) + 1) * UnitFormatter.centimetersPerInch)
                                 } else {
                                     profile.waistCm = min(160, (set ? profile.waistCm : 79) + 1)
                                 }
                             })
            SettingsBody(settingsText("Optional: VO₂max builds from about 4 nights of heart rate; a waist makes it more accurate. The Fitness Age itself doesn't need it. Measure around your middle, at the navel."))
        }
        .neoBlock(padding: MovaMetrics.space4)
    }

    // MARK: Day and steps

    private var dayCycle: Binding<DayCycleMode> {
        Binding(get: { DayCycleMode.persisted(dayCycleModeRaw) }, set: { mode in
            guard mode != DayCycleMode.persisted(dayCycleModeRaw) else { return }
            dayCycleModeRaw = mode.rawValue
            Task { await model.intelligence.analyzeRecent(); await model.repo.refresh() }
        })
    }

    private var stepCalibration: some View {
        let value = String(format: "%.1f", profile.stepTicksPerStep)
        return VStack(alignment: .leading, spacing: 6) {
            SettingsStepLine(title: settingsText("Step calibration"), value: value, unit: settingsText("ticks a step"),
                             spoken: String(localized: "\(value) ticks a step"),
                             down: { profile.stepTicksPerStep = ProfileStore.steppedStepScale(profile.stepTicksPerStep, up: false) },
                             up: { profile.stepTicksPerStep = ProfileStore.steppedStepScale(profile.stepTicksPerStep, up: true) })
            SettingsBody(settingsText("Counter ticks per step. Leave at 1.0 unless your steps run high. On a WHOOP 5/MG they can run very high (10× or more), so this goes up to 30. Walk a known 1,000 steps and divide MOVA's count by the real count to get your value."))
        }
        .neoBlock(.effort, padding: MovaMetrics.space4)
    }

    private var stepsEstimate: some View {
        SettingsRows {
            Button { showStepsCalibration = true } label: {
                SettingsGoRow(title: settingsText("Steps estimate"),
                              note: "\(stepsSummary). " + settingsText("For a WHOOP 4.0, which sends no step count: MOVA estimates steps from motion, calibrated to your phone. Tap to see how close it is and adjust it."),
                              symbol: "figure.walk", hue: .effort)
            }
            .buttonStyle(SettingsPressStyle())
            .accessibilityHint("Opens the calibration screen")
        }
    }

    private var stepsSummary: String {
        if profile.stepsManualCoefficient > 0 { return settingsText("Manual") }
        if profile.stepsCalibrationCoefficient > 0 {
            return settingsText("Auto · \(StepsCalibrationFormat.confidenceLabel(profile.stepsCalibrationConfidence)) confidence")
        }
        return settingsText("Not calibrated")
    }
}

// MARK: Photo

private struct SettingsPhotoBlock: View {
    @EnvironmentObject private var profile: ProfileStore
    @State private var picked: PhotosPickerItem?

    var body: some View {
        VStack(spacing: MovaMetrics.space3) {
            SettingsAvatar(size: 104)
            HStack(spacing: MovaMetrics.space2) {
                PhotosPicker(selection: $picked, matching: .images) {
                    Text(profile.hasAvatar ? "Change photo" : "Choose photo")
                }
                .buttonStyle(SettingsButtonStyle(wide: false))
                if profile.hasAvatar {
                    Button("Remove") { profile.clearAvatar() }
                        .buttonStyle(SettingsButtonStyle(tone: .white, wide: false))
                        .accessibilityLabel("Remove photo")
                        .accessibilityHint("Goes back to the default icon")
                }
            }
            Text(settingsText("Optional. Add a photo for your avatar. It stays on \(Platform.deviceNounPhrase) and is never uploaded."))
                .font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .neoBlock(.heart, radius: NeoStyle.heroRadius)
        // The store shrinks and saves the photo. Clearing the choice afterwards lets the same one be picked again.
        .onChange(of: picked) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) { profile.setAvatar(data) }
                picked = nil
            }
        }
    }
}

// MARK: Heart

private struct SettingsHeartBlock: View {
    @EnvironmentObject private var profile: ProfileStore

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            maxHeartRate
            Toggle(isOn: Binding(get: { profile.hasCustomHRZones }, set: { profile.setCustomHRZonesEnabled($0) })) {
                SettingsWords(title: settingsText("Custom HR zones"),
                              note: !profile.hasCustomHRZones ? nil : settingsText("Set the BPM where each zone begins. Turn off to restore the default percentage-of-max zones."))
            }
            .tint(NeoHue.charge.strong)
            if profile.hasCustomHRZones {
                VStack(spacing: MovaMetrics.space2) {
                    ForEach(profile.hrZoneThresholds.indices, id: \.self) { index in
                        SettingsZoneStep(index: index, bpm: profile.hrZoneThresholds[index],
                                         down: { profile.stepHRZoneThreshold(at: index, up: false) },
                                         up: { profile.stepHRZoneThreshold(at: index, up: true) })
                    }
                }
            }
        }
        .neoBlock(.heart, radius: NeoStyle.heroRadius)
    }

    private var maxHeartRate: some View {
        let manual = profile.hrMaxOverride > 0
        return VStack(alignment: .leading, spacing: 6) {
            SettingsStepLine(title: settingsText("Max heart rate"), value: "\(profile.hrMax)", unit: settingsText("bpm"),
                             font: NeoStyle.heroNumber,
                             spoken: manual ? String(localized: "\(profile.hrMax) bpm, set by you")
                                            : String(localized: "\(profile.hrMax) bpm, automatic"),
                             down: { step(-1) }, up: { step(1) })
            if manual {
                SettingsBody(settingsText("Set by you."))
                Button("Go back to auto") { profile.hrMaxOverride = 0 }
                    .buttonStyle(SettingsButtonStyle(tone: .white, wide: false))
            } else {
                SettingsBody(settingsText("Auto, from your age (Tanaka). Tap plus or minus to set your own."))
            }
        }
    }

    /// Starts from the number on screen, so the first tap moves the automatic estimate by one beat. 0 is auto.
    private func step(_ by: Int) { profile.hrMaxOverride = min(230, max(1, profile.hrMax + by)) }
}

private struct SettingsZoneStep: View {
    let index: Int
    let bpm: Int
    let down: () -> Void
    let up: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            SettingsStepButton(symbol: "minus", fill: StrandPalette.surfaceRaised, action: down)
            GeometryReader { geo in
                HStack {
                    Text("Zone \(index + 1)").font(NeoStyle.button)
                    Spacer(minLength: MovaMetrics.space2)
                    Text(verbatim: "\(bpm)").font(NeoStyle.rowNumber).monospacedDigit()
                }
                .lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(index > 2 ? Color.white : NeoStyle.onScene)
                .padding(.horizontal, 14)
                .frame(width: geo.size.width * (0.6 + 0.1 * Double(index)), height: geo.size.height)
                .background { fill }
            }
            .frame(height: NeoStyle.minHitTarget)
            SettingsStepButton(symbol: "plus", fill: StrandPalette.surfaceRaised, action: up)
        }
        .settingsAdjustable(String(localized: "Zone \(index + 1) starts at"),
                            value: String(localized: "\(bpm) beats per minute"), up: up, down: down)
    }

    /// The heart colour from pale to deep, the same in light and dark so the text on it always reads.
    private var fill: some View {
        ZStack {
            Capsule().fill(index > 3 ? Color.black : Color.white)
            Capsule().fill(NeoHue.heart.solid.opacity([0.35, 0.55, 0.75, 1, 0.78][min(index, 4)]))
        }
    }
}
