import SwiftUI
import Foundation
import StrandDesign
import StrandImport
import StrandAnalytics
import WhoopStore

// MARK: - Marker editor (manual entry — MVP)
//
// The "+ add a reading" sheet for the Lab Book (Health Records pillar, spec §"Add / edit
// a marker"). Pick a marker from MarkerCatalog (searchable) OR add a custom marker (free
// name + unit), then: value (numeric, the marker's canonical unit prefilled, a unit
// switcher where sensible e.g. mmol/L↔mg/dL with the conversion shown transparently),
// date/time taken, an optional note, and an OPTIONAL "reference range from my report"
// free-text — NEVER a MOVA-shipped range. Blood pressure is a PAIRED marker (systolic +
// diastolic entered together, stored as two keys) so it reads naturally.
//
// On save it hands the caller `[LabMarkerRow]` drafts (one row, or two for BP) under the
// strap device id with a `lab-book`-projecting write path; the caller persists + refreshes.
// SELF-CONTAINED: no AppModel/Settings edits; the sheet owns all its state.
//
// NON-CLINICAL: this only captures what the user types. The reference field is theirs,
// shown back verbatim — MOVA defines no ranges and asserts no normality.

struct MarkerEditorView: View {
    /// Persist the validated draft row(s). Async so the caller can write + refresh.
    let onSave: (_ drafts: [LabMarkerRow]) async -> Void

    @EnvironmentObject var repo: Repository
    @Environment(\.dismiss) private var dismiss

    // Marker selection.
    @State private var selection: MarkerDefinition?
    @State private var customName = ""
    @State private var customUnit = ""
    @State private var addingCustom = false
    @State private var search = ""

    // Reading inputs.
    @State private var valueText = ""
    @State private var diastolicText = ""   // only used for the paired BP marker
    @State private var unit = ""
    @State private var unitChoice = 0       // index into the active unit options (the switcher)
    @State private var takenAt = Date()
    @State private var note = ""
    @State private var referenceText = ""

    @State private var saving = false

    private enum Field: Hashable { case value, diastolic, note, reference, customName, customUnit }
    @FocusState private var focused: Field?

    var body: some View {
        page
        #if os(iOS)
        .presentationDragIndicator(.visible)
        #else
        // A FIXED frame (not minWidth/minHeight): a macOS sheet hosting a ScrollView needs a definite
        // height, otherwise the scaffold's height stays ambiguous and every row collapses to the top,
        // rendering the title/fields/catalog on top of each other. Matches the other editor sheets.
        .frame(width: 520, height: 720)
        #endif
        .background(StrandPalette.surfaceBase)
        .keyboardDoneToolbar($focused)
    }

    #if os(iOS)
    private var neoPage: some View {
        ScreenScaffold(title: "Add a reading",
                       subtitle: "Type in a number from your own report. It stays on \(Platform.deviceNounPhrase).") {
            VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                neoMarker
                if selection != nil || addingCustom { neoReading }
                HealthWords(String(localized: "Lab Book keeps your own numbers. It doesn't test, read, or judge them, and it's not medical advice. Everything stays on \(Platform.deviceNounPhrase)."))
                    .neoBlock(.warm)
                SettingsButtons {
                    Button("Cancel") { dismiss() }.buttonStyle(SettingsButtonStyle(tone: .white))
                    Button("Save") { save() }.buttonStyle(SettingsButtonStyle())
                        .disabled(drafts.isEmpty || saving)
                        .accessibilityLabel("Save reading")
                }
            }
        }
    }

    @ViewBuilder private var neoMarker: some View {
        if addingCustom {
            VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                LabBookField(title: String(localized: "Name"), fill: NeoStyle.track) {
                    TextField("e.g. Magnesium", text: $customName)
                        .focused($focused, equals: .customName)
                        .accessibilityLabel("Custom marker name")
                }
                LabBookField(title: String(localized: "Unit"), fill: NeoStyle.track) {
                    TextField("e.g. mmol/L", text: $customUnit)
                        .focused($focused, equals: .customUnit)
                        .accessibilityLabel("Custom marker unit")
                }
                Button("Back to the marker list") { addingCustom = false }
                    .buttonStyle(SettingsButtonStyle(tone: .grey))
            }
            .neoBlock()
        } else if let selection {
            HealthEnds(alignment: .center) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(selection.displayName).font(NeoStyle.sectionTitle).foregroundStyle(StrandPalette.textPrimary)
                    Text(selection.category.displayName).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                }
                .accessibilityElement(children: .combine)
            } trailing: {
                Button("Change") { reset() }
                    .buttonStyle(SettingsButtonStyle(tone: .grey, wide: false))
                    .accessibilityLabel("Change marker")
            }
            .neoBlock()
        } else {
            VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").font(NeoStyle.button)
                        .foregroundStyle(StrandPalette.textSecondary).accessibilityHidden(true)
                    TextField("Search markers (e.g. LDL, ferritin)", text: $search)
                        .textFieldStyle(.plain)
                        .autocorrectionDisabled()
                        .foregroundStyle(StrandPalette.textPrimary)
                        .accessibilityLabel("Search markers")
                    if !search.isEmpty {
                        Button { search = "" } label: {
                            Image(systemName: "xmark").font(NeoStyle.unit).foregroundStyle(StrandPalette.textPrimary)
                                .frame(width: NeoStyle.minHitTarget, height: NeoStyle.minHitTarget)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(SettingsPressStyle())
                        .accessibilityLabel("Clear search")
                    }
                }
                .padding(.leading, 14)
                .frame(minHeight: 50)
                .background(NeoStyle.track, in: Capsule())
                neoCatalog
                Button("Add a custom marker") {
                    addingCustom = true
                    focused = .customName
                }
                .buttonStyle(SettingsButtonStyle(tone: .grey))
            }
            .neoBlock()
        }
    }

    private var neoCatalog: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(filteredCatalog, id: \.key) { def in
                    Button { choose(def) } label: {
                        HStack(spacing: 10) {
                            Circle().fill(LabBookLook.hue(def.category).strong).frame(width: 11, height: 11)
                            SettingsWords(title: def.displayName, note: def.category.displayName)
                            Text(def.canonicalUnit).font(NeoStyle.unit).foregroundStyle(StrandPalette.textSecondary)
                        }
                        .padding(.vertical, 6)
                        .frame(minHeight: 52)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(SettingsPressStyle())
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(def.displayName), \(def.canonicalUnit)")
                    .accessibilityAddTraits(.isButton)
                }
                if filteredCatalog.isEmpty {
                    HealthWords(String(localized: "No match. Add it as a custom marker below."), font: NeoStyle.body)
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .frame(maxHeight: 320)
    }

    private var neoReading: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space4) {
            if isBloodPressure {
                HealthPair {
                    LabBookField(title: String(localized: "Systolic")) {
                        neoNumber(String(localized: "e.g. 120"), $valueText, "mmHg", .value,
                                    String(localized: "Systolic blood pressure in mmHg"))
                    }
                    LabBookField(title: String(localized: "Diastolic")) {
                        neoNumber(String(localized: "e.g. 80"), $diastolicText, "mmHg", .diastolic,
                                    String(localized: "Diastolic blood pressure in mmHg"))
                    }
                }
                HealthWords(String(localized: "Entered together; stored as two markers so each lines up cleanly against your signals."))
            } else {
                LabBookField(title: String(localized: "Value")) {
                    neoNumber(String(localized: "e.g. 3.1"), $valueText, activeUnit, .value, String(localized: "Value"))
                }
                if unitOptions.count > 1 {
                    LabBookPills(label: "Unit", options: unitOptions.indices.map { ($0, unitOptions[$0]) },
                                 selection: $unitChoice, track: StrandPalette.surfaceRaised)
                    HealthWords(String(localized: "Stored as \(MarkerUnits.canonicalUnit(for: markerKey, fallback: unit)). \(conversionNote)"))
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Date taken").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                DatePicker("", selection: $takenAt, in: ...Date(), displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden()
                    .tint(NeoHue.oxygen.strong)
                    .accessibilityLabel("Date and time taken")
            }
            LabBookField(title: String(localized: "Note (optional)")) {
                TextField("e.g. fasting, morning draw", text: $note)
                    .focused($focused, equals: .note)
                    .accessibilityLabel("Optional note")
            }
            LabBookField(title: String(localized: "Reference range from my report (optional)")) {
                TextField("e.g. 2.0-5.0 (your report's own range)", text: $referenceText)
                    .focused($focused, equals: .reference)
                    .accessibilityLabel("Reference range from your own report, optional")
            }
            HealthWords(settingsText("MOVA never fills this in. It only shows back exactly what you type from your own report."))
        }
        .neoBlock(.oxygen)
    }

    private func neoNumber(_ prompt: String, _ text: Binding<String>, _ unit: String, _ field: Field,
                             _ spoken: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            TextField(prompt, text: text)
                .font(NeoStyle.tileNumber)
                .monospacedDigit()
                .numericKeyboard()
                .focused($focused, equals: field)
                .accessibilityLabel(spoken)
            Text(unit).font(NeoStyle.unit).foregroundStyle(StrandPalette.textSecondary)
        }
    }
    #endif

    @ViewBuilder private var page: some View {
        #if os(iOS)
        if NeoDesign.enabled { neoPage } else { classicPage }
        #else
        classicPage
        #endif
    }

    private var classicPage: some View {
        ScreenScaffold(title: "Add a reading",
                       subtitle: "Type in a number from your own report. It stays on \(Platform.deviceNounPhrase) unless you sign in to sync.") {
            VStack(alignment: .leading, spacing: MovaMetrics.sectionGap) {
                markerSection
                if selection != nil || addingCustom {
                    readingSection
                }
                disclaimerNote
                footer
            }
        }
    }

    // MARK: - Marker picker

    private var markerSection: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.gap) {
            SectionHeader("Marker", overline: "what are you logging?")
            MovaCard {
                VStack(alignment: .leading, spacing: 12) {
                    if addingCustom {
                        customMarkerFields
                    } else if let selection {
                        chosenMarkerRow(selection)
                    } else {
                        searchField
                        catalogList
                        Button {
                            addingCustom = true
                            focused = .customName
                        } label: {
                            Label("Add a custom marker", systemImage: "plus")
                        }
                        .buttonStyle(.movaGhost)
                    }
                }
            }
        }
    }

    private var searchField: some View {
        MovaLiquidGlassSearchField(text: $search,
                                   prompt: String(localized: "Search markers (e.g. LDL, ferritin)"),
                                   accessibilityLabel: String(localized: "Search markers"))
    }

    private var filteredCatalog: [MarkerDefinition] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return MarkerCatalog.builtIn }
        return MarkerCatalog.builtIn.filter {
            $0.displayName.lowercased().contains(q) || $0.key.contains(q)
        }
    }

    private var catalogList: some View {
        // A ScrollView (capped at 280pt) so all ~30 markers are reachable — a bare VStack
        // under .frame(maxHeight: 280) clipped everything past the first handful with no scroll.
        ScrollView {
            VStack(spacing: 0) {
                ForEach(Array(filteredCatalog.enumerated()), id: \.element.key) { idx, def in
                Button {
                    choose(def)
                } label: {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(def.displayName)
                                .font(StrandFont.subhead)
                                .foregroundStyle(StrandPalette.textPrimary)
                            Text(def.category.displayName)
                                .font(StrandFont.footnote)
                                .foregroundStyle(StrandPalette.textTertiary)
                        }
                        Spacer()
                        Text(def.canonicalUnit)
                            .font(StrandFont.captionNumber)
                            .foregroundStyle(StrandPalette.textSecondary)
                    }
                    .padding(.vertical, 9)
                    .contentShape(Rectangle())
                }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(def.displayName), \(def.canonicalUnit)")
                    if idx < filteredCatalog.count - 1 {
                        Divider().overlay(StrandPalette.hairline)
                    }
                }
                if filteredCatalog.isEmpty {
                    Text("No match. Add it as a custom marker below.")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        #if os(iOS)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        #endif
        .frame(maxHeight: 280)
    }

    private func chosenMarkerRow(_ def: MarkerDefinition) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(def.displayName).font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                Text(def.category.displayName).font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
            }
            Spacer()
            Button("Change") { reset() }
                .buttonStyle(.plain)
                .font(StrandFont.caption)
                .foregroundStyle(StrandPalette.accent)
                .accessibilityLabel("Change marker")
        }
    }

    private var customMarkerFields: some View {
        VStack(alignment: .leading, spacing: 12) {
            field(String(localized: "Name")) {
                TextField("e.g. Magnesium", text: $customName)
                    .textFieldStyle(.plain)
                    .font(StrandFont.body)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .focused($focused, equals: .customName)
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(StrandPalette.surfaceInset, in: inputShape)
                    .overlay(inputShape.strokeBorder(StrandPalette.hairline, lineWidth: 1))
                    .accessibilityLabel("Custom marker name")
            }
            field(String(localized: "Unit")) {
                TextField("e.g. mmol/L", text: $customUnit)
                    .textFieldStyle(.plain)
                    .font(StrandFont.body)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .focused($focused, equals: .customUnit)
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(StrandPalette.surfaceInset, in: inputShape)
                    .overlay(inputShape.strokeBorder(StrandPalette.hairline, lineWidth: 1))
                    .accessibilityLabel("Custom marker unit")
            }
            Button("Back to the marker list") { addingCustom = false }
                .buttonStyle(.plain)
                .font(StrandFont.caption)
                .foregroundStyle(StrandPalette.accent)
        }
    }

    // MARK: - Reading inputs

    private var readingSection: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.gap) {
            SectionHeader("Reading", overline: "your number, date and any note")
            MovaCard {
                VStack(alignment: .leading, spacing: 14) {
                    if isBloodPressure {
                        bloodPressureFields
                    } else {
                        valueField
                    }
                    field(String(localized: "Date taken")) {
                        DatePicker("", selection: $takenAt, in: ...Date(),
                                   displayedComponents: [.date, .hourAndMinute])
                            .labelsHidden()
                            .accessibilityLabel("Date and time taken")
                    }
                    field(String(localized: "Note (optional)")) {
                        TextField("e.g. fasting, morning draw", text: $note)
                            .textFieldStyle(.plain)
                            .font(StrandFont.body)
                            .foregroundStyle(StrandPalette.textPrimary)
                            .focused($focused, equals: .note)
                            .padding(.horizontal, 12).padding(.vertical, 9)
                            .background(StrandPalette.surfaceInset, in: inputShape)
                            .overlay(inputShape.strokeBorder(StrandPalette.hairline, lineWidth: 1))
                            .accessibilityLabel("Optional note")
                    }
                    field(String(localized: "Reference range from my report (optional)")) {
                        TextField("e.g. 2.0-5.0 (your report's own range)", text: $referenceText)
                            .textFieldStyle(.plain)
                            .font(StrandFont.body)
                            .foregroundStyle(StrandPalette.textPrimary)
                            .focused($focused, equals: .reference)
                            .padding(.horizontal, 12).padding(.vertical, 9)
                            .background(StrandPalette.surfaceInset, in: inputShape)
                            .overlay(inputShape.strokeBorder(StrandPalette.hairline, lineWidth: 1))
                            .accessibilityLabel("Reference range from your own report, optional")
                    }
                    Text("MOVA never fills this in. It only shows back exactly what you type from your own report.")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var valueField: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Value").strandOverline()
                Spacer()
                if unitOptions.count > 1 {
                    // The transparent unit switcher (e.g. mmol/L ↔ mg/dL).
                    SegmentedPillControl(Array(unitOptions.indices), selection: $unitChoice) { unitOptions[$0] }
                        .accessibilityLabel("Unit")
                }
            }
            HStack(spacing: 8) {
                TextField("e.g. 3.1", text: $valueText)
                    .textFieldStyle(.plain)
                    .font(StrandFont.bodyNumber)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .numericKeyboard()
                    .focused($focused, equals: .value)
                Text(activeUnit).font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(StrandPalette.surfaceInset, in: inputShape)
            .overlay(inputShape.strokeBorder(StrandPalette.hairline, lineWidth: 1))
            if unitOptions.count > 1 {
                Text("Stored as \(MarkerUnits.canonicalUnit(for: markerKey, fallback: unit)). \(conversionNote)")
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textTertiary)
            }
        }
    }

    private var bloodPressureFields: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                field(String(localized: "Systolic")) {
                    numberBox(placeholder: String(localized: "e.g. 120"), text: $valueText, unit: "mmHg", field: .value)
                        .accessibilityLabel("Systolic blood pressure in mmHg")
                }
                field(String(localized: "Diastolic")) {
                    numberBox(placeholder: String(localized: "e.g. 80"), text: $diastolicText, unit: "mmHg", field: .diastolic)
                        .accessibilityLabel("Diastolic blood pressure in mmHg")
                }
            }
            Text("Entered together; stored as two markers so each lines up cleanly against your signals.")
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textTertiary)
        }
    }

    private func numberBox(placeholder: String, text: Binding<String>, unit: String, field: Field) -> some View {
        HStack(spacing: 6) {
            TextField(placeholder, text: text)
                .textFieldStyle(.plain)
                .font(StrandFont.bodyNumber)
                .foregroundStyle(StrandPalette.textPrimary)
                .numericKeyboard()
                .focused($focused, equals: field)
            Text(unit).font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .frame(maxWidth: .infinity)
        .background(StrandPalette.surfaceInset, in: inputShape)
        .overlay(inputShape.strokeBorder(StrandPalette.hairline, lineWidth: 1))
    }

    // MARK: - Disclaimer + footer

    private var disclaimerNote: some View {
        Text("Lab Book keeps your own numbers. It doesn't test, read, or judge them, and it's not medical advice. Everything stays on \(Platform.deviceNounPhrase) unless you sign in to sync.")
            .font(StrandFont.footnote)
            .foregroundStyle(StrandPalette.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var footer: some View {
        HStack {
            Button("Cancel") { dismiss() }
                .buttonStyle(.plain)
                .font(StrandFont.body)
                .foregroundStyle(StrandPalette.textSecondary)
            Spacer()
            Button("Save") { save() }
                .buttonStyle(.movaPrimary)
                .frame(maxWidth: 160)
                .disabled(drafts.isEmpty || saving)
                .accessibilityLabel("Save reading")
        }
    }

    // MARK: - Selection + units

    private func choose(_ def: MarkerDefinition) {
        selection = def
        unit = def.canonicalUnit
        unitChoice = 0
        focused = .value
    }

    private func reset() {
        selection = nil
        valueText = ""
        diastolicText = ""
        unitChoice = 0
        search = ""
    }

    /// The active marker key (catalog key, or a slug of the custom name).
    private var markerKey: String {
        if let selection { return selection.key }
        return MarkerUnits.slug(customName)
    }

    private var category: LabMarkerCategory {
        if let selection { return selection.category }
        return .other
    }

    private var isBloodPressure: Bool { markerKey == LabBookProjection.bpSystolicKey }

    /// The unit options for the active marker — a switcher list only for markers that have a
    /// well-known dual unit (lipids/glucose: mmol/L↔mg/dL). Everything else has one canonical unit.
    private var unitOptions: [String] {
        if addingCustom { return [customUnit.isEmpty ? "" : customUnit] }
        return MarkerUnits.options(for: markerKey, canonical: unit)
    }

    private var activeUnit: String {
        guard unitOptions.indices.contains(unitChoice) else { return unit }
        return unitOptions[unitChoice]
    }

    private var conversionNote: String {
        guard unitOptions.count > 1, activeUnit != MarkerUnits.canonicalUnit(for: markerKey, fallback: unit),
              let factor = MarkerUnits.factorToCanonical(markerKey: markerKey, from: activeUnit) else {
            return ""
        }
        return String(localized: "× \(MarkerUnits.factorLabel(factor)) on save.")
    }

    // MARK: - Build the draft rows

    /// The validated draft row(s): two for BP, one otherwise. Empty when inputs aren't usable yet.
    private var drafts: [LabMarkerRow] {
        // Custom marker needs a name + unit.
        if addingCustom {
            guard !customName.trimmingCharacters(in: .whitespaces).isEmpty,
                  !customUnit.trimmingCharacters(in: .whitespaces).isEmpty,
                  let v = parsed(valueText) else { return [] }
            return [row(key: markerKey, category: .other, value: v, unit: customUnit)]
        }
        guard selection != nil else { return [] }
        if isBloodPressure {
            guard let sys = parsed(valueText), let dia = parsed(diastolicText) else { return [] }
            return [
                row(key: LabBookProjection.bpSystolicKey, category: .bloodPressure, value: sys, unit: "mmHg"),
                row(key: LabBookProjection.bpDiastolicKey, category: .bloodPressure, value: dia, unit: "mmHg"),
            ]
        }
        guard let raw = parsed(valueText) else { return [] }
        // Convert the entered value to the canonical stored unit if a switcher is in use.
        let canonical = MarkerUnits.canonicalUnit(for: markerKey, fallback: unit)
        let stored = MarkerUnits.toCanonical(markerKey: markerKey, value: raw, from: activeUnit)
        return [row(key: markerKey, category: category, value: stored, unit: canonical)]
    }

    private func row(key: String, category: LabMarkerCategory, value: Double, unit: String) -> LabMarkerRow {
        let trimmedNote = note.trimmingCharacters(in: .whitespaces)
        let trimmedRef = referenceText.trimmingCharacters(in: .whitespaces)
        let epoch = Int(takenAt.timeIntervalSince1970)
        return LabMarkerRow(
            id: "\(key)-\(epoch)-\(UUID().uuidString.prefix(8))",
            deviceId: repo.deviceId,
            markerKey: key,
            category: category.rawValue,
            day: LabBookFormat.dayKey(takenAt),
            takenAt: epoch,
            value: value,
            valueText: nil,
            unit: unit,
            source: "manual",
            note: trimmedNote.isEmpty ? nil : trimmedNote,
            referenceText: trimmedRef.isEmpty ? nil : trimmedRef
        )
    }

    private func parsed(_ s: String) -> Double? {
        Double(s.trimmingCharacters(in: .whitespaces))
    }

    private func save() {
        let rows = drafts
        guard !rows.isEmpty else { return }
        saving = true
        Task {
            await onSave(rows)
            dismiss()
        }
    }

    // MARK: - Small builders

    private var inputShape: RoundedRectangle { RoundedRectangle(cornerRadius: 10, style: .continuous) }

    private func field<Content: View>(_ label: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).strandOverline()
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Unit handling (transparent mmol/L ↔ mg/dL switcher for lipids/glucose)
//
// Only the markers with a well-known dual unit get a switcher; everything else keeps its
// single canonical unit. Conversions are exact and reversible. The stored value is always
// the canonical unit, so the daily projection + correlation stay consistent regardless of
// what the user typed in.

enum MarkerUnits {
    /// Markers whose mg/dL → mmol/L factor we know (molar-mass derived, standard clinical factors).
    /// Lipids share 38.67; glucose uses 18.0.
    private static let mgdlToMmol: [String: Double] = [
        "total_cholesterol": 1.0 / 38.67,
        "ldl":               1.0 / 38.67,
        "hdl":               1.0 / 38.67,
        "triglycerides":     1.0 / 88.57,   // triglyceride molar conversion
        "fasting_glucose":   1.0 / 18.0,
    ]

    /// The canonical (stored) unit for a marker — the catalog's, or a fallback.
    static func canonicalUnit(for key: String, fallback: String) -> String {
        MarkerCatalog.definition(for: key)?.canonicalUnit ?? fallback
    }

    /// The unit options shown in the switcher. Two entries (canonical + mg/dL) for the dual-unit
    /// markers; otherwise just the single canonical unit.
    static func options(for key: String, canonical: String) -> [String] {
        if mgdlToMmol[key] != nil { return [canonicalUnit(for: key, fallback: canonical), "mg/dL"] }
        return [canonical]
    }

    /// Multiplicative factor turning a value in `from` into the canonical unit, or nil if no conversion.
    static func factorToCanonical(markerKey: String, from unit: String) -> Double? {
        guard unit == "mg/dL", let f = mgdlToMmol[markerKey] else { return nil }
        return f
    }

    /// Convert a typed value (in `from`) to the canonical stored unit. Identity when no conversion applies.
    static func toCanonical(markerKey: String, value: Double, from unit: String) -> Double {
        guard let f = factorToCanonical(markerKey: markerKey, from: unit) else { return value }
        return value * f
    }

    /// A short label for the conversion factor (4 sig figs), e.g. "0.02586".
    static func factorLabel(_ f: Double) -> String { String(format: "%.5g", f) }

    /// A lower-cased, underscored slug for a custom marker name → its stable key. Delegates to the CSV
    /// importer's `customKey` so a hand-added custom marker and an imported one always share one key.
    static func slug(_ name: String) -> String {
        let key = LabMarkerCsvImport.customKey(name)
        return key.isEmpty ? "custom_" : key
    }
}

#if DEBUG
@MainActor
private func markerEditorPreviewRepo() -> Repository {
    let repo = Repository(deviceId: "preview")
    repo.loaded = true
    return repo
}

#Preview("Marker Editor") {
    MarkerEditorView { _ in }
        .environmentObject(markerEditorPreviewRepo())
        .frame(width: 520, height: 720)
        .preferredColorScheme(.dark)
}
#endif
