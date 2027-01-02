import SwiftUI
import Foundation
import StrandDesign
import StrandAnalytics
import WhoopStore

// MARK: - Medications (spec 044)
//
// The on-device medication plan + dose log. "Nobody glancing at my lock screen learns what I
// take" — the plan lives here, the reminder that fires is a generic "Time for your dose"
// notification that names nothing (FR-03), and tapping it lands back on this page.
//
// Data path: the plan rows are ordinary mutable records under `mova-medication`; each
// scheduled instant materializes a `pending` dose the wearer confirms taken/skipped
// (FR-05). Deleting a plan keeps its dose rows — the honest record outlives the plan
// (FR-07). This page is deliberately NOT medical software: it records what you tell it and
// reminds you when you asked; it never advises.
//
// Kotlin twin: `MedicationScreen` (com.mova.ui) over `MedicationStore`.

extension MedicationRow: Identifiable {}
extension MedicationDoseRow: Identifiable {}

struct MedicationsView: View {
    @EnvironmentObject var repo: Repository

    @State private var meds: [MedicationRow] = []
    @State private var windowDoses: [MedicationDoseRow] = []
    @State private var loaded = false
    /// The plan being edited (nil = none); `adding` opens the same sheet for a new plan.
    @State private var editing: MedicationRow?
    @State private var adding = false
    @State private var confirmingDelete: MedicationRow?

    var body: some View {
        page
        .task(id: repo.refreshSeq) { await load() }
        .sheet(isPresented: $adding) {
            MedicationEditorView(existing: nil, onSave: { await save($0) })
        }
        .sheet(item: $editing) { med in
            MedicationEditorView(existing: med, onSave: { await save($0) })
        }
        .alert(String(localized: "Delete this medication?"), isPresented: deletePresented) {
            Button(String(localized: "Delete plan"), role: .destructive) {
                if let med = confirmingDelete { Task { await delete(med) } }
            }
            Button(String(localized: "Keep it"), role: .cancel) {}
        } message: {
            Text("Reminders stop and the plan is removed. The doses you already marked stay in your log.")
        }
    }

    private var deletePresented: Binding<Bool> {
        Binding(get: { confirmingDelete != nil }, set: { if !$0 { confirmingDelete = nil } })
    }

    // MARK: - Page

    @ViewBuilder private var page: some View {
        #if os(iOS)
        if NeoDesign.enabled { neoPage } else { classicPage }
        #else
        classicPage
        #endif
    }

    #if os(iOS)
    private var neoPage: some View {
        ScreenScaffold(title: "Medications", onRefresh: { await load() }, lazy: true) {
            LazyVStack(alignment: .leading, spacing: MovaMetrics.space3) { content }
        }
    }
    #endif

    private var classicPage: some View {
        ScreenScaffold(
            title: "Medications",
            subtitle: "Your plan and dose log — the reminder names nothing.",
            onRefresh: { await load() },
            lazy: true
        ) {
            VStack(alignment: .leading, spacing: MovaMetrics.sectionGap) { content }
        }
    }

    /// The card list both pages share (the scaffold skins it; content is platform-neutral).
    @ViewBuilder private var content: some View {
        headerCard
        if !loaded {
            ComingSoon(what: "Reading your plan…", symbol: "pills")
        } else if meds.isEmpty {
            emptyState
        } else {
            ForEach(meds) { med in medicationCard(med) }
        }
        previewCard
        noteFooter
    }

    // MARK: - Header

    private var headerCard: some View {
        MovaCard(tint: StrandPalette.metricCyan) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: "pills.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(StrandPalette.metricCyan)
                        .frame(width: 30, height: 30)
                        .background(StrandPalette.metricCyan.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(countLine).font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                        Text("Stays on \(Platform.deviceNounPhrase) unless you sign in to sync.")
                            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                    }
                    Spacer(minLength: 8)
                }
                Text("A simple plan: name a medicine, set its times, get a reminder. MOVA reminds — it never advises what or when to take. That's between you and your doctor or pharmacist.")
                    .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    adding = true
                } label: {
                    Label("Add medication", systemImage: "plus")
                }
                .buttonStyle(.movaPrimary)
                .accessibilityLabel("Add a medication to your plan")
            }
        }
    }

    /// Whole-phrase variants per count so translators see complete phrases (never stitched plurals).
    private var countLine: String {
        let on = meds.filter(\.enabled).count
        switch meds.count {
        case 0: return String(localized: "No medications yet")
        case 1: return on == 1 ? String(localized: "1 medication · reminders on")
                               : String(localized: "1 medication · paused")
        default:
            if on == meds.count {
                return String(localized: "\(meds.count) medications · all reminding")
            } else if on == 0 {
                return String(localized: "\(meds.count) medications · all paused")
            }
            return String(localized: "\(meds.count) medications · \(on) reminding")
        }
    }

    // MARK: - Per-plan card

    private func medicationCard(_ med: MedicationRow) -> some View {
        MovaCard(tint: med.enabled ? StrandPalette.metricCyan : StrandPalette.textTertiary) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(med.name).font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                        if let dose = med.doseText, !dose.isEmpty {
                            Text(dose).font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                        }
                    }
                    Spacer(minLength: 8)
                    Toggle(isOn: enabledBinding(med)) {
                        Text(med.enabled ? "Reminding" : "Paused")
                            .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                    }
                    .toggleStyle(.switch)
                    .accessibilityLabel(med.enabled ? "Pause reminders" : "Resume reminders")
                }

                Text(scheduleLine(med))
                    .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                todayRow(med)
                recentLine(med)

                HStack(spacing: 10) {
                    Button {
                        editing = med
                    } label: {
                        Label("Edit", systemImage: "pencil")
                    }
                    .buttonStyle(.movaSecondary)
                    Spacer(minLength: 0)
                    Button(role: .destructive) {
                        confirmingDelete = med
                    } label: {
                        Image(systemName: "trash")
                            .font(.subheadline).foregroundStyle(StrandPalette.statusCritical)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Delete this medication (dose history is kept)")
                }
            }
        }
    }

    private func enabledBinding(_ med: MedicationRow) -> Binding<Bool> {
        Binding(
            get: { med.enabled },
            set: { on in Task { await repo.setMedicationEnabled(id: med.id, enabled: on); await load() } }
        )
    }

    /// "08:00 · 20:00 — every day" / "08:00 — Mon · Wed · Fri" (+ "until 2025-01-31" when bounded).
    private func scheduleLine(_ med: MedicationRow) -> String {
        let times = MedicationSchedule.parseTimes(med.timesJson)
            .map { String(format: "%02d:%02d", $0.hour, $0.minute) }.joined(separator: " · ")
        let days = MedicationSchedule.parseWeekdays(med.weekdaysJson)
        let daysText = days.isEmpty
            ? String(localized: "every day")
            : days.sorted().map { Self.isoDayNames[$0] ?? "?" }.joined(separator: " · ")
        var line = times.isEmpty ? daysText : "\(times) — \(daysText)"
        if let end = med.endDay { line += " · " + String(localized: "until \(end)") }
        return line
    }

    /// ISO weekday (1=Mon…7=Sun) → short name, in locale order for the display join.
    /// `fileprivate` — `MedicationEditorView` (same file) reads it for the weekday chips.
    static let isoDayNames: [Int: String] = [
        1: String(localized: "Mon"), 2: String(localized: "Tue"), 3: String(localized: "Wed"),
        4: String(localized: "Thu"), 5: String(localized: "Fri"), 6: String(localized: "Sat"),
        7: String(localized: "Sun"),
    ]

    // MARK: - Today's doses + recent adherence

    /// The local [startOfToday, startOfTomorrow) window both reads share.
    private static func todayWindow(now: Date = Date()) -> (from: Int, to: Int) {
        let start = Calendar.current.startOfDay(for: now)
        let end = Calendar.current.date(byAdding: .day, value: 1, to: start)!
        return (Int(start.timeIntervalSince1970), Int(end.timeIntervalSince1970))
    }

    private func dosesToday(_ med: MedicationRow) -> [MedicationDoseRow] {
        let (from, to) = Self.todayWindow()
        return windowDoses.filter { $0.medicationId == med.id && $0.scheduledFor >= from && $0.scheduledFor < to }
    }

    /// "Today:" — each scheduled slot as a status chip; pending slots offer Take / Skip (FR-05).
    private func todayRow(_ med: MedicationRow) -> some View {
        let doses = dosesToday(med)
        return VStack(alignment: .leading, spacing: 6) {
            Text("Today").font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
            if doses.isEmpty {
                Text("No doses scheduled today.")
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
            } else {
                ForEach(doses) { dose in doseRow(dose) }
            }
        }
    }

    private func doseRow(_ dose: MedicationDoseRow) -> some View {
        HStack(spacing: 10) {
            Text(Self.timeFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(dose.scheduledFor))))
                .font(StrandFont.subhead.monospacedDigit())
                .foregroundStyle(StrandPalette.textPrimary)
                .frame(width: 64, alignment: .leading)
            switch dose.status {
            case MedicationDoseRow.Status.taken.rawValue:
                Label("Taken", systemImage: "checkmark.circle.fill")
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.statusPositive)
            case MedicationDoseRow.Status.skipped.rawValue:
                Label("Skipped", systemImage: "minus.circle.fill")
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
            default:
                Label("Due", systemImage: "circle")
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.statusWarning)
                Spacer(minLength: 0)
                Button { Task { await mark(dose, taken: true) } } label: {
                    Text("Take")
                }
                .buttonStyle(.movaSecondary)
                .controlSize(.small)
                Button { Task { await mark(dose, taken: false) } } label: {
                    Text("Skip")
                }
                .buttonStyle(.movaSecondary)
                .controlSize(.small)
            }
        }
        .accessibilityElement(children: .contain)
    }

    /// "Recent: 4 taken · 1 skipped" over the materialized lookback window — the adherence
    /// glance (marks only; pending rows are un-acted, not failures).
    private func recentLine(_ med: MedicationRow) -> some View {
        let (from, _) = Self.todayWindow()
        let recent = windowDoses.filter {
            $0.medicationId == med.id && $0.scheduledFor < from && $0.status != MedicationDoseRow.Status.pending.rawValue
        }
        let taken = recent.filter { $0.status == MedicationDoseRow.Status.taken.rawValue }.count
        let skipped = recent.filter { $0.status == MedicationDoseRow.Status.skipped.rawValue }.count
        guard taken + skipped > 0 else { return AnyView(EmptyView()) }
        return AnyView(
            Text("Recent: \(taken) taken · \(skipped) skipped")
                .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
        )
    }

    // MARK: - Reminder preview (FR-03 made visible)

    private var previewCard: some View {
        MovaCard(tint: StrandPalette.textTertiary) {
            VStack(alignment: .leading, spacing: 10) {
                Label("What the reminder says", systemImage: "bell.badge")
                    .font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                Text("Medication reminder — Time for your dose.")
                    .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                Text("Deliberately generic: the notification never names a medicine, a dose, or a count — anyone who sees your lock screen learns nothing. Tapping it opens this page. These reminders are health-relevant, so quiet hours never silence them.")
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var noteFooter: some View {
        Text("Your plan and dose log stay on \(Platform.deviceNounPhrase) unless you sign in to sync. MOVA records what you tell it — it never advises about medication.")
            .font(StrandFont.footnote)
            .foregroundStyle(StrandPalette.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var emptyState: some View {
        MovaCard {
            VStack(alignment: .leading, spacing: 8) {
                Label("No medications yet", systemImage: "pills")
                    .font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                Text("Add a medicine with its times and MOVA reminds you — privately, right on \(Platform.deviceNounPhrase).")
                    .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Loads & writes

    private func load() async {
        await repo.syncMedicationDoses()
        meds = await repo.medications()
        // Read the same window the materializer covers (lookback 3d → horizon 3d) so the
        // "recent adherence" line and today's slots come from one pass.
        let now = Int(Date().timeIntervalSince1970)
        windowDoses = await repo.medicationDoses(from: now - 3 * 86_400, to: now + 3 * 86_400)
        loaded = true
    }

    private func save(_ row: MedicationRow) async {
        _ = await repo.saveMedication(row)
        await load()
    }

    private func delete(_ med: MedicationRow) async {
        _ = await repo.deleteMedication(id: med.id)
        await load()
    }

    private func mark(_ dose: MedicationDoseRow, taken: Bool) async {
        if taken { _ = await repo.markDoseTaken(id: dose.id) }
        else { _ = await repo.markDoseSkipped(id: dose.id) }
        await load()
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .none
        f.timeStyle = .short
        return f
    }()
}

// MARK: - Editor sheet

/// Add/edit a plan. Times are a set of "HH:MM" wall-clock slots (at least one); weekday chips
/// pick ISO days — none selected means EVERY day (the schedule encoding's own semantics,
/// FR-02). `endDay` is optional; unset runs until the plan is paused or deleted.
private struct MedicationEditorView: View {
    let existing: MedicationRow?
    let onSave: (MedicationRow) async -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var doseText: String
    @State private var times: [Date]
    @State private var weekdays: Set<Int>
    @State private var start: Date
    @State private var hasEnd: Bool
    @State private var end: Date

    init(existing: MedicationRow?, onSave: @escaping (MedicationRow) async -> Void) {
        self.existing = existing
        self.onSave = onSave
        let now = Date()
        _name = State(initialValue: existing?.name ?? "")
        _doseText = State(initialValue: existing?.doseText ?? "")
        _times = State(initialValue: MedicationEditorView.decodeTimes(existing?.timesJson))
        _weekdays = State(initialValue: MedicationSchedule.parseWeekdays(existing?.weekdaysJson ?? "[]"))
        _start = State(initialValue: MedicationEditorView.decodeDay(existing?.startDay) ?? now)
        _hasEnd = State(initialValue: existing?.endDay != nil)
        _end = State(initialValue: MedicationEditorView.decodeDay(existing?.endDay) ?? now)
    }

    /// ISO weekday buttons laid out Monday-first (matching SmartAlarmView's order convention).
    private static let weekdayOrder = [1, 2, 3, 4, 5, 6, 7]

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !times.isEmpty
    }

    var body: some View {
        NavigationStack {
            ScreenScaffold(title: existing == nil ? "Add medication" : "Edit medication") {
                VStack(alignment: .leading, spacing: MovaMetrics.gap) {
                    section("Name") {
                        TextField("e.g. Metformin", text: $name)
                            .textFieldStyle(.roundedBorder)
                    }
                    section("Dose (optional)") {
                        TextField("e.g. 500 mg — shown in-app only, never in the reminder", text: $doseText)
                            .textFieldStyle(.roundedBorder)
                    }
                    section("Times") {
                        ForEach(Array(times.enumerated()), id: \.offset) { i, _ in
                            HStack(spacing: 10) {
                                DatePicker("", selection: timeBinding(i), displayedComponents: .hourAndMinute)
                                    .labelsHidden()
                                Spacer()
                                if times.count > 1 {
                                    Button {
                                        times.remove(at: i)
                                    } label: {
                                        Image(systemName: "minus.circle.fill")
                                            .foregroundStyle(StrandPalette.textTertiary)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("Remove this time")
                                }
                            }
                        }
                        Button {
                            times.append(defaultTime())
                        } label: {
                            Label("Add a time", systemImage: "plus")
                        }
                        .buttonStyle(.movaSecondary)
                    }
                    section("Days") {
                        Text("Pick days, or leave all off for every day.")
                            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                        HStack(spacing: 8) {
                            ForEach(Self.weekdayOrder, id: \.self) { day in
                                Button {
                                    if weekdays.contains(day) { weekdays.remove(day) } else { weekdays.insert(day) }
                                } label: {
                                    Text(MedicationsView.isoDayNames[day] ?? "?")
                                        .font(StrandFont.caption)
                                        .frame(minWidth: 34, minHeight: 30)
                                        .background(weekdays.contains(day) ? StrandPalette.metricCyan.opacity(0.25) : StrandPalette.surfaceRaised, in: Capsule())
                                        .foregroundStyle(weekdays.contains(day) ? StrandPalette.metricCyan : StrandPalette.textSecondary)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Toggle \(MedicationsView.isoDayNames[day] ?? "day")")
                            }
                        }
                    }
                    section("Plan dates") {
                        DatePicker("Starts", selection: $start, displayedComponents: .date)
                        Toggle("Has an end date", isOn: $hasEnd)
                        if hasEnd {
                            DatePicker("Ends", selection: $end, in: start..., displayedComponents: .date)
                        }
                    }
                    Button {
                        let row = buildRow()
                        Task { await onSave(row); dismiss() }
                    } label: {
                        Text(existing == nil ? "Add to plan" : "Save changes")
                    }
                    .buttonStyle(.movaPrimary)
                    .disabled(!canSave)
                    .accessibilityLabel(existing == nil ? "Add this medication" : "Save medication changes")
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        #if os(macOS)
        // A macOS sheet around a ScrollView needs a definite size or rows collapse to the top.
        .frame(width: 500, height: 660)
        #endif
        .background(StrandPalette.surfaceBase)
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
            content()
        }
    }

    private func timeBinding(_ i: Int) -> Binding<Date> {
        Binding(get: { times[i] }, set: { times[i] = $0 })
    }

    /// 08:00 today — the appended slot's sensible default.
    private func defaultTime() -> Date {
        var comps = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        comps.hour = 8; comps.minute = 0
        return Calendar.current.date(from: comps) ?? Date()
    }

    /// Stored "HH:MM" array → today's Dates (DatePicker binds Dates; only h/m matter).
    private static func decodeTimes(_ timesJson: String?) -> [Date] {
        let parsed = (timesJson.map { MedicationSchedule.parseTimes($0) } ?? [])
            .sorted()
        let cal = Calendar.current
        let today = cal.dateComponents([.year, .month, .day], from: Date())
        let dates = parsed.map { t -> Date in
            var comps = today
            comps.hour = t.hour; comps.minute = t.minute
            return cal.date(from: comps) ?? Date()
        }
        return dates.isEmpty ? [cal.date(bySettingHour: 8, minute: 0, second: 0, of: Date()) ?? Date()] : dates
    }

    /// "yyyy-MM-dd" → Date at local noon (noon so a timezone edge can't shift the day).
    private static func decodeDay(_ day: String?) -> Date? {
        guard let day, day.count == 10 else { return nil }
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = .current
        guard let d = f.date(from: day) else { return nil }
        return Calendar.current.date(byAdding: .hour, value: 12, to: d) ?? d
    }

    /// Date → "yyyy-MM-dd" local day key — through `MedicationSchedule.dayKey` so the stored
    /// key and the planner's clipping agree byte-for-byte.
    private static func dayKey(_ date: Date) -> String {
        MedicationSchedule.dayKey(of: Int(date.timeIntervalSince1970), zone: .current)
    }

    private func buildRow() -> MedicationRow {
        let now = Int(Date().timeIntervalSince1970)
        let cal = Calendar.current
        let timeStrings = times.map { t -> String in
            let c = cal.dateComponents([.hour, .minute], from: t)
            return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
        }.sorted()
        // FR-02: plain JSON arrays are the ONLY portable encoding — the Kotlin decoder reads
        // the same bytes.
        let timesJson = String(data: (try? JSONEncoder().encode(timeStrings)) ?? Data("[]".utf8), encoding: .utf8) ?? "[]"
        let weekdaysJson = String(data: (try? JSONEncoder().encode(weekdays.sorted())) ?? Data("[]".utf8), encoding: .utf8) ?? "[]"
        return MedicationRow(
            id: existing?.id ?? UUID().uuidString,
            deviceId: WhoopStore.medicationDeviceId,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            doseText: doseText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? nil : doseText.trimmingCharacters(in: .whitespacesAndNewlines),
            timesJson: timesJson,
            weekdaysJson: weekdaysJson,
            startDay: Self.dayKey(start),
            endDay: hasEnd ? Self.dayKey(end) : nil,
            enabled: existing?.enabled ?? true,
            createdAt: existing?.createdAt ?? now,
            updatedAt: now
        )
    }
}
