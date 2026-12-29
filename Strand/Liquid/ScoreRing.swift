import SwiftUI
import StrandDesign

/// A Charge, Effort or Rest score ring in the style the wearer chose (Settings → Appearance → Living
/// rings): the breathing `OrganicScoreRing`, or the site's usual still gauge as `fallback`. Every score
/// ring goes through here, so the one setting holds everywhere.
struct ScoreRing<Fallback: View, Center: View>: View {
    let model: OrganicScoreVisualModel
    let tint: Color
    let score: Double?
    var decimals: Int = 0
    let frame: OrganicScoreFrame
    var diameter: CGFloat = 104
    /// Tap target diameter; nil = the full ring.
    var hitDiameter: CGFloat? = nil
    /// Which remembered number this ring continues from (see `OrganicScoreShownMemo`).
    var memoKey: String? = nil
    /// The first read has not come back: an empty track without the dash, which would read as "no data".
    var loading = false
    /// The site stacks its own centre content over the ring (the vessel idiom): the ring draws no number.
    var hidesNumber = false
    /// Centre content shown ONLY over the living ring (the site's own number stack); EmptyView for none.
    var center: () -> Center
    /// What the site draws with the living rings off — its existing still gauge.
    @ViewBuilder var fallback: () -> Fallback

    @AppStorage(LivingRingsPrefs.enabledKey) private var livingRings = LivingRingsPrefs.defaultEnabled

    var body: some View {
        if livingRings {
            OrganicScoreRing(model: model, tint: tint, score: score, decimals: decimals, frame: frame,
                             diameter: diameter, hitDiameter: hitDiameter, memoKey: memoKey,
                             loading: loading, hidesNumber: hidesNumber)
                .overlay { center() }
        } else {
            fallback()
        }
    }
}

extension ScoreRing where Center == EmptyView {
    init(model: OrganicScoreVisualModel, tint: Color, score: Double?, decimals: Int = 0,
         frame: OrganicScoreFrame, diameter: CGFloat = 104, hitDiameter: CGFloat? = nil,
         memoKey: String? = nil, loading: Bool = false, hidesNumber: Bool = false,
         @ViewBuilder fallback: @escaping () -> Fallback) {
        self.init(model: model, tint: tint, score: score, decimals: decimals, frame: frame,
                  diameter: diameter, hitDiameter: hitDiameter, memoKey: memoKey, loading: loading,
                  hidesNumber: hidesNumber, center: { EmptyView() }, fallback: fallback)
    }
}
