import Foundation

/// One slice of the ring chart. Angles are in radians, measured clockwise from 12 o'clock.
public struct SunburstSegment: Sendable, Identifiable {
    public let node: FileNode
    /// 0 is the innermost ring.
    public let ring: Int
    public let start: Double
    public let end: Double
    /// Index of the ring-0 ancestor among the focus's children; used for color.
    public let branch: Int

    public var id: ObjectIdentifier { node.id }
    public var span: Double { end - start }
    public var middle: Double { (start + end) / 2 }
}

public enum SunburstLayout {
    public static let fullCircle = 2 * Double.pi

    /// Lays out `rings` levels below `focus`. Slices narrower than `minAngle` are skipped
    /// (their space still counts toward the parent's slice).
    public static func segments(for focus: FileNode, rings: Int = 3, minAngle: Double = 0.004) -> [SunburstSegment] {
        guard focus.size > 0, rings > 0 else { return [] }
        var result: [SunburstSegment] = []

        func place(_ node: FileNode, ring: Int, start: Double, span: Double, branch: Int) {
            guard ring < rings, node.size > 0 else { return }
            var angle = start
            for child in node.children {
                let childSpan = span * Double(child.size) / Double(node.size)
                defer { angle += childSpan }
                guard childSpan >= minAngle else { continue }
                result.append(SunburstSegment(node: child, ring: ring, start: angle, end: angle + childSpan, branch: branch))
                if child.isDirectory {
                    place(child, ring: ring + 1, start: angle, span: childSpan, branch: branch)
                }
            }
        }

        var angle = 0.0
        for (index, child) in focus.children.enumerated() {
            let span = fullCircle * Double(child.size) / Double(focus.size)
            defer { angle += span }
            guard span >= minAngle else { continue }
            result.append(SunburstSegment(node: child, ring: 0, start: angle, end: angle + span, branch: index))
            if child.isDirectory {
                place(child, ring: 1, start: angle, span: span, branch: index)
            }
        }
        return result
    }

    /// Converts a point (relative to the chart's center, y pointing down) to an angle
    /// clockwise from 12 o'clock, in 0..<2π.
    public static func angle(dx: Double, dy: Double) -> Double {
        var a = atan2(dy, dx) + Double.pi / 2
        if a < 0 { a += fullCircle }
        if a >= fullCircle { a -= fullCircle }
        return a
    }

    public static func hitTest(_ segments: [SunburstSegment], angle: Double, ring: Int) -> SunburstSegment? {
        segments.first { $0.ring == ring && angle >= $0.start && angle < $0.end }
    }
}
