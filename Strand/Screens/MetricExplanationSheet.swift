import SwiftUI
import StrandDesign

// MARK: - Metric explanation sheet (FR-003)
//
// The "About {metric}" sheet — one honest explainer for every user-facing number, twin of the
// Android `MetricExplanationSheet` (`com.mova.ui`): name + meaning, the concrete reading, unit or
// scale, availability/stale/demo notes, period, source, method, direction qualifier, personal
// baseline and limitations, then a full-width Close.
//
// Registry strings (`MetricExplanation`) are rendered through `Text(LocalizedStringKey(_:))`: the
// English sentence IS the catalog key, so shared metric names ("Charge", "Steps") localize
// immediately and metric body copy resolves per-locale as catalog coverage lands — the same
// staged-coverage posture Android ships (nine of its ten locales fall back to English today).
// Context-supplied strings (formatted readings, dates, caller titles) render verbatim — they are
// runtime values, not catalog keys, and may legitimately contain `%`.

/// The small ⓘ that opens the explanation sheet for a metric. Sized + tinted as unobtrusive chrome,
/// matching TodayView's `scoreInfoButton` so the affordance reads the same on every surface.
struct MetricExplanationAction: View {
    let metric: MetricId
    var context: MetricExplanationContext = MetricExplanationContext()
    @State private var showSheet = false

    private var displayName: String {
        context.title ?? MetricExplanationRegistry.explanation(for: metric).name
    }

    var body: some View {
        Button {
            showSheet = true
        } label: {
            Image(systemName: "info.circle")
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(StrandPalette.textTertiary)
                .padding(8)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("About \(displayName)")
        .help("About this metric")
        .sheet(isPresented: $showSheet) {
            MetricExplanationSheet(metric: metric, context: context)
        }
    }
}

/// The sheet body. Presentation idioms match ScoringGuideView: a NavigationStack with an inline
/// title + Close, scrollable sections, full-screen on iOS and a fixed window on macOS.
struct MetricExplanationSheet: View {
    let metric: MetricId
    var context: MetricExplanationContext = MetricExplanationContext()
    @Environment(\.dismiss) private var dismiss

    private var entry: MetricExplanation { MetricExplanationRegistry.explanation(for: metric) }
    private var displayName: String { context.title ?? entry.name }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                    Text(LocalizedStringKey(entry.meaning))
                        .font(StrandFont.body)
                        .foregroundStyle(StrandPalette.textPrimary)

                    if context.availability == .available, let value = context.value {
                        section("Reading", text: value, verbatim: true)
                    }
                    section("Unit or scale", text: context.unit ?? entry.unit, verbatim: context.unit != nil)

                    if let availability = availabilityNote {
                        note(availability)
                    }
                    if context.stale { note("This reading is stale.") }
                    if context.demo { note("Demo data") }

                    if let period = context.period {
                        section("Date or period", text: period, verbatim: true)
                    }
                    section("Source", text: context.source ?? "Source details are unavailable.",
                            verbatim: context.source != nil)
                    if let note = context.sourceAccessNote {
                        Text(note)
                            .font(StrandFont.body)
                            .foregroundStyle(StrandPalette.textSecondary)
                    }
                    section("Method",
                            text: context.methodDetail ?? context.evidenceFor(metric)?.detail
                                ?? "The exact method for this reading is undocumented.",
                            verbatim: context.methodDetail != nil,
                            qualifier: context.methodFor(metric).map(methodLabel))
                    section("Direction", text: entry.interpretation, qualifier: directionLabel(entry.direction))
                    section("Personal baseline",
                            text: context.baseline ?? "A personal reference is unavailable for this reading.",
                            verbatim: context.baseline != nil)
                    section("Limitations", text: context.limitation ?? entry.limitation,
                            verbatim: context.limitation != nil)
                }
                .padding(MovaMetrics.screenPadding)
            }
            .background(StrandPalette.surfaceBase)
            .navigationTitle(Text(LocalizedStringKey(displayName)))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .tint(StrandPalette.accent)
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 560)
        #else
        .movaSheetPresentation(largeFirst: true)
        #endif
    }

    /// One headed block — title line, optional qualifier above the body — mirroring the Android
    /// `ExplanationSection` (heading semantics + subhead title + body text).
    private func section(_ title: LocalizedStringKey, text: String,
                         verbatim: Bool = false, qualifier: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space1) {
            Text(title)
                .font(StrandFont.subhead.weight(.semibold))
                .foregroundStyle(StrandPalette.textPrimary)
                .accessibilityAddTraits(.isHeader)
            if let qualifier {
                Text(LocalizedStringKey(qualifier))
                    .font(StrandFont.body)
                    .foregroundStyle(StrandPalette.textPrimary)
            }
            Group {
                if verbatim { Text(text) } else { Text(LocalizedStringKey(text)) }
            }
            .font(StrandFont.body)
            .foregroundStyle(StrandPalette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(StrandFont.body)
            .foregroundStyle(StrandPalette.textSecondary)
    }

    private var availabilityNote: LocalizedStringKey? {
        switch context.availability {
        case .available: return nil
        case .missing: return "No reading available."
        case .calibrating: return "Calibration is in progress."
        case .permissionUnavailable: return "Required access is unavailable."
        }
    }

    private func methodLabel(_ method: MetricMethod) -> String {
        switch method {
        case .measured: return "Measured"
        case .imported: return "Imported"
        case .calculated: return "Calculated"
        case .estimated: return "Estimated"
        }
    }

    private func directionLabel(_ direction: MetricDirection) -> String {
        switch direction {
        case .higher: return "Higher values are generally favorable within this metric's model."
        case .lower: return "Lower values are generally favorable within this metric's model."
        case .target: return "Interpret the value against the applicable target."
        case .context: return "Interpretation depends on context."
        }
    }
}
