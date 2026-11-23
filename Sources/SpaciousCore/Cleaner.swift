import Foundation

/// Decides what SpaciousMac is never allowed to remove, no matter how it was selected.
public struct SafetyGuard: Sendable {
    public let home: String

    public init(home: String = FileManager.default.homeDirectoryForCurrentUser.path) {
        self.home = FileNode.displayPath(for: home)
    }

    /// Main folders people rely on; their contents can be cleaned, but not the folder itself.
    private var mainFolders: Set<String> {
        Set(["", "/Library", "/Library/Caches", "/Library/Application Support", "/Library/Developer",
             "/Library/Containers", "/Library/Logs", "/Documents", "/Desktop", "/Downloads", "/Pictures",
             "/Movies", "/Music", "/Applications", "/Projects", "/Public"].map { home + $0 })
    }

    private var protectedAreas: [(path: String, reason: String)] {
        [
            ("/Library/Mobile Documents", "iCloud Drive"),
            ("/Library/CloudStorage", "cloud storage folders"),
            ("/Library/Keychains", "passwords and keys"),
            ("/Library/Mail", "Mail"),
            ("/Library/Messages", "Messages"),
            ("/Library/Group Containers", "data apps share with each other"),
            ("/Library/Preferences", "app settings"),
            ("/.ssh", "SSH keys"),
            ("/.gnupg", "encryption keys"),
        ].map { (home + $0.0, $0.1) }
    }

    /// Why an item can't be removed, or nil if it can.
    public func refusal(for path: String) -> String? {
        let p = FileNode.displayPath(for: path)
        guard p.hasPrefix(home + "/") else {
            return "SpaciousMac only removes items inside your home folder."
        }
        if mainFolders.contains(p) {
            return "This is one of your main folders. Choose items inside it instead."
        }
        for area in protectedAreas where p == area.path || p.hasPrefix(area.path + "/") {
            return "SpaciousMac never removes \(area.reason)."
        }
        if p.split(separator: "/").contains(where: { $0.hasSuffix(".photoslibrary") }) {
            return "SpaciousMac never removes anything from a Photos library."
        }
        return nil
    }
}

public struct TrashedItem: Codable, Sendable, Hashable {
    public let originalPath: String
    public let trashPath: String
    public let size: Int64
}

public struct CleanupResult: Sendable {
    public var moved: [TrashedItem] = []
    public var skipped: [(path: String, reason: String)] = []
    public var movedSize: Int64 { moved.reduce(0) { $0 + $1.size } }
    public init() {}
}

public protocol TrashMover: Sendable {
    /// Moves the item to the Trash and returns where it ended up.
    func trash(_ url: URL) throws -> URL
}

public struct SystemTrash: TrashMover {
    public init() {}
    public func trash(_ url: URL) throws -> URL {
        var resulting: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
        return (resulting as URL?) ?? url
    }
}

/// Moves items to the Trash, puts them back, or deletes what it moved. Never deletes anything else.
public struct Cleaner: Sendable {
    public let safety: SafetyGuard
    public let trash: TrashMover
    public let log: ActionLog?

    public init(safety: SafetyGuard = SafetyGuard(), trash: TrashMover = SystemTrash(), log: ActionLog? = nil) {
        self.safety = safety
        self.trash = trash
        self.log = log
    }

    /// - Parameter blocked: extra per-item check (e.g. "Quit Codex first"); nil means go ahead.
    public func moveToTrash(_ items: [(path: String, size: Int64)], blocked: (String) -> String? = { _ in nil }) -> CleanupResult {
        var result = CleanupResult()
        for item in items {
            if let reason = safety.refusal(for: item.path) ?? blocked(item.path) {
                result.skipped.append((item.path, reason))
                continue
            }
            guard FileManager.default.fileExists(atPath: item.path) else {
                result.skipped.append((item.path, "It's already gone."))
                continue
            }
            do {
                let destination = try trash.trash(URL(fileURLWithPath: item.path))
                result.moved.append(TrashedItem(originalPath: item.path, trashPath: destination.path, size: item.size))
            } catch {
                result.skipped.append((item.path, error.localizedDescription))
            }
        }
        log?.record("moved-to-trash", result.moved)
        return result
    }

    /// Puts items back where they were. Returns the ones that couldn't be restored.
    @discardableResult
    public func undo(_ items: [TrashedItem]) -> [TrashedItem] {
        var failed: [TrashedItem] = []
        var restored: [TrashedItem] = []
        for item in items {
            let fm = FileManager.default
            guard fm.fileExists(atPath: item.trashPath), !fm.fileExists(atPath: item.originalPath) else {
                failed.append(item)
                continue
            }
            do {
                try fm.createDirectory(atPath: (item.originalPath as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                try fm.moveItem(atPath: item.trashPath, toPath: item.originalPath)
                restored.append(item)
            } catch {
                failed.append(item)
            }
        }
        log?.record("put-back", restored)
        return failed
    }

    /// Permanently deletes items this app moved to the Trash. Anything not inside a Trash folder is refused.
    @discardableResult
    public func deletePermanently(_ items: [TrashedItem]) -> [TrashedItem] {
        var failed: [TrashedItem] = []
        var deleted: [TrashedItem] = []
        for item in items {
            let inTrash = item.trashPath.split(separator: "/").contains { $0 == ".Trash" || $0 == ".Trashes" }
            guard inTrash else {
                failed.append(item)
                continue
            }
            do {
                try FileManager.default.removeItem(atPath: item.trashPath)
                deleted.append(item)
            } catch {
                failed.append(item)
            }
        }
        log?.record("deleted-permanently", deleted)
        return failed
    }
}

/// Append-only record of everything SpaciousMac removed, one JSON object per line.
public final class ActionLog: Sendable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public static var standard: ActionLog {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SpaciousMac", isDirectory: true)
        return ActionLog(url: dir.appendingPathComponent("actions.log"))
    }

    struct Entry: Codable {
        let date: Date
        let action: String
        let items: [TrashedItem]
    }

    func record(_ action: String, _ items: [TrashedItem]) {
        guard !items.isEmpty else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard var line = try? encoder.encode(Entry(date: Date(), action: action, items: items)) else { return }
        line.append(0x0A)
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !fm.fileExists(atPath: url.path) { fm.createFile(atPath: url.path, contents: nil) }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: line)
    }
}
