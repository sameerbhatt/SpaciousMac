import Darwin
import Foundation
import Synchronization

public struct ScanProgress: Sendable, Equatable {
    public var files = 0
    public var directories = 0
    public var bytes: Int64 = 0
    public var unreadableDirectories = 0
    public init() {}
}

public struct ScanOptions: Sendable {
    /// Files smaller than this are folded into one "Smaller files" entry per folder.
    public var smallFileThreshold: Int64
    /// Worker threads reading folders at once. More than the core count helps on a
    /// cold disk, where each folder read waits on the SSD.
    public var workers: Int
    /// Folders that are never opened, so macOS never asks for access to them
    /// (cloud folders, network shares, other drives). They appear in the tree
    /// marked as skipped, with no size. Either the real path or the Finder-style
    /// path (without `/System/Volumes/Data`) can be given.
    public var excludedPaths: Set<String>

    public init(smallFileThreshold: Int64 = 1_000_000, workers: Int = 16, excludedPaths: Set<String> = []) {
        self.smallFileThreshold = smallFileThreshold
        self.workers = max(1, workers)
        self.excludedPaths = Set(excludedPaths.map { FileNode.displayPath(for: $0) })
    }

    func isExcluded(_ path: String) -> Bool {
        !excludedPaths.isEmpty && excludedPaths.contains(FileNode.displayPath(for: path))
    }
}

/// Walks a folder tree and adds up the space it takes on disk.
///
/// - Uses `getattrlistbulk`, which returns names, types and allocated sizes for a
///   whole directory in a few system calls (much faster than `FileManager`).
/// - Any folder at any depth can be picked up by any worker, so one huge subtree
///   (an Xcode install, a node_modules forest) doesn't end up on a single thread.
/// - Folders are totalled bottom-up as soon as their last subfolder finishes.
/// - Counts allocated size, not logical size, so sparse and compressed files match the disk.
/// - Counts hard-linked files once.
/// - Never follows symlinks and never crosses into another volume.
/// - Read-only: it never modifies anything.
public final class DiskScanner: Sendable {
    public let options: ScanOptions

    private let fileCount = Atomic<Int>(0)
    private let dirCount = Atomic<Int>(0)
    private let byteCount = Atomic<Int64>(0)
    private let unreadableCount = Atomic<Int>(0)
    private let cancelFlag = Atomic<Bool>(false)
    private let linkedInodes = Mutex<Set<UInt64>>([])
    private let current = Mutex<String>("")

    public init(options: ScanOptions = ScanOptions()) {
        self.options = options
    }

    public var progress: ScanProgress {
        var p = ScanProgress()
        p.files = fileCount.load(ordering: .relaxed)
        p.directories = dirCount.load(ordering: .relaxed)
        p.bytes = byteCount.load(ordering: .relaxed)
        p.unreadableDirectories = unreadableCount.load(ordering: .relaxed)
        return p
    }

    /// A top-level folder currently being scanned, for progress display.
    public var currentPath: String { current.withLock { $0 } }

    public func cancel() { cancelFlag.store(true, ordering: .relaxed) }
    public var isCancelled: Bool { cancelFlag.load(ordering: .relaxed) }

    public func scan(_ url: URL, displayName: String? = nil) async -> FileNode {
        let path = url.path
        let root = FileNode(name: displayName ?? url.lastPathComponent, kind: .directory)
        root.rootURL = url
        var st = stat()
        guard lstat(path, &st) == 0 else {
            root.isUnreadable = true
            return root
        }
        let device = st.st_dev
        let queue = WorkQueue()
        queue.push([(root, path)])

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let done = Mutex<CheckedContinuation<Void, Never>?>(continuation)
            for index in 0..<options.workers {
                let thread = Thread { [self] in
                    while let (node, nodePath) = queue.pop() {
                        self.process(node, path: nodePath, device: device, root: root, queue: queue) {
                            queue.close()
                            done.withLock { $0?.resume(); $0 = nil }
                        }
                    }
                }
                thread.name = "SpaciousMac scan \(index)"
                thread.qualityOfService = .userInitiated
                thread.start()
            }
        }
        return root
    }

    // MARK: - Walking

    private func process(
        _ node: FileNode, path: String, device: dev_t, root: FileNode, queue: WorkQueue,
        onRootFinished: () -> Void
    ) {
        if node === root || node.parent === root { current.withLock { $0 = path } }
        let subdirs = readDirectory(node, path: path, device: device)
        if subdirs.isEmpty {
            complete(node, root: root, onRootFinished: onRootFinished)
        } else {
            // Set the count before any child can be picked up and finish.
            node.pendingSubfolders.store(subdirs.count, ordering: .releasing)
            queue.push(subdirs)
        }
    }

    /// Totals a finished folder, then walks up totalling every parent whose
    /// last pending subfolder this was.
    private func complete(_ node: FileNode, root: FileNode, onRootFinished: () -> Void) {
        var current = node
        while true {
            current.finish()
            if current === root {
                onRootFinished()
                return
            }
            guard let parent = current.parent else { return }
            let remaining = parent.pendingSubfolders.subtract(1, ordering: .acquiringAndReleasing).newValue
            guard remaining == 0 else { return }
            current = parent
        }
    }

    /// Reads one directory's entries. Files are recorded on `node`;
    /// subfolders are created and returned for the caller to descend into.
    private func readDirectory(_ node: FileNode, path: String, device: dev_t) -> [(FileNode, String)] {
        if isCancelled { return [] }

        let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else {
            node.isUnreadable = true
            unreadableCount.add(1, ordering: .relaxed)
            return []
        }
        defer { close(fd) }

        var st = stat()
        if fstat(fd, &st) == 0, st.st_dev != device {
            node.isOtherVolume = true
            return []
        }
        dirCount.add(1, ordering: .relaxed)

        var attrs = attrlist(
            bitmapcount: u_short(ATTR_BIT_MAP_COUNT),
            reserved: 0,
            commonattr: attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_NAME)
                | attrgroup_t(ATTR_CMN_ERROR) | attrgroup_t(ATTR_CMN_OBJTYPE) | attrgroup_t(ATTR_CMN_FILEID),
            volattr: 0,
            dirattr: 0,
            fileattr: attrgroup_t(ATTR_FILE_LINKCOUNT) | attrgroup_t(ATTR_FILE_ALLOCSIZE),
            forkattr: 0
        )

        let bufferSize = 128 * 1024
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: bufferSize, alignment: 16)
        defer { buffer.deallocate() }

        let prefix = path.hasSuffix("/") ? path : path + "/"
        let threshold = options.smallFileThreshold
        var subdirs: [(FileNode, String)] = []
        var files = 0
        var bytes: Int64 = 0

        while true {
            let count = getattrlistbulk(fd, &attrs, buffer, bufferSize, 0)
            if count < 0 {
                node.isUnreadable = true
                unreadableCount.add(1, ordering: .relaxed)
                break
            }
            if count == 0 { break }

            var cursor = UnsafeRawPointer(buffer)
            for _ in 0..<Int(count) {
                let entry = Self.parseEntry(cursor)
                cursor += Int(entry.length)
                guard entry.error == 0, !entry.name.isEmpty else { continue }

                if entry.type == Self.typeDirectory {
                    let child = FileNode(name: entry.name, kind: .directory)
                    child.parent = node
                    node.children.append(child)
                    let childPath = prefix + entry.name
                    if options.isExcluded(childPath) {
                        child.isSkipped = true
                    } else {
                        subdirs.append((child, childPath))
                    }
                    continue
                }

                // Regular files, symlinks (their own size, never the target) and others.
                var size = entry.allocSize
                if entry.linkCount > 1, entry.type == Self.typeRegular {
                    let firstSighting = linkedInodes.withLock { $0.insert(entry.fileID).inserted }
                    if !firstSighting { size = 0 }
                }
                files += 1
                bytes += size
                if size >= threshold {
                    let child = FileNode(name: entry.name, kind: .file, size: size, itemCount: 1)
                    child.parent = node
                    node.children.append(child)
                } else {
                    node.smallBytes += size
                    node.smallCount += 1
                }
            }
        }

        fileCount.add(files, ordering: .relaxed)
        byteCount.add(bytes, ordering: .relaxed)
        return subdirs
    }

    // MARK: - getattrlistbulk parsing

    static let typeRegular: UInt32 = 1   // VREG
    static let typeDirectory: UInt32 = 2 // VDIR

    struct Entry {
        var length: UInt32
        var error: UInt32 = 0
        var name = ""
        var type: UInt32 = 0
        var fileID: UInt64 = 0
        var linkCount: UInt32 = 1
        var allocSize: Int64 = 0
    }

    /// Fields appear in a fixed order, and only when their bit is set in the returned set.
    /// Values are 4-byte aligned, so 64-bit fields are read unaligned.
    static func parseEntry(_ base: UnsafeRawPointer) -> Entry {
        var entry = Entry(length: base.loadUnaligned(as: UInt32.self))
        var p = base + MemoryLayout<UInt32>.size
        let returned = p.loadUnaligned(as: attribute_set_t.self)
        p += MemoryLayout<attribute_set_t>.size

        let common = returned.commonattr
        if common & attrgroup_t(ATTR_CMN_ERROR) != 0 {
            entry.error = p.loadUnaligned(as: UInt32.self)
            p += MemoryLayout<UInt32>.size
        }
        if common & attrgroup_t(ATTR_CMN_NAME) != 0 {
            let ref = p.loadUnaligned(as: attrreference_t.self)
            let namePointer = (p + Int(ref.attr_dataoffset)).assumingMemoryBound(to: CChar.self)
            entry.name = String(cString: namePointer)
            p += MemoryLayout<attrreference_t>.size
        }
        if common & attrgroup_t(ATTR_CMN_OBJTYPE) != 0 {
            entry.type = p.loadUnaligned(as: UInt32.self)
            p += MemoryLayout<UInt32>.size
        }
        if common & attrgroup_t(ATTR_CMN_FILEID) != 0 {
            entry.fileID = p.loadUnaligned(as: UInt64.self)
            p += MemoryLayout<UInt64>.size
        }
        let file = returned.fileattr
        if file & attrgroup_t(ATTR_FILE_LINKCOUNT) != 0 {
            entry.linkCount = p.loadUnaligned(as: UInt32.self)
            p += MemoryLayout<UInt32>.size
        }
        if file & attrgroup_t(ATTR_FILE_ALLOCSIZE) != 0 {
            entry.allocSize = p.loadUnaligned(as: Int64.self)
            p += MemoryLayout<Int64>.size
        }
        return entry
    }
}

/// A blocking stack of folders waiting to be read. Last in, first out keeps
/// the scan depth-first, so memory stays low.
final class WorkQueue: @unchecked Sendable {
    private let condition = NSCondition()
    private var items: [(FileNode, String)] = []
    private var closed = false

    func push(_ batch: [(FileNode, String)]) {
        condition.lock()
        items.append(contentsOf: batch)
        if batch.count == 1 { condition.signal() } else { condition.broadcast() }
        condition.unlock()
    }

    /// Waits for work; returns nil once the scan is finished.
    func pop() -> (FileNode, String)? {
        condition.lock()
        defer { condition.unlock() }
        while items.isEmpty && !closed { condition.wait() }
        return closed ? nil : items.popLast()
    }

    func close() {
        condition.lock()
        closed = true
        items.removeAll()
        condition.broadcast()
        condition.unlock()
    }
}
