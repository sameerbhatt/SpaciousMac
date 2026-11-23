import Foundation
import Testing
@testable import SpaciousCore

/// A throwaway folder tree under the system temp directory. Tests never touch the home folder.
final class TempTree {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("SpaciousTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    @discardableResult
    func file(_ relative: String, bytes: Int) throws -> URL {
        let target = url.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Random bytes so APFS can't store them sparsely or compressed.
        var data = Data(count: bytes)
        data.withUnsafeMutableBytes { buf in
            if let base = buf.baseAddress { arc4random_buf(base, bytes) }
        }
        try data.write(to: target)
        return target
    }

    func dir(_ relative: String) throws -> URL {
        let target = url.appendingPathComponent(relative, isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        return target
    }

    static func allocated(_ url: URL) throws -> Int64 {
        let values = try url.resourceValues(forKeys: [.totalFileAllocatedSizeKey])
        return Int64(values.totalFileAllocatedSize ?? 0)
    }

    /// Independent reference total using FileManager.
    func referenceTotal() throws -> Int64 {
        var total: Int64 = 0
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .isDirectoryKey]
        let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys)!
        for case let item as URL in enumerator {
            let values = try item.resourceValues(forKeys: Set(keys))
            if values.isDirectory != true { total += Int64(values.totalFileAllocatedSize ?? 0) }
        }
        return total
    }
}

private func child(_ node: FileNode, _ name: String) -> FileNode? {
    node.children.first { $0.name == name }
}

@Suite("Scanner")
struct ScannerTests {
    @Test("Totals match an independent FileManager count")
    func totalsMatchReference() async throws {
        let tree = try TempTree()
        try tree.file("a/big.bin", bytes: 3_000_000)
        try tree.file("a/notes.txt", bytes: 10_000)
        try tree.file("a/b/c/deep.bin", bytes: 2_000_000)
        for i in 0..<40 { try tree.file("many/f\(i).txt", bytes: 4_000) }

        let root = await DiskScanner().scan(tree.url)

        #expect(root.size == (try tree.referenceTotal()))
        #expect(root.itemCount == 43)
        #expect(!root.isUnreadable)
    }

    @Test("Big files get their own entry, small ones are folded together")
    func smallFilesAreFolded() async throws {
        let tree = try TempTree()
        let big = try tree.file("a/big.bin", bytes: 3_000_000)
        try tree.file("a/one.txt", bytes: 5_000)
        try tree.file("a/two.txt", bytes: 5_000)

        let root = await DiskScanner().scan(tree.url)
        let a = try #require(child(root, "a"))

        let bigNode = try #require(child(a, "big.bin"))
        #expect(bigNode.kind == .file)
        #expect(bigNode.size == (try TempTree.allocated(big)))
        #expect(bigNode.url?.path == big.path)

        let bucket = try #require(a.children.first { $0.kind == .smallFiles })
        #expect(bucket.itemCount == 2)
        #expect(a.children.count == 2)
    }

    @Test("Children are sorted largest first and parents add up")
    func sortedAndSummed() async throws {
        let tree = try TempTree()
        try tree.file("small/x.bin", bytes: 1_200_000)
        try tree.file("large/y.bin", bytes: 4_000_000)
        try tree.file("medium/z.bin", bytes: 2_500_000)

        let root = await DiskScanner().scan(tree.url)

        #expect(root.children.map(\.name) == ["large", "medium", "small"])
        #expect(root.size == root.children.reduce(0) { $0 + $1.size })
        for node in root.children { #expect(node.parent === root) }
    }

    @Test("Hard-linked files are counted once")
    func hardLinksCountedOnce() async throws {
        let tree = try TempTree()
        let original = try tree.file("one/data.bin", bytes: 2_000_000)
        _ = try tree.dir("two")
        try FileManager.default.linkItem(at: original, to: tree.url.appendingPathComponent("two/data.bin"))

        let root = await DiskScanner().scan(tree.url)

        #expect(root.size == (try TempTree.allocated(original)))
        #expect(root.itemCount == 2)
    }

    @Test("Symlinks are not followed")
    func symlinksNotFollowed() async throws {
        let outside = try TempTree()
        try outside.file("huge.bin", bytes: 5_000_000)
        let tree = try TempTree()
        try tree.file("real.bin", bytes: 1_500_000)
        try FileManager.default.createSymbolicLink(
            at: tree.url.appendingPathComponent("link-to-outside"),
            withDestinationURL: outside.url
        )

        let root = await DiskScanner().scan(tree.url)

        #expect(root.size < 2_000_000)
        #expect(child(root, "link-to-outside") == nil) // a symlink is a tiny file, folded into small files
    }

    @Test("Folders that can't be read are flagged, not guessed")
    func unreadableFlagged() async throws {
        let tree = try TempTree()
        try tree.file("locked/secret.bin", bytes: 2_000_000)
        let locked = tree.url.appendingPathComponent("locked")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }

        let scanner = DiskScanner()
        let root = await scanner.scan(tree.url)
        let node = try #require(child(root, "locked") as FileNode?)

        #expect(node.isUnreadable)
        #expect(node.size == 0)
        #expect(scanner.progress.unreadableDirectories == 1)
    }

    @Test("Excluded folders are never opened and are marked skipped")
    func excludedFoldersSkipped() async throws {
        let tree = try TempTree()
        try tree.file("keep/data.bin", bytes: 1_500_000)
        try tree.file("cloud/remote.bin", bytes: 3_000_000)
        // Locked, so opening it would mark it unreadable; skipping must not open it.
        let cloud = tree.url.appendingPathComponent("cloud")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: cloud.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cloud.path) }

        let scanner = DiskScanner(options: ScanOptions(excludedPaths: [cloud.path]))
        let root = await scanner.scan(tree.url)
        let node = try #require(child(root, "cloud") as FileNode?)

        #expect(node.isSkipped)
        #expect(!node.isUnreadable)
        #expect(node.size == 0)
        #expect(scanner.progress.unreadableDirectories == 0)
        #expect(root.size == (try TempTree.allocated(tree.url.appendingPathComponent("keep/data.bin"))))
    }

    @Test("Exclusions match Finder-style and Data-volume paths alike")
    func exclusionPathForms() {
        let options = ScanOptions(excludedPaths: ["/Users/me/Library/CloudStorage"])
        #expect(options.isExcluded("/System/Volumes/Data/Users/me/Library/CloudStorage"))
        #expect(options.isExcluded("/Users/me/Library/CloudStorage"))
        #expect(!options.isExcluded("/Users/me/Library"))
    }

    @Test("Mount table lists no volume of this Mac's own disk")
    func mountTable() {
        let mounts = ScanLocations.otherMounts()
        #expect(!mounts.contains { $0.path == "/" || $0.path == "/System/Volumes/Data" })
    }

    @Test("Progress counters match the result")
    func progressCounters() async throws {
        let tree = try TempTree()
        for i in 0..<10 { try tree.file("d\(i % 3)/f\(i).bin", bytes: 1_100_000) }
        let scanner = DiskScanner()
        let root = await scanner.scan(tree.url)
        #expect(scanner.progress.files == 10)
        #expect(scanner.progress.directories == 4)
        #expect(scanner.progress.bytes == root.size)
    }

    @Test("Display path hides the Data volume prefix")
    func displayPath() {
        #expect(FileNode.displayPath(for: "/System/Volumes/Data/Users/me") == "/Users/me")
        #expect(FileNode.displayPath(for: "/System/Volumes/Data") == "/")
        #expect(FileNode.displayPath(for: "/Users/me") == "/Users/me")
    }
}

@Suite("Insights and chart layout")
struct InsightTests {
    func sampleTree() async throws -> (TempTree, FileNode) {
        let tree = try TempTree()
        // "caches" spreads its space across many items; "wrapper" is just one big folder inside.
        for i in 0..<4 { try tree.file("caches/app\(i)/blob.bin", bytes: 1_500_000) }
        try tree.file("wrapper/inner/movie.bin", bytes: 6_000_000)
        try tree.file("loose.bin", bytes: 1_100_000)
        return (tree, await DiskScanner().scan(tree.url))
    }

    @Test("Largest files are sorted and complete")
    func largestFiles() async throws {
        let (_, root) = try await sampleTree()
        let files = Insights.largestFiles(in: root, limit: 3)
        #expect(files.count == 3)
        #expect(files.first?.name == "movie.bin")
        #expect(zip(files, files.dropFirst()).allSatisfy { $0.size >= $1.size })
    }

    @Test("Notable folders skip single-item wrappers and never overlap")
    func notableFolders() async throws {
        let (_, root) = try await sampleTree()
        let folders = Insights.notableFolders(in: root, limit: 10)
        let names = folders.map(\.name)
        #expect(names.contains("caches"))
        #expect(!names.contains("wrapper"))
        for a in folders { for b in folders where a !== b { #expect(!a.isAncestor(of: b)) } }
    }

    @Test("Ring 0 covers the full circle and hit testing finds slices")
    func sunburst() async throws {
        let (_, root) = try await sampleTree()
        let segments = SunburstLayout.segments(for: root, rings: 3, minAngle: 0)
        let ring0 = segments.filter { $0.ring == 0 }
        let covered = ring0.reduce(0) { $0 + $1.span }
        #expect(abs(covered - SunburstLayout.fullCircle) < 1e-9)
        #expect(ring0.first?.node === root.children.first)

        // Children sit inside their parent's angle range.
        for segment in segments where segment.ring > 0 {
            let parent = try #require(segments.first { $0.node === segment.node.parent })
            #expect(segment.start >= parent.start - 1e-9 && segment.end <= parent.end + 1e-9)
        }

        let first = try #require(ring0.first)
        let hit = SunburstLayout.hitTest(segments, angle: first.middle, ring: 0)
        #expect(hit?.node === first.node)
    }

    @Test("Angles run clockwise from 12 o'clock")
    func angles() {
        #expect(abs(SunburstLayout.angle(dx: 0, dy: -1) - 0) < 1e-9)              // up
        #expect(abs(SunburstLayout.angle(dx: 1, dy: 0) - .pi / 2) < 1e-9)         // right
        #expect(abs(SunburstLayout.angle(dx: 0, dy: 1) - .pi) < 1e-9)             // down
        #expect(abs(SunburstLayout.angle(dx: -1, dy: 0) - 3 * .pi / 2) < 1e-9)    // left
    }
}
