import AppKit
import SpaciousCore
import SwiftUI

/// One item queued in Clean Up.
struct BasketEntry: Identifiable {
    var node: FileNode
    /// The kind of clutter, e.g. "App caches". Nil for items added by hand from Explore.
    var ruleTitle: String?
    var explanation: String
    var comesBack: String?
    var tier: SafetyTier
    var ownerBundleID: String?
    var isChecked: Bool

    var id: ObjectIdentifier { node.id }
    var path: String { node.url?.path ?? "" }
}

enum CleanupNotice: Equatable {
    case moved(size: Int64, count: Int, skipped: [String])
    case restored(size: Int64, failed: Int)
    case deleted(size: Int64, available: Int64?, failed: Int)
}

enum BasketStatus: Equatable {
    case none
    case added
    /// A folder containing it is already queued.
    case covered(by: String)
}

extension AppModel {
    // MARK: - Totals

    /// Checked entries, leaving out any inside another checked entry so nothing is counted twice.
    var checkedEntries: [BasketEntry] {
        let checked = basket.filter(\.isChecked)
        return checked.filter { entry in !checked.contains { $0.node.isAncestor(of: entry.node) } }
    }

    var checkedTotal: Int64 { checkedEntries.reduce(0) { $0 + $1.node.size } }
    var suggestionsTotal: Int64 { suggestions.reduce(0) { $0 + $1.size } }

    // MARK: - Status

    func basketStatus(of node: FileNode) -> BasketStatus {
        if basket.contains(where: { $0.node === node }) { return .added }
        if let parent = basket.first(where: { $0.node.isAncestor(of: node) }) {
            return .covered(by: parent.node.label)
        }
        return .none
    }

    func isQueued(_ suggestion: Suggestion) -> Bool {
        suggestion.items.allSatisfy { basketStatus(of: $0.node) != .none }
    }

    /// Why a node can't be cleaned up, or nil if it can.
    func refusal(for node: FileNode) -> String? {
        if node.kind == .smallFiles { return "Choose specific files or folders instead of this group." }
        if node.isSkipped { return "This location wasn't scanned." }
        if node.parent == nil { return "This is the whole scan." }
        return safety.refusal(for: node.url?.path ?? node.displayPath)
    }

    /// Name of the running app that owns an item, if any.
    func runningAppName(for bundleID: String?) -> String? {
        guard let bundleID else { return nil }
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.localizedName
    }

    // MARK: - Adding and removing

    func add(_ suggestion: Suggestion, checked: Bool = true) {
        for item in suggestion.items {
            add(item.node, rule: suggestion.rule, owner: item.ownerBundleID, checked: checked)
        }
    }

    /// Queues every suggestion. Safe items start ticked; ones marked Review start unticked.
    func addAllSuggestions() {
        for suggestion in suggestions {
            add(suggestion, checked: suggestion.rule.tier == .safe)
        }
    }

    func remove(_ suggestion: Suggestion) {
        let nodes = Set(suggestion.items.map(\.node.id))
        basket.removeAll { nodes.contains($0.node.id) }
    }

    /// Adds anything picked in Explore. Known clutter keeps its rule's explanation.
    func add(_ node: FileNode) {
        for suggestion in suggestions {
            if let item = suggestion.items.first(where: { $0.node === node || $0.node.isAncestor(of: node) }) {
                add(node, rule: suggestion.rule, owner: item.ownerBundleID, checked: true)
                return
            }
        }
        add(node, rule: nil, owner: SuggestionEngine.guessOwner(of: node), checked: true)
    }

    private func add(_ node: FileNode, rule: CleanupRule?, owner: String?, checked: Bool) {
        guard refusal(for: node) == nil, basketStatus(of: node) == .none else { return }
        // A folder replaces anything inside it that was already queued.
        basket.removeAll { node.isAncestor(of: $0.node) }
        basket.append(BasketEntry(
            node: node,
            ruleTitle: rule?.title,
            explanation: rule?.explanation ?? "Added by you. It isn't a known cleanup item, so make sure you don't need it.",
            comesBack: rule?.comesBack,
            tier: rule?.tier ?? .personal,
            ownerBundleID: owner,
            isChecked: checked
        ))
    }

    func remove(_ entry: BasketEntry) {
        basket.removeAll { $0.id == entry.id }
    }

    func setChecked(_ entry: BasketEntry, _ checked: Bool) {
        guard let index = basket.firstIndex(where: { $0.id == entry.id }) else { return }
        basket[index].isChecked = checked
    }

    /// After a rescan, points queued entries at the new tree's nodes.
    func remapBasket(to root: FileNode) {
        basket = basket.compactMap { entry in
            guard let node = root.descendant(atDisplayPath: entry.node.displayPath) else { return nil }
            var updated = entry
            updated.node = node
            return updated
        }
    }

    // MARK: - Cleaning

    func moveCheckedToTrash() {
        let entries = checkedEntries
        guard !entries.isEmpty else { return }
        let byPath = Dictionary(entries.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })

        let result = cleaner.moveToTrash(entries.map { ($0.path, $0.node.size) }) { path in
            guard let name = self.runningAppName(for: byPath[path]?.ownerBundleID) else { return nil }
            return "Quit \(name) first, then try again."
        }

        let movedPaths = Set(result.moved.map(\.originalPath))
        let movedNodes = entries.filter { movedPaths.contains($0.path) }.map(\.node)
        // Take them off the list before detaching, and by identity, not path.
        let movedIDs = Set(movedNodes.map(\.id))
        basket.removeAll { entry in movedIDs.contains(entry.node.id) || movedNodes.contains { $0.isAncestor(of: entry.node) } }
        movedNodes.forEach { $0.detach() }

        lastCleanup = result.moved.isEmpty ? lastCleanup : result
        lastCleanupNodes = result.moved.isEmpty ? lastCleanupNodes : movedNodes
        notice = .moved(
            size: result.movedSize,
            count: result.moved.count,
            skipped: result.skipped.map { "\(($0.path as NSString).lastPathComponent): \($0.reason)" }
        )
        treeDidChange()
    }

    func undoLastCleanup() {
        guard let result = lastCleanup else { return }
        let failed = cleaner.undo(result.moved)
        let failedPaths = Set(failed.map(\.originalPath))
        if lastCleanupNodes.isEmpty {
            // The tree was rescanned since; scan again to show the restored items.
            startScan()
        } else {
            for node in lastCleanupNodes where !failedPaths.contains(node.url?.path ?? "") {
                node.reattach()
            }
            treeDidChange()
        }
        let restored = result.moved.filter { !failedPaths.contains($0.originalPath) }
        notice = .restored(size: restored.reduce(0) { $0 + $1.size }, failed: failed.count)
        lastCleanup = nil
        lastCleanupNodes = []
    }

    func deleteLastCleanupPermanently() {
        guard let result = lastCleanup else { return }
        let failed = cleaner.deletePermanently(result.moved)
        let deletedSize = result.movedSize - failed.reduce(0) { $0 + $1.size }
        refreshVolume()
        refreshSystemBreakdown()
        notice = .deleted(size: deletedSize, available: volume?.available, failed: failed.count)
        lastCleanup = nil
        lastCleanupNodes = []
    }

    /// Refreshes everything derived from the tree after items were removed or put back.
    func treeDidChange() {
        guard let root else { return }
        if let focus, focus !== root, focus.ancestry.first !== root { self.focus = root }
        if let selection, selection.ancestry.first !== root { self.selection = nil }
        largestFiles = Insights.largestFiles(in: root, limit: 20)
        notableFolders = Insights.notableFolders(in: root, limit: 10)
        suggestions = SuggestionEngine.suggestions(in: root)
        treeVersion += 1
        refreshVolume()
    }

    func showActionLog() {
        let url = ActionLog.standard.url
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.open(url)
        } else {
            notice = nil
            let alert = NSAlert()
            alert.messageText = "No cleanups yet"
            alert.informativeText = "SpaciousMac writes every item it moves, puts back or deletes to a log at \(url.path)."
            alert.runModal()
        }
    }
}
