import SwiftUI
import StrandAnalytics
import StrandDesign
import WhoopStore

// MARK: - Planned sessions (spec 028)
//
// The shared "Planned" section for Lift Log and Workouts: the dated commitments of the
// `scheduledSession` ledger with their reconcile answers. One component serves both screens and
// both iPhone layouts so the states and actions can never drift — the same rows, the same pills,
// the same menu on every surface.

/// One scheduled session: its day, title, status and the wearer actions.
private struct ScheduledSessionRowView: View {
    let entry: ResolvedScheduled
    let canStart: Bool
    let start: () -> Void
    let markDone: () -> Void
    let move: () -> Void
    let skipOrResume: () -> Void
    let remove: () -> Void

    var body: some View {
        HStack(spacing: MovaMetrics.gap) {
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.session.title.isEmpty
                     ? String(localized: "Scheduled session") : entry.session.title)
                    .font(StrandFont.headline)
                    .foregroundStyle(StrandPalette.textPrimary)
                Text(caption)
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            PlannedStatusPill(status: entry.effectiveStatus, overdue: entry.isOverdue)

            if entry.effectiveStatus.isOpen, canStart {
                Button(String(localized: "Start"), action: start)
                    .buttonStyle(MovaButtonStyle(.secondary))
                    .accessibilityLabel(String(localized: "Start this session"))
            }
        }
        .contextMenu {
            if entry.effectiveStatus.isOpen {
                if canStart { Button(String(localized: "Start"), action: start) }
                Button(String(localized: "Mark done"), action: markDone)
                Button(String(localized: "Move…"), action: move)
                Button(String(localized: "Skip"), action: skipOrResume)
            } else if entry.session.status == .skipped {
                Button(String(localized: "Put back on plan"), action: skipOrResume)
            }
            Button(String(localized: "Remove"), role: .destructive, action: remove)
        }
    }

    /// "Wed 17 · moved from Mon 15" / "Today" — the day plus the move note when there is one.
    private var caption: String {
        var text = Self.dayFormatter.string(from: Self.dayDate(entry.session.day))
        if let from = entry.session.movedFrom {
            text += " · " + String(localized: "moved from") + " "
                + Self.dayFormatter.string(from: Self.dayDate(from))
        }
        return text
    }

    /// Today/Tomorrow read as words; other days as "Tue 16". Device-locale, never the stored key.
    private static func dayDate(_ day: String) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
              let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
        else { return Date() }
        return date
    }

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .none
        f.doesRelativeDateFormatting = true
        return f
    }()
}

/// The status pill: Planned / Moved / Skipped / Done, or Missed for an overdue open entry.
private struct PlannedStatusPill: View {
    let status: ScheduledSession.Status
    let overdue: Bool

    var body: some View {
        Text(label)
            .font(StrandFont.caption)
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tint.opacity(0.15), in: Capsule())
    }

    private var label: String {
        if overdue { return String(localized: "Missed") }
        switch status {
        case .planned: return String(localized: "Planned")
        case .moved: return String(localized: "Moved")
        case .skipped: return String(localized: "Skipped")
        case .done: return String(localized: "Done")
        }
    }

    private var tint: Color {
        if overdue { return StrandPalette.statusCritical }
        switch status {
        case .planned, .moved: return StrandPalette.effortColor
        case .skipped: return StrandPalette.textSecondary
        case .done: return StrandPalette.statusPositive
        }
    }
}

/// The Planned section: section header + one row per scheduled session. `entries` arrives
/// already reconciled and ordered; `onChanged` reloads after every write.
struct PlannedSessionsSection: View {
    let entries: [ResolvedScheduled]
    /// Saved programs — an entry's Start looks its program up here; a deleted program's row
    /// keeps its snapshot title but can no longer start.
    let programs: [LiftProgramRow]
    /// Runs a program through the session engine — nil on surfaces without a live lift session
    /// (WorkoutsView, the Mac), where Start simply isn't offered.
    let startProgram: ((LiftProgramRow) async -> Void)?
    /// The section overline, e.g. "Next 14 days".
    let overline: LocalizedStringKey
    let onChanged: () async -> Void

    @EnvironmentObject private var repo: Repository
    /// The entry being moved (nil = the move sheet is closed).
    @State private var moving: ResolvedScheduled?

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.gap) {
            header
            ForEach(entries) { entry in
                MovaCard {
                    ScheduledSessionRowView(
                        entry: entry,
                        canStart: entry.session.status.isOpen && startProgram != nil
                            && program(for: entry) != nil,
                        start: { Task { await startSession(entry) } },
                        markDone: { Task { try? await repo.completeScheduled(id: entry.session.id); await onChanged() } },
                        move: { moving = entry },
                        skipOrResume: {
                            Task {
                                if entry.session.status == .skipped {
                                    try? await repo.resumeScheduled(id: entry.session.id)
                                } else {
                                    try? await repo.skipScheduled(id: entry.session.id)
                                }
                                await onChanged()
                            }
                        },
                        remove: {
                            Task { try? await repo.deleteScheduled(id: entry.session.id); await onChanged() }
                        }
                    )
                }
            }
        }
        .sheet(item: $moving) { entry in
            MoveSessionSheet(title: entry.session.title, day: entry.session.day) { day in
                try? await repo.moveScheduled(id: entry.session.id, toDay: day)
                await onChanged()
            }
        }
    }

    /// Neo uses its section title chrome; classic and the Mac use `SectionHeader`.
    @ViewBuilder private var header: some View {
        #if os(iOS)
        if NeoDesign.enabled {
            NeoSectionTitle("Planned", note: String(localized: "Upcoming"))
        } else {
            SectionHeader("Planned", overline: overline)
        }
        #else
        SectionHeader("Planned", overline: overline)
        #endif
    }

    private func program(for entry: ResolvedScheduled) -> LiftProgramRow? {
        programs.first { $0.id == entry.session.programId }
    }

    /// Start runs the program the row names — through the same path as a program's own Start, so
    /// the finished session lands as a liftSession + workout pair that the reconcile then counts.
    private func startSession(_ entry: ResolvedScheduled) async {
        guard let program = program(for: entry) else { return }
        await startProgram?(program)
    }
}

/// The date sheet shared by schedule and move: pick a day, hand back its `yyyy-MM-dd` key.
struct ScheduleDaySheet: View {
    let title: String
    let heading: LocalizedStringKey
    /// The day the picker opens on (a session's current day when moving).
    let initialDay: String?
    let save: (String) async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var picked: Date

    init(title: String, heading: LocalizedStringKey, initialDay: String? = nil,
         save: @escaping (String) async -> Void) {
        self.title = title
        self.heading = heading
        self.initialDay = initialDay
        self.save = save
        _picked = State(initialValue: Self.date(for: initialDay) ?? Date())
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: MovaMetrics.gap) {
                Text(title)
                    .font(StrandFont.headline)
                    .foregroundStyle(StrandPalette.textPrimary)
                DatePicker(String(localized: "Day"), selection: $picked, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .labelsHidden()
            }
            .padding()
            .navigationTitle(heading)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Schedule")) {
                        let day = Plans.dayKey(at: Int(picked.timeIntervalSince1970),
                                               zoneId: TimeZone.current.identifier)
                        Task { await save(day); dismiss() }
                    }
                }
            }
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        #endif
    }

    private static func date(for day: String?) -> Date? {
        guard let day else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
}

/// The move sheet — a schedule sheet retitled.
private struct MoveSessionSheet: View {
    let title: String
    let day: String
    let save: (String) async -> Void

    var body: some View {
        ScheduleDaySheet(title: title, heading: "Move to…", initialDay: day, save: save)
    }
}
