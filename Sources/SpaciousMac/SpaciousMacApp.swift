import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when launched as a bare executable (swift run); harmless inside the .app.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct SpaciousMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()

    var body: some Scene {
        Window("SpaciousMac", id: "main") {
            ContentView()
                .environment(model)
                .frame(minWidth: 920, minHeight: 620)
        }
        .defaultSize(width: 1200, height: 780)

        Settings {
            SettingsView()
                .environment(model)
        }
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { Task { await model.checkForUpdates(userInitiated: true) } }
                Button("Show Welcome Guide") { model.showWelcome = true }
            }
            CommandGroup(replacing: .appInfo) {
                Button("About SpaciousMac") {
                    NSApp.orderFrontStandardAboutPanel(options: [
                        .credits: NSAttributedString(
                            string: "\(AppInfo.tagline)\n\nFree and open source.",
                            attributes: [
                                .font: NSFont.systemFont(ofSize: 11),
                                .foregroundColor: NSColor.secondaryLabelColor,
                            ]
                        ),
                    ])
                }
            }
            CommandMenu("Scan") {
                Button("Rescan") { model.startScan() }
                    .keyboardShortcut("r")
                    .disabled(model.phase == .scanning)
                Button("Stop Scanning") { model.cancelScan() }
                    .keyboardShortcut(".")
                    .disabled(model.phase != .scanning)
                Divider()
                Button("Scan a Folder…") { model.chooseFolder() }
                    .keyboardShortcut("o")
                Divider()
                Button("Show Cleanup Log") { model.showActionLog() }
            }
        }
    }
}
