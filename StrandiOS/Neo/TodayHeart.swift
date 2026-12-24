import SwiftUI
import StrandDesign
import WhoopStore

// MARK: - Heart

/// The day's heart rate as low-to-high slots, worked out once per load from the buckets Today already reads.
struct TodayHeartDay: Equatable {
    struct Latest: Equatable { let time: Int, bpm: Double }

    let start: Int
    let slot: Int
    /// Unix seconds; the graph's right-hand edge.
    let end: Int
    let spans: [NeoCapsules.Span?]
    let low: Double?
    let average: Double?
    let high: Double?
    let latest: Latest?

    static let empty = TodayHeartDay(buckets: [], from: 0, to: 0)

    init(buckets: [HRBucket], from: Int, to: Int) {
        // Around 36 slots across a full day, never narrower than one bucket.
        let whole = max(to - from, 300)
        let slot = max(1, Int((Double(whole) / 36 / 300).rounded(.up))) * 300
        var spans = [NeoCapsules.Span?](repeating: nil, count: (whole + slot - 1) / slot)
        for bucket in buckets {
            let i = min(spans.count - 1, max(0, (bucket.ts - from) / slot))
            spans[i] = .init(min(spans[i]?.low ?? bucket.minBpm, bucket.minBpm),
                             max(spans[i]?.high ?? bucket.maxBpm, bucket.maxBpm))
        }
        start = from
        end = from + spans.count * slot
        self.slot = slot
        self.spans = buckets.isEmpty ? [] : spans
        low = buckets.map(\.minBpm).min()
        high = buckets.map(\.maxBpm).max()
        average = buckets.isEmpty ? nil : buckets.map(\.bpm).reduce(0, +) / Double(buckets.count)
        latest = buckets.last.map { Latest(time: $0.ts, bpm: $0.bpm) }
    }

    /// Whole hours along the bottom, at their true places, with "Now" at the end of today.
    func marks(isToday: Bool) -> [TodayHeartAxis.Mark] {
        let length = Double(end - start)
        guard length > 0 else { return [] }
        let step = [1, 2, 3, 6].first { length / 3600 / Double($0) <= 4.5 } ?? 6
        let calendar = Calendar.current
        var marks: [TodayHeartAxis.Mark] = []
        var next = calendar.nextDate(after: Date(timeIntervalSince1970: Double(start) - 1),
                                     matching: DateComponents(minute: 0), matchingPolicy: .nextTime)
        while let hour = next, hour.timeIntervalSince1970 <= Double(end) {
            let at = (hour.timeIntervalSince1970 - Double(start)) / length
            if calendar.component(.hour, from: hour) % step == 0, at < (isToday ? 0.86 : 0.97) {
                marks.append(.init(at: at, word: Self.word(hour)))
            }
            next = calendar.date(byAdding: .hour, value: 1, to: hour)
        }
        if isToday { marks.append(.init(at: 1, word: String(localized: "Now"))) }
        return marks
    }

    private static func word(_ hour: Date) -> String {
        AppClock.uses24Hour ? AppClock.hourMinute(hour)
            : hour.formatted(.dateTime.hour(.defaultDigits(amPM: .abbreviated)).locale(AppLanguage.activeLocale))
    }
}

struct TodayHeartBlock: View {
    let day: TodayHeartDay
    let resting: Double?
    let isToday: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: MovaMetrics.space2))
            : AnyLayout(HStackLayout(alignment: .top, spacing: MovaMetrics.space2))
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            layout {
                TodayHeartNow(day: day, isToday: isToday).frame(maxWidth: .infinity, alignment: .leading)
                if let low = day.low, let average = day.average, let high = day.high {
                    VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 3) {
                        Text("Low \(Int(low.rounded()))")
                        if isToday { Text("Average \(Int(average.rounded()))") }
                        Text("High \(Int(high.rounded()))")
                    }
                    .font(NeoStyle.body).monospacedDigit()
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize()
                }
            }
            if day.spans.isEmpty {
                TodayHeartEmpty(isToday: isToday)
            } else {
                TodayHeartGraph(day: day, resting: resting, isToday: isToday)
            }
        }
        .neoBlock(.heart)
    }
}

/// The only part of the block that listens to the once-a-second heart rate.
private struct TodayHeartNow: View {
    let day: TodayHeartDay
    let isToday: Bool
    @EnvironmentObject private var live: LiveState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var beat = false

    /// Live only while the strap is connected and sending. Anything older is labelled with its time.
    private var bpm: Int? {
        guard isToday, live.connected, let hr = live.heartRate, hr > 0 else { return nil }
        return hr
    }

    var body: some View {
        let shown = bpm ?? (isToday ? day.latest?.bpm : day.average).map { Int($0.rounded()) }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                title.font(NeoStyle.name)
                if bpm != nil {
                    Image(systemName: "heart.fill").font(NeoStyle.label)
                        .foregroundStyle(NeoHue.heart.strong)
                        .scaleEffect(beat && !reduceMotion ? 1.18 : 0.94)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.28), value: beat)
                        .accessibilityHidden(true)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: shown.map(String.init) ?? "–").font(NeoStyle.heroNumber).monospacedDigit()
                if shown != nil { Text("bpm").font(NeoStyle.number) }
            }
            .lineLimit(1).minimumScaleFactor(0.5)
            if isToday, bpm == nil {
                Text(live.connected ? "Waiting for the strap" : "Strap not connected")
                    .font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
            }
        }
        .foregroundStyle(StrandPalette.textPrimary)
        .accessibilityElement(children: .combine)
        .onChange(of: live.heartRate) { _, _ in if bpm != nil { beat.toggle() } }
    }

    private var title: Text {
        if bpm != nil { return Text("Right now") }
        guard isToday else { return Text("Day average") }
        guard let latest = day.latest else { return Text("Right now") }
        return Text("Latest, \(AppClock.hourMinute(unix: latest.time))")
    }
}

private struct TodayHeartEmpty: View {
    let isToday: Bool
    @EnvironmentObject private var live: LiveState

    var body: some View {
        Text(!isToday ? "No heart rate was recorded this day."
             : live.connected ? "Waiting for a live heartbeat…" : "Connect your strap to see live heart rate")
            .font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The day as capsules. Hold, then slide, to read any part of it; a plain tap opens the full day.
private struct TodayHeartGraph: View {
    let day: TodayHeartDay
    let resting: Double?
    let isToday: Bool
    @State private var picked: Int?

    var body: some View {
        VStack(spacing: 4) {
            NeoCapsules(day.spans, hue: .heart, baseline: resting, height: 118, accessibilityLabel: spoken)
                .overlay { GeometryReader { geo in
                    ZStack {
                        Color.clear.contentShape(Rectangle()).gesture(scrub(geo.size.width))
                        readout(geo.size)
                    }
                } }
            TodayHeartAxis(marks: day.marks(isToday: isToday))
        }
    }

    private var spoken: String {
        let low = Int((day.low ?? 0).rounded()), high = Int((day.high ?? 0).rounded())
        let average = Int((day.average ?? 0).rounded())
        guard let resting else { return String(localized: "Heart rate through the day. Low \(low), average \(average), high \(high).") }
        return String(localized: "Heart rate through the day. Low \(low), average \(average), high \(high). Resting heart rate \(Int(resting.rounded())).")
    }

    @ViewBuilder private func readout(_ size: CGSize) -> some View {
        if let picked, day.spans.indices.contains(picked), let span = day.spans[picked] {
            let x = (CGFloat(picked) + 0.5) * size.width / CGFloat(day.spans.count)
            let low = Int(span.low.rounded()), high = Int(span.high.rounded())
            let range = low == high ? "\(low)" : "\(low)–\(high)"
            Group {
                Capsule().fill(StrandPalette.textPrimary).frame(width: 2, height: size.height)
                    .position(x: x, y: size.height / 2)
                Text(verbatim: "\(AppClock.hourMinute(unix: day.start + picked * day.slot))  \(range)")
                    .font(NeoStyle.label).monospacedDigit().foregroundStyle(StrandPalette.surfaceRaised)
                    .padding(.horizontal, MovaMetrics.space3).padding(.vertical, MovaMetrics.space1)
                    .background(StrandPalette.textPrimary, in: Capsule())
                    .fixedSize()
                    .position(x: min(max(x, 70), max(70, size.width - 70)), y: 10)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    /// Held first, so scrolling the page and tapping the block both still work.
    private func scrub(_ width: CGFloat) -> some Gesture {
        LongPressGesture(minimumDuration: 0.25, maximumDistance: 8)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .local))
            .onChanged { value in
                guard case .second(true, let drag) = value, let drag, width > 0 else { return }
                let next = min(day.spans.count - 1, max(0, Int(drag.location.x / width * CGFloat(day.spans.count))))
                guard next != picked, day.spans[next] != nil else { return }
                if picked == nil { StrandHaptic.selection.play() }
                picked = next
            }
            .onEnded { _ in picked = nil }
    }
}

/// Words under the graph, each at its own time.
struct TodayHeartAxis: View {
    struct Mark: Equatable { let at: Double, word: String }
    let marks: [Mark]

    var body: some View {
        Canvas { ctx, size in
            for mark in marks {
                let text = ctx.resolve(Text(mark.word).font(.system(size: 12, weight: .semibold))
                    .foregroundColor(StrandPalette.textSecondary))
                let half = text.measure(in: size).width / 2
                ctx.draw(text, at: CGPoint(x: min(size.width - half, max(half, size.width * mark.at)), y: size.height / 2))
            }
        }
        .frame(height: 18)
        .accessibilityHidden(true)
    }
}
