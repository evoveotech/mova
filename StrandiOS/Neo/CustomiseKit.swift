import SwiftUI
import UIKit
import StrandDesign

// MARK: - MOVA Customise: shared pieces
//
// Pills, a wrapping row, and a grid whose items can be dragged into a new order inside a scroll view.

/// A row of choices with one filled in. `selection` may match none of them.
struct CustomisePills<Value: Hashable>: View {
    let options: [(value: Value, title: String)]
    let selection: Value?
    var track: Color = StrandPalette.surfaceRaised
    let pick: (Value) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 2))
        layout {
            ForEach(options, id: \.value) { option in
                let chosen = option.value == selection
                Button { pick(option.value) } label: {
                    Text(option.title).font(NeoStyle.button)
                        .foregroundStyle(chosen ? StrandPalette.surfaceRaised : StrandPalette.textSecondary)
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .padding(.horizontal, MovaMetrics.space2)
                        .frame(maxWidth: .infinity, minHeight: NeoStyle.minHitTarget)
                        .background(chosen ? StrandPalette.textPrimary : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
        .padding(4)
        .background(track, in: RoundedRectangle(cornerRadius: NeoStyle.readingRadius, style: .continuous))
    }
}

/// Left to right, wrapping onto as many lines as it takes.
struct CustomiseFlow: Layout {
    var spacing: CGFloat = MovaMetrics.space2

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = frames(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: proposal.width ?? frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(subviews, width: bounds.width)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0
        return subviews.map { view in
            var size = view.sizeThatFits(.unspecified)
            if size.width > width { size = view.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            if x > 0, x + size.width > width { x = 0; y += line + spacing; line = 0 }
            defer { x += size.width + spacing; line = max(line, size.height) }
            return CGRect(origin: CGPoint(x: x, y: y), size: size)
        }
    }
}

// MARK: - Reordering

/// Where the items of a reorderable grid sit. The grid's layout and its dragging both use this, so a tile
/// can never be dropped anywhere but where it is drawn.
enum CustomiseSlots {
    static func columnWidth(_ width: CGFloat, columns: Int, spacing: CGFloat) -> CGFloat {
        max(0, (width - spacing * CGFloat(columns - 1)) / CGFloat(columns))
    }

    /// Rows share the height of their tallest item.
    static func frames(heights: [CGFloat], width: CGFloat, columns: Int, spacing: CGFloat) -> [CGRect] {
        let columns = max(1, columns), wide = columnWidth(width, columns: columns, spacing: spacing)
        var out: [CGRect] = [], y: CGFloat = 0
        for start in stride(from: 0, to: heights.count, by: columns) {
            let row = heights[start..<min(start + columns, heights.count)], tall = row.max() ?? 0
            for column in 0..<row.count {
                out.append(CGRect(x: CGFloat(column) * (wide + spacing), y: y, width: wide, height: tall))
            }
            y += tall + spacing
        }
        return out
    }

    /// The slot a dragged item belongs in when its middle is at `middle`. In a list it takes a neighbour's
    /// place once it passes that neighbour's middle, which stays put even when the rows differ in height.
    static func target(for middle: CGPoint, from index: Int, movable: Int, frames: [CGRect], columns: Int) -> Int {
        let slots = frames.prefix(movable)
        if columns <= 1 {
            if let up = slots.indices.first(where: { $0 < index && middle.y < slots[$0].midY }) { return up }
            return slots.indices.last { $0 > index && middle.y > slots[$0].midY } ?? index
        }
        return slots.firstIndex { $0.insetBy(dx: $0.width * 0.15, dy: $0.height * 0.15).contains(middle) } ?? index
    }
}

private struct CustomiseSlotLayout: Layout {
    let columns: Int
    let spacing: CGFloat

    private func frames(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
        let wide = CustomiseSlots.columnWidth(width, columns: columns, spacing: spacing)
        let heights = subviews.map { $0.sizeThatFits(ProposedViewSize(width: wide, height: nil)).height }
        return CustomiseSlots.frames(heights: heights, width: width, columns: columns, spacing: spacing)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 320, height: 0)).width
        return CGSize(width: width, height: frames(subviews, width: width).last?.maxY ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(subviews, width: bounds.width)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       proposal: ProposedViewSize(frame.size))
        }
    }
}

/// Items in slots, the first `movable` of which can be dragged by their handle. The dragged item floats under
/// the finger while a faded copy keeps its place in the order, and the scroll view follows near its edges.
struct CustomiseReorderGrid<Item: Identifiable, Tile: View>: View {
    let items: [Item]
    let movable: Int
    var columns = 1
    var spacing: CGFloat = MovaMetrics.space2
    /// Put this item at this place among the movable ones.
    let place: (Item.ID, Int) -> Void
    /// The item, its place (nil when it cannot be moved), and the handle to show in it.
    @ViewBuilder let tile: (Item, Int?, CustomiseHandle) -> Tile

    private struct Drag {
        let token = UUID()
        let id: Item.ID
        let start: CGRect
        /// Kept here as well as in `items`, because several finger movements can arrive before a redraw.
        var order: [Item.ID]
        var offset: CGSize = .zero
        var settling = false
    }

    @State private var drag: Drag?
    @State private var heights: [Item.ID: CGFloat] = [:]
    @State private var width: CGFloat = 0

    var body: some View {
        CustomiseSlotLayout(columns: columns, spacing: spacing) {
            ForEach(items) { item in
                let index = items.firstIndex { $0.id == item.id } ?? 0
                tile(item, index < movable ? index : nil, CustomiseHandle { follow($0, item.id) })
                    .opacity(drag?.id == item.id ? 0.3 : 1)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights[item.id] = $0 }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .overlay(alignment: .topLeading) {
            if let drag, let item = items.first(where: { $0.id == drag.id }) {
                tile(item, drag.order.firstIndex(of: drag.id), CustomiseHandle(onDrag: nil))
                    .frame(width: drag.start.width, height: drag.start.height)
                    .scaleEffect(drag.settling ? 1 : 1.03)
                    .offset(x: drag.start.minX + drag.offset.width, y: drag.start.minY + drag.offset.height)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .zIndex(drag == nil ? 0 : 1)
    }

    private func frames(_ order: [Item.ID]) -> [CGRect] {
        CustomiseSlots.frames(heights: order.map { heights[$0] ?? 0 }, width: width, columns: columns, spacing: spacing)
    }

    private func follow(_ phase: CustomiseHandle.Phase, _ id: Item.ID) {
        switch phase {
        case .began:
            guard drag == nil || drag?.settling == true else { return }
            let order = items.map(\.id)
            guard let index = order.firstIndex(of: id), index < movable else { return }
            drag = Drag(id: id, start: frames(order)[index], order: order)
            StrandHaptic.selection.play()
        case .moved(let offset):
            guard var now = drag, now.id == id, !now.settling, let index = now.order.firstIndex(of: id) else { return }
            now.offset = offset
            let middle = CGPoint(x: now.start.midX + offset.width, y: now.start.midY + offset.height)
            let target = CustomiseSlots.target(for: middle, from: index, movable: movable,
                                               frames: frames(now.order), columns: columns)
            if target != index { now.order.insert(now.order.remove(at: index), at: target) }
            drag = now
            if target != index {
                withAnimation(StrandMotion.interactive) { place(id, target) }
                StrandHaptic.selection.play()
            }
        case .ended:
            guard let now = drag, now.id == id, !now.settling, let index = now.order.firstIndex(of: id) else { return }
            let slot = frames(now.order)[index]
            withAnimation(StrandMotion.interactive) {
                drag?.settling = true
                drag?.offset = CGSize(width: slot.minX - now.start.minX, height: slot.minY - now.start.minY)
            } completion: {
                if drag?.token == now.token { drag = nil }
            }
        }
    }
}

/// The two-line grip. It takes hold the moment it is touched, so the page never scrolls instead.
/// VoiceOver skips it: each item offers "Move up" and "Move down" actions.
struct CustomiseHandle: View {
    enum Phase { case began, moved(CGSize), ended }

    /// nil draws the grip alone, for the copy that floats under the finger.
    let onDrag: ((Phase) -> Void)?

    var body: some View {
        Image(systemName: "equal").font(.system(size: 17, weight: .semibold))
            .foregroundStyle(StrandPalette.textPrimary)
            .frame(width: NeoStyle.minHitTarget, height: NeoStyle.minHitTarget)
            .overlay { if let onDrag { CustomiseDragPad(onDrag: onDrag) } }
            .accessibilityHidden(true)
    }
}

/// A UIKit recogniser, because a SwiftUI drag can lose to the scroll view and is never told it was cancelled.
private struct CustomiseDragPad: UIViewRepresentable {
    let onDrag: (CustomiseHandle.Phase) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onDrag) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        let press = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pressed))
        press.minimumPressDuration = 0
        press.allowableMovement = .greatestFiniteMagnitude
        view.addGestureRecognizer(press)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { context.coordinator.onDrag = onDrag }

    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) { coordinator.stop() }

    @MainActor final class Coordinator: NSObject {
        var onDrag: (CustomiseHandle.Phase) -> Void
        private weak var press: UILongPressGestureRecognizer?
        private weak var scroll: UIScrollView?
        private var start = CGPoint.zero
        private var link: CADisplayLink?

        init(_ onDrag: @escaping (CustomiseHandle.Phase) -> Void) { self.onDrag = onDrag }

        @objc func pressed(_ press: UILongPressGestureRecognizer) {
            switch press.state {
            case .began:
                self.press = press
                scroll = sequence(first: press.view?.superview, next: { $0?.superview })
                    .lazy.compactMap { $0 as? UIScrollView }.first
                start = press.location(in: scroll)
                onDrag(.began)
                link = CADisplayLink(target: self, selector: #selector(tick))
                link?.add(to: .main, forMode: .common)
            case .changed:
                report()
            case .ended, .cancelled, .failed:
                stop()
            default: break
            }
        }

        func stop() {
            guard link != nil else { return }
            link?.invalidate()
            link = nil
            onDrag(.ended)
        }

        /// Measured in the scroll view's content, so it stays right while the page moves underneath.
        private func report() {
            guard let press else { return }
            let now = press.location(in: scroll)
            onDrag(.moved(CGSize(width: now.x - start.x, height: now.y - start.y)))
        }

        /// Scrolls while the finger is held near the top or bottom. Runs only during a drag.
        @objc private func tick() {
            guard let press, let scroll else { return }
            let edge: CGFloat = 72, inset = scroll.adjustedContentInset
            let y = press.location(in: scroll).y - scroll.contentOffset.y
            let above = inset.top + edge - y, below = y - (scroll.bounds.height - inset.bottom - edge)
            let speed = above > 0 ? -min(above, edge) / 7 : below > 0 ? min(below, edge) / 7 : 0
            guard speed != 0 else { return }
            let top = -inset.top, bottom = max(top, scroll.contentSize.height - scroll.bounds.height + inset.bottom)
            let next = min(bottom, max(top, scroll.contentOffset.y + speed))
            guard next != scroll.contentOffset.y else { return }
            scroll.contentOffset.y = next
            report()
        }
    }
}

extension EditableLayoutDraft {
    /// Moves a shown item to this place among the shown ones.
    mutating func place(_ id: Item.ID, at target: Int) {
        guard let from = visible.firstIndex(where: { $0.id == id }), from != target,
              visible.indices.contains(target) else { return }
        moveVisible(from: IndexSet(integer: from), to: target > from ? target + 1 : target)
    }
}

extension View {
    /// VoiceOver's way to reorder. Offers only the moves that are possible.
    func customiseMoves(place: Int?, count: Int, move: @escaping (Int) -> Void) -> some View {
        accessibilityActions {
            if let place, place > 0 { Button("Move up") { move(place - 1) } }
            if let place, place < count - 1 { Button("Move down") { move(place + 1) } }
        }
    }
}
