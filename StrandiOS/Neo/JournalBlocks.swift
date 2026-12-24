import SwiftUI
import StrandDesign

// MARK: - MOVA Journal: the questions
//
// The host supplies the selected day's answers and reloads them after a write. Tapping a chosen answer again
// clears it, so an answer is always yes, no, or not given.

struct JournalBlocks: View {
    let importedQuestions: [String]
    let answers: [String: Bool]
    let numericAnswers: [String: Double]
    @Binding var dayOffset: Int
    @Binding var editing: Bool
    let onChanged: () -> Void

    @EnvironmentObject private var repo: Repository
    /// One store for every place the journal is shown: each store saves its whole list, so two of them
    /// open at once would undo each other's edits.
    private static let sharedCatalog = JournalCatalogStore()
    @ObservedObject private var catalog = JournalBlocks.sharedCatalog
    @AppStorage("journal.collapsedGroups") private var collapsedRaw = ""
    @State private var logged: Set<String>?
    @State private var renaming: JournalCatalogItem?
    @FocusState private var typing: String?

    /// The order the page is designed around. Groups keep their stored names.
    private static let groups: [JournalGroup] = [.nutrition, .lifestyle, .supplements, .health, .behaviour, .other]

    private var collapsed: Set<String> { Set(collapsedRaw.split(separator: ",").map(String.init)) }

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            if !editing {
                JournalWeekBlock(logged: logged, selected: dayOffset, pick: choose)
                CustomisePills(options: [1, 0, -1].map { ($0, JournalDay.name($0)) }, selection: dayOffset, pick: choose)
                if dayOffset > 1 {
                    Text("Answering for \(JournalDay.date(dayOffset).formatted(.dateTime.weekday(.wide).day().month(.wide)))")
                        .font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                        .padding(.horizontal, 6)
                }
            }
            Text(note).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 6)
            if editing { editor } else { questions }
            NeoSectionTitle("Add your own")
            JournalAddBlock(catalog: catalog)
            JournalReminderRow()
        }
        .onAppear {
            // A restored backup rewrites the saved list underneath the store.
            let saved = JournalCatalogStore().items
            if saved != catalog.items { catalog.items = saved }
        }
        .task(id: "\(repo.refreshSeq)-\(JournalDay.key(0))") { await loadWeek() }
        .sheet(item: $renaming) { item in
            JournalRenameSheet(item: item) { catalog.rename(item.canonical, to: $0) }
        }
        .toolbar {
            // The number pad has no return key.
            ToolbarItemGroup(placement: .keyboard) {
                if typing != nil {
                    Spacer()
                    Button("Done") { typing = nil }
                }
            }
        }
    }

    private var note: LocalizedStringKey {
        editing
            ? "Renaming keeps the original question behind the scenes, so a WHOOP import still lines up. Custom items are deleted. Built-in ones are hidden and can be restored."
            : dayOffset == -1
            ? "Logging ahead for tomorrow: today's activities inform tomorrow's recovery, just as yesterday's are reflected in today's. Tomorrow's answers line up with tomorrow's morning."
            : "Answers are about the night and day leading into this morning, the same attribution a WHOOP export uses, so logged and imported days line up."
    }

    private func choose(_ offset: Int) {
        // Leaving the number field first saves what was typed under the day it was typed for.
        typing = nil
        guard offset != dayOffset else { return }
        DispatchQueue.main.async {
            dayOffset = offset
            onChanged()
        }
    }

    private func loadWeek() async {
        logged = await repo.nativeJournalDays(from: JournalDay.key(6), to: JournalDay.key(0))
    }

    private func write(_ work: @escaping () async -> Void) {
        Task {
            await work()
            await loadWeek()
            onChanged()
            NotificationCenter.default.post(name: JournalDay.answersChanged, object: nil)
        }
    }

    private func items(in group: JournalGroup) -> [JournalCatalogItem] {
        catalog.resolvedItems(imported: importedQuestions, includeHidden: editing)
            .filter { $0.group == group }
            .sorted { ($0.sortIndex, $0.display) < ($1.sortIndex, $1.display) }
    }

    // MARK: Answering

    /// Open groups take a row each. Two closed neighbours share one.
    private var rows: [[JournalGroup]] {
        Self.groups.filter { !items(in: $0).isEmpty }.reduce(into: []) { rows, group in
            if collapsed.contains(group.rawValue), let last = rows.last, last.count == 1,
               collapsed.contains(last[0].rawValue) {
                rows[rows.count - 1].append(group)
            } else {
                rows.append([group])
            }
        }
    }

    private var questions: some View {
        ForEach(rows, id: \.self) { row in
            HStack(alignment: .top, spacing: 10) {
                ForEach(row, id: \.self) { group in
                    block(group, open: !collapsed.contains(group.rawValue))
                }
            }
        }
    }

    private func block(_ group: JournalGroup, open: Bool) -> some View {
        let items = items(in: group)
        return VStack(alignment: .leading, spacing: MovaMetrics.space2) {
            Button { toggle(group) } label: {
                HStack(spacing: 6) {
                    Text(group.title).font(NeoStyle.cardTitle).lineLimit(1).minimumScaleFactor(0.7)
                    Text("\(items.count)").font(NeoStyle.label)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down").font(NeoStyle.label)
                        .rotationEffect(.degrees(open ? 0 : -90))
                }
                .foregroundStyle(StrandPalette.textPrimary)
                .frame(minHeight: NeoStyle.minHitTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("\(group.title), \(items.count) items"))
            .accessibilityValue(open ? Text("Expanded") : Text("Collapsed"))
            .accessibilityAddTraits([.isButton, .isHeader])
            if open {
                ForEach(items) { item in
                    if item.kind.isNumeric { number(item) } else { yesNo(item) }
                }
            }
        }
        .padding(.leading, MovaMetrics.space4)
        .padding(.trailing, 14)
        .padding(.top, MovaMetrics.space2)
        .padding(.bottom, open ? MovaMetrics.space4 : MovaMetrics.space2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(group.fill, in: RoundedRectangle(cornerRadius: NeoStyle.blockRadius, style: .continuous))
    }

    private func toggle(_ group: JournalGroup) {
        let next = collapsed.symmetricDifference([group.rawValue])
        withAnimation(.easeOut(duration: 0.2)) { collapsedRaw = next.sorted().joined(separator: ",") }
    }

    private func yesNo(_ item: JournalCatalogItem) -> some View {
        JournalQuestionRow(title: item.display) {
            HStack(spacing: MovaMetrics.space2) {
                ForEach([true, false], id: \.self) { value in
                    let chosen = answers[item.canonical] == value
                    Button { answer(item, value, chosen: chosen) } label: {
                        Text(value ? "Yes" : "No").font(NeoStyle.button).fixedSize()
                            .foregroundStyle(chosen ? StrandPalette.surfaceRaised : StrandPalette.textPrimary)
                            .padding(.horizontal, MovaMetrics.space4)
                            .frame(minHeight: NeoStyle.minHitTarget)
                            .background(chosen ? StrandPalette.textPrimary : StrandPalette.surfaceRaised, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("\(item.display) \(value ? String(localized: "Yes") : String(localized: "No"))"))
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                    .accessibilityHint(chosen ? Text("Tap again to clear your answer") : Text(verbatim: ""))
                }
            }
        }
    }

    private func answer(_ item: JournalCatalogItem, _ value: Bool, chosen: Bool) {
        let day = JournalDay.key(dayOffset), question = item.canonical
        StrandHaptic.selection.play()
        write {
            if chosen { await repo.clearJournalAnswer(day: day, question: question) }
            else { await repo.saveJournalAnswer(day: day, question: question, answeredYes: value) }
        }
    }

    private func number(_ item: JournalCatalogItem) -> some View {
        let day = JournalDay.key(dayOffset), question = item.canonical
        return JournalNumberRow(
            item: item, value: numericAnswers[question], typing: $typing,
            save: { value in write { await repo.saveJournalNumeric(day: day, question: question, value: value) } },
            clear: { write { await repo.clearJournalAnswer(day: day, question: question) } })
            // A new day starts a new row, so nothing half-typed is carried over.
            .id("\(day)|\(question)")
    }

    // MARK: Editing

    private var editor: some View {
        ForEach(Self.groups, id: \.self) { group in
            let items = items(in: group)
            if !items.isEmpty {
                VStack(alignment: .leading, spacing: MovaMetrics.space2) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(group.title).font(NeoStyle.sectionTitle).foregroundStyle(StrandPalette.textPrimary)
                            .accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 0)
                        Text("\(items.count)").font(NeoStyle.label).foregroundStyle(StrandPalette.textSecondary)
                    }
                    .padding(.horizontal, MovaMetrics.space1)
                    VStack(spacing: 3) {
                        ForEach(items) { item in
                            JournalEditRow(item: item, catalog: catalog) { renaming = item }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: NeoStyle.blockRadius, style: .continuous))
                }
            }
        }
    }
}

private extension JournalGroup {
    var fill: Color {
        switch self {
        case .nutrition:   return NeoHue.warm.pale
        case .lifestyle:   return NeoHue.oxygen.pale
        case .supplements: return NeoHue.breath.pale
        case .health:      return NeoHue.heart.pale
        case .behaviour:   return NeoHue.rest.pale
        case .other:       return NeoStyle.track
        }
    }
}

// MARK: - Rows

/// The question with its answer beside it, or below it when the text is large.
private struct JournalQuestionRow<Answer: View>: View {
    let title: String
    @ViewBuilder let answer: Answer
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: MovaMetrics.space2))
            : AnyLayout(HStackLayout(spacing: MovaMetrics.space2))
        layout {
            // The question is the wearer's own data, so it is never translated.
            Text(verbatim: title).font(NeoStyle.bodyStrong).foregroundStyle(StrandPalette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            answer
        }
        .frame(minHeight: 48)
    }
}

private struct JournalNumberRow: View {
    let item: JournalCatalogItem
    /// nil when nothing has been logged, which is not the same as zero.
    let value: Double?
    var typing: FocusState<String?>.Binding
    let save: (Double) -> Void
    let clear: () -> Void

    @State private var text = ""
    /// The newest value sent but not read back yet, so quick taps on plus all count.
    @State private var sent: Double?
    @ScaledMetric(relativeTo: .title) private var fieldWidth: CGFloat = 46

    private var focused: Bool { typing.wrappedValue == item.canonical }
    private var shown: Double? { sent ?? value }

    var body: some View {
        JournalQuestionRow(title: item.display) {
            HStack(spacing: 6) {
                round("minus", label: String(localized: "Decrease \(item.display)")) { step(-1) }
                VStack(spacing: 0) {
                    TextField("–", text: $text)
                        .font(NeoStyle.tileNumber).monospacedDigit()
                        .foregroundStyle(StrandPalette.textPrimary)
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.5)
                        .keyboardType(.decimalPad)
                        .focused(typing, equals: item.canonical)
                        .onSubmit(commit)
                        .accessibilityLabel(item.display)
                        .accessibilityValue(shown == nil ? Text("Not answered") : Text(text))
                    if let unit = item.kind.unitLabel, !unit.isEmpty {
                        Text(verbatim: unit).font(NeoStyle.note).foregroundStyle(StrandPalette.textSecondary)
                    }
                }
                .frame(width: fieldWidth)
                .frame(minHeight: NeoStyle.minHitTarget)
                round("plus", label: String(localized: "Increase \(item.display)")) { step(1) }
                if shown != nil {
                    round("xmark", label: String(localized: "Clear \(item.display)"), fill: NeoHue.plain.mid) {
                        typing.wrappedValue = nil
                        sent = nil
                        text = ""
                        clear()
                    }
                }
            }
        }
        .onAppear { text = Self.format(shown) }
        .onChange(of: value) { _, new in
            if new == nil || new == sent { sent = nil }
            if !focused { text = Self.format(shown) }
        }
        .onChange(of: focused) { _, now in if !now { commit() } }
        // Changing the day or closing the page can take the field away before it loses focus.
        .onDisappear(perform: commit)
    }

    private func round(_ symbol: String, label: String, fill: Color = StrandPalette.surfaceRaised,
                       action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 16, weight: .semibold))
                .foregroundStyle(StrandPalette.textPrimary)
                .frame(width: NeoStyle.minHitTarget, height: NeoStyle.minHitTarget)
                .background(fill, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func step(_ by: Double) {
        let base = text == Self.format(shown) ? shown : typed ?? shown
        send(max(0, (base ?? 0) + by))
    }

    private var typed: Double? {
        guard let v = Double(text.replacingOccurrences(of: ",", with: ".")), v.isFinite, v >= 0 else { return nil }
        return v
    }

    /// Saves what was typed. Anything that is not a number puts the last value back.
    private func commit() {
        guard text != Self.format(shown) else { return }
        guard let typed else { text = Self.format(shown); return }
        send(typed)
    }

    private func send(_ next: Double) {
        sent = next
        text = Self.format(next)
        save(next)
    }

    private static func format(_ v: Double?) -> String {
        guard let v else { return "" }
        return v == v.rounded() && abs(v) < 1e15 ? String(Int(v)) : String(format: "%.1f", v)
    }
}

private struct JournalEditRow: View {
    let item: JournalCatalogItem
    @ObservedObject var catalog: JournalCatalogStore
    let rename: () -> Void

    var body: some View {
        Group {
            if item.hidden {
                HStack(spacing: MovaMetrics.space3) {
                    VStack(alignment: .leading, spacing: 2) {
                        name
                        Text("Hidden").font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    Button { change { catalog.restore(item.canonical) } } label: { chip(Text("Restore")) }
                        .accessibilityLabel(String(localized: "Restore \(item.display)"))
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    name
                    CustomiseFlow {
                        Button(action: rename) { chip(Text("Rename")) }
                            .accessibilityLabel(String(localized: "Rename \(item.display)"))
                        Menu {
                            Picker("Group", selection: Binding(get: { item.group }, set: { group in
                                change { catalog.setGroup(item.canonical, to: group) }
                            })) {
                                ForEach(JournalGroup.displayOrder, id: \.self) { Text($0.title).tag($0) }
                            }
                        } label: { chip(Text(item.group.title), menu: true) }
                            .accessibilityLabel(String(localized: "Group for \(item.display)"))
                            .accessibilityValue(item.group.title)
                        Button {
                            change { catalog.setKind(item.canonical, to: item.kind.isNumeric ? .bool : .numeric(unitLabel: nil)) }
                        } label: { chip(item.kind.isNumeric ? Text("Make it yes or no") : Text("Make it a number")) }
                        Button { change { catalog.remove(item.canonical) } } label: {
                            chip(item.custom ? Text("Delete") : Text("Hide"), destructive: item.custom)
                        }
                        .accessibilityLabel(item.custom ? String(localized: "Delete \(item.display)")
                                            : String(localized: "Hide \(item.display)"))
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, MovaMetrics.space4)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(StrandPalette.surfaceRaised)
    }

    private var name: some View {
        Text(verbatim: item.display).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func change(_ edit: () -> Void) { withAnimation(.easeOut(duration: 0.2), edit) }

    private func chip(_ text: Text, menu: Bool = false, destructive: Bool = false) -> some View {
        HStack(spacing: 6) {
            text.font(NeoStyle.button)
            if menu { Image(systemName: "chevron.down").font(NeoStyle.noteStrong) }
        }
        .foregroundStyle(destructive ? NeoHue.heart.strong : StrandPalette.textPrimary)
        .padding(.horizontal, MovaMetrics.space4)
        .frame(minHeight: NeoStyle.minHitTarget)
        .background(NeoStyle.track, in: Capsule())
        .contentShape(Capsule())
    }
}

private struct JournalRenameSheet: View {
    let item: JournalCatalogItem
    let save: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @FocusState private var focused: Bool

    init(item: JournalCatalogItem, save: @escaping (String) -> Void) {
        self.item = item
        self.save = save
        _name = State(initialValue: item.display)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MovaMetrics.space4) {
                Text("Rename item").font(NeoStyle.headline).foregroundStyle(StrandPalette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                TextField("Display name", text: $name)
                    .font(NeoStyle.body)
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit(finish)
                    .padding(.horizontal, 18)
                    .frame(minHeight: 50)
                    .background(StrandPalette.surfaceRaised, in: Capsule())
                Text("History stays under the original question so WHOOP imports still line up.")
                    .font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Cancel") { dismiss() }.buttonStyle(NeoButtonStyle(filled: false))
                    Spacer()
                    Button("Save", action: finish).buttonStyle(NeoButtonStyle())
                }
            }
            .padding(MovaMetrics.space5)
        }
        .background(StrandPalette.surfaceBase.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onAppear { focused = true }
    }

    private func finish() {
        save(name)
        dismiss()
    }
}

// MARK: - Adding and the reminder

private struct JournalAddBlock: View {
    @ObservedObject var catalog: JournalCatalogStore

    @State private var name = ""
    @State private var numeric = false
    @State private var group: JournalGroup = .other
    @State private var duplicate = false

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Add a custom item", text: $name)
                .font(NeoStyle.body)
                .submitLabel(.done)
                .onSubmit(add)
                .padding(.horizontal, 18)
                .frame(minHeight: 50)
                .background(NeoStyle.track, in: Capsule())
                .onChange(of: name) { duplicate = false }
            if duplicate {
                Text("You already have this item. If it is hidden, tap Edit to restore it.")
                    .font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 6)
            }
            CustomisePills(options: [(false, String(localized: "Yes or no")), (true, String(localized: "Number"))],
                           selection: numeric, track: NeoStyle.track) { numeric = $0 }
            HStack(spacing: MovaMetrics.space2) {
                Menu {
                    Picker("Group", selection: $group) {
                        ForEach(JournalGroup.displayOrder, id: \.self) { Text($0.title).tag($0) }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text("Group: \(group.title)").font(NeoStyle.button)
                        Image(systemName: "chevron.down").font(NeoStyle.noteStrong)
                    }
                    .foregroundStyle(StrandPalette.textPrimary)
                    .padding(.horizontal, MovaMetrics.space4)
                    .frame(minHeight: NeoStyle.minHitTarget)
                    .background(NeoStyle.track, in: Capsule())
                    .contentShape(Capsule())
                }
                .accessibilityLabel("New item group")
                .accessibilityValue(group.title)
                Spacer(minLength: 0)
                Button(action: add) { Text("Add").frame(minWidth: 64) }
                    .buttonStyle(NeoButtonStyle())
                    .disabled(trimmed.isEmpty)
                    .opacity(trimmed.isEmpty ? 0.4 : 1)
            }
        }
        .neoBlock()
    }

    private func add() {
        guard !trimmed.isEmpty else { return }
        // The catalog ignores a name it already holds.
        guard catalog.item(for: trimmed) == nil else { duplicate = true; return }
        withAnimation(.easeOut(duration: 0.2)) {
            catalog.addCustom(trimmed, kind: numeric ? .numeric(unitLabel: nil) : .bool, group: group)
        }
        name = ""
    }
}

/// The same switch as Settings.
private struct JournalReminderRow: View {
    @AppStorage(PuffinFlags.journalReminderKey) private var enabled = true

    var body: some View {
        Toggle(isOn: $enabled) {
            HStack(spacing: MovaMetrics.space3) {
                NeoSpot("book.closed.fill", hue: .warm, size: NeoStyle.minHitTarget)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Journal reminder").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                    Text("Show a Today card reminding you to log your journal")
                        .font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .tint(NeoHue.charge.strong)
        .neoBlock(enabled ? .warm : .plain, padding: MovaMetrics.space4)
    }
}
