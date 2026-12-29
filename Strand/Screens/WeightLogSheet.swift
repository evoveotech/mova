import SwiftUI
import StrandAnalytics
import StrandDesign
import WhoopStore
import Foundation

// MARK: - Weigh-in entry UI (spec 031) — the one sheet every weight surface shares
//
// One screen, no wizard: a number, when it was taken, an optional note, an optional water mark.
// Entering a weight should cost one tap more than opening the app. The draft/save/delete shape is
// the noop_forge `WeightLogSheet` cut to spec 031's thin slice — the forge skin, the event +
// settings sheets, and the `WeightTracker` surface stay upstream (out of scope).

/// What the sheet edits: a new weigh-in or an existing one. `Identifiable` so `.sheet(item:)` can
/// present it, which also guarantees the sheet is rebuilt when the user taps a different row.
struct WeightLogDraft: Identifiable {
    let id: String
    let kg: Double
    let at: Date
    let note: String?
    /// Something that moved the body's water rather than its tissue; the trend's fold can leave
    /// the weigh-in out (recorded now, consumed later — spec 031 FR-11).
    let waterMark: BodyWeightRow.WaterMark?
    /// False for a brand-new weigh-in — the sheet hides Delete and the save path inserts.
    let isExisting: Bool

    /// A fresh weigh-in, seeded with the last known weight so the field starts somewhere sensible
    /// rather than empty.
    init(seedKg: Double) {
        self.id = UUID().uuidString
        self.kg = seedKg
        self.at = Date()
        self.note = nil
        self.waterMark = nil
        self.isExisting = false
    }

    /// An existing weigh-in from the logbook.
    init(entry: WeightEntry) {
        self.id = entry.id
        self.kg = entry.value
        self.at = entry.takenAt ?? WeightSeries.date(forDay: entry.day, in: .current) ?? Date()
        self.note = entry.note
        self.waterMark = entry.waterMark
        self.isExisting = true
    }
}

/// The weigh-in sheet. `onSave` receives kilograms — the sheet converts at the edges so the store
/// never sees display units.
struct WeightLogSheet: View {
    let draft: WeightLogDraft
    let unitSystem: UnitSystem
    let onSave: (Double, Date, String?, BodyWeightRow.WaterMark?) async -> Void
    /// Nil for a new weigh-in — there is nothing to delete yet.
    let onDelete: (() async -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var text: String = ""
    @State private var at: Date = Date()
    @State private var note: String = ""
    @State private var waterMark: BodyWeightRow.WaterMark?
    @State private var saving = false

    /// The typed value converted back to kilograms, or nil when it isn't a usable number. Accepts a
    /// comma decimal separator: a German keyboard's number pad offers "," and rejecting it would
    /// make the field feel broken for half the shipped locales.
    private var parsedKg: Double? {
        let normalised = text.replacingOccurrences(of: ",", with: ".")
            .trimmingCharacters(in: .whitespaces)
        guard let entered = Double(normalised), entered > 0 else { return nil }
        let kg = unitSystem == .imperial ? entered / UnitFormatter.poundsPerKilogram : entered
        // Same plausibility bounds the trend fold applies, so a value the maths would silently
        // drop can't be saved in the first place.
        return GoalMeasure.isPlausible(kg, cfg: GoalMeasure.weightTrend) ? kg : nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        TextField("Weight", text: $text)
                            .font(StrandFont.title2)
                            #if os(iOS)
                            .keyboardType(.decimalPad)
                            #endif
                        Text(UnitFormatter.massUnit(unitSystem))
                            .font(StrandFont.body)
                            .foregroundStyle(StrandPalette.textSecondary)
                    }
                    DatePicker("When", selection: $at, in: ...Date())
                } footer: {
                    if !text.isEmpty && parsedKg == nil {
                        Text("Enter a weight between \(UnitFormatter.massFromKilograms(GoalMeasure.weightTrend.minVal, system: unitSystem)) and \(UnitFormatter.massFromKilograms(GoalMeasure.weightTrend.maxVal, system: unitSystem)).")
                            .foregroundStyle(StrandPalette.metricAmber)
                    }
                }
                Section("Note") {
                    TextField("Optional", text: $note, axis: .vertical)
                }
                Section {
                    waterPicker
                } footer: {
                    Text("A mark leaves this weigh-in out of your scale's burn: the water moved, not your body.")
                }
                if let onDelete {
                    Section {
                        Button(role: .destructive) {
                            Task { saving = true; await onDelete(); dismiss() }
                        } label: {
                            Text("Delete weigh-in").frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            .navigationTitle(Text(draft.isExisting ? "Edit weigh-in" : "Log weight"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let kg = parsedKg else { return }
                        Task {
                            saving = true
                            await onSave(kg, at, note.isEmpty ? nil : note, waterMark)
                            dismiss()
                        }
                    }
                    .disabled(parsedKg == nil || saving)
                }
            }
        }
        .onAppear {
            let shown = unitSystem == .imperial ? UnitFormatter.kgToPounds(draft.kg) : draft.kg
            text = String(format: "%.1f", shown)
            at = draft.at
            note = draft.note ?? ""
            waterMark = draft.waterMark
        }
    }

    /// The water mark beside the note: none, or what moved the water.
    private var waterPicker: some View {
        Picker("Water mark", selection: $waterMark) {
            Text("No mark").tag(BodyWeightRow.WaterMark?.none)
            ForEach(BodyWeightRow.WaterMark.allCases, id: \.self) { mark in
                Text(WaterMarkText.name(mark)).tag(BodyWeightRow.WaterMark?.some(mark))
            }
        }
    }
}

/// A water mark in words (`BodyWeightRow.WaterMark`), for the sheet and the logbook.
/// Kotlin twin: `WeightSheet.waterMarkLabel`.
enum WaterMarkText {
    static func name(_ mark: BodyWeightRow.WaterMark) -> String {
        switch mark {
        case .creatineStarted: String(localized: "Creatine started")
        case .creatineStopped: String(localized: "Creatine stopped")
        case .period: String(localized: "Your period")
        case .saltyOrParty: String(localized: "Salty food or a party")
        case .newMedicine: String(localized: "New medicine")
        }
    }
}
