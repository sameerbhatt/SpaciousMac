import AppKit
import SpaciousCore
import SwiftUI

struct OverviewView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if model.availableUpdate != nil { UpdateBanner() }
                DiskSummary()
                if !model.hasFullDiskAccess { FullDiskAccessBanner() }
                if !model.skippedLocations.isEmpty && model.phase != .idle { SkippedLocationsNote() }
                if model.phase == .scanning { ScanProgressCard() }
                if !model.suggestions.isEmpty { SuggestionsSection() }
                if model.root != nil {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 380), spacing: 16, alignment: .top)], spacing: 16) {
                        NotableFoldersCard()
                        LargestFilesCard()
                        if model.systemBreakdown?.parts.isEmpty == false { SystemDataCard() }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 1100, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Overview")
    }
}

// MARK: - Disk bar

private struct BarSegment: Identifiable {
    let id: String
    let label: String
    let bytes: Int64
    let color: Color
    var node: FileNode?
}

struct DiskSummary: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let _ = model.treeVersion
        if let volume = model.volume {
            Card {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(volume.name.uppercased())
                            .font(.caption.weight(.semibold))
                            .tracking(0.6)
                            .foregroundStyle(.secondary)
                        Text("\(volume.available.bytes) available")
                            .font(.system(size: 38, weight: .bold, design: .rounded))
                            .monospacedDigit()
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 4) {
                        Text("\(volume.used.bytes) used of \(volume.total.bytes)")
                        Text("\(Int((volume.usedFraction * 100).rounded()))% full")
                            .foregroundStyle(volume.usedFraction > 0.9 ? .orange : .secondary)
                            .fontWeight(volume.usedFraction > 0.9 ? .semibold : .regular)
                    }
                    .font(.callout)
                    .monospacedDigit()
                }

                let segments = segments(for: volume)
                DiskBar(segments: segments, total: volume.total)
                LegendGrid(segments: segments)

                if volume.purgeable > 500_000_000 {
                    Label("Available space includes \(volume.purgeable.bytes) macOS can clear on its own when needed, like local Time Machine snapshots and iCloud files.", systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func segments(for volume: VolumeInfo) -> [BarSegment] {
        var result: [BarSegment] = []
        if let root = model.root, model.lastScanScope == .wholeDisk {
            let top = root.children.filter { $0.kind != .smallFiles }.prefix(5)
            for (index, node) in top.enumerated() {
                result.append(BarSegment(id: "n\(index)", label: node.name, bytes: node.size, color: Palette.branch(index), node: node))
            }
            let shown = top.reduce(0) { $0 + $1.size }
            let rest = max(0, root.size - shown)
            if rest > 0 {
                result.append(BarSegment(id: "rest", label: "Everything else", bytes: rest, color: Palette.branch(6, ring: 2)))
            }
            // The read-only macOS system volume, plus anything the scan couldn't read.
            let other = max(0, volume.used - root.size)
            if other > 0 {
                let label = model.hasFullDiskAccess ? "macOS and system" : "macOS, system and unread"
                result.append(BarSegment(id: "system", label: label, bytes: other, color: Palette.system))
            }
        } else {
            result.append(BarSegment(id: "used", label: "Used", bytes: volume.used, color: Palette.branch(0)))
        }
        result.append(BarSegment(id: "free", label: "Available", bytes: volume.available, color: Palette.free))
        return result
    }
}

private struct DiskBar: View {
    @Environment(AppModel.self) private var model
    let segments: [BarSegment]
    let total: Int64

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 1) {
                ForEach(segments) { segment in
                    let width = total > 0 ? geo.size.width * CGFloat(segment.bytes) / CGFloat(total) : 0
                    Rectangle()
                        .fill(segment.color)
                        .frame(width: max(0, width - 1))
                        .help("\(segment.label): \(segment.bytes.bytes)")
                        .onTapGesture { if let node = segment.node { model.reveal(node) } }
                }
            }
        }
        .frame(height: 26)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .animation(.easeOut(duration: 0.35), value: segments.map(\.bytes))
    }
}

private struct LegendGrid: View {
    let segments: [BarSegment]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), alignment: .leading)], alignment: .leading, spacing: 6) {
            ForEach(segments) { segment in
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 3).fill(segment.color).frame(width: 10, height: 10)
                    Text(segment.label).lineLimit(1).truncationMode(.middle)
                    Text(segment.bytes.bytes).foregroundStyle(.secondary).monospacedDigit()
                }
                .font(.caption)
            }
        }
    }
}

// MARK: - Banners and progress

struct FullDiskAccessBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "lock.shield")
                .font(.title2)
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 4) {
                Text("See everything on your Mac").font(.headline)
                Text("Without Full Disk Access, macOS hides folders like Mail, Messages and other apps' data, so some space shows up as unread. In System Settings, turn on SpaciousMac under Full Disk Access, then rescan.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 6) {
                Button("Open System Settings") { Permissions.openFullDiskAccessSettings() }
                    .buttonStyle(.borderedProminent)
                Button("Rescan") { model.startScan() }
                    .buttonStyle(.link)
            }
        }
        .padding(14)
        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
    }
}

struct SkippedLocationsNote: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "icloud.slash")
                .foregroundStyle(.secondary)
            Text("Not scanned: \(ListFormatter.localizedString(byJoining: model.skippedLocations)). Opening these can make macOS ask for permission or download files.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            SettingsLink { Text("Change…") }
        }
        .padding(.horizontal, 4)
    }
}

struct ScanProgressCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Card {
            HStack(spacing: 12) {
                ProgressView().controlSize(.small)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Scanning \(model.scope.title.lowercased())…").font(.headline)
                    Text("\(model.progress.files.formatted()) files · \(model.progress.bytes.bytes) so far")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    if !model.currentPath.isEmpty {
                        Text(model.currentPath)
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                Spacer()
                Button("Stop") { model.cancelScan() }
            }
        }
    }
}

// MARK: - Cards

struct NotableFoldersCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Card {
            CardHeader(title: "Where your space is", subtitle: "Folders holding the most, with nothing inside dominating them")
            if model.notableFolders.isEmpty {
                Text("No large folders found.").foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(model.notableFolders) { node in
                        NodeRow(node: node, icon: Image(systemName: "folder.fill"), maxSize: model.notableFolders.first?.size ?? 1)
                    }
                }
            }
        }
    }
}

struct LargestFilesCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Card {
            CardHeader(title: "Largest files", subtitle: "Single files taking the most space")
            if model.largestFiles.isEmpty {
                Text("No files over 1 MB found.").foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(model.largestFiles.prefix(10)) { node in
                        NodeRow(node: node, icon: FileIcon.image(for: node), maxSize: model.largestFiles.first?.size ?? 1)
                    }
                }
            }
        }
    }
}

struct CardHeader: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.headline)
            Text(subtitle).font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// A clickable row that opens the item in Explore.
struct NodeRow: View {
    @Environment(AppModel.self) private var model
    let node: FileNode
    let icon: Image
    let maxSize: Int64

    var body: some View {
        Button { model.reveal(node) } label: {
            HStack(spacing: 10) {
                icon
                    .resizable()
                    .scaledToFit()
                    .frame(width: 18, height: 18)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(node.label).lineLimit(1).truncationMode(.middle)
                    Text(node.parent?.displayPath ?? node.displayPath)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                Spacer(minLength: 8)
                SizeBar(fraction: maxSize > 0 ? Double(node.size) / Double(maxSize) : 0)
                    .frame(width: 60)
                Text(node.size.bytes)
                    .monospacedDigit()
                    .frame(minWidth: 70, alignment: .trailing)
            }
            .hoverRow()
        }
        .buttonStyle(.plain)
        .help("Open in Explore")
        .contextMenu { NodeContextMenu(node: node) }
    }
}

struct NodeContextMenu: View {
    @Environment(AppModel.self) private var model
    let node: FileNode

    var body: some View {
        Button("Show in Finder") { model.showInFinder(node) }
        Button("Open in Explore") { model.reveal(node) }
        Button("Copy Path") { model.copyPath(node) }
        if model.refusal(for: node) == nil, model.basketStatus(of: node) == .none {
            Divider()
            Button("Add to Clean Up") { model.add(node) }
        }
    }
}

struct SizeBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                Capsule().fill(Color.accentColor.opacity(0.7))
                    .frame(width: max(2, geo.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: 5)
    }
}

enum FileIcon {
    @MainActor
    static func image(for node: FileNode) -> Image {
        guard let path = node.url?.path, node.kind == .file else { return Image(systemName: node.symbol) }
        return Image(nsImage: NSWorkspace.shared.icon(forFile: path))
    }
}

// MARK: - Suggestions

struct SuggestionsSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Card {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("You can likely get back")
                        .foregroundStyle(.secondary)
                    Text(model.suggestionsTotal.bytes)
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .monospacedDigit()
                }
                Spacer()
                Button("Review All Suggestions") {
                    model.addAllSuggestions()
                    model.sidebar = .cleanUp
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
            Text("Largest first. Green items rebuild themselves when needed. Orange ones are probably fine but worth a look. Nothing is removed until you confirm in Clean Up.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 12, alignment: .top)], spacing: 12) {
                ForEach(model.suggestions) { suggestion in
                    SuggestionCard(suggestion: suggestion)
                }
            }
        }
    }
}

struct SuggestionCard: View {
    @Environment(AppModel.self) private var model
    let suggestion: Suggestion

    var body: some View {
        let queued = model.isQueued(suggestion)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(suggestion.size.bytes)
                    .font(.title2.weight(.bold))
                    .monospacedDigit()
                Spacer()
                TierChip(tier: suggestion.rule.tier)
            }
            Text(suggestion.rule.title).font(.headline)
            Text(suggestion.rule.explanation)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Label(suggestion.rule.comesBack, systemImage: "arrow.clockwise")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
            Text(itemsSummary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            HStack {
                Button {
                    queued ? model.remove(suggestion) : model.add(suggestion)
                } label: {
                    Label(queued ? "Added" : "Add to Clean Up", systemImage: queued ? "checkmark" : "plus")
                }
                .tint(queued ? .green : nil)
                Button("Show Me") { showMe() }
                    .buttonStyle(.link)
            }
            .controlSize(.small)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.background, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator.opacity(0.6)))
    }

    private var itemsSummary: String {
        let names = suggestion.items.prefix(3).map(\.node.label).joined(separator: ", ")
        let more = suggestion.items.count - 3
        let count = suggestion.items.count == 1 ? "1 item" : "\(suggestion.items.count) items"
        return more > 0 ? "\(count): \(names) and \(more) more" : "\(count): \(names)"
    }

    private func showMe() {
        guard let first = suggestion.items.first?.node else { return }
        if suggestion.items.count == 1 {
            model.reveal(first)
        } else {
            model.focus = first.parent ?? model.root
            model.selection = first
            model.sidebar = .explore
        }
    }
}
