import SpaciousCore
import SwiftUI

struct CleanUpView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmDelete = false

    var body: some View {
        VStack(spacing: 0) {
            if let notice = model.notice {
                NoticeBanner(notice: notice, confirmDelete: $confirmDelete)
                Divider()
            }
            if model.basket.isEmpty {
                emptyState
            } else {
                basketList
                Divider()
                footer
            }
        }
        .navigationTitle("Clean Up")
        .confirmationDialog(
            "Permanently delete \(model.lastCleanup?.movedSize.bytes ?? "")?",
            isPresented: $confirmDelete,
            titleVisibility: .visible
        ) {
            Button("Delete Permanently", role: .destructive) { model.deleteLastCleanupPermanently() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes only the items SpaciousMac just moved to the Trash, and frees their space. It can't be undone. Everything else in your Trash stays.")
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("Nothing queued yet", systemImage: "sparkles")
        } description: {
            Text("Add suggestions from Overview, or any folder from Explore. Nothing is removed until you press Move to Trash here.")
        } actions: {
            if !model.suggestions.isEmpty {
                Button("Review \(model.suggestionsTotal.bytes) of Suggestions") { model.addAllSuggestions() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var basketList: some View {
        List {
            ForEach(SafetyTier.allCases, id: \.self) { tier in
                let entries = model.basket.filter { $0.tier == tier }
                if !entries.isEmpty {
                    Section {
                        ForEach(entries) { entry in
                            BasketRow(entry: entry)
                        }
                    } header: {
                        HStack {
                            TierChip(tier: tier)
                            Text(tierHeading(tier))
                        }
                    }
                }
            }
        }
        .listStyle(.inset)
    }

    private func tierHeading(_ tier: SafetyTier) -> String {
        switch tier {
        case .safe: "Rebuilt automatically when needed"
        case .review: "Probably fine. Have a quick look before ticking."
        case .personal: "Your own files. Make sure you don't need them."
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.uturn.backward.circle")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(model.checkedEntries.count) of \(model.basket.count) items ticked")
                    .font(.callout.weight(.medium))
                Text("Items go to the Trash. You can put them back with Undo.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Remove All") { model.basket.removeAll() }
            Button {
                model.moveCheckedToTrash()
            } label: {
                Text("Move \(model.checkedTotal.bytes) to Trash")
                    .monospacedDigit()
                    .padding(.horizontal, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(model.checkedTotal == 0)
            .keyboardShortcut(.defaultAction)
        }
        .padding(14)
    }
}

struct BasketRow: View {
    @Environment(AppModel.self) private var model
    let entry: BasketEntry

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Toggle("", isOn: Binding(get: { entry.isChecked }, set: { model.setChecked(entry, $0) }))
                .toggleStyle(.checkbox)
                .labelsHidden()
                .padding(.top, 2)
            FileIcon.image(for: entry.node)
                .resizable()
                .scaledToFit()
                .frame(width: 22, height: 22)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(entry.node.label).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    if let rule = entry.ruleTitle {
                        Text(rule).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text(entry.node.displayPath)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
                Text(entry.explanation)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let comesBack = entry.comesBack {
                    Label(comesBack, systemImage: "arrow.clockwise")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                if let app = model.runningAppName(for: entry.ownerBundleID) {
                    Label("\(app) is open. Quit it before cleaning this.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            Spacer(minLength: 8)
            Text(entry.node.size.bytes)
                .monospacedDigit()
                .fontWeight(.medium)
            Menu {
                Button("Show in Finder") { model.showInFinder(entry.node) }
                Button("Open in Explore") { model.reveal(entry.node) }
                Divider()
                Button("Remove from Clean Up") { model.remove(entry) }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture { model.setChecked(entry, !entry.isChecked) }
    }
}

struct NoticeBanner: View {
    @Environment(AppModel.self) private var model
    let notice: CleanupNotice
    @Binding var confirmDelete: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(color)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                if let detail { Text(detail).font(.callout).foregroundStyle(.secondary) }
                if case .moved(_, _, let skipped) = notice, !skipped.isEmpty {
                    ForEach(skipped.prefix(5), id: \.self) { line in
                        Label(line, systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }
            Spacer()
            if case .moved(_, let count, _) = notice, count > 0, model.lastCleanup != nil {
                Button("Undo") { model.undoLastCleanup() }
                Button("Delete Permanently…") { confirmDelete = true }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
            }
            Button {
                model.notice = nil
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .help("Dismiss")
        }
        .padding(14)
        .background(color.opacity(0.08))
    }

    private var icon: String {
        switch notice {
        case .moved(_, let count, _): count > 0 ? "trash.circle.fill" : "exclamationmark.triangle.fill"
        case .restored: "arrow.uturn.backward.circle.fill"
        case .deleted: "checkmark.circle.fill"
        }
    }

    private var color: Color {
        switch notice {
        case .moved(_, let count, _): count > 0 ? .accentColor : .orange
        case .restored: .accentColor
        case .deleted: .green
        }
    }

    private var title: String {
        switch notice {
        case .moved(let size, let count, _):
            count > 0 ? "Moved \(size.bytes) to the Trash" : "Nothing was moved"
        case .restored(let size, _):
            "Put back \(size.bytes)"
        case .deleted(let size, _, _):
            "Freed \(size.bytes)"
        }
    }

    private var detail: String? {
        switch notice {
        case .moved(_, let count, _):
            count > 0 ? "The space comes back once these items leave the Trash. Delete Permanently removes only what SpaciousMac just moved." : nil
        case .restored(_, let failed):
            failed > 0 ? "\(failed) item(s) couldn't be put back. They're still in the Trash." : "Everything is back where it was."
        case .deleted(_, let available, let failed):
            [available.map { "You now have \($0.bytes) available." }, failed > 0 ? "\(failed) item(s) couldn't be deleted." : nil]
                .compactMap { $0 }.joined(separator: " ")
        }
    }
}

struct TierChip: View {
    let tier: SafetyTier

    var body: some View {
        Text(tier.label)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.16), in: Capsule())
            .foregroundStyle(color)
    }

    private var color: Color {
        switch tier {
        case .safe: .green
        case .review: .orange
        case .personal: .secondary
        }
    }
}
