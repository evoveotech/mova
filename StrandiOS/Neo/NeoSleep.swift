import SwiftUI
import StrandDesign
import StrandAnalytics
import WhoopStore

// MARK: - MOVA Sleep
//
// `SleepView` picks the night and owns every sheet and edit; the views here only draw what they are given.

/// The Sleep tab's title row.
struct SleepPageHeader: View {
    let relative: LocalizedStringKey
    let dates: String
    let onAlarms: () -> Void
    let onCustomize: () -> Void

    var body: some View {
        HStack(alignment: .bottom, spacing: MovaMetrics.space2) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(Text(relative)) · \(dates)")
                    .font(NeoStyle.label).foregroundStyle(StrandPalette.textSecondary)
                Text("Sleep").font(NeoStyle.screenTitle).foregroundStyle(StrandPalette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: MovaMetrics.space2)
            NeoIconButton(symbol: "alarm", label: "Alarms", action: onAlarms)
            NeoIconButton(symbol: "list.bullet", label: "Customize Sleep", action: onCustomize)
        }
    }
}

/// The night on one dark card: the sleeping character, how long, when, the Rest score and the stages.
struct SleepNightCard: View {
    let night: Night
    /// False when the wearer has hidden the Stages section.
    let showsStages: Bool
    let score: Double?
    let word: String?
    let scoreSource: LocalizedStringKey
    let nightSource: String
    /// nil when there is no night in that direction.
    let onOlder: (() -> Void)?
    let onNewer: (() -> Void)?
    /// nil when there is no stored night to edit.
    let onEdit: (() -> Void)?
    /// Why this block was picked as the main sleep.
    let reason: String?

    @EnvironmentObject private var repo: Repository
    @AppStorage(NeoCharacter.storageKey) private var characterRaw = NeoCharacter.goose.rawValue
    @State private var showsReason = false

    private var hasStages: Bool { night.stages.asleep > 0 }

    var body: some View {
        let character = NeoCharacter.resolve(characterRaw)
        VStack(spacing: 0) {
            CharacterScene(character: character, pose: .named(.asleep, for: character), mood: .asleep,
                           height: 226, characterWidth: 234)
                .overlay(alignment: .bottom) { arrows }
            VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                figures
                if showsStages {
                    if hasStages {
                        SleepStageChart(night: night).padding(.top, MovaMetrics.space2)
                        Text(SleepView.stageSubtitle(night, in: repo)).fixedSize(horizontal: false, vertical: true)
                        SleepCaveats(night: night, title: NeoStyle.onNight, text: NeoStyle.onNightSoft,
                                     fill: NeoStyle.onNight.opacity(0.08))
                    } else {
                        Text("\(NeoText.duration(windowMinutes)) in bed")
                        Text("No stage data recorded for this night.")
                    }
                }
                Text("Night recorded by \(nightSource)")
                actions
                if showsReason, let reason {
                    Text(reason).foregroundStyle(NeoStyle.onNight).fixedSize(horizontal: false, vertical: true)
                }
                if onOlder == nil {
                    Text("No earlier night stored yet. Earlier nights sync in the morning.")
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(NeoStyle.caption)
            .foregroundStyle(NeoStyle.onNightSoft)
            .padding(.top, 6)
            .padding([.horizontal, .bottom], NeoStyle.blockPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(NeoStyle.scene(.asleep).hill)
        .clipShape(RoundedRectangle(cornerRadius: NeoStyle.heroRadius, style: .continuous))
        .onChange(of: night.session.startTs) { showsReason = false }
    }

    private var windowMinutes: Double { Double(night.session.endTs - night.session.effectiveStartTs) / 60 }

    // MARK: Figures

    private var figures: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .bottom, spacing: MovaMetrics.space3) {
                asleep
                Spacer(minLength: 0)
                rest(.trailing)
            }
            VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                asleep
                rest(.leading)
            }
        }
    }

    private var asleep: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(hasStages ? NeoText.duration(night.stages.asleep) : "–")
                .font(StrandFont.number(44, weight: .semibold)).foregroundStyle(NeoStyle.onNight)
            Text("\(night.onsetText) to \(night.wakeText)").font(NeoStyle.body)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(hasStages
            ? Text("Asleep \(NeoText.duration(night.stages.asleep)), \(night.onsetText) to \(night.wakeText)")
            : Text("\(night.onsetText) to \(night.wakeText)"))
    }

    private func rest(_ side: HorizontalAlignment) -> some View {
        VStack(alignment: side, spacing: 0) {
            Text(score.map { "\(Int($0.rounded()))" } ?? "–")
                .font(StrandFont.number(36, weight: .semibold)).foregroundStyle(NeoStyle.onNight)
            Text("Rest score").font(NeoStyle.body)
            if let word {
                Text("\(word) · \(Text(scoreSource))").font(NeoStyle.label)
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Controls

    private var arrows: some View {
        HStack {
            arrow("chevron.left", "Previous night", onOlder)
            Spacer()
            arrow("chevron.right", "Next night", onNewer)
        }
        .padding(.horizontal, MovaMetrics.space3)
        .padding(.bottom, MovaMetrics.space5)
    }

    private func arrow(_ symbol: String, _ label: LocalizedStringKey, _ action: (() -> Void)?) -> some View {
        Button { action?() } label: {
            Image(systemName: symbol).font(NeoStyle.button).foregroundStyle(NeoStyle.onNight)
                .frame(width: NeoStyle.minHitTarget, height: NeoStyle.minHitTarget)
                .background(NeoStyle.onNight.opacity(0.14), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .opacity(action == nil ? 0.35 : 1)
        .disabled(action == nil)
        .accessibilityLabel(label)
    }

    private var actions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: MovaMetrics.space2) { buttons }
            VStack(alignment: .leading, spacing: MovaMetrics.space2) { buttons }
        }
    }

    @ViewBuilder private var buttons: some View {
        if let onEdit {
            let edited = night.editTarget?.userEdited == true
            Button(action: onEdit) {
                Label(edited ? "Times edited" : "Edit times", systemImage: edited ? "pencil.circle.fill" : "pencil")
            }
            .buttonStyle(SleepNightButton())
            .accessibilityLabel(edited ? "Edit sleep times (edited)" : "Edit sleep times")
        }
        if reason != nil {
            Button { showsReason.toggle() } label: { Label("Why this sleep?", systemImage: "info.circle") }
                .buttonStyle(SleepNightButton())
                .accessibilityLabel("Why this is your main sleep")
        }
    }
}

private struct SleepNightButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(NeoStyle.label)
            .lineLimit(1)
            .foregroundStyle(NeoStyle.onNight)
            .padding(.horizontal, 14)
            .frame(minHeight: NeoStyle.minHitTarget)
            .background(NeoStyle.onNight.opacity(configuration.isPressed ? 0.24 : 0.14), in: Capsule())
            .contentShape(Capsule())
    }
}

/// The same night without the character or the controls, for a page that only shows it.
struct SleepStagesBlock: View {
    let night: Night
    @EnvironmentObject private var repo: Repository

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            VStack(alignment: .leading, spacing: 0) {
                Text(NeoText.duration(night.stages.asleep)).font(NeoStyle.blockNumber)
                    .foregroundStyle(NeoStyle.onNight)
                Text("\(night.onsetText) to \(night.wakeText)").font(NeoStyle.body)
            }
            .accessibilityElement(children: .combine)
            SleepStageChart(night: night)
            Text(SleepView.stageSubtitle(night, in: repo)).fixedSize(horizontal: false, vertical: true)
            SleepCaveats(night: night, title: NeoStyle.onNight, text: NeoStyle.onNightSoft,
                         fill: NeoStyle.onNight.opacity(0.08))
        }
        .font(NeoStyle.caption)
        .foregroundStyle(NeoStyle.onNightSoft)
        .padding(NeoStyle.blockPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NeoStyle.scene(.asleep).hill,
                    in: RoundedRectangle(cornerRadius: NeoStyle.heroRadius, style: .continuous))
    }
}
