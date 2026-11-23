import Foundation
import Testing
@testable import SpaciousCore

/// Moves items into a folder inside the temp tree instead of the real Trash.
struct FakeTrash: TrashMover {
    let folder: URL
    func trash(_ url: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent(UUID().uuidString + "-" + url.lastPathComponent)
        try FileManager.default.moveItem(at: url, to: destination)
        return destination
    }
}

@Suite("Cleanup suggestions")
struct SuggestionTests {
    /// A fake home folder with typical clutter.
    func fakeHome() async throws -> (TempTree, FileNode) {
        let tree = try TempTree()
        try tree.file("Library/Caches/com.microsoft.VSCode.ShipIt/update.zip", bytes: 2_000_000)
        try tree.file("Library/Caches/com.example.App/blob.bin", bytes: 60_000_000)
        try tree.file("Library/Caches/com.apple.Safari/blob.bin", bytes: 60_000_000)
        try tree.file("Library/Caches/Homebrew/pkg.tar.gz", bytes: 12_000_000)
        try tree.file("Library/Caches/com.openai.codex/org.sparkle-project.Sparkle/Codex.zip", bytes: 2_000_000)
        try tree.file("Library/Caches/tiny.app/blob.bin", bytes: 1_000_000)
        try tree.file("Library/Developer/Xcode/DerivedData/MyApp-abc/Build.bin", bytes: 3_000_000)
        try tree.file("Downloads/Installer.dmg", bytes: 1_500_000)
        try tree.file("Downloads/photo.jpg", bytes: 1_500_000)
        try tree.file("Projects/old/node_modules/pkg/index.bin", bytes: 21_000_000)
        try tree.file("Projects/new/node_modules/pkg/index.bin", bytes: 21_000_000)
        let root = await DiskScanner().scan(tree.url)
        return (tree, root)
    }

    func suggestions(_ tree: TempTree, _ root: FileNode) -> [String: Suggestion] {
        let now = Date()
        let old = now.addingTimeInterval(-60 * 86_400)
        let result = SuggestionEngine.suggestions(in: root, home: tree.url.path, now: now) { url in
            url.path.contains("/old/") ? old : now
        }
        return Dictionary(uniqueKeysWithValues: result.map { ($0.id, $0) })
    }

    @Test("Each kind of clutter is found by the right rule")
    func findsClutter() async throws {
        let (tree, root) = try await fakeHome()
        let found = suggestions(tree, root)

        let updaters = found["updaters"]?.items ?? []
        #expect(Set(updaters.map(\.node.name)) == ["com.microsoft.VSCode.ShipIt", "org.sparkle-project.Sparkle"])
        #expect(Set(updaters.compactMap(\.ownerBundleID)) == ["com.microsoft.VSCode", "com.openai.codex"])
        #expect(found["package-caches"]?.items.map(\.node.name) == ["Homebrew"])
        #expect(found["xcode-derived"]?.items.map(\.node.name) == ["MyApp-abc"])
        #expect(found["installers"]?.items.map(\.node.name) == ["Installer.dmg"])
        #expect(found["node-modules"]?.items.map { $0.node.parent?.name } == ["old"])
    }

    @Test("General app caches skip Apple's, small ones, and ones a specific rule claimed")
    func appCachesFiltered() async throws {
        let (tree, root) = try await fakeHome()
        let names = suggestions(tree, root)["app-caches"]?.items.map(\.node.name) ?? []
        #expect(names == ["com.example.App"])
        #expect(suggestions(tree, root)["app-caches"]?.items.first?.ownerBundleID == "com.example.App")
    }

    @Test("No item appears in two suggestions")
    func noOverlap() async throws {
        let (tree, root) = try await fakeHome()
        let nodes = suggestions(tree, root).values.flatMap { $0.items.map(\.node) }
        for a in nodes {
            for b in nodes where a !== b {
                #expect(!a.isAncestor(of: b))
            }
        }
        #expect(Set(nodes.map(ObjectIdentifier.init)).count == nodes.count)
    }

    @Test("Owner app is guessed from reverse-DNS folder names")
    func ownerGuess() {
        #expect(SuggestionEngine.guessOwner(of: "com.openai.codex") == "com.openai.codex")
        #expect(SuggestionEngine.guessOwner(of: "com.github.GitHubClient.ShipIt") == "com.github.GitHubClient")
        #expect(SuggestionEngine.guessOwner(of: "Google") == nil)
        #expect(SuggestionEngine.guessOwner(of: "ms-playwright") == nil)
    }
}

@Suite("Safety guard")
struct SafetyGuardTests {
    let safety = SafetyGuard(home: "/Users/me")

    @Test("Items inside the home folder are allowed")
    func allowed() {
        #expect(safety.refusal(for: "/Users/me/Library/Caches/com.example.App") == nil)
        #expect(safety.refusal(for: "/System/Volumes/Data/Users/me/Downloads/a.dmg") == nil)
    }

    @Test("Outside home, main folders and protected areas are refused")
    func refused() {
        for path in [
            "/System/Library/Caches", "/Applications/Xcode.app", "/Users/other/file",
            "/Users/me", "/Users/me/Library", "/Users/me/Documents", "/Users/me/Library/Caches",
            "/Users/me/Library/Mobile Documents/com~apple~CloudDocs/a.txt",
            "/Users/me/Library/CloudStorage/GoogleDrive-x/file",
            "/Users/me/Library/Keychains/login.keychain-db",
            "/Users/me/Pictures/Photos Library.photoslibrary/originals/a.heic",
            "/Users/me/.ssh/id_ed25519",
        ] {
            #expect(safety.refusal(for: path) != nil, "\(path) should be refused")
        }
    }
}

@Suite("Cleaner")
struct CleanerTests {
    func setup() throws -> (TempTree, Cleaner, URL, URL) {
        let tree = try TempTree()
        let item = try tree.file("Library/Caches/com.example.App/blob.bin", bytes: 1_000_000)
        let trash = tree.url.appendingPathComponent(".Trash")
        let log = ActionLog(url: tree.url.appendingPathComponent("log/actions.log"))
        let cleaner = Cleaner(safety: SafetyGuard(home: tree.url.path), trash: FakeTrash(folder: trash), log: log)
        return (tree, cleaner, item.deletingLastPathComponent(), log.url)
    }

    @Test("Move to Trash, then Undo puts it back")
    func moveAndUndo() throws {
        let (tree, cleaner, folder, _) = try setup()
        defer { withExtendedLifetime(tree) {} }
        let result = cleaner.moveToTrash([(folder.path, 1_000_000)])
        try #require(result.moved.count == 1)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        #expect(FileManager.default.fileExists(atPath: result.moved[0].trashPath))

        let failed = cleaner.undo(result.moved)
        #expect(failed.isEmpty)
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("blob.bin").path))
    }

    @Test("Refused and blocked items are skipped with a reason")
    func skipped() throws {
        let (tree, cleaner, folder, _) = try setup()
        let result = cleaner.moveToTrash(
            [(tree.url.appendingPathComponent("Library").path, 0), (folder.path, 1)],
            blocked: { _ in "Quit Example first." }
        )
        #expect(result.moved.isEmpty)
        #expect(result.skipped.count == 2)
        #expect(result.skipped.last?.reason == "Quit Example first.")
        #expect(FileManager.default.fileExists(atPath: folder.path))
    }

    @Test("Delete permanently only touches items inside a Trash folder")
    func deleteOnlyFromTrash() throws {
        let (tree, cleaner, folder, _) = try setup()
        let result = cleaner.moveToTrash([(folder.path, 1_000_000)])
        let outside = try tree.file("keep.bin", bytes: 10)
        let bogus = TrashedItem(originalPath: "/x", trashPath: outside.path, size: 10)

        let failed = cleaner.deletePermanently(result.moved + [bogus])

        #expect(failed == [bogus])
        #expect(!FileManager.default.fileExists(atPath: result.moved[0].trashPath))
        #expect(FileManager.default.fileExists(atPath: outside.path))
    }

    @Test("Every action is written to the log")
    func logged() throws {
        let (tree, cleaner, folder, logURL) = try setup()
        defer { withExtendedLifetime(tree) {} }
        let result = cleaner.moveToTrash([(folder.path, 1_000_000)])
        cleaner.undo(result.moved)
        let lines = try String(contentsOf: logURL, encoding: .utf8).split(separator: "\n")
        #expect(lines.count == 2)
        #expect(lines[0].contains("moved-to-trash"))
        #expect(lines[1].contains("put-back"))
    }
}

@Suite("Tree updates after cleanup")
struct TreeUpdateTests {
    @Test("Detach subtracts sizes up the tree and reattach restores them")
    func detachReattach() async throws {
        let tree = try TempTree()
        try tree.file("a/b/big.bin", bytes: 2_000_000)
        try tree.file("a/keep.bin", bytes: 1_500_000)
        let root = await DiskScanner().scan(tree.url)
        let before = root.size
        let a = try #require(root.descendant(atDisplayPath: tree.url.appendingPathComponent("a").path))
        let b = try #require(a.descendant(atDisplayPath: tree.url.appendingPathComponent("a/b").path))
        let bSize = b.size

        let bURL = b.url
        b.detach()
        #expect(b.url == bURL, "a removed item keeps its location so the app can match and restore it")
        #expect(root.size == before - bSize)
        #expect(a.children.allSatisfy { $0 !== b })
        #expect(b.parent == nil)

        b.reattach()
        #expect(root.size == before)
        #expect(b.parent === a)
        #expect(a.children.first === b)
    }
}
