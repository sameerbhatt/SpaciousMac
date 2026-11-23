import Foundation

/// Summaries for the Overview screen.
public enum Insights {
    /// The biggest individual files anywhere in the tree.
    public static func largestFiles(in root: FileNode, limit: Int) -> [FileNode] {
        var files: [FileNode] = []
        var stack = [root]
        while let node = stack.popLast() {
            for child in node.children {
                switch child.kind {
                case .file: files.append(child)
                case .directory: stack.append(child)
                case .smallFiles: break
                }
            }
        }
        files.sort { $0.size > $1.size }
        return Array(files.prefix(limit))
    }

    /// Folders where space actually piles up.
    ///
    /// A folder qualifies when it holds at least `minFraction` of the scan and no single
    /// item inside it takes most of its space (otherwise that item is the real answer).
    /// No folder in the result contains another one.
    public static func notableFolders(in root: FileNode, limit: Int, minFraction: Double = 0.01) -> [FileNode] {
        guard root.size > 0 else { return [] }
        let minSize = Int64(Double(root.size) * minFraction)
        var candidates: [FileNode] = []
        var stack = root.children.filter(\.isDirectory)
        while let node = stack.popLast() {
            guard node.size >= minSize else { continue }
            let biggestChild = node.children.first?.size ?? 0
            if Double(biggestChild) < Double(node.size) * 0.6 {
                candidates.append(node)
            }
            stack.append(contentsOf: node.children.filter(\.isDirectory))
        }
        candidates.sort { $0.size > $1.size }

        var picked: [FileNode] = []
        for candidate in candidates where picked.count < limit {
            let overlaps = picked.contains { $0.isAncestor(of: candidate) || candidate.isAncestor(of: $0) }
            if !overlaps { picked.append(candidate) }
        }
        return picked
    }
}
