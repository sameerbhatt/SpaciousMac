import SpaciousCore
import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(selection: $model.sidebar) {
                Label("Overview", systemImage: "internaldrive").tag(SidebarItem.overview)
                Label("Explore", systemImage: "chart.pie").tag(SidebarItem.explore)
                Label("Clean Up", systemImage: "trash")
                    .badge(model.basket.count)
                    .tag(SidebarItem.cleanUp)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 240)
            .safeAreaInset(edge: .bottom) { SidebarFooter() }
        } detail: {
            switch model.sidebar ?? .overview {
            case .overview: OverviewView()
            case .explore: ExploreView()
            case .cleanUp: CleanUpView()
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                ScopeMenu()
                if model.phase == .scanning {
                    Button("Stop", systemImage: "stop.circle") { model.cancelScan() }
                        .help("Stop scanning")
                } else {
                    Button("Rescan", systemImage: "arrow.clockwise") { model.startScan() }
                        .help("Scan again (⌘R)")
                }
            }
        }
        .task {
            // Open on an answer, not an empty "Scan" button. On first launch, the
            // welcome guide comes first so Full Disk Access can be set up before scanning.
            if !WelcomeSettings.hasSeenWelcome {
                model.showWelcome = true
            } else if model.phase == .idle {
                model.startScan()
            }
            await model.checkForUpdates(userInitiated: false)
        }
        .sheet(isPresented: $model.showWelcome, onDismiss: {
            WelcomeSettings.hasSeenWelcome = true
            if model.phase == .idle { model.startScan() }
        }) {
            WelcomeView()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.recheckFullDiskAccess()
        }
    }
}

struct ScopeMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Menu {
            Button("Whole disk") { model.setScope(.wholeDisk) }
            Button("Home folder") { model.setScope(.home) }
            if LocationSettings.showOtherDrives {
                let drives = LocationSettings.drives()
                if !drives.isEmpty {
                    Divider()
                    Section("Other drives") {
                        ForEach(drives, id: \.path) { drive in
                            Button(drive.name, systemImage: drive.isNetwork ? "network" : "externaldrive") {
                                model.setScope(.folder(URL(fileURLWithPath: drive.path, isDirectory: true)))
                            }
                        }
                    }
                }
            }
            Divider()
            Button("Choose a Folder…") { model.chooseFolder() }
            SettingsLink { Text("Locations Settings…") }
        } label: {
            Label(model.scope.title, systemImage: "scope")
                .labelStyle(.titleAndIcon)
        }
        .help("Choose what to scan")
    }
}

struct SidebarFooter: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if model.phase == .scanning {
                ProgressView().controlSize(.small)
                Text("\(model.progress.files.formatted()) files")
            } else if let duration = model.lastScanDuration {
                Text("\(model.progress.files.formatted()) files")
                Text("scanned in \(duration.formatted(.units(allowed: [.minutes, .seconds], width: .abbreviated)))")
            }
            if let volume = model.volume {
                Text("\(volume.name) · \(volume.available.bytes) free")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .monospacedDigit()
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
    }
}
