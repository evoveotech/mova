import SwiftUI
import MarkdownUI
import StrandDesign
import StrandAnalytics

// MARK: - Coach: the pieces its pages share

/// The chosen character with a speech bubble. It reads only the day's figures, so an answer streaming in
/// below never redraws it.
struct CoachHero: View {
    @EnvironmentObject private var repo: Repository
    @AppStorage(NeoCharacter.storageKey) private var characterRaw = NeoCharacter.goose.rawValue

    var body: some View {
        let charge = display
        let mood = CharacterMood.forCharge(charge.pct)
        let character = NeoCharacter.resolve(characterRaw)
        let words = greeting(charge)
        ZStack(alignment: .bottomTrailing) {
            NeoStyle.scene(mood).sky
            GeometryReader { geo in
                Ellipse().fill(NeoStyle.scene(mood).hill)
                    .frame(width: geo.size.width * 1.4, height: 160)
                    .offset(x: -geo.size.width * 0.2, y: geo.size.height - 46)
            }
            CharacterView(character, pose: .forCharge(charge.pct, character: character), mood: mood)
                .frame(width: 158)
                .padding(.trailing, MovaMetrics.space3)
                .padding(.bottom, 10)
            VStack(alignment: .leading, spacing: 2) {
                Text(words.title).font(NeoStyle.cardTitle).foregroundStyle(StrandPalette.textPrimary)
                Text(words.note).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 15)
            .padding(.vertical, 13)
            .frame(width: 172, alignment: .leading)
            .background(StrandPalette.surfaceRaised, in: CoachBubble(radius: NeoStyle.cardRadius, tail: .trailing))
            .padding(.vertical, 18)
            .padding(.leading, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(minHeight: 172)
        .clipShape(RoundedRectangle(cornerRadius: NeoStyle.heroRadius, style: .continuous))
        // The scene is a picture and stays the same in dark mode, so what is drawn on it must too.
        .environment(\.colorScheme, .light)
        .accessibilityElement(children: .combine)
    }

    /// Today's Charge, resolved exactly as the Today screen resolves it.
    private var display: LiquidTodayView.ChargeDisplay {
        let key = Repository.logicalDayKey(Date())
        let day = repo.today ?? repo.days.last { $0.day == key }
        let nights = RecoveryScorer.calibrationNights(nightlyHrv: repo.chargeBaselines?.hrvHistory.values ?? [],
                                                      dayKeys: repo.chargeBaselines?.hrvHistory.dayKeys ?? [],
                                                      hasRecovery: day?.recovery != nil)
        let prior = TodayView.lastScoredRecoveryDay(days: repo.days, selectedDayKey: key, isToday: true,
                                                    todayScored: day?.recovery != nil, isCalibrating: nights != nil)
        return .resolve(todayRecovery: day?.recovery, priorScored: prior, calibrationNights: nights, todayKey: key)
    }

    private func greeting(_ charge: LiquidTodayView.ChargeDisplay) -> (title: String, note: String) {
        let hour = Calendar.current.component(.hour, from: Date())
        let hello = (4..<12).contains(hour) ? String(localized: "Morning.")
            : (12..<17).contains(hour) ? String(localized: "Afternoon.") : String(localized: "Evening.")
        let ask = String(localized: "Ask me anything about it.")
        switch charge {
        case .scored(let pct):
            return (hello + " " + String(localized: "You're at \(Int(pct.rounded())) today."), ask)
        case .carried(let pct, let caption):
            return (hello + " " + String(localized: "You were at \(Int(pct.rounded()))."), caption + ". " + ask)
        case .calibrating:
            return (hello, charge.calibrationDetail ?? charge.stateLabel)
        case .noData:
            return (hello, String(localized: "There's no Charge for today yet. You can still ask me anything."))
        }
    }
}

/// A rounded bubble with one tight corner on the speaker's side.
struct CoachBubble: Shape {
    var radius: CGFloat = NeoStyle.readingRadius
    let tail: HorizontalEdge

    func path(in rect: CGRect) -> Path {
        UnevenRoundedRectangle(topLeadingRadius: radius, bottomLeadingRadius: tail == .leading ? 8 : radius,
                               bottomTrailingRadius: tail == .trailing ? 8 : radius, topTrailingRadius: radius,
                               style: .continuous).path(in: rect)
    }
}

/// One turn of the conversation. The newest reply also shows its actions as buttons.
struct CoachTurn: View, Equatable {
    let message: ChatMessage
    let showsActions: Bool
    let saved: Bool
    let save: () -> Void
    @ScaledMetric(relativeTo: .body) private var textSize: CGFloat = 16

    static func == (a: Self, b: Self) -> Bool {
        a.message == b.message && a.showsActions == b.showsActions && a.saved == b.saved
    }

    var body: some View {
        switch message.role {
        case .user:
            Text(message.text).font(.callout).foregroundStyle(StrandPalette.surfaceRaised)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 17)
                .padding(.vertical, MovaMetrics.space3)
                .background(StrandPalette.textPrimary, in: CoachBubble(tail: .trailing))
                .padding(.leading, 60)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .accessibilityLabel("You said: \(message.text)")
        case .assistant:
            VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                Markdown(message.text)
                    .markdownTextStyle(\.text) {
                        ForegroundColor(StrandPalette.textPrimary)
                        FontSize(textSize)
                    }
                    .markdownTheme(.neo)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, NeoStyle.blockPadding)
                    .padding(.vertical, MovaMetrics.space4)
                    .background(StrandPalette.surfaceRaised, in: CoachBubble(tail: .leading))
                    .contextMenu { actions }
                    .padding(.trailing, MovaMetrics.space6)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Coach said: \(message.text)")
                if showsActions {
                    CustomiseFlow(spacing: 6) { actions }.buttonStyle(CoachChipStyle())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var actions: some View {
        Button { UIPasteboard.general.string = message.text } label: { Label("Copy", systemImage: "doc.on.doc") }
        ShareLink(item: message.text) { Label("Share", systemImage: "square.and.arrow.up") }
        Button(action: save) {
            if saved { Label("Saved", systemImage: "checkmark") } else {
                Label("Save to Journal", systemImage: "square.and.pencil")
            }
        }
        .disabled(saved)
    }
}

/// A white pill: a suggestion, or an action under a reply.
struct CoachChipStyle: ButtonStyle {
    var fill = StrandPalette.surfaceRaised
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(NeoStyle.label.bold())
            .multilineTextAlignment(.leading)
            .foregroundStyle(StrandPalette.textPrimary)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .frame(minHeight: NeoStyle.minHitTarget)
            .background(fill, in: RoundedRectangle(cornerRadius: NeoStyle.factRadius, style: .continuous))
            .opacity(!isEnabled ? 0.5 : configuration.isPressed ? 0.75 : 1)
            .contentShape(Rectangle())
    }
}

/// Suggested questions, wrapping onto as many lines as they need.
struct CoachChips: View {
    let prompts: [String]
    let pick: (String) -> Void

    var body: some View {
        CustomiseFlow {
            ForEach(prompts, id: \.self) { prompt in
                Button(prompt) { pick(prompt) }
                    .accessibilityLabel("Suggested prompt: \(prompt)")
            }
        }
        .buttonStyle(CoachChipStyle())
    }
}

/// A failure, with the way on when there is one.
struct CoachProblem: View {
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: MovaMetrics.space3) {
            NeoSpot("exclamationmark.triangle", hue: .effort, size: 44)
            Text(text).font(NeoStyle.body).foregroundStyle(StrandPalette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Error: \(text)")
    }
}

/// Where the data goes, under everything that sends any.
struct CoachPrivacyNote: View {
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "lock").font(NeoStyle.caption).accessibilityHidden(true)
            Text(text + " " + String(localized: "Answers are not medical advice.")).font(NeoStyle.caption)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(StrandPalette.textSecondary)
        .padding(.horizontal, MovaMetrics.space2)
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// The look of a text field inside a block.
    func coachField(_ fill: Color = NeoStyle.track) -> some View {
        self.textFieldStyle(.plain)
            .font(.callout)
            .foregroundStyle(StrandPalette.textPrimary)
            .padding(.horizontal, MovaMetrics.space4)
            .padding(.vertical, 14)
            .frame(minHeight: 50)
            .background(fill, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

// MARK: - The launcher on Today

/// The iPhone's Coach launcher. It only hands a question over: Coach itself does the asking, so opening this
/// and changing your mind sends nothing.
struct CoachLauncherPage: View {
    @EnvironmentObject private var coach: AICoachEngine
    @EnvironmentObject private var router: NavRouter
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MovaMetrics.space4) {
                HStack {
                    Text("Coach").font(NeoStyle.headline).foregroundStyle(StrandPalette.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("Cancel") { dismiss() }.buttonStyle(NeoButtonStyle(filled: false))
                }
                if coach.isConfigured {
                    note(String(localized: "Ask about your charge, effort, rest and workouts, grounded in your own numbers."))
                    CoachChips(prompts: CoachPrompts.suggestions, pick: ask)
                    HStack(alignment: .bottom, spacing: MovaMetrics.space2) {
                        TextField("Ask your coach…", text: $draft, axis: .vertical)
                            .lineLimit(1...3)
                            .coachField(StrandPalette.surfaceRaised)
                            .onSubmit { ask(draft) }
                        CoachSendButton(sending: false) { ask(draft) }
                            .disabled(trimmed(draft).isEmpty)
                    }
                } else {
                    note(coach.copy.setup)
                    Button("Connect a provider") { dismiss(); router.openCoach() }
                        .buttonStyle(SettingsButtonStyle())
                }
            }
            .padding(MovaMetrics.space4)
        }
        .background(StrandPalette.surfaceBase.ignoresSafeArea())
        .presentationDetents([.medium, .large])
    }

    private func note(_ text: String) -> some View {
        Text(text).font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func ask(_ text: String) {
        let question = trimmed(text)
        guard !question.isEmpty else { return }
        coach.pendingPrompt = question
        draft = ""
        dismiss()
        router.openCoach()
    }
}

struct CoachSendButton: View {
    let sending: Bool
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Group {
                if sending { ProgressView().tint(StrandPalette.surfaceRaised) } else {
                    Image(systemName: "arrow.up").font(.system(size: 17, weight: .bold))
                }
            }
            .foregroundStyle(StrandPalette.surfaceRaised)
            .frame(width: NeoStyle.minHitTarget, height: NeoStyle.minHitTarget)
            .background(StrandPalette.textPrimary, in: Circle())
            .opacity(isEnabled || sending ? 1 : 0.4)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Send")
    }
}
