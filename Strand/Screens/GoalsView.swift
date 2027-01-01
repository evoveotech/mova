import SwiftUI
import StrandAnalytics
import StrandDesign
import WhoopStore

/// Goals (spec 027) — the weekly saved-workout target, Swift twin of Android's `GoalsScreen`.
///
/// Feature 008 shipped Android-only; this is the Apple surface. Every decision mirrors the Kotlin
/// screen: goals sorted active-before-paused, the week label Monday–Sunday in the goal's STORED
/// zone, the same result lines, and the counted/excluded disclosure added on top (the legibility
/// upgrade — which rows made the number, and why others did not).
///
/// One screen serves all three shells: macOS sidebar (classic), iPhone classic More row, iPhone
/// Neo tile — `NeoDesign.enabled` picks the page chrome (`neoBlock` cards vs `StrandCard`s),
/// the data and actions are identical.
struct GoalsView: View {
    @EnvironmentObject var repo: Repository

    @State private var goals: [TrackedWorkoutGoal]? = nil   // nil = still loading
    @State private var loadError = false
    @State private var workouts: [WorkoutRow] = []
    @State private var workoutsError = false
    @State private var busy = false
    @State private var actionError = false
    /// Editing target: `id == 0` creates a goal, otherwise edits the goal with this id.
    @State private var editing: GoalEdit? = nil
    @State private var deleting: TrackedWorkoutGoal? = nil

    private struct GoalEdit: Identifiable {
        /// Stable identity for `.sheet(item:)` — the goal's store id, or 0 for create.
        var id: Int64
    }

    var body: some View {
        layout
            .task(id: repo.refreshSeq) { await load() }
            .sheet(item: $editing) { edit in
                GoalEditorSheet(
                    existing: goals?.first { $0.goal.id == edit.id },
                    busy: busy,
                    actionError: actionError,
                    onDismiss: { if !busy { editing = nil } },
                    onSave: { minimum in change { try await saveGoal(id: edit.id, minimum: minimum) } }
                )
            }
            .alert(String(localized: "Delete this goal?"), isPresented: deletingAlert) {
                Button(String(localized: "Delete"), role: .destructive) {
                    if let goal = deleting { change { try await repo.deleteGoal(id: goal.goal.id) } }
                }
                Button(String(localized: "Cancel"), role: .cancel) { deleting = nil }
            } message: {
                Text(actionError
                     ? String(localized: "Couldn't update your goal. Try again.")
                     : String(localized: "The goal and its history will be removed. Your saved workouts will stay in Workout history."))
            }
    }

    @ViewBuilder private var layout: some View {
        #if os(iOS)
        if NeoDesign.enabled { neoScreen } else { classicScreen }
        #else
        classicScreen
        #endif
    }

    /// The goal's week label ("Nov 3–Nov 9") — Monday through Sunday resolved in the goal's stored
    /// zone, matching Android's `weekLabel` (`monday … monday.plusDays(6)`).
    private func weekLabel(_ week: GoalWeek, zoneId: String) -> String {
        var format = Date.FormatStyle.dateTime.month(.abbreviated).day()
        format.timeZone = TimeZone(identifier: zoneId) ?? .current
        format.locale = Locale.autoupdatingCurrent
        let monday = Date(timeIntervalSince1970: TimeInterval(week.startMs) / 1000)
        // `endMs` is exclusive (next Monday 00:00); minus 1ms lands inside Sunday, DST-safe.
        let sunday = Date(timeIntervalSince1970: TimeInterval(week.endMs - 1) / 1000)
        return "\(monday.formatted(format))–\(sunday.formatted(format))"
    }

    /// Day-of-workout label for disclosure rows — medium date in the goal's zone.
    private func dayLabel(_ startTs: Int64, zoneId: String) -> String {
        var format = Date.FormatStyle.dateTime.month(.abbreviated).day()
        format.timeZone = TimeZone(identifier: zoneId) ?? .current
        format.locale = Locale.autoupdatingCurrent
        return Date(timeIntervalSince1970: TimeInterval(startTs)).formatted(format)
    }

    // MARK: - Loading + actions

    private func load() async {
        do {
            let rows = await repo.workoutRows()
            workouts = rows
            workoutsError = false
            goals = try await repo.trackedGoals()
            loadError = false
        } catch {
            loadError = true
        }
    }

    /// Serialised mutation wrapper — mirrors Kotlin's `change { }` (busy guard + error flag + reload).
    private func change(_ action: @escaping () async throws -> Void) {
        guard !busy else { return }
        busy = true
        actionError = false
        Task {
            do { try await action() } catch { actionError = true }
            deleting = nil
            editing = nil
            busy = false
            await load()
        }
    }

    private func saveGoal(id: Int64, minimum: Int) async throws {
        if id == 0 {
            try await repo.createGoal(minimum: minimum)
        } else {
            _ = try await repo.editGoalMinimum(id: id, minimum: minimum)
        }
    }

    private var deletingAlert: Binding<Bool> {
        Binding(get: { deleting != nil }, set: { if !$0 && !busy { deleting = nil } })
    }

    // MARK: - Page chrome

    #if os(iOS)
    private var neoScreen: some View {
        ScreenScaffold(title: "Goals", topBackground: liquidScaffoldSky()) {
            pageContent(neo: true)
        }
    }
    #endif

    private var classicScreen: some View {
        ScreenScaffold(title: "Goals",
                       subtitle: "Set your own weekly target for saved workouts.",
                       topBackground: liquidScaffoldSky()) {
            pageContent(neo: false)
        }
    }

    @ViewBuilder
    private func pageContent(neo: Bool) -> some View {
        VStack(alignment: .leading, spacing: neo ? MovaMetrics.space3 : MovaMetrics.sectionSpacing) {
            MovaButton("Create goal", systemImage: "plus", fullWidth: true) {
                actionError = false
                editing = GoalEdit(id: 0)
            }
            .disabled(goals == nil || loadError || busy)

            if loadError {
                GoalStateText(String(localized: "Couldn't load your goals. Reopen this screen to try again."))
            } else if goals == nil {
                GoalStateText(String(localized: "Loading…"))
            } else if goals!.isEmpty {
                GoalStateText(String(localized: "Set your own weekly target for saved workouts."))
            }
            if actionError {
                GoalStateText(String(localized: "Couldn't update your goal. Try again."))
            }

            // Kotlin: `compareBy { it.paused }` — active goals first, paused ones under their own heading.
            let ordered = (goals ?? []).sorted { $0.paused && !$1.paused }
            ForEach(Array(ordered.enumerated()), id: \.element.goal.id) { index, tracked in
                if index == 0 || ordered[index - 1].paused != tracked.paused {
                    Text(tracked.paused ? "Paused goals" : "Active goals")
                        .font(neo ? NeoStyle.sectionTitle : StrandFont.rounded(15, weight: .semibold))
                        .foregroundStyle(StrandPalette.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                }
                goalCard(tracked, neo: neo)
            }
        }
    }

    @ViewBuilder
    private func goalCard(_ tracked: TrackedWorkoutGoal, neo: Bool) -> some View {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let week = Goals.goalWeek(at: nowMs, zoneId: tracked.goal.zoneId)
        let target = tracked.targets.filter { $0.effectiveAt <= week.startMs }.max { $0.effectiveAt < $1.effectiveAt }
        let next = tracked.targets.first { $0.effectiveAt == week.endMs }
        let card = VStack(alignment: .leading, spacing: MovaMetrics.space2) {
            HStack {
                Text("Saved workouts per week")
                    .font(neo ? NeoStyle.name : StrandFont.rounded(17, weight: .semibold))
                    .foregroundStyle(StrandPalette.textPrimary)
                Spacer(minLength: 0)
                // FR-003 twin of the Android GoalsScreen "View details" affordance: explains how the
                // weekly count is derived, with this week's observed count, zone and partial-week note.
                MetricExplanationAction(
                    metric: .sessionCount,
                    context: goalExplanationContext(tracked: tracked, week: week, nowMs: nowMs))
            }
            if let target {
                Text("Target · at least \(target.minimum) workouts per week")
                    .font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
            }
            GoalStateText(weekLabel(week, zoneId: tracked.goal.zoneId))
            if tracked.paused { GoalStateText(String(localized: "Goal paused")) }
            progressLines(tracked, week: week, nowMs: nowMs)
            Divider().overlay(StrandPalette.hairline)
            GoalStateText(String(localized: "Source: \(String(localized: "Workout history")) · \(tracked.goal.zoneId)"))
            if let next {
                GoalStateText(String(localized: "Next week · at least \(next.minimum) workouts per week"))
            }
            GoalButtonRow {
                MovaButton("Edit target", kind: .secondary) {
                    actionError = false
                    editing = GoalEdit(id: tracked.goal.id)
                }
                MovaButton(tracked.paused ? "Resume" : "Pause", kind: .secondary) {
                    change { try await repo.setGoalPaused(id: tracked.goal.id, paused: !tracked.paused) }
                }
                MovaButton("Delete", kind: .secondary) {
                    actionError = false
                    deleting = tracked
                }
            }
        }
        if neo {
            card.neoBlock(.effort)
        } else {
            card.padding(MovaMetrics.cardPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frostedCardSurface()
        }
    }

    /// The ⓘ context for the goal card (Android GoalsScreen `MetricReadingDetail` binding): this
    /// week's observed count, the week + zone as the period, the Workout-history source and the
    /// counting rule, plus the partial-week limitation note when it applies.
    private func goalExplanationContext(tracked: TrackedWorkoutGoal, week: GoalWeek,
                                        nowMs: Int64) -> MetricExplanationContext {
        let targets = tracked.targets.map { GoalTargetPoint(effectiveAtMs: $0.effectiveAt, minimum: $0.minimum) }
        let spans = tracked.intervals.map { GoalTrackingSpan(startedAtMs: $0.startedAt, endedAtMs: $0.endedAt) }
        let points = workouts.map { GoalWorkoutPoint(startTs: Int64($0.startTs), endTs: Int64($0.endTs)) }
        let progress = Goals.goalProgress(targets: targets, spans: spans, week: week,
                                          nowMs: nowMs, workouts: points)
        var c = MetricExplanationContext()
        c.title = String(localized: "Saved workouts per week")
        c.value = progress.observed > 0 ? "\(progress.observed)" : nil
        c.period = "\(weekLabel(week, zoneId: tracked.goal.zoneId)) · \(tracked.goal.zoneId)"
        c.method = .calculated
        c.source = String(localized: "Workout history")
        c.methodDetail = String(localized: "Completed workouts count once in the week they started. Matching copies are combined in Workout history. Only workouts started while the goal was active count. Unrecorded workouts cannot be counted.")
        c.availability = progress.observed > 0 ? .available : .missing
        if progress.partial {
            c.limitation = String(localized: progress.tracked
                                  ? "Goal tracked for part of this week"
                                  : "Goal paused throughout this week")
        }
        return c
    }

    /// The progress + counted/excluded disclosure for `week`. Mirrors `CurrentGoalProgress` +
    /// the `GoalProgressDetails` lines, then adds the legibility rows on top.
    @ViewBuilder
    private func progressLines(_ tracked: TrackedWorkoutGoal, week: GoalWeek, nowMs: Int64) -> some View {
        if workoutsError {
            GoalStateText(String(localized: "Couldn't load Workout history. Reopen this screen to try again."))
        } else {
            let targets = tracked.targets.map { GoalTargetPoint(effectiveAtMs: $0.effectiveAt, minimum: $0.minimum) }
            let spans = tracked.intervals.map { GoalTrackingSpan(startedAtMs: $0.startedAt, endedAtMs: $0.endedAt) }
            let points = workouts.map { GoalWorkoutPoint(startTs: Int64($0.startTs), endTs: Int64($0.endTs)) }
            let progress = Goals.goalProgress(targets: targets, spans: spans, week: week, nowMs: nowMs, workouts: points)
            if progress.observed > 0 {
                Text("\(progress.observed) saved workouts counted")
                    .font(StrandFont.rounded(17, weight: .bold))
                    .foregroundStyle(StrandPalette.textPrimary)
            }
            if progress.minimum > 0 {
                ProgressView(value: min(1, Double(progress.observed) / Double(progress.minimum)))
                    .tint(StrandPalette.accent)
            }
            if progress.open { GoalStateText(String(localized: "Week in progress")) }
            if progress.partial {
                GoalStateText(String(localized: progress.tracked
                                     ? "Goal tracked for part of this week"
                                     : "Goal paused throughout this week"))
            }
            switch progress.result {
            case .noRecords: GoalStateText(String(localized: "No qualifying workout records"))
            case .met: GoalStateText(String(localized: "Target met"))
            case .missed: GoalStateText(String(localized: "Target missed based on saved workouts"))
            case .open, .partial: EmptyView()
            }
            if progress.open && progress.observed > 0 && progress.tracked {
                let remaining = max(0, progress.minimum - progress.observed)
                GoalStateText(String(localized: "\(remaining) remaining"))
            }
            countedDisclosure(spans: spans, week: week, nowMs: nowMs, zoneId: tracked.goal.zoneId)
        }
    }

    /// The disclosure (spec 027 FR-04): which retained workouts counted this week, and which
    /// in-week rows did not — with the first predicate each failed. `outsideWeek` rows are the
    /// trivial reason (the whole of history), so the list only shows rows inside THIS week.
    @ViewBuilder
    private func countedDisclosure(spans: [GoalTrackingSpan], week: GoalWeek, nowMs: Int64, zoneId: String) -> some View {
        let rows = disclosureRows(spans: spans, week: week, nowMs: nowMs, zoneId: zoneId)
        if !rows.isEmpty {
            Text("Counted this week")
                .font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                .accessibilityAddTraits(.isHeader)
            ForEach(Array(rows.enumerated()), id: \.offset) { _, line in
                GoalStateText(line)
            }
        }
    }

    /// The resolved label lines for `countedDisclosure`, computed outside the ViewBuilder so the
    /// partition + row lookup stay plain code.
    private func disclosureRows(spans: [GoalTrackingSpan], week: GoalWeek, nowMs: Int64, zoneId: String) -> [String] {
        let points = workouts.map { GoalWorkoutPoint(startTs: Int64($0.startTs), endTs: Int64($0.endTs)) }
        let partition = Goals.goalWorkoutPartition(spans: spans, week: week, nowMs: nowMs, workouts: points)
        // Points carry no sport; map them back to their retained row by (start,end) — the pair is
        // unique post-dedup (identical pairs would BE the same bout, collapsed upstream).
        var bySpan: [String: WorkoutRow] = [:]
        for row in workouts { bySpan["\(row.startTs)-\(row.endTs)"] = row }
        func sport(_ point: GoalWorkoutPoint) -> String {
            bySpan["\(point.startTs)-\(point.endTs)"].map { WorkoutSource.displaySport($0.sport) } ?? ""
        }
        var lines: [String] = []
        for point in partition.counted.sorted(by: { $0.startTs < $1.startTs }) {
            lines.append("\(sport(point)) · \(dayLabel(point.startTs, zoneId: zoneId))")
        }
        for row in partition.excluded
            .filter({ let began = $0.workout.startTs * 1000; return began >= week.startMs && began < week.endMs })
            .sorted(by: { $0.workout.startTs < $1.workout.startTs }) {
            lines.append("\(sport(row.workout)) · \(dayLabel(row.workout.startTs, zoneId: zoneId)) — \(exclusionLabel(row.reason))")
        }
        return lines
    }

    private func exclusionLabel(_ reason: GoalExclusion) -> String {
        switch reason {
        case .zeroDuration: String(localized: "no duration recorded")
        case .unfinishedOrFuture: String(localized: "not finished yet")
        case .outsideTracking: String(localized: "goal wasn't tracking")
        case .outsideWeek: String(localized: "outside this week")
        }
    }
}

/// One quiet secondary line in a goal card — Kotlin's `GoalText`.
private struct GoalStateText: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
    }
}

/// The action row — the buttons wrap on narrow widths (Compose `FlowRow` twin).
private struct GoalButtonRow<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        FlowLayoutCompat(spacing: MovaMetrics.space2) { content() }
    }
}

/// Create/edit sheet — mirrors Android's `GoalEditor` AlertDialog (target input + period rules).
private struct GoalEditorSheet: View {
    let existing: TrackedWorkoutGoal?
    let busy: Bool
    let actionError: Bool
    let onDismiss: () -> Void
    let onSave: (Int) -> Void

    @State private var input = ""

    private var minimum: Int? {
        let trimmed = input.trimmingCharacters(in: .whitespaces)
        guard let value = Int(trimmed), value > 0 else { return nil }
        return value
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                Text("Saved workouts per week").font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                Text("Weeks run Monday through Sunday in the time zone saved when you create the goal.")
                    .font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                if existing != nil {
                    Text("The new target starts next Monday.")
                        .font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                }
                TextField(String(localized: "Minimum workouts"), text: $input)
                    .textFieldStyle(.roundedBorder)
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
                if !input.isEmpty && minimum == nil {
                    Text("Enter a positive whole number.")
                        .font(NeoStyle.caption).foregroundStyle(StrandPalette.statusCritical)
                }
                if actionError {
                    Text("Couldn't update your goal. Try again.")
                        .font(NeoStyle.caption).foregroundStyle(StrandPalette.statusCritical)
                }
                Spacer(minLength: 0)
            }
            .padding(MovaMetrics.space4)
            .navigationTitle(existing == nil ? String(localized: "Create goal") : String(localized: "Edit target"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel")) { onDismiss() }.disabled(busy)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Save")) {
                        if let minimum { onSave(minimum) }
                    }
                    .disabled(minimum == nil || busy)
                }
            }
            .onAppear {
                input = existing?.targets.max { $0.effectiveAt < $1.effectiveAt }?.minimum.description ?? ""
            }
        }
    }
}

/// Wraps children like Compose `FlowRow` — a simple left-packed wrap.
private struct FlowLayoutCompat: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width { x = 0; y += rowH + spacing; rowH = 0 }
            x += size.width + spacing
            rowH = max(rowH, size.height)
        }
        return CGSize(width: width, height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: .unspecified)
            x += size.width + spacing
            rowH = max(rowH, size.height)
        }
    }
}
