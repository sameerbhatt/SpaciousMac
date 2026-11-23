import SpaciousCore
import SwiftUI

enum AppInfo {
    static let name = "SpaciousMac"
    static let tagline = "See what fills your Mac. Clear it with confidence."
}

enum Palette {
    /// Distinct hues for the chart's top-level slices, readable in light and dark mode.
    static let hues: [Double] = [0.58, 0.08, 0.76, 0.46, 0.95, 0.17, 0.66, 0.30]

    static func branch(_ index: Int, ring: Int = 0) -> Color {
        let hue = hues[index % hues.count]
        let saturation = max(0.28, 0.62 - Double(ring) * 0.12)
        let brightness = min(0.95, 0.78 + Double(ring) * 0.06)
        return Color(hue: hue, saturation: saturation, brightness: brightness)
    }

    static let smallFiles = Color.gray.opacity(0.45)
    static let unreadable = Color.gray.opacity(0.25)
    static let free = Color.green.opacity(0.35)
    static let system = Color.gray.opacity(0.6)

    static func color(for node: FileNode, branch: Int, ring: Int) -> Color {
        if node.kind == .smallFiles { return smallFiles }
        if node.isUnreadable && node.size == 0 { return unreadable }
        return Palette.branch(branch, ring: ring)
    }
}

extension Int64 {
    var bytes: String { ByteFormat.string(self) }
}

extension Int {
    var itemsLabel: String {
        "\(formatted()) \(self == 1 ? "item" : "items")"
    }
}

extension FileNode {
    /// Name as shown to people.
    var label: String {
        kind == .smallFiles ? "\(itemCount.formatted()) smaller files" : name
    }

    var symbol: String {
        switch kind {
        case .directory: name.hasSuffix(".app") ? "app.dashed" : "folder.fill"
        case .file: "doc.fill"
        case .smallFiles: "square.stack.3d.down.right"
        }
    }
}

/// A rounded panel used for Overview cards and the Explore info panel.
struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.separator.opacity(0.6)))
    }
}

/// Row style for clickable lists: the whole row is the hit target and highlights on hover.
struct HoverRow: ViewModifier {
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .background(hovering ? Color.primary.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 7))
            .onHover { hovering = $0 }
    }
}

extension View {
    func hoverRow() -> some View { modifier(HoverRow()) }
}
