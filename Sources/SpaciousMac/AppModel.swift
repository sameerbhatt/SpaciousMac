import AppKit
import SpaciousCore
import SwiftUI

enum SidebarItem: Hashable {
    case overview, explore, cleanUp
}

enum ScanScope: Hashable {
    case wholeDisk
    case home
    case folder(URL)

    var url: URL {
        switch self {
        case .wholeDisk:
            // The writable Data volume holds everything except the read-only macOS system.
            // Scanning it directly avoids counting firmlinked folders twice.
            let data = URL(fileURLWithPath: "/System/Volumes/Data", isDirectory: true)
            return FileManager.default.fileExists(atPath: data.path) ? data : URL(fileURLWithPath: "/")
        case .home:
            return FileManager.default.homeDirectoryForCurrentUser
        case .folder(let url):
            return url
        }
    }

    var title: String {
        switch self {
        case .wholeDisk: "Whole disk"
        case .home: "Home folder"
        case .folder(let url): url.lastPathComponent
        }
    }
}

enum ScanPhase: Equatable {
    case idle, scanning, done
}

@Observable
@MainActor
final class AppModel {
    var sidebar: SidebarItem? = .overview
    var volume: VolumeInfo?
    var scope: ScanScope = .wholeDisk
    var phase: ScanPhase = .idle
    var progress = ScanProgress()
    var currentPath = ""

    var root: FileNode?
    /// Folder shown in Explore.
    var focus: FileNode?
    /// Item highlighted in Explore (in the chart and the list).
    var selection: FileNode?
    var largestFiles: [FileNode] = []
    var notableFolders: [FileNode] = []
    var lastScanDuration: Duration?
    var lastScanScope: ScanScope?
    var hasFullDiskAccess = Permissions.hasFullDiskAccess()
    /// Names of locations the last scan left out, for the Overview note.
    var skippedLocations: [String] = []

    // MARK: Cleanup state (see CleanupActions.swift)
    var suggestions: [Suggestion] = []
    /// Items queued in Clean Up, in the order they were added.
    var basket: [BasketEntry] = []
    /// The last move to the Trash, kept for Undo and Delete Permanently.
    var lastCleanup: CleanupResult?
    var notice: CleanupNotice?
    /// Bumped whenever the size tree changes after a cleanup, so views redraw.
    var treeVersion = 0
    @ObservationIgnored var lastCleanupNodes: [FileNode] = []

    // MARK: M3 (see SystemAndUpdates.swift)
    var systemBreakdown: SystemBreakdown?
    var availableUpdate: ReleaseInfo?
    var showWelcome = false
    @ObservationIgnored let cleaner = Cleaner(log: .standard)
    @ObservationIgnored let safety = SafetyGuard()

    @ObservationIgnored private var scanner: DiskScanner?
    @ObservationIgnored private var scanTask: Task<Void, Never>?

    init() {
        UserDefaults.standard.register(defaults: [UpdateSettings.autoCheckKey: true])
        refreshVolume()
    }

    func refreshVolume() {
        volume = try? VolumeInfo.current()
    }

    // MARK: - Scanning

    func startScan() {
        scanner?.cancel()
        scanTask?.cancel()

        let scanner = DiskScanner(options: ScanOptions(excludedPaths: LocationSettings.excludedPaths()))
        self.scanner = scanner
        skippedLocations = LocationSettings.skippedSummary()
        let scope = scope
        let url = scope.url
        let name = scope == .wholeDisk ? (volume?.name ?? "Macintosh HD") : scope.title

        phase = .scanning
        progress = ScanProgress()
        currentPath = ""
        hasFullDiskAccess = Permissions.hasFullDiskAccess()
        refreshVolume()
        let clock = ContinuousClock()
        let start = clock.now

        scanTask = Task {
            let poll = Task {
                while !Task.isCancelled {
                    self.progress = scanner.progress
                    self.currentPath = FileNode.displayPath(for: scanner.currentPath)
                    try? await Task.sleep(for: .milliseconds(120))
                }
            }
            let root = await Task.detached(priority: .userInitiated) {
                await scanner.scan(url, displayName: name)
            }.value
            poll.cancel()
            guard !Task.isCancelled, !scanner.isCancelled else { return }

            let fullAccess = self.hasFullDiskAccess
            let unreadable = scanner.progress.unreadableDirectories
            let (files, folders, suggestions, breakdown) = await Task.detached(priority: .userInitiated) {
                (
                    Insights.largestFiles(in: root, limit: 20),
                    Insights.notableFolders(in: root, limit: 10),
                    SuggestionEngine.suggestions(in: root),
                    SystemBreakdown.current(
                        scannedDataSize: scope == .wholeDisk ? root.size : nil,
                        unreadableFolders: unreadable,
                        hasFullDiskAccess: fullAccess
                    )
                )
            }.value

            self.progress = scanner.progress
            self.root = root
            self.focus = root
            self.selection = nil
            self.largestFiles = files
            self.notableFolders = folders
            self.suggestions = suggestions
            self.systemBreakdown = breakdown
            self.remapBasket(to: root)
            self.lastCleanupNodes = []
            self.treeVersion += 1
            self.lastScanDuration = clock.now - start
            self.lastScanScope = scope
            self.phase = .done
            self.refreshVolume()
        }
    }

    func cancelScan() {
        scanner?.cancel()
        scanTask?.cancel()
        phase = root == nil ? .idle : .done
    }

    func setScope(_ newScope: ScanScope) {
        guard newScope != scope || phase == .idle else { return }
        scope = newScope
        startScan()
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Scan"
        panel.message = "Choose a folder to see what's inside it."
        if panel.runModal() == .OK, let url = panel.url {
            setScope(.folder(url))
        }
    }

    // MARK: - Navigation

    /// Opens a folder in Explore, or highlights a file there.
    func open(_ node: FileNode) {
        if node.isDirectory, !node.children.isEmpty {
            focus = node
            selection = nil
        } else {
            selection = node
        }
    }

    func goUp() {
        guard let current = focus, let parent = current.parent else { return }
        focus = parent
        selection = current
    }

    /// Jumps from Overview to the item in Explore.
    func reveal(_ node: FileNode) {
        if node.isDirectory {
            focus = node
            selection = nil
        } else {
            focus = node.parent ?? root
            selection = node
        }
        sidebar = .explore
    }

    // MARK: - Finder

    func showInFinder(_ node: FileNode) {
        guard let url = node.url else { return }
        if node.kind == .smallFiles {
            NSWorkspace.shared.open(url)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    func copyPath(_ node: FileNode) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(node.displayPath, forType: .string)
    }
}

/// Opt-in locations. All are off by default, so a scan never triggers prompts
/// for iCloud, cloud drives or network shares.
enum LocationSettings {
    static let iCloudKey = "scanICloudDrive"
    static let cloudStorageKey = "scanCloudStorage"
    static let otherDrivesKey = "showOtherDrives"

    static var includeICloud: Bool { UserDefaults.standard.bool(forKey: iCloudKey) }
    static var includeCloudStorage: Bool { UserDefaults.standard.bool(forKey: cloudStorageKey) }
    static var showOtherDrives: Bool { UserDefaults.standard.bool(forKey: otherDrivesKey) }

    static func excludedPaths() -> Set<String> {
        // Other volumes are never entered during a scan of this disk, but they are
        // left unopened too, so network shares and automounts are never contacted.
        var paths = Set(ScanLocations.otherMounts().map(\.path))
        if !includeICloud { paths.formUnion(ScanLocations.iCloudDrive()) }
        if !includeCloudStorage { paths.formUnion(ScanLocations.cloudStorage()) }
        return paths
    }

    static func skippedSummary() -> [String] {
        var names: [String] = []
        if !includeICloud { names.append("iCloud Drive") }
        if !includeCloudStorage { names.append("Google Drive and other cloud folders") }
        names.append("network and external drives")
        return names
    }

    /// Drives that can be scanned on their own when "Other drives" is turned on.
    static func drives() -> [ScanLocations.Mount] {
        ScanLocations.otherMounts().filter { $0.isLocalDrive || ($0.isNetwork && $0.path.hasPrefix("/Volumes/")) }
    }
}

enum Permissions {
    /// Full Disk Access can't be queried directly; reading a file it protects is the standard check.
    static func hasFullDiskAccess() -> Bool {
        let fd = open("/Library/Application Support/com.apple.TCC/TCC.db", O_RDONLY)
        if fd >= 0 {
            close(fd)
            return true
        }
        return errno == ENOENT
    }

    static func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }
}
