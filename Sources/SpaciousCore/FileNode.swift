import Foundation
import Synchronization

/// One folder, file, or "smaller files" bucket in the scanned size tree.
///
/// Nodes are built by `DiskScanner` on background threads and are treated as
/// immutable once the scan returns, which is why the class is `@unchecked Sendable`.
public final class FileNode: @unchecked Sendable, Identifiable, Hashable {
    public enum Kind: Sendable {
        case directory
        case file
        /// Files below the scanner's size threshold, folded into one entry per folder.
        case smallFiles
    }

    public let name: String
    public let kind: Kind
    /// Bytes actually allocated on disk (hard links counted once).
    public internal(set) var size: Int64
    /// Number of files inside (1 for a file).
    public internal(set) var itemCount: Int
    /// Sorted largest first after the scan finishes.
    public internal(set) var children: [FileNode] = []
    public internal(set) weak var parent: FileNode?
    /// The folder, or part of it, couldn't be read (usually missing Full Disk Access).
    public internal(set) var isUnreadable = false
    /// Deliberately not opened (a cloud folder, network share or other drive the
    /// person hasn't turned on in Settings).
    public internal(set) var isSkipped = false
    /// Folder is the mount point of a different volume and was skipped.
    public internal(set) var isOtherVolume = false
    /// Set only on the root node.
    public internal(set) var rootURL: URL?

    // Scratch values used while scanning.
    var smallBytes: Int64 = 0
    var smallCount = 0
    /// Subfolders still being scanned; the folder is totalled when this reaches zero.
    let pendingSubfolders = Atomic<Int>(0)

    init(name: String, kind: Kind, size: Int64 = 0, itemCount: Int = 0) {
        self.name = name
        self.kind = kind
        self.size = size
        self.itemCount = itemCount
    }

    public var id: ObjectIdentifier { ObjectIdentifier(self) }
    public static func == (lhs: FileNode, rhs: FileNode) -> Bool { lhs === rhs }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }

    public var isDirectory: Bool { kind == .directory }

    /// Location on disk. A "smaller files" bucket points at its folder.
    /// Stays the same after `detach()`, so moved items can still be identified.
    public var url: URL? {
        if let rootURL { return rootURL }
        guard let parentURL = (parent ?? detachedFrom)?.url else { return nil }
        switch kind {
        case .smallFiles: return parentURL
        case .directory: return parentURL.appendingPathComponent(name, isDirectory: true)
        case .file: return parentURL.appendingPathComponent(name, isDirectory: false)
        }
    }

    /// Path as people see it in Finder: the Data volume prefix is removed.
    public var displayPath: String {
        guard let path = url?.path else { return name }
        return Self.displayPath(for: path)
    }

    public static func displayPath(for path: String) -> String {
        let prefix = "/System/Volumes/Data"
        if path == prefix { return "/" }
        if path.hasPrefix(prefix + "/") { return String(path.dropFirst(prefix.count)) }
        return path
    }

    /// Root first, this node last.
    public var ancestry: [FileNode] {
        var chain: [FileNode] = []
        var node: FileNode? = self
        while let n = node { chain.append(n); node = n.parent }
        return chain.reversed()
    }

    public func isAncestor(of other: FileNode) -> Bool {
        var p = other.parent
        while let n = p {
            if n === self { return true }
            p = n.parent
        }
        return false
    }

    /// Fraction of the parent's size, 0...1.
    public var shareOfParent: Double {
        guard let parent, parent.size > 0 else { return 1 }
        return Double(size) / Double(parent.size)
    }

    /// Finds a node by its Finder-style path (e.g. "/Users/me/Library/Caches").
    public func descendant(atDisplayPath path: String) -> FileNode? {
        let mine = displayPath.split(separator: "/").map(String.init)
        let target = FileNode.displayPath(for: path).split(separator: "/").map(String.init)
        guard target.count >= mine.count, Array(target.prefix(mine.count)) == mine else { return nil }
        var node = self
        for name in target.dropFirst(mine.count) {
            guard let next = node.children.first(where: { $0.name == name && $0.kind != .smallFiles }) else { return nil }
            node = next
        }
        return node
    }

    // MARK: - Updating after cleanup

    /// The folder this node was removed from, so it can be put back on Undo.
    public private(set) var detachedFrom: FileNode?

    /// Removes the node from the tree after it was moved to the Trash, and
    /// subtracts its size from every folder above it.
    public func detach() {
        guard let parent else { return }
        parent.children.removeAll { $0 === self }
        var p: FileNode? = parent
        while let n = p {
            n.size -= size
            n.itemCount -= itemCount
            p = n.parent
        }
        detachedFrom = parent
        self.parent = nil
    }

    /// Undoes `detach()`.
    public func reattach() {
        guard let parent = detachedFrom, self.parent == nil else { return }
        self.parent = parent
        parent.children.append(self)
        parent.children.sort { $0.size > $1.size }
        var p: FileNode? = parent
        while let n = p {
            n.size += size
            n.itemCount += itemCount
            p = n.parent
        }
        detachedFrom = nil
    }

    /// Totals this folder once all its subfolders are finished.
    func finish() {
        children.removeAll { $0.isOtherVolume }
        var total = smallBytes
        var items = smallCount
        for child in children {
            total += child.size
            items += child.itemCount
        }
        if smallCount > 0 {
            let bucket = FileNode(name: "Smaller files", kind: .smallFiles, size: smallBytes, itemCount: smallCount)
            bucket.parent = self
            children.append(bucket)
        }
        children.sort { $0.size > $1.size }
        size = total
        itemCount = items
    }
}
