// Command-line scan for checking accuracy and speed without the UI.
//   swift run -c release spacious-scan [path] [--include-cloud]
import Foundation
import SpaciousCore

//   --include-cloud also scans iCloud Drive and cloud-storage folders.
let args = CommandLine.arguments.dropFirst()
let includeCloud = args.contains("--include-cloud")
let path = args.first { !$0.hasPrefix("--") } ?? "/System/Volumes/Data"
let url = URL(fileURLWithPath: path)
var excluded = Set(ScanLocations.otherMounts().map(\.path))
if !includeCloud {
    excluded.formUnion(ScanLocations.iCloudDrive())
    excluded.formUnion(ScanLocations.cloudStorage())
}
let scanner = DiskScanner(options: ScanOptions(excludedPaths: excluded))
let clock = ContinuousClock()
let start = clock.now
let root = await scanner.scan(url)
let elapsed = clock.now - start
let progress = scanner.progress

print("Scanned \(FileNode.displayPath(for: path)) in \(elapsed.formatted(.units(allowed: [.seconds, .milliseconds], width: .abbreviated)))")
print("  \(progress.files.formatted()) files, \(progress.directories.formatted()) folders, \(progress.unreadableDirectories.formatted()) unreadable")
print("  Total on disk: \(ByteFormat.string(root.size))")
if let volume = try? VolumeInfo.current() {
    print("  Volume: \(ByteFormat.string(volume.used)) used, \(ByteFormat.string(volume.available)) available of \(ByteFormat.string(volume.total))")
}
print("\nTop folders:")
for child in root.children.prefix(8) {
    print("  \(ByteFormat.string(child.size).padding(toLength: 10, withPad: " ", startingAt: 0)) \(child.name)")
}
print("\nWhere space piles up:")
for node in Insights.notableFolders(in: root, limit: 8) {
    print("  \(ByteFormat.string(node.size).padding(toLength: 10, withPad: " ", startingAt: 0)) \(node.displayPath)")
}
print("\nLargest files:")
for node in Insights.largestFiles(in: root, limit: 5) {
    print("  \(ByteFormat.string(node.size).padding(toLength: 10, withPad: " ", startingAt: 0)) \(node.displayPath)")
}

print("\nCleanup suggestions:")
let suggestions = SuggestionEngine.suggestions(in: root)
for suggestion in suggestions {
    print("  \(ByteFormat.string(suggestion.size).padding(toLength: 10, withPad: " ", startingAt: 0)) \(suggestion.rule.title) [\(suggestion.rule.tier.label)], \(suggestion.items.count) item(s)")
    for item in suggestion.items.prefix(4) {
        print("      \(ByteFormat.string(item.size).padding(toLength: 10, withPad: " ", startingAt: 0)) \(item.node.displayPath)")
    }
}
let total = suggestions.reduce(Int64(0)) { $0 + $1.size }
print("  Total: \(ByteFormat.string(total))")
