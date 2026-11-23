import Darwin
import Foundation

/// How careful someone should be before removing an item.
public enum SafetyTier: Int, Sendable, Codable, Comparable, CaseIterable {
    /// Rebuilt automatically; removing it loses nothing.
    case safe
    /// Probably fine, but worth a glance (e.g. a cache an app is slow to rebuild).
    case review
    /// The person's own files. Never suggested; only added by hand.
    case personal

    public static func < (lhs: SafetyTier, rhs: SafetyTier) -> Bool { lhs.rawValue < rhs.rawValue }

    public var label: String {
        switch self {
        case .safe: "Safe"
        case .review: "Review"
        case .personal: "Yours"
        }
    }
}

/// One kind of removable clutter, with a plain-language explanation.
public struct CleanupRule: Sendable, Identifiable {
    public enum Match: Sendable {
        /// Finder-style paths. `~` is the home folder; a component may use `*` wildcards.
        case paths([String])
        /// `node_modules` folders not touched for this many days.
        case idleNodeModules(days: Int)
    }

    public let id: String
    public let title: String
    public let group: String
    public let tier: SafetyTier
    /// What it is and what removing it does.
    public let explanation: String
    /// Whether and when it comes back.
    public let comesBack: String
    public let match: Match
    /// Items smaller than this aren't suggested.
    public var minItemSize: Int64
    /// Item names starting with any of these are left alone.
    public var excludedPrefixes: [String]
    /// App to quit before removing (when not guessed from the folder name).
    public var ownerBundleID: String?

    public init(
        id: String, title: String, group: String, tier: SafetyTier,
        explanation: String, comesBack: String, match: Match,
        minItemSize: Int64 = 1_000_000, excludedPrefixes: [String] = [], ownerBundleID: String? = nil
    ) {
        self.id = id
        self.title = title
        self.group = group
        self.tier = tier
        self.explanation = explanation
        self.comesBack = comesBack
        self.match = match
        self.minItemSize = minItemSize
        self.excludedPrefixes = excludedPrefixes
        self.ownerBundleID = ownerBundleID
    }
}

/// A file or folder a rule found.
public struct CleanupItem: Identifiable, Hashable, Sendable {
    public let node: FileNode
    public let ruleID: String
    /// App that owns the item and should be closed before it's removed.
    public let ownerBundleID: String?

    public var id: ObjectIdentifier { node.id }
    public var size: Int64 { node.size }
}

public struct Suggestion: Identifiable, Sendable {
    public let rule: CleanupRule
    public let items: [CleanupItem]

    public var id: String { rule.id }
    public var size: Int64 { items.reduce(0) { $0 + $1.size } }
}

public enum RuleCatalog {
    /// Specific rules come before general ones: an item belongs to the first rule that finds it.
    public static let standard: [CleanupRule] = [
        CleanupRule(
            id: "updaters", title: "Old app updater files", group: "Apps", tier: .safe,
            explanation: "Installers that apps like VS Code and GitHub Desktop download to update themselves and keep afterwards.",
            comesBack: "Only when the app downloads its next update.",
            match: .paths(["~/Library/Caches/*.ShipIt", "~/Library/Caches/*/org.sparkle-project.Sparkle"])
        ),
        CleanupRule(
            id: "xcode-derived", title: "Xcode build files", group: "Developer files", tier: .safe,
            explanation: "Build output and indexes Xcode keeps for each project (DerivedData).",
            comesBack: "Yes. Xcode rebuilds it the next time you build a project.",
            match: .paths(["~/Library/Developer/Xcode/DerivedData/*"]),
            ownerBundleID: "com.apple.dt.Xcode"
        ),
        CleanupRule(
            id: "simulator-caches", title: "Simulator caches", group: "Developer files", tier: .safe,
            explanation: "Temporary files the iOS Simulator keeps to start faster.",
            comesBack: "Yes, the next time you run a simulator.",
            match: .paths(["~/Library/Developer/CoreSimulator/Caches"]),
            ownerBundleID: "com.apple.iphonesimulator"
        ),
        CleanupRule(
            id: "device-support", title: "Old iPhone debugging files", group: "Developer files", tier: .review,
            explanation: "Files Xcode copies from each iOS version you've connected a device with. Old versions are rarely needed.",
            comesBack: "Yes, when you connect a device running that version again.",
            match: .paths(["~/Library/Developer/Xcode/iOS DeviceSupport/*", "~/Library/Developer/Xcode/watchOS DeviceSupport/*"]),
            minItemSize: 50_000_000
        ),
        CleanupRule(
            id: "package-caches", title: "Package download caches", group: "Developer files", tier: .safe,
            explanation: "Copies of packages that npm, Yarn, pip and Homebrew keep after installing them.",
            comesBack: "Yes. Packages are downloaded again when needed.",
            match: .paths([
                "~/.npm/_cacache", "~/Library/Caches/Yarn", "~/Library/Caches/pip",
                "~/Library/Caches/Homebrew", "~/Library/Caches/pnpm", "~/.cache/pip",
            ]),
            minItemSize: 10_000_000
        ),
        CleanupRule(
            id: "playwright", title: "Test browsers", group: "Developer files", tier: .safe,
            explanation: "Browsers that Playwright downloads for automated testing.",
            comesBack: "Yes, with npx playwright install.",
            match: .paths(["~/Library/Caches/ms-playwright"]),
            minItemSize: 10_000_000
        ),
        CleanupRule(
            id: "node-modules", title: "node_modules in idle projects", group: "Developer files", tier: .review,
            explanation: "Packages installed inside code projects you haven't worked on for over a month.",
            comesBack: "Yes. Run npm install in the project when you work on it again.",
            match: .idleNodeModules(days: 30),
            minItemSize: 20_000_000
        ),
        CleanupRule(
            id: "installers", title: "Installers in Downloads", group: "Downloads", tier: .safe,
            explanation: "Disk images and installer packages. Once an app is installed, its installer isn't needed.",
            comesBack: "No. Download it again if you ever need it.",
            match: .paths(["~/Downloads/*.dmg", "~/Downloads/*.pkg", "~/Downloads/*.iso", "~/Downloads/*.xip"])
        ),
        CleanupRule(
            id: "logs", title: "Large log files", group: "Apps", tier: .safe,
            explanation: "Diagnostic logs apps write while running. Only useful when troubleshooting.",
            comesBack: "Yes, as apps keep logging.",
            match: .paths(["~/Library/Logs/*"]),
            minItemSize: 50_000_000,
            excludedPrefixes: ["DiagnosticReports"]
        ),
        CleanupRule(
            id: "app-caches", title: "App caches", group: "Apps", tier: .review,
            explanation: "Temporary files apps keep so they load faster. Safe to clear while the app is closed.",
            comesBack: "Yes. The app rebuilds them as you use it, so it may be slower at first.",
            match: .paths(["~/Library/Caches/*"]),
            minItemSize: 50_000_000,
            // macOS's own caches are managed by the system.
            excludedPrefixes: ["com.apple.", "CloudKit", "FamilyCircle", "GeoServices", "SiriTTS"]
        ),
    ]
}

public enum SuggestionEngine {
    public static func suggestions(
        in root: FileNode,
        rules: [CleanupRule] = RuleCatalog.standard,
        home: String = FileManager.default.homeDirectoryForCurrentUser.path,
        now: Date = Date(),
        modificationDate: (URL) -> Date? = SuggestionEngine.modificationDate
    ) -> [Suggestion] {
        let homePath = FileNode.displayPath(for: home)
        var claimed: [FileNode] = []
        var result: [Suggestion] = []

        for rule in rules {
            var found: [FileNode] = []
            switch rule.match {
            case .paths(let patterns):
                for pattern in patterns {
                    let expanded = pattern.hasPrefix("~") ? homePath + pattern.dropFirst() : pattern
                    found += resolve(expanded, in: root)
                }
            case .idleNodeModules(let days):
                guard let homeNode = root.descendant(atDisplayPath: homePath) ?? (root.displayPath.hasPrefix(homePath) ? root : nil) else { break }
                let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
                found = nodeModulesFolders(in: homeNode).filter { node in
                    guard let url = node.url, let date = modificationDate(url) else { return false }
                    return date < cutoff
                }
            }

            let items = found
                .filter { node in
                    node.size >= rule.minItemSize
                        && !node.isSkipped
                        && !rule.excludedPrefixes.contains { node.name.hasPrefix($0) }
                        && !claimed.contains { $0 === node || $0.isAncestor(of: node) || node.isAncestor(of: $0) }
                }
                .sorted { $0.size > $1.size }
                .map { CleanupItem(node: $0, ruleID: rule.id, ownerBundleID: rule.ownerBundleID ?? guessOwner(of: $0)) }

            claimed += items.map(\.node)
            if !items.isEmpty { result.append(Suggestion(rule: rule, items: items)) }
        }
        return result.sorted { $0.size > $1.size }
    }

    /// Nodes matching a Finder-style path whose components may contain `*` wildcards.
    static func resolve(_ pattern: String, in root: FileNode) -> [FileNode] {
        let rootParts = root.displayPath.split(separator: "/").map(String.init)
        let parts = pattern.split(separator: "/").map(String.init)
        guard parts.count > rootParts.count, Array(parts.prefix(rootParts.count)) == rootParts else { return [] }

        var level = [root]
        for component in parts.dropFirst(rootParts.count) {
            let hasWildcard = component.contains("*") || component.contains("?")
            level = level.flatMap { node in
                node.children.filter { child in
                    child.kind != .smallFiles
                        && (hasWildcard ? fnmatch(component, child.name, 0) == 0 : child.name == component)
                }
            }
            if level.isEmpty { break }
        }
        return level
    }

    /// Top-level `node_modules` folders (not ones nested inside another).
    static func nodeModulesFolders(in node: FileNode) -> [FileNode] {
        var found: [FileNode] = []
        var stack = [node]
        while let current = stack.popLast() {
            for child in current.children where child.isDirectory {
                if child.name == "node_modules" {
                    found.append(child)
                } else if !child.name.hasPrefix(".") || child.name == ".config" {
                    stack.append(child)
                }
            }
        }
        return found
    }

    /// The app that owns a cache folder. An updater folder inside an app's cache
    /// (Sparkle) belongs to that app, not to Sparkle.
    public static func guessOwner(of node: FileNode) -> String? {
        if node.name.hasPrefix("org.sparkle-project"), let parent = node.parent {
            return guessOwner(of: parent.name)
        }
        return guessOwner(of: node.name)
    }

    /// Reverse-DNS cache folder names usually match the owning app's bundle ID.
    public static func guessOwner(of name: String) -> String? {
        let base = name.hasSuffix(".ShipIt") ? String(name.dropLast(".ShipIt".count)) : name
        let parts = base.split(separator: ".")
        guard parts.count >= 3, ["com", "org", "io", "net", "app", "dev", "co"].contains(String(parts[0]).lowercased()) else { return nil }
        return base
    }

    public static func modificationDate(_ url: URL) -> Date? {
        try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }
}
