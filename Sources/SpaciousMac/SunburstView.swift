import SpaciousCore
import SwiftUI

/// Interactive ring chart of the focused folder.
/// Click a folder slice to go inside, a file slice to select it, the center to go up.
struct SunburstView: View {
    @Environment(AppModel.self) private var model
    let focus: FileNode
    @State private var segments: [SunburstSegment] = []
    @State private var hovered: SunburstSegment?

    private let rings = 3

    var body: some View {
        GeometryReader { geo in
            let geometry = ChartGeometry(size: geo.size, rings: rings)
            ZStack {
                Canvas { context, _ in
                    draw(in: &context, geometry: geometry)
                }
                CenterLabel(node: hovered?.node ?? model.selection ?? focus, canGoUp: focus.parent != nil)
                    .frame(width: geometry.innerRadius * 1.7)
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let point): hovered = hit(point, geometry: geometry)
                case .ended: hovered = nil
                }
            }
            .onTapGesture { point in
                tap(at: point, geometry: geometry)
            }
            .help(hovered.map { "\($0.node.label) — \($0.node.size.bytes)" } ?? "")
        }
        .aspectRatio(1, contentMode: .fit)
        // Laid out on the main actor so it never reads the tree while a cleanup updates it.
        .task(id: LayoutKey(focus: focus.id, version: model.treeVersion)) {
            segments = SunburstLayout.segments(for: focus, rings: rings)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Ring chart of \(focus.label), \(focus.size.bytes)")
    }

    private func draw(in context: inout GraphicsContext, geometry: ChartGeometry) {
        let selected = model.selection
        for segment in segments {
            let path = geometry.path(for: segment)
            var color = Palette.color(for: segment.node, branch: segment.branch, ring: segment.ring)
            if let hovered, hovered.node === segment.node || hovered.node.isAncestor(of: segment.node) {
                color = color.opacity(0.75)
            }
            context.fill(path, with: .color(color))
            context.stroke(path, with: .color(Color(nsColor: .windowBackgroundColor)), lineWidth: 1)
            if let selected, selected === segment.node {
                context.stroke(path, with: .color(.primary), lineWidth: 2.5)
            }
        }
        let hole = Path(ellipseIn: CGRect(
            x: geometry.center.x - geometry.innerRadius,
            y: geometry.center.y - geometry.innerRadius,
            width: geometry.innerRadius * 2,
            height: geometry.innerRadius * 2
        ))
        context.fill(hole, with: .color(Color.primary.opacity(focus.parent != nil && hovered == nil ? 0.04 : 0.02)))
    }

    private func hit(_ point: CGPoint, geometry: ChartGeometry) -> SunburstSegment? {
        guard let ring = geometry.ring(at: point) else { return nil }
        let angle = geometry.angle(at: point)
        return SunburstLayout.hitTest(segments, angle: angle, ring: ring)
    }

    private func tap(at point: CGPoint, geometry: ChartGeometry) {
        if geometry.isInCenter(point) {
            model.goUp()
        } else if let segment = hit(point, geometry: geometry) {
            model.open(segment.node)
        }
    }
}

private struct LayoutKey: Hashable {
    let focus: ObjectIdentifier
    let version: Int
}

private struct ChartGeometry {
    let center: CGPoint
    let outerRadius: CGFloat
    let innerRadius: CGFloat
    let ringWidth: CGFloat

    init(size: CGSize, rings: Int) {
        center = CGPoint(x: size.width / 2, y: size.height / 2)
        outerRadius = max(10, min(size.width, size.height) / 2 - 4)
        innerRadius = outerRadius * 0.3
        ringWidth = (outerRadius - innerRadius) / CGFloat(rings)
    }

    func path(for segment: SunburstSegment) -> Path {
        let r0 = innerRadius + ringWidth * CGFloat(segment.ring) + 1
        let r1 = r0 + ringWidth - 1
        // Layout angles start at 12 o'clock; SwiftUI's start at 3 o'clock.
        let a0 = Angle.radians(segment.start - .pi / 2)
        let a1 = Angle.radians(segment.end - .pi / 2)
        var path = Path()
        path.addArc(center: center, radius: r1, startAngle: a0, endAngle: a1, clockwise: false)
        path.addArc(center: center, radius: r0, startAngle: a1, endAngle: a0, clockwise: true)
        path.closeSubpath()
        return path
    }

    func distance(_ point: CGPoint) -> CGFloat {
        hypot(point.x - center.x, point.y - center.y)
    }

    func isInCenter(_ point: CGPoint) -> Bool { distance(point) < innerRadius }

    func ring(at point: CGPoint) -> Int? {
        let d = distance(point)
        guard d >= innerRadius, d <= outerRadius else { return nil }
        return Int((d - innerRadius) / ringWidth)
    }

    func angle(at point: CGPoint) -> Double {
        SunburstLayout.angle(dx: Double(point.x - center.x), dy: Double(point.y - center.y))
    }
}

private struct CenterLabel: View {
    let node: FileNode
    let canGoUp: Bool

    var body: some View {
        VStack(spacing: 4) {
            Text(node.size.bytes)
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .monospacedDigit()
            Text(node.label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .truncationMode(.middle)
            if canGoUp {
                Label("Back", systemImage: "arrow.up.left")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }
}
