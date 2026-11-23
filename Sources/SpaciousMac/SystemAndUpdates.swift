import AppKit
import SpaciousCore
import SwiftUI

enum UpdateSettings {
    static let autoCheckKey = "checkForUpdatesAutomatically"
    static let lastCheckKey = "lastUpdateCheck"
}

enum WelcomeSettings {
    static let key = "hasSeenWelcome"
    static var hasSeenWelcome: Bool {
        get { UserDefaults.standard.bool(forKey: key) }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}

extension AppModel {
    static var appVersion: String? {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    /// Automatic checks run at most once a day and only when turned on in Settings.
    func checkForUpdates(userInitiated: Bool) async {
        guard let current = Self.appVersion else {
            if userInitiated { showAlert("Can't check for updates", "This copy wasn't built as an app, so it has no version number.") }
            return
        }
        let defaults = UserDefaults.standard
        if !userInitiated {
            guard defaults.bool(forKey: UpdateSettings.autoCheckKey) else { return }
            if let last = defaults.object(forKey: UpdateSettings.lastCheckKey) as? Date, Date().timeIntervalSince(last) < 86_400 { return }
        }
        do {
            let latest = try await UpdateChecker.latestRelease()
            defaults.set(Date(), forKey: UpdateSettings.lastCheckKey)
            if let latest, UpdateChecker.isNewer(latest.version, than: current) {
                availableUpdate = latest
                if userInitiated { sidebar = .overview }
            } else {
                availableUpdate = nil
                if userInitiated { showAlert("You're up to date", "SpaciousMac \(current) is the newest version.") }
            }
        } catch {
            if userInitiated { showAlert("Couldn't check for updates", "GitHub couldn't be reached. Check your internet connection and try again.") }
        }
    }

    /// Picks up Full Disk Access granted in System Settings and rescans to show the newly visible space.
    func recheckFullDiskAccess() {
        let had = hasFullDiskAccess
        hasFullDiskAccess = Permissions.hasFullDiskAccess()
        if !had, hasFullDiskAccess, !showWelcome, phase != .scanning {
            startScan()
        }
    }

    func refreshSystemBreakdown() {
        let scannedSize = lastScanScope == .wholeDisk ? root?.size : nil
        systemBreakdown = SystemBreakdown.current(
            scannedDataSize: scannedSize,
            unreadableFolders: progress.unreadableDirectories,
            hasFullDiskAccess: hasFullDiskAccess
        )
    }

    private func showAlert(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }
}

// MARK: - Views

struct UpdateBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let update = model.availableUpdate {
            HStack(spacing: 12) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("SpaciousMac \(update.version) is available").font(.headline)
                    Text("You have \(AppModel.appVersion ?? "an older version"). Download the new version from GitHub and replace the app in Applications.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Download") { NSWorkspace.shared.open(update.url) }
                    .buttonStyle(.borderedProminent)
                Button {
                    model.availableUpdate = nil
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
                .help("Dismiss")
            }
            .padding(14)
            .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        }
    }
}

struct SystemDataCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Card {
            CardHeader(title: "macOS and system", subtitle: "Space outside your own files, and what it's for")
            if let breakdown = model.systemBreakdown {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(breakdown.parts) { part in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(part.title).fontWeight(.medium)
                                Spacer()
                                Text(part.size.bytes).monospacedDigit()
                            }
                            Text(part.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            if part.id == "hidden", !model.hasFullDiskAccess {
                                Button("Turn On Full Disk Access") { Permissions.openFullDiskAccessSettings() }
                                    .controlSize(.small)
                            }
                        }
                    }
                }
                Text("None of this is suggested for cleanup. macOS manages it, and most of it can't be removed safely by hand.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var hasAccess = Permissions.hasFullDiskAccess()
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Welcome to SpaciousMac").font(.title.weight(.bold))
                    Text(AppInfo.tagline).foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Point(icon: "chart.pie", text: "See what's using your disk, explained in plain language.")
                Point(icon: "arrow.uturn.backward", text: "Nothing is removed until you confirm, and everything goes to the Trash first so you can undo.")
                Point(icon: "lock", text: "Everything stays on your Mac. SpaciousMac has no accounts and no analytics.")
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Recommended: allow Full Disk Access").font(.headline)
                    Spacer()
                    if hasAccess {
                        Label("Turned on", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                }
                Text("macOS hides some folders, like Mail, Messages and other apps' data, unless you allow it. Without access, that space shows up as \"hidden\", and macOS may ask you about folders like Desktop and Documents during the scan.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("1. Click Open System Settings.")
                    Text("2. Turn on SpaciousMac in the list. If it isn't there, click +, then choose SpaciousMac in Applications.")
                    Text("3. Come back here. If macOS asks to quit and reopen SpaciousMac, allow it.")
                }
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                if !hasAccess {
                    Button("Open System Settings") { Permissions.openFullDiskAccessSettings() }
                }
            }

            HStack {
                Spacer()
                if !hasAccess {
                    Button("Skip for Now") { dismiss() }
                }
                Button(hasAccess ? "Start Scanning" : "Continue Without Access") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 540)
        .onReceive(timer) { _ in
            hasAccess = Permissions.hasFullDiskAccess()
            model.hasFullDiskAccess = hasAccess
        }
    }

    private struct Point: View {
        let icon: String
        let text: String

        var body: some View {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: icon)
                    .frame(width: 20)
                    .foregroundStyle(Color.accentColor)
                Text(text).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
