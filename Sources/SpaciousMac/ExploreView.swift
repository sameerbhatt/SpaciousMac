import SpaciousCore
import SwiftUI

struct ExploreView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let _ = model.treeVersion
        Group {
            if let focus = model.focus {
                VStack(spacing: 0) {
                    Breadcrumbs(focus: focus)
                    Divider()
                    HSplitView {
                        SunburstView(focus: focus)
                            .padding(20)
                            .frame(minWidth: 340, idealWidth: 520, maxWidth: .infinity, maxHeight: .infinity)
                        VStack(spacing: 0) {
                            FolderList(focus: focus)
                            Divider()
                            InfoPanel(node: model.selection ?? focus)
                        }
                        .frame(minWidth: 360, idealWidth: 440, maxWidth: .infinity)
                    }
                }
            } else if model.phase == .scanning {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Scanning… \(model.progress.files.formatted()) files so far")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView {
                    Label("Nothing scanned yet", systemImage: "chart.pie")
                } description: {
                    Text("Scan your disk to see what's taking up space.")
                } actions: {
                    Button("Scan Now") { model.startScan() }.buttonStyle(.borderedProminent)
                }
            }
        }
        .navigationTitle("Explore")
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button("Back", systemImage: "chevron.left") { model.goUp() }
                    .disabled(model.focus?.parent == nil)
                    .keyboardShortcut(.upArrow, modifiers: .command)
                    .help("Go to the enclosing folder (⌘↑)")
            }
        }
    }
}

struct Breadcrumbs: View {
    @Environment(AppModel.self) private var model
    let focus: FileNode

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(Array(focus.ancestry.enumerated()), id: \.element.id) { index, node in
                    if index > 0 {
                        Image(systemName: "chevron.compact.right").foregroundStyle(.tertiary)
                    }
                    Button(node.label) { model.open(node) }
                        .buttonStyle(.plain)
                        .foregroundStyle(node === focus ? .primary : .secondary)
                        .fontWeight(node === focus ? .semibold : .regular)
                }
                Spacer(minLength: 12)
                Text("\(focus.size.bytes) · \(focus.itemCount.itemsLabel)")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
        }
    }
}

// MARK: - List

struct FolderList: View {
    @Environment(AppModel.self) private var model
    let focus: FileNode

    var body: some View {
        let branchIndex = Dictionary(uniqueKeysWithValues: focus.children.enumerated().map { ($1.id, $0) })
        ScrollViewReader { proxy in
            List(focus.children, selection: selectionBinding) { node in
                FolderRow(node: node, color: Palette.color(for: node, branch: branchIndex[node.id] ?? 0, ring: 0), parentSize: focus.size)
                    .tag(node)
                    .id(node.id)
            }
            .listStyle(.inset(alternatesRowBackgrounds: false))
            // Double-click or Return opens a folder; a single click selects, like Finder.
            .contextMenu(forSelectionType: FileNode.self) { nodes in
                if let node = nodes.first {
                    if node.isDirectory && !node.children.isEmpty { Button("Open") { model.open(node) } }
                    NodeContextMenu(node: node)
                }
            } primaryAction: { nodes in
                if let node = nodes.first { model.open(node) }
            }
            .onChange(of: model.selection) { _, selection in
                if let selection { withAnimation { proxy.scrollTo(selection.id) } }
            }
        }
    }

    private var selectionBinding: Binding<FileNode?> {
        Binding(
            get: { model.selection.flatMap { $0.parent === focus ? $0 : nil } },
            set: { model.selection = $0 }
        )
    }
}

struct FolderRow: View {
    @Environment(AppModel.self) private var model
    let node: FileNode
    let color: Color
    let parentSize: Int64

    var body: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 10, height: 10)
            Image(systemName: node.symbol)
                .foregroundStyle(.secondary)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(node.label)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .italic(node.kind == .smallFiles)
                if node.isSkipped {
                    Text("Not scanned · turn on in Settings")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else if node.isUnreadable {
                    Text("Couldn't read all of this")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }
            Spacer(minLength: 8)
            SizeBar(fraction: parentSize > 0 ? Double(node.size) / Double(parentSize) : 0)
                .frame(width: 54)
            Text(node.size.bytes)
                .monospacedDigit()
                .frame(minWidth: 68, alignment: .trailing)
            Group {
                if model.basketStatus(of: node) != .none {
                    Image(systemName: "trash.circle.fill")
                        .foregroundStyle(.green)
                        .help("In Clean Up")
                } else {
                    Color.clear
                }
            }
            .frame(width: 16)
            // Single-click way into a folder, in addition to double-click.
            if node.isDirectory && !node.children.isEmpty {
                Button { model.open(node) } label: {
                    Image(systemName: "chevron.right")
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help("Open \(node.name)")
            } else {
                Color.clear.frame(width: 18, height: 18)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }
}

// MARK: - Info panel

struct InfoPanel: View {
    @Environment(AppModel.self) private var model
    let node: FileNode

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                FileIcon.image(for: node)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 32, height: 32)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 3) {
                    Text(node.label)
                        .font(.headline)
                        .lineLimit(2)
                        .truncationMode(.middle)
                    Text(node.displayPath)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
                Spacer()
            }

            HStack(spacing: 18) {
                Stat(label: "Size on disk", value: node.size.bytes)
                Stat(label: "Contains", value: node.kind == .file ? "1 file" : node.itemCount.itemsLabel)
                if node.parent != nil {
                    Stat(label: "Share of \(node.parent?.label ?? "folder")", value: node.shareOfParent.formatted(.percent.precision(.fractionLength(0...1))))
                }
            }

            if node.isSkipped {
                HStack {
                    Label("SpaciousMac didn't open this location, so it isn't counted. You can turn it on in Settings.", systemImage: "icloud.slash")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    SettingsLink { Text("Settings…") }.controlSize(.small)
                }
            }
            if node.isUnreadable {
                Label("Part of this couldn't be read, so it may be bigger than shown. Full Disk Access lets SpaciousMac see it.", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            CleanUpControl(node: node)

            HStack {
                Button("Show in Finder", systemImage: "folder") { model.showInFinder(node) }
                Button("Copy Path", systemImage: "doc.on.doc") { model.copyPath(node) }
                if node.isDirectory, node !== model.focus, !node.children.isEmpty {
                    Button("Open", systemImage: "arrow.right.circle") { model.open(node) }
                }
            }
            .controlSize(.small)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary)
    }
}

private struct Stat: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Text(value).font(.callout.weight(.semibold)).monospacedDigit()
        }
    }
}

/// Add-to-Clean-Up button for the selected item, or the reason it can't be added.
struct CleanUpControl: View {
    @Environment(AppModel.self) private var model
    let node: FileNode

    var body: some View {
        HStack(spacing: 8) {
            switch model.basketStatus(of: node) {
            case .added:
                Label("In Clean Up", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Button("Remove") {
                    if let entry = model.basket.first(where: { $0.node === node }) { model.remove(entry) }
                }
                .buttonStyle(.link)
                Button("Go to Clean Up") { model.sidebar = .cleanUp }
                    .buttonStyle(.link)
            case .covered(let parent):
                Label("Included with \(parent) in Clean Up", systemImage: "checkmark.circle")
                    .foregroundStyle(.secondary)
            case .none:
                if let reason = model.refusal(for: node) {
                    Label(reason, systemImage: "lock")
                        .foregroundStyle(.secondary)
                } else {
                    Button {
                        model.add(node)
                    } label: {
                        Label("Add \(node.size.bytes) to Clean Up", systemImage: "plus.circle")
                    }
                    .buttonStyle(.borderedProminent)
                    if let tier = tierHint {
                        TierChip(tier: tier)
                    }
                }
            }
        }
        .font(.callout)
        .controlSize(.small)
    }

    /// Shows the safety label when the item is known clutter.
    private var tierHint: SafetyTier? {
        model.suggestions.first { s in s.items.contains { $0.node === node || $0.node.isAncestor(of: node) } }?.rule.tier
    }
}
