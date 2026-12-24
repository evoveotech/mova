import SwiftUI
import StrandDesign

/// What Coach may read, how it answers, and when it writes. Presented as a sheet.
struct CoachSettingsPage: View {
    @EnvironmentObject private var coach: AICoachEngine
    @Environment(\.dismiss) private var dismiss
    @State private var instructions = ""

    var body: some View {
        ScreenScaffold(title: nil, topBackground: liquidScaffoldSky()) {
            VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                HStack(spacing: MovaMetrics.space3) {
                    NeoIconButton(symbol: "chevron.left", label: "Back") { dismiss() }
                    Text("Coach settings").font(NeoStyle.headline).foregroundStyle(StrandPalette.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    Button("Done") { dismiss() }.buttonStyle(NeoButtonStyle(filled: false))
                }
                Text("What the coach may read, how it is told to answer, and when it writes to you.")
                    .font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, MovaMetrics.space1)
                modelBlock
                if let error = coach.errorText, !error.isEmpty { CoachProblem(text: error).neoBlock(.effort) }
                NeoSectionTitle("What it may read")
                permissions
                NeoSectionTitle("How it answers")
                instructionsBlock
                NeoSectionTitle("When it writes to you")
                CoachBriefBlock()
            }
        }
        .task { await coach.refreshModelsIfStale() }
        .onAppear { instructions = coach.customSystemPrompt }
        .asksForPrivateServers(coach)
    }

    private var modelBlock: some View {
        HStack(spacing: MovaMetrics.space2) {
            SettingsWords(title: coach.provider.displayName, note: coach.provider.modelName(coach.model))
            if coach.provider.usesKey {
                Button { Task { await coach.refreshModels() } } label: { circle("arrow.clockwise") }
                    .buttonStyle(.plain)
                    .disabled(!coach.hasKey)
                    .accessibilityLabel("Refresh models from provider")
            }
            Menu {
                Picker("Model", selection: Binding(get: { coach.model }, set: { coach.choose(model: $0) })) {
                    ForEach(coach.availableModels, id: \.self) { Text(coach.provider.modelName($0)).tag($0) }
                }
                .pickerStyle(.inline)
            } label: { circle("chevron.down") }
                .accessibilityLabel("Model")
                .accessibilityValue(coach.provider.modelName(coach.model))
        }
        .neoBlock()
    }

    private func circle(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 17, weight: .semibold))
            .foregroundStyle(StrandPalette.textPrimary)
            .frame(width: NeoStyle.minHitTarget, height: NeoStyle.minHitTarget)
            .background(NeoStyle.track, in: Circle())
            .contentShape(Circle())
    }

    // MARK: What it may read

    @ViewBuilder private var permissions: some View {
        permission("lock", .charge, String(localized: "Let the coach use my data"), coach.copy.dataNote,
                   $coach.dataConsent)
        // The rest only mean something once data access is on.
        if coach.dataConsent {
            permission("book", .rest, String(localized: "Also share my patterns & Lab Book"),
                       coach.includeOnDeviceSignals
                        ? String(localized: "On: a short summary of your strongest patterns and logged health numbers is added. Summaries only, never raw readings.")
                        : String(localized: "Off: only your core metrics are shared, not your patterns or Lab Book."),
                       $coach.includeOnDeviceSignals)
            if coach.provider == .gemini {
                permission("chart.bar", .warm, String(localized: "Send chart image to Gemini"),
                           coach.multimodalChartEnabled
                            ? String(localized: "On: a chart snapshot of your trends is sent with each question. Gemini can analyze the visual.")
                            : String(localized: "Off: only text is sent. Enable to let Gemini see your charts."),
                           $coach.multimodalChartEnabled)
            }
        }
        if coach.provider == .appleIntelligence, AppleIntelligence.privateServersAvailable {
            permission("cloud", .oxygen, String(localized: "Allow Apple's private servers"),
                       coach.privateServersConsent
                        ? String(localized: "On: questions you give to Apple's private servers leave \(Platform.deviceNounPhrase).")
                        : String(localized: "Off: nothing goes to Apple's private servers."),
                       Binding(get: { coach.privateServersConsent },
                               set: { if $0 { coach.privateServersRequest = .allowOnly } else { coach.privateServersConsent = false } }))
        }
    }

    private func permission(_ symbol: String, _ hue: NeoHue, _ title: String, _ note: String,
                            _ isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            HStack(spacing: MovaMetrics.space3) {
                Image(systemName: symbol).font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(hue.strong)
                    .frame(width: 44, height: 44)
                    .background(StrandPalette.surfaceRaised, in: Circle())
                    .accessibilityHidden(true)
                SettingsWords(title: title, note: note)
            }
        }
        .toggleStyle(.switch)
        .tint(NeoHue.charge.strong)
        .neoBlock(hue, radius: NeoStyle.readingRadius, padding: 14)
    }

    // MARK: How it answers

    private var instructionsBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsWords(title: String(localized: "Coach instructions"),
                          note: coach.hasCustomSystemPrompt
                            ? String(localized: "Customised. Your edited instructions frame every reply.")
                            : String(localized: "Edit how the coach thinks and talks. Takes effect on your next message."))
            TextEditor(text: $instructions)
                .font(.callout).foregroundStyle(StrandPalette.textPrimary)
                .scrollContentBackground(.hidden)
                .frame(height: 180)
                .padding(MovaMetrics.space2)
                .background(NeoStyle.track, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .onChangeCompat(of: instructions) { if $0 != coach.customSystemPrompt { coach.customSystemPrompt = $0 } }
                .accessibilityLabel("Coach instructions editor")
            if coach.provider == .appleIntelligence {
                SettingsBody(String(localized: "Apple's models also get fixed rules: explain only figures the app has measured, and never diagnose."))
            }
            Button("Reset to default") {
                coach.resetSystemPrompt()
                instructions = coach.customSystemPrompt
            }
            .buttonStyle(SettingsButtonStyle(tone: .grey))
            .disabled(!coach.hasCustomSystemPrompt)
            .accessibilityLabel("Reset coach instructions to default")
        }
        .neoBlock()
    }
}

/// The morning brief: on or off, when, and one right now.
private struct CoachBriefBlock: View {
    @EnvironmentObject private var coach: AICoachEngine
    @State private var enabled = CoachBriefScheduler.isEnabled
    @State private var minutes = CoachBriefScheduler.timeMinutes
    @State private var picksTime = false
    @State private var generating = false
    @State private var status: String?

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            Toggle(isOn: $enabled) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Morning brief").font(NeoStyle.name)
                    if enabled {
                        Text(AppClock.hourMinuteFormatter().string(from: time.wrappedValue))
                            .font(NeoStyle.blockNumber).lineLimit(1).minimumScaleFactor(0.6)
                    }
                }
                .foregroundStyle(NeoStyle.onScene)
            }
            .toggleStyle(.switch)
            .tint(NeoHue.charge.strong)
            words(coach.copy.briefNote(enabled: enabled))
            if enabled {
                words(coach.copy.briefTiming)
                if picksTime {
                    DatePicker("Morning brief time", selection: time, displayedComponents: .hourAndMinute)
                        .datePickerStyle(.wheel).labelsHidden().frame(maxWidth: .infinity)
                        .environment(\.locale, AppClock.formattingLocale)
                }
                SettingsButtons {
                    Button(picksTime ? "Done" : "Change time") { picksTime.toggle() }
                        .buttonStyle(SettingsButtonStyle(tone: .white))
                    Button(generating ? "Generating…" : "Generate now", action: generate)
                        .buttonStyle(SettingsButtonStyle())
                        .disabled(generating)
                }
            }
            if let status { words(status) }
        }
        .padding(NeoStyle.blockPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NeoStyle.scene(.steady).sky,
                    in: RoundedRectangle(cornerRadius: NeoStyle.blockRadius, style: .continuous))
        // The yellow does not change with the theme, so nothing on it may either.
        .environment(\.colorScheme, .light)
        .onChangeCompat(of: enabled) { on in
            if on { status = nil }
            CoachBriefScheduler.setEnabled(on, generateBrief: { await coach.generateBrief() }) { outcome in
                guard outcome == .denied else { return }
                enabled = false
                status = settingsText("Notifications are off for MOVA. Turn them on in the Settings app first.")
            }
        }
    }

    private func words(_ text: String) -> some View {
        Text(text).font(NeoStyle.caption).foregroundStyle(NeoStyle.onSceneSoft)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var time: Binding<Date> {
        Binding(get: {
            Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date()
        }, set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            minutes = (parts.hour ?? 7) * 60 + (parts.minute ?? 0)
            CoachBriefScheduler.setTimeMinutes(minutes, generateBrief: { await coach.generateBrief() })
        })
    }

    private func generate() {
        Task {
            generating = true
            status = nil
            defer { generating = false }
            if let text = await CoachBriefScheduler.generateNow(generateBrief: { await coach.generateBrief() }) {
                coach.appendGeneratedBrief(text)
                status = String(localized: "Your brief is ready in Coach.")
            } else {
                status = coach.briefProblem ?? coach.copy.briefFailed
            }
        }
    }
}
