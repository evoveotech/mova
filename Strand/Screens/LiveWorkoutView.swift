import SwiftUI
import StrandDesign
import StrandAnalytics
import WhoopStore

/// Full-screen manual-workout experience shared by iPhone and Mac. The active session uses two
/// swipeable pages: one for the live signal, one for the total session view. When the workout ends,
/// the same screen swaps to a summary instead of dismissing immediately.
struct LiveWorkoutView: View {
    @EnvironmentObject private var model: AppModel
    let onClose: () -> Void

    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.hundred.rawValue
    private var effortScale: EffortScale { UnitPrefs.resolveEffortScale(effortScaleRaw) }

    private var zoneSet: HRZoneSet { HRZones.zones(maxHR: Double(model.profile.hrMax)) }
    private var zone: Int { model.bpm.map { zoneSet.zoneNumber(forBPM: Double($0)) } ?? 0 }

    @State private var page = 0
    @State private var showEndConfirm = false

    var body: some View {
        Group {
            if let summary = model.completedWorkoutSummary, model.activeWorkout == nil {
                WorkoutSummaryView(summary: summary, effortScale: effortScale, onDone: closeSummary)
            } else if let workout = model.activeWorkout {
                activeWorkoutView(workout)
            } else {
                Color.clear.onAppear { onClose() }
            }
        }
        .background {
            ScenicHeroBackground(domain: .effort)
                .ignoresSafeArea()
        }
        .onChangeCompat(of: model.activeWorkout == nil && model.completedWorkoutSummary == nil) { gone in
            if gone { onClose() }
        }
    }

    private func activeWorkoutView(_ workout: AppModel.ActiveWorkout) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            workoutHeader(workout)

            TabView(selection: $page) {
                livePage(workout).tag(0)
                totalsPage(workout).tag(1)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            pageRail

            Button(role: .destructive) {
                showEndConfirm = true
            } label: {
                Text("End workout")
                    .font(StrandFont.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
            .tint(StrandPalette.metricRose)
        }
        .padding(28)
        .alert("End workout?", isPresented: $showEndConfirm) {
            Button("Continue", role: .cancel) {}
            Button("End session", role: .destructive) {
                model.endWorkout()
            }
        } message: {
            Text("This stops the current session and saves the workout.")
        }
    }

    private func workoutHeader(_ workout: AppModel.ActiveWorkout) -> some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("RECORDING WORKOUT")
                    .font(StrandFont.overline)
                    .tracking(StrandFont.overlineTracking)
                    .foregroundStyle(StrandPalette.metricRose)
                Text("Workout")
                    .font(StrandFont.title1)
                    .foregroundStyle(StrandPalette.textPrimary)
            }
            Spacer()
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                Text(elapsedString(since: workout.start))
                    .font(StrandFont.number(34))
                    .monospacedDigit()
                    .foregroundStyle(StrandPalette.textPrimary)
            }
        }
    }

    private func livePage(_ workout: AppModel.ActiveWorkout) -> some View {
        let tint = zone >= 1 ? StrandPalette.hrZoneColor(zone) : StrandPalette.effortColor
        return NoopCard(padding: 24, tint: StrandPalette.effortColor) {
            VStack(spacing: 18) {
                VStack(spacing: 4) {
                    Text("CURRENT HEART RATE")
                        .font(StrandFont.overline)
                        .tracking(StrandFont.overlineTracking)
                        .foregroundStyle(StrandPalette.textSecondary)
                    Text(model.bpm.map { "\($0)" } ?? "—")
                        .font(StrandFont.rounded(80, weight: .semibold))
                        .foregroundStyle(tint)
                    Text("bpm")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textSecondary)
                }

                liveHeroRow(
                    leftTitle: "PACE",
                    leftValue: "—",
                    leftDetail: "Not tracked on this platform",
                    rightTitle: "EFFORT",
                    rightValue: UnitFormatter.effortDisplay(workout.liveStrain, scale: effortScale),
                    rightTint: StrandPalette.strainColor(workout.liveStrain)
                )

                Text(zone >= 1 ? "Zone \(zone) · \(zoneName(zone))" : "Below Zone 1")
                    .font(StrandFont.captionNumber)
                    .foregroundStyle(tint)
                    .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func totalsPage(_ workout: AppModel.ActiveWorkout) -> some View {
        NoopCard(padding: 24, tint: StrandPalette.effortColor) {
            VStack(spacing: 18) {
                VStack(spacing: 4) {
                    Text("WORKOUT TOTAL")
                        .font(StrandFont.overline)
                        .tracking(StrandFont.overlineTracking)
                        .foregroundStyle(StrandPalette.textSecondary)
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        Text(elapsedString(since: workout.start))
                            .font(StrandFont.rounded(60, weight: .semibold))
                            .foregroundStyle(StrandPalette.textPrimary)
                    }
                }

                liveHeroRow(
                    leftTitle: "AVG HR",
                    leftValue: workout.avgHr > 0 ? "\(workout.avgHr)" : "—",
                    leftDetail: workout.avgHr > 0 ? "beats per minute" : "Waiting for heart rate",
                    rightTitle: "PEAK HR",
                    rightValue: workout.peakHr > 0 ? "\(workout.peakHr)" : "—",
                    rightTint: workout.peakHr > 0 ? StrandPalette.metricRose : StrandPalette.textPrimary
                )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var pageRail: some View {
        HStack(spacing: 10) {
            pageChip(index: 0)
            pageChip(index: 1)
        }
        .frame(maxWidth: .infinity)
    }

    private func pageChip(index: Int) -> some View {
        let active = page == index
        return Button {
            withAnimation(.snappy) { page = index }
        } label: {
            Capsule(style: .continuous)
                .fill(active ? StrandPalette.accent : StrandPalette.surfaceInset)
                .frame(width: active ? 34 : 18, height: 10)
                .overlay(
                    Capsule(style: .continuous)
                        .stroke(active ? StrandPalette.accent : StrandPalette.hairline, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(index == 0 ? "Live page" : "Totals page")
    }

    private func closeSummary() {
        model.clearCompletedWorkoutSummary()
        onClose()
    }

    private func elapsedString(since start: Date) -> String {
        let s = max(0, Int(Date().timeIntervalSince(start)))
        return s >= 3600
            ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
            : String(format: "%d:%02d", s / 60, s % 60)
    }

    private func zoneName(_ zone: Int) -> String {
        switch zone {
        case 1: return "Recovery"
        case 2: return "Fat burn"
        case 3: return "Aerobic"
        case 4: return "Threshold"
        case 5: return "Maximum"
        default: return ""
        }
    }
}

private struct WorkoutSummaryView: View {
    let summary: AppModel.CompletedWorkoutSummary
    let effortScale: EffortScale
    let onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("WORKOUT SUMMARY")
                        .font(StrandFont.overline)
                        .tracking(StrandFont.overlineTracking)
                        .foregroundStyle(StrandPalette.effortColor)
                    Text(summary.row.sport)
                        .font(StrandFont.title1)
                        .foregroundStyle(StrandPalette.textPrimary)
                }
                Spacer()
                Button("Close", action: onDone)
                    .buttonStyle(.bordered)
                    .tint(StrandPalette.textPrimary)
            }

            HStack(spacing: NoopMetrics.gap) {
                summaryTile("Duration", durationString(summary.row.durationS))
                summaryTile("Avg HR", summary.row.avgHr.map { "\($0) bpm" } ?? "—")
            }
            HStack(spacing: NoopMetrics.gap) {
                summaryTile("Peak HR", summary.row.maxHr.map { "\($0) bpm" } ?? "—")
                summaryTile("Effort", summary.row.strain.map { UnitFormatter.effortDisplay($0, scale: effortScale) } ?? "—")
            }

            NoopCard(padding: 18, tint: StrandPalette.effortColor) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("HEART RATE ZONES")
                        .font(StrandFont.overline)
                        .tracking(StrandFont.overlineTracking)
                        .foregroundStyle(StrandPalette.effortColor)
                    ForEach(Array(summary.zoneSeconds.enumerated()), id: \.offset) { index, seconds in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Zone \(index + 1)")
                                    .font(StrandFont.captionNumber)
                                    .foregroundStyle(StrandPalette.textPrimary)
                                Spacer()
                                Text(zoneDuration(seconds))
                                    .font(StrandFont.captionNumber)
                                    .foregroundStyle(StrandPalette.textTertiary)
                            }
                            GeometryReader { proxy in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(StrandPalette.surfaceInset)
                                    Capsule()
                                        .fill(StrandPalette.hrZoneColor(index + 1))
                                        .frame(width: barWidth(total: summary.zoneSeconds.reduce(0, +), seconds: seconds, maxWidth: proxy.size.width))
                                }
                            }
                            .frame(height: 12)
                        }
                    }
                }
            }

            if !summary.badges.isEmpty {
                NoopCard(padding: 18, tint: StrandPalette.effortColor) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("NEW BADGES")
                            .font(StrandFont.overline)
                            .tracking(StrandFont.overlineTracking)
                            .foregroundStyle(StrandPalette.effortColor)
                        ForEach(Array(summary.badges.enumerated()), id: \.offset) { _, badge in
                            HStack(alignment: .top, spacing: 10) {
                                Circle()
                                    .fill(StrandPalette.accent)
                                    .frame(width: 10, height: 10)
                                    .padding(.top, 5)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(badge.title)
                                        .font(StrandFont.subhead)
                                        .foregroundStyle(StrandPalette.textPrimary)
                                    Text(badge.detail)
                                        .font(StrandFont.footnote)
                                        .foregroundStyle(StrandPalette.textTertiary)
                                }
                            }
                        }
                    }
                }
            }

            Spacer(minLength: 12)

            Button(action: onDone) {
                Text("Done")
                    .font(StrandFont.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
            .tint(StrandPalette.accent)
        }
        .padding(28)
    }

    private func summaryTile(_ title: String, _ value: String) -> some View {
        NoopCard(padding: 18, tint: StrandPalette.effortColor) {
            VStack(alignment: .leading, spacing: 8) {
                Text(title.uppercased())
                    .font(StrandFont.overline)
                    .tracking(StrandFont.overlineTracking)
                    .foregroundStyle(StrandPalette.textSecondary)
                Text(value)
                    .font(StrandFont.number(24))
                    .foregroundStyle(StrandPalette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity)
    }

    private func durationString(_ duration: Double?) -> String {
        let total = max(0, Int(duration ?? 0))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
            : String(format: "%d:%02d", minutes, seconds)
    }

    private func zoneDuration(_ seconds: Int) -> String {
        let minutes = seconds / 60
        let remainder = seconds % 60
        return minutes > 0 ? String(format: "%d:%02d", minutes, remainder) : "\(remainder)s"
    }

    private func barWidth(total: Int, seconds: Int, maxWidth: CGFloat) -> CGFloat {
        guard total > 0 else { return 0 }
        return maxWidth * CGFloat(seconds) / CGFloat(total)
    }
}

private func liveHeroRow(
    leftTitle: String,
    leftValue: String,
    leftDetail: String,
    rightTitle: String,
    rightValue: String,
    rightTint: Color
) -> some View {
    HStack(spacing: NoopMetrics.gap) {
        liveHeroStat(title: leftTitle, value: leftValue, detail: leftDetail, tint: StrandPalette.textPrimary)
        liveHeroStat(title: rightTitle, value: rightValue, detail: "", tint: rightTint)
    }
}

private func liveHeroStat(title: String, value: String, detail: String, tint: Color) -> some View {
    NoopCard(padding: 18, tint: tint) {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(StrandFont.overline)
                .tracking(StrandFont.overlineTracking)
                .foregroundStyle(StrandPalette.textSecondary)
            Text(value)
                .font(StrandFont.number(28))
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(detail)
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textTertiary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .frame(maxWidth: .infinity)
}
