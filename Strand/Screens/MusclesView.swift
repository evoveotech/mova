import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandImport
import WhoopStore

// MARK: - Muscles (spec 034)
//
// Where the user's recent lifting went, drawn onto a body figure — the muscle-map view
// popularised by lifting trackers (Hevy's Muscles screen), rebuilt on MOVA's own numbers.
// Reachable from Health on iOS (pushed inside the Health tab's stack from both the Neo and
// classic surfaces); it compiles for macOS but is deliberately not wired into the sidebar.
//
// HONEST NUMBERS ONLY, per the LiftMetrics contract. The three lenses are arithmetic the
// user can redo from their own log:
//
//   Balance  — each muscle's share of credited sets over the last 28 days ("N% of recent work").
//   Fatigue  — this week's sets per muscle against the research floor of ~4 sets/week (the
//              honest version of a "fatigue" tab: it answers "how much did each muscle do",
//              not a recovered-ness score we cannot support).
//   Strength — best estimated 1RM per muscle over 28 days, Epley, primary movers only.
//
// Every figure comes from `MuscleWork.summarize` (the Swift⇄Kotlin twin) over
// `liftWindowSets`, so the two platforms draw the same body for the same log.

struct MusclesView: View {

    /// The question the figure is answering right now.
    enum Lens: String, CaseIterable {
        case balance, fatigue, strength

        var label: String {
            switch self {
            case .balance:  return String(localized: "Balance")
            case .fatigue:  return String(localized: "Fatigue")
            case .strength: return String(localized: "Strength")
            }
        }
    }

    @EnvironmentObject private var repo: Repository
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue

    @State private var lens: Lens = .balance
    @State private var side: LiftBodySide = .front
    /// The 28-day rollup (Balance + Strength) and the 7-day one (Fatigue).
    @State private var month: MuscleWork.Summary?
    @State private var week: MuscleWork.Summary?
    @State private var loaded = false

    private var unitSystem: UnitSystem { UnitSystem(rawValue: unitSystemRaw) ?? .metric }

    private static let balanceWindowDays = 28
    private static let fatigueWindowDays = 7

    /// The rollup the active lens reads.
    private var summary: MuscleWork.Summary? { lens == .fatigue ? week : month }

    private var windowDays: Int {
        lens == .fatigue ? Self.fatigueWindowDays : Self.balanceWindowDays
    }

    // MARK: - Figures per lens

    /// Fractional sets one muscle did in the active window.
    private func credited(_ muscle: LiftMuscle) -> Double {
        summary?.credited[muscle] ?? 0
    }

    /// How lit a muscle is on the figure right now — 0 base colour … 1 full hue.
    private func intensity(_ muscle: LiftMuscle) -> Double {
        guard let s = summary else { return 0 }
        switch lens {
        case .balance:
            let top = s.credited.values.max() ?? 0
            return top > 0 ? min(1, credited(muscle) / top) : 0
        case .fatigue:
            return min(1, credited(muscle) / LiftMetrics.ReferenceDose.hypertrophyMinimumSetsPerWeek)
        case .strength:
            let top = s.bestOneRepMaxKg.values.max() ?? 0
            return top > 0 ? min(1, (s.bestOneRepMaxKg[muscle] ?? 0) / top) : 0
        }
    }

    /// One list row per muscle, sorted by the lens's value, declaration order breaking ties.
    private struct Line: Identifiable {
        let muscle: LiftMuscle
        let value: String
        let rank: Double
        var id: LiftMuscle { muscle }
    }

    private var lines: [Line] {
        guard let s = summary, s.sets > 0 else { return [] }
        let order = Dictionary(uniqueKeysWithValues: LiftMuscle.ordered.enumerated().map { ($1, $0) })
        switch lens {
        case .balance:
            let total = s.credited.values.reduce(0, +)
            guard total > 0 else { return [] }
            return s.credited.map { m, v in
                let pct = Int((v / total * 100).rounded())
                return Line(muscle: m, value: String(localized: "\(pct)% of recent work"), rank: v)
            }
            .sorted { $0.rank != $1.rank ? $0.rank > $1.rank : (order[$0.muscle] ?? 0) < (order[$1.muscle] ?? 0) }
        case .fatigue:
            return s.credited.map { m, v in
                Line(muscle: m, value: String(localized: "\(LiftFormat.trim(v)) sets this week"), rank: v)
            }
            .sorted { $0.rank != $1.rank ? $0.rank > $1.rank : (order[$0.muscle] ?? 0) < (order[$1.muscle] ?? 0) }
        case .strength:
            return s.bestOneRepMaxKg.map { m, v in
                Line(muscle: m,
                     value: String(localized: "est. 1RM \(LiftFormat.weight(v, system: unitSystem))"),
                     rank: v)
            }
            .sorted { $0.rank != $1.rank ? $0.rank > $1.rank : (order[$0.muscle] ?? 0) < (order[$1.muscle] ?? 0) }
        }
    }

    /// "42 of 58 sets attributed · 31 rated" — how much of the window the figure is actually drawn from.
    private var coverageLine: String {
        guard let s = summary else { return "" }
        return String(localized: "\(s.mappedSets) of \(s.sets) sets attributed · \(s.ratedSets) rated")
    }

    // MARK: - Body

    var body: some View {
        #if os(iOS)
        if NeoDesign.enabled { neoBody } else { classicBody }
        #else
        classicBody
        #endif
    }

    #if os(iOS)
    private var neoBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                NeoPageHeader(title: "Muscles",
                              subtitle: "Where your recent lifting went — estimated.") { EmptyView() }
                SegmentedPillControl(Lens.allCases, selection: $lens,
                                     fillsAvailableWidth: true) { $0.label }
                figureSurface
                listSurface
            }
            .padding(.horizontal, MovaMetrics.screenHPadding)
            .padding(.top, MovaMetrics.space3)
            .padding(.bottom, MovaMetrics.space6)
            .frame(maxWidth: 700, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(StrandPalette.surfaceBase.ignoresSafeArea())
        .neoPage()
        .task { await load() }
    }
    #endif

    private var classicBody: some View {
        ScreenScaffold(title: "Muscles",
                       subtitle: "Where your recent lifting went — estimated.",
                       onRefresh: { await load() },
                       topBackground: liquidScaffoldSky()) {
            VStack(alignment: .leading, spacing: MovaMetrics.gap) {
                SegmentedPillControl(Lens.allCases, selection: $lens) { $0.label }
                figureSurface
                listSurface
            }
        }
        .task { await load() }
    }

    // MARK: - The figure

    private var figureSurface: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space2) {
            HStack(spacing: MovaMetrics.space3) {
                // "Front of body" / "Back of body" are the KEYS — the catalog's "Back" is already
                // taken by the navigation word (de "Zurück"), and an anatomical side is not it.
                SegmentedPillControl(LiftBodySide.allCases, selection: $side) {
                    $0 == .front ? String(localized: "Front of body")
                                 : String(localized: "Back of body")
                }
                Spacer(minLength: 0)
                Text(windowDays == 7 ? String(localized: "Last 7 days") : String(localized: "Last 28 days"))
                    .font(NeoStyle.caption).foregroundStyle(StrandPalette.textTertiary)
            }
            MuscleFigure(side: side, intensity: intensity)
                .accessibilityLabel(Text("Body map"))
            Text(coverageLine)
                .font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
            Text("Muscles come from your exercise's assigned muscles, or are guessed from its name — an estimate, not a measurement.")
                .font(NeoStyle.caption).foregroundStyle(StrandPalette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .neoBlock(.warm)
    }

    // MARK: - The list

    @ViewBuilder private var listSurface: some View {
        if loaded && (summary?.sets ?? 0) == 0 {
            VStack(alignment: .leading, spacing: MovaMetrics.space2) {
                Text("Nothing to map yet")
                    .font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                Text("Log a strength session, or import one in Data Sources, and this shows where the work went.")
                    .font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .neoBlock()
        } else if !lines.isEmpty {
            VStack(spacing: 4) {
                ForEach(lines) { line in
                    HStack {
                        Text(line.muscle.displayName)
                            .font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                        Spacer(minLength: 8)
                        Text(line.value)
                            .font(NeoStyle.name).foregroundStyle(StrandPalette.textSecondary)
                            .monospacedDigit()
                    }
                    .padding(.horizontal, NeoStyle.blockPadding)
                    .padding(.vertical, 10)
                    .background(NeoHue.warm.pale.opacity(0.45 + 0.55 * intensity(line.muscle)))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: NeoStyle.blockRadius, style: .continuous))
        }
    }

    // MARK: - Load

    private func load() async {
        guard let store = await repo.storeHandle() else { return }
        let now = Int(Date().timeIntervalSince1970)
        month = (try? await store.liftWindowSets(
            fromTs: now - Self.balanceWindowDays * 86_400, toTs: now)).map { MuscleWork.summarize($0) }
        week = (try? await store.liftWindowSets(
            fromTs: now - Self.fatigueWindowDays * 86_400, toTs: now)).map { MuscleWork.summarize($0) }
        loaded = true
    }
}

// MARK: - The figure itself

/// The segmented body, drawn from `LiftBodyMap`'s normalised shape table — the same numbers
/// the Compose canvas on Android reads, so the two figures agree on every pixel's intent.
///
/// An unlit muscle draws in the base colour; intensity sweeps the effort hue's opacity 0→1,
/// which keeps "no work" and "a lot of work" a continuous ramp rather than steps.
struct MuscleFigure: View {
    let side: LiftBodySide
    let intensity: (LiftMuscle) -> Double

    /// The figure's aspect, matching the table's intent (~1 wide : 2.1 tall).
    private static let aspect: CGFloat = 1 / 2.1

    var body: some View {
        Canvas { ctx, size in
            for region in LiftBodyMap.regions(on: side) {
                fill(ctx, shape: region.shape, size: size,
                     base: baseColor, tint: tintColor,
                     heat: region.muscle.map(intensity) ?? 0)
            }
        }
        .aspectRatio(Self.aspect, contentMode: .fit)
        .frame(maxWidth: 260)
        .frame(maxWidth: .infinity)
    }

    private var baseColor: Color { StrandPalette.textTertiary.opacity(0.28) }
    private var tintColor: Color { StrandPalette.effortColor }

    /// One shape: base fill, then the hue at `heat` opacity over it. A shape off the centre
    /// line draws twice, mirrored about x = 0.5 with its rotation negated — the table's contract.
    private func fill(_ ctx: GraphicsContext, shape: LiftBodyMap.Shape, size: CGSize,
                      base: Color, tint: Color, heat: Double) {
        var c = ctx
        let xs = shape.dx == 0 ? [(0.5, shape.rot)] : [(0.5 - shape.dx, shape.rot), (0.5 + shape.dx, -shape.rot)]
        for (cx, rot) in xs {
            let rect = CGRect(x: (cx - shape.rx) * size.width,
                              y: (shape.cy - shape.ry) * size.height,
                              width: shape.rx * 2 * size.width,
                              height: shape.ry * 2 * size.height)
            var path = Path(ellipseIn: rect)
            if rot != 0 {
                let c0 = CGPoint(x: rect.midX, y: rect.midY)
                path = path.applying(
                    CGAffineTransform(translationX: c0.x, y: c0.y)
                        .rotated(by: -rot * .pi / 180)
                        .translatedBy(x: -c0.x, y: -c0.y))
            }
            c.fill(path, with: .color(base))
            if heat > 0 { c.fill(path, with: .color(tint.opacity(heat))) }
        }
    }
}
