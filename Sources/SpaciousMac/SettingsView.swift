import SpaciousCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(LocationSettings.iCloudKey) private var includeICloud = false
    @AppStorage(LocationSettings.cloudStorageKey) private var includeCloudStorage = false
    @AppStorage(LocationSettings.otherDrivesKey) private var showOtherDrives = false

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $includeICloud) {
                    Text("iCloud Drive")
                    Text("Counts iCloud files that are downloaded to this Mac. Files stored only in iCloud take no space here. macOS may ask for permission the first time.")
                }
                Toggle(isOn: $includeCloudStorage) {
                    Text("Google Drive, Dropbox and other cloud folders")
                    Text("Counts what these apps keep on this Mac. Opening them can make macOS ask for permission, and some apps start downloading folder listings.")
                }
                Toggle(isOn: $showOtherDrives) {
                    Text("External and network drives")
                    Text("Lists connected drives and network shares in the scan menu so you can scan one on its own. They're never included in a scan of this Mac's disk.")
                }
            } header: {
                Text("Locations to scan")
            } footer: {
                Text("All are off by default. SpaciousMac never opens these locations unless you turn them on here.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: includeICloud) { model.startScan() }
        .onChange(of: includeCloudStorage) { model.startScan() }
    }
}
