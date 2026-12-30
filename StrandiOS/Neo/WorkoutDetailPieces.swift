import SwiftUI
import MapKit
import StrandDesign
import StrandAnalytics

// MARK: - Workout detail: blocks that only take plain figures

/// The route on Apple's map in its muted style. Still inside the page, so the page scrolls under a thumb;
/// `interactive` is for the full-screen map.
struct WorkoutDetailMap: UIViewRepresentable {
    let points: [RouteMath.LatLng]
    var interactive = false
    var padding = UIEdgeInsets(top: 110, left: 56, bottom: 110, right: 56)

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> FramedMap {
        let map = FramedMap()
        map.delegate = context.coordinator
        map.isRotateEnabled = false
        map.isPitchEnabled = false
        map.showsUserLocation = false
        map.isUserInteractionEnabled = interactive
        let look = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        look.pointOfInterestFilter = .excludingAll
        map.preferredConfiguration = look
        return map
    }

    func updateUIView(_ map: FramedMap, context: Context) {
        guard context.coordinator.shown != points else { return }
        context.coordinator.shown = points
        map.removeOverlays(map.overlays)
        map.removeAnnotations(map.annotations)
        let coords = points.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
        guard let first = coords.first, let last = coords.last, coords.count >= 2 else { return }
        let casing = MKPolyline(coordinates: coords, count: coords.count)
        let line = MKPolyline(coordinates: coords, count: coords.count)
        context.coordinator.casing = casing
        map.addOverlays([casing, line])
        map.addAnnotations([Marker(first, String(localized: "Start"), UIColor(NeoStyle.onScene)),
                            Marker(last, String(localized: "Finish"), UIColor(NeoHue.effort.solid))])
        map.route = line.boundingMapRect
        map.inset = padding
        map.frameRoute()
    }

    /// Frames the route once the map has a size, and again if that size changes.
    final class FramedMap: MKMapView {
        var route: MKMapRect?
        var inset = UIEdgeInsets.zero
        private var framed = CGSize.zero

        func frameRoute() {
            guard let route, bounds.width > inset.left + inset.right, bounds.height > inset.top + inset.bottom else { return }
            framed = bounds.size
            setVisibleMapRect(route, edgePadding: inset, animated: false)
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            if framed != bounds.size { frameRoute() }
        }
    }

    final class Marker: NSObject, MKAnnotation {
        let coordinate: CLLocationCoordinate2D
        let title: String?
        let color: UIColor
        init(_ coordinate: CLLocationCoordinate2D, _ title: String, _ color: UIColor) {
            self.coordinate = coordinate
            self.title = title
            self.color = color
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var shown: [RouteMath.LatLng]?
        var casing: MKPolyline?

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let line = overlay as? MKPolyline else { return MKOverlayRenderer(overlay: overlay) }
            let r = MKPolylineRenderer(polyline: line)
            r.strokeColor = line === casing ? .white : UIColor(NeoHue.effort.solid)
            r.lineWidth = line === casing ? 16 : 9
            r.lineJoin = .round
            r.lineCap = .round
            return r
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let marker = annotation as? Marker else { return nil }
            let view = MKAnnotationView(annotation: marker, reuseIdentifier: nil)
            let dot = UIView(frame: CGRect(x: 0, y: 0, width: 28, height: 28))
            dot.backgroundColor = marker.color
            dot.layer.cornerRadius = 14
            dot.layer.borderWidth = 5
            dot.layer.borderColor = UIColor.white.cgColor
            let label = UILabel()
            label.text = marker.title
            label.font = .systemFont(ofSize: 13, weight: .bold)
            label.textColor = UIColor(NeoStyle.onScene)
            label.backgroundColor = .white
            label.textAlignment = .center
            label.sizeToFit()
            let wide = label.bounds.width + 20
            label.frame = CGRect(x: 14 - wide / 2, y: 32, width: wide, height: 26)
            label.layer.cornerRadius = 13
            label.clipsToBounds = true
            view.frame = dot.frame
            view.addSubview(dot)
            view.addSubview(label)
            view.displayPriority = .required
            view.isAccessibilityElement = true
            view.accessibilityLabel = marker.title
            return view
        }
    }
}

/// The whole map, to pan and zoom.
struct WorkoutDetailFullMap: View {
    let points: [RouteMath.LatLng]
    let spoken: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        WorkoutDetailMap(points: points, interactive: true)
            .ignoresSafeArea()
            .accessibilityLabel(spoken)
            .overlay(alignment: .topLeading) {
                NeoIconButton(symbol: "xmark", label: "Close") { dismiss() }
                    .padding(.horizontal, MovaMetrics.screenHPadding)
                    .padding(.top, MovaMetrics.space2)
            }
    }
}

/// One figure in the header's grid.
struct WorkoutDetailFigure: View {
    let title: LocalizedStringKey
    let value: String?
    var unit: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(NeoStyle.label).foregroundStyle(StrandPalette.textSecondary)
                .lineLimit(1).minimumScaleFactor(0.7)
            NeoNumber(value, unit: unit, font: NeoStyle.tileNumber)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// This session's Effort, solid orange, with a bar out of the scale's top.
struct WorkoutDetailEffort: View {
    let value: String
    let outOf: LocalizedStringKey
    let fraction: Double
    let spoken: String
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: MovaMetrics.space3))
            : AnyLayout(HStackLayout(alignment: .top, spacing: MovaMetrics.space4))
        layout {
            VStack(alignment: .leading, spacing: 0) {
                Text("Effort").font(NeoStyle.name)
                Text(value).font(.system(size: 50, weight: .semibold)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.5)
                Text(outOf).font(NeoStyle.name)
            }
            .frame(minWidth: 104, alignment: .leading)
            VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                NeoCompareBar(fraction, color: .white, track: NeoHue.effort.mid, height: 22)
                Text("This session's contribution to the day's Effort, as captured during the workout.")
                    .font(NeoStyle.name).fixedSize(horizontal: false, vertical: true)
            }
        }
        .foregroundStyle(Color.white)
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NeoHue.effort.solid, in: RoundedRectangle(cornerRadius: NeoStyle.heroRadius, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(spoken). \(String(localized: "This session's contribution to the day's Effort, as captured during the workout."))")
    }
}

/// The session's heart rate as capsules, each from its lowest to its highest reading and coloured by zone.
/// Tap or slide sideways to read one.
struct WorkoutDetailHeart: View {
    struct Slot: Equatable {
        let low: Double
        let high: Double
        let mean: Double
        let zone: Int
        let time: String
    }

    let slots: [Slot?]
    let average: Int?
    let axis: [String]
    let spoken: String
    @State private var picked: Int?

    /// Readings sorted into equal slices of the session. A slice with no reading stays empty.
    static func slots(_ points: [TrendPoint], from start: Int, to end: Int, zones: HRZoneSet,
                      time: (Date) -> String) -> [Slot?] {
        let count = min(24, max(1, points.count)), span = Double(max(1, end - start))
        var sorted = Array(repeating: [TrendPoint](), count: count)
        for point in points {
            let at = (point.date.timeIntervalSince1970 - Double(start)) / span
            sorted[min(count - 1, max(0, Int(at * Double(count))))].append(point)
        }
        return sorted.map { part in
            guard let first = part.first else { return nil }
            let values = part.map(\.value), mean = values.reduce(0, +) / Double(values.count)
            return Slot(low: values.min() ?? mean, high: values.max() ?? mean, mean: mean,
                        zone: zones.zoneNumber(forBPM: mean), time: time(first.date))
        }
    }

    var body: some View {
        GeometryReader { geo in
            Canvas { ctx, size in draw(&ctx, size) }
                .contentShape(Rectangle())
                .onTapGesture { pick($0.x, geo.size.width, toggles: true) }
                .simultaneousGesture(DragGesture(minimumDistance: 14).onChanged { d in
                    if abs(d.translation.width) > abs(d.translation.height) { pick(d.location.x, geo.size.width, toggles: false) }
                }.onEnded { _ in picked = nil })
        }
        .frame(height: 170)
        .accessibilityElement()
        .accessibilityLabel(spoken)
    }

    private func pick(_ x: CGFloat, _ width: CGFloat, toggles: Bool) {
        guard !slots.isEmpty, width > 0 else { return }
        let i = min(slots.count - 1, max(0, Int(x / width * CGFloat(slots.count))))
        guard slots[i] != nil else { return }
        picked = toggles && picked == i ? nil : i
    }

    private func draw(_ ctx: inout GraphicsContext, _ size: CGSize) {
        let known = slots.compactMap { $0 }, line = average.map(Double.init)
        let low = min(known.map(\.low).min() ?? 0, line ?? .infinity)
        let high = max(known.map(\.high).max() ?? 1, line ?? -.infinity)
        let range = low...max(high, low + 1), top: CGFloat = 30, foot: CGFloat = 26
        let room = size.height - top - foot
        func y(_ v: Double) -> CGFloat { top + room * (1 - NeoGraph.fraction(v, in: range)) }
        if let line {
            var path = Path()
            path.move(to: CGPoint(x: 2, y: y(line)))
            path.addLine(to: CGPoint(x: size.width - 2, y: y(line)))
            ctx.stroke(path, with: .color(StrandPalette.textPrimary),
                       style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [0.5, 8]))
        }
        let step = size.width / CGFloat(max(1, slots.count)), bar = max(3, min(12, step - 3))
        for (i, slot) in slots.enumerated() {
            guard let slot else { continue }
            let tall = max(bar * 1.6, y(slot.low) - y(slot.high) + bar), middle = (y(slot.low) + y(slot.high)) / 2
            let rect = CGRect(x: CGFloat(i) * step + (step - bar) / 2, y: middle - tall / 2, width: bar, height: tall)
            ctx.fill(Path(roundedRect: rect, cornerRadius: bar / 2),
                     with: .color(picked == i ? StrandPalette.textPrimary : WorkoutZone.color(max(1, slot.zone))))
        }
        for (i, word) in axis.enumerated() {
            let text = ctx.resolve(Text(word).font(.system(size: 12, weight: .semibold)).foregroundColor(StrandPalette.textPrimary))
            let half = text.measure(in: size).width / 2, x = size.width * CGFloat(i) / CGFloat(max(1, axis.count - 1))
            ctx.draw(text, at: CGPoint(x: min(size.width - half, max(half, x)), y: size.height - 8))
        }
        if let picked, slots.indices.contains(picked), let slot = slots[picked] {
            let words = ctx.resolve(Text("\(slot.time)  \(Int(slot.mean.rounded())) bpm").font(.system(size: 13, weight: .bold))
                .foregroundColor(StrandPalette.surfaceRaised))
            let w = words.measure(in: size).width + 20, middle = (CGFloat(picked) + 0.5) * step
            let left = min(size.width - w, max(0, middle - w / 2))
            ctx.fill(Path(roundedRect: CGRect(x: left, y: 0, width: w, height: 24), cornerRadius: 12),
                     with: .color(StrandPalette.textPrimary))
            ctx.draw(words, at: CGPoint(x: left + w / 2, y: 12))
        }
    }
}

/// Time in zones as blocks side by side, as wide as their share.
struct WorkoutDetailZones: View {
    let minutes: [Double]
    let note: LocalizedStringKey

    private var total: Double { max(minutes.reduce(0, +), 0.001) }
    private func percent(_ i: Int) -> Int { Int((minutes[i] / total * 100).rounded()) }

    private var spoken: String {
        let parts: [String] = minutes.indices.map { String(localized: "zone \($0 + 1) \(percent($0)) percent") }
        return String(localized: "Heart-rate zone split: \(parts.joined(separator: ", "))")
    }

    private func block(_ i: Int, width: CGFloat) -> some View {
        let words: Color = i < 2 ? StrandPalette.textPrimary : i == 4 ? .white : NeoStyle.trackOnHue
        return Text("\(percent(i))%")
            .font(.system(size: minutes[i] / total > 0.22 ? 22 : 14, weight: .semibold))
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            .foregroundStyle(words)
            .frame(width: width, height: 84)
            .background(WorkoutZone.color(i + 1), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    var body: some View {
        let shown = minutes.indices.filter { minutes[$0] > 0 }
        // A sliver still needs room for its number, so small shares are drawn a little wide.
        let widths: [Double] = shown.map { max(0.13, minutes[$0] / total) }
        let sum: Double = max(widths.reduce(0, +), 0.001)
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            GeometryReader { geo in
                HStack(spacing: 4) {
                    ForEach(Array(shown.enumerated()), id: \.element) { at, i in
                        let room = geo.size.width - 4 * CGFloat(shown.count - 1)
                        block(i, width: max(0, room * CGFloat(widths[at] / sum)))
                    }
                }
            }
            .frame(height: 84)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 56), spacing: 4, alignment: .leading)], alignment: .leading,
                      spacing: MovaMetrics.space2) {
                ForEach(minutes.indices, id: \.self) { i in
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 4) {
                            Circle().fill(WorkoutZone.color(i + 1)).frame(width: 9, height: 9)
                            Text("Zone \(i + 1)").font(NeoStyle.note.weight(.semibold))
                        }
                        Text(NeoText.duration(minutes[i])).font(NeoStyle.rowNumber).monospacedDigit()
                    }
                    .foregroundStyle(StrandPalette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .accessibilityElement(children: .combine)
                }
            }
            Text(note).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .neoBlock()
    }
}

/// Heart rate after the finish, as steps down from where it ended. It can also stay level or rise, and a
/// minute the strap missed is a dash.
struct WorkoutDetailRecovery: View {
    let end: Int
    /// Beats below `end` at one, two and five minutes. Negative means the heart rate rose.
    let drops: [Int?]

    var body: some View {
        let names = [String(localized: "1 min"), String(localized: "2 min"), String(localized: "5 min")]
        let all = ([end] + drops.compactMap { $0 }.map { end - $0 }).map(Double.init)
        let range = (all.min() ?? 0)...(all.max() ?? 1)
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            HStack(alignment: .bottom, spacing: MovaMetrics.space2) {
                step(bpm: end, change: nil, name: String(localized: "At the end"), range: range)
                    .accessibilityElement(children: .combine)
                ForEach(names.indices, id: \.self) { i in
                    let drop = drops.indices.contains(i) ? drops[i] : nil
                    step(bpm: drop.map { end - $0 }, change: drop.map(words), name: names[i], range: range)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(drop.map { "\(names[i]): \(String(localized: "\(end - $0) bpm")), \(words($0))" }
                                            ?? String(localized: "Heart rate recovery at \(names[i]), not available"))
                }
            }
            Text("After high-intensity effort. The change from your heart rate at the end of exercise. A lower bar means your heart rate fell. A dash means the strap did not record enough data around that minute.")
                .font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .neoBlock(.heart)
    }

    private func words(_ drop: Int) -> String {
        drop > 0 ? String(localized: "\(drop) lower") : drop < 0 ? String(localized: "\(-drop) higher") : String(localized: "No change")
    }

    private func step(bpm: Int?, change: String?, name: String, range: ClosedRange<Double>) -> some View {
        let first = change == nil && bpm != nil
        let height = bpm.map { 46 + 60 * NeoGraph.fraction(Double($0), in: range) } ?? 46
        return VStack(spacing: 5) {
            Text(change ?? " ").font(NeoStyle.unit).foregroundStyle(StrandPalette.textPrimary)
            Text(bpm.map { "\($0)" } ?? "–").font(NeoStyle.factNumber).monospacedDigit()
                .foregroundStyle(first ? NeoStyle.trackOnHue : StrandPalette.textPrimary)
                .padding(.top, MovaMetrics.space2)
                .frame(maxWidth: .infinity)
                .frame(height: height, alignment: .top)
                .background(first ? NeoHue.heart.strong : bpm == nil ? NeoStyle.trackOnHue : NeoHue.heart.mid,
                            in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            Text(name).font(NeoStyle.label).foregroundStyle(StrandPalette.textPrimary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }
}

/// A file format the route can be saved as.
struct WorkoutDetailExportTile: View {
    let format: String
    let apps: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: format).font(NeoStyle.tileNumber)
                Text(apps).font(NeoStyle.caption)
            }
            .multilineTextAlignment(.leading)
            .foregroundStyle(StrandPalette.textPrimary)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(14)
            .background(StrandPalette.surfaceRaised, in: RoundedRectangle(cornerRadius: NeoStyle.factRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Export route")
    }
}
