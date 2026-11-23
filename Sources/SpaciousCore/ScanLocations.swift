import Darwin
import Foundation

/// Places a scan should only enter when the person turns them on, because opening
/// them makes macOS show a permission prompt, reach out to a server, or download files.
public enum ScanLocations {
    /// iCloud Drive (including Desktop and Documents when they sync to iCloud).
    public static func iCloudDrive(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [String] {
        [home.appendingPathComponent("Library/Mobile Documents").path]
    }

    /// Google Drive, Dropbox, OneDrive, Box and other File Provider apps.
    public static func cloudStorage(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [String] {
        [home.appendingPathComponent("Library/CloudStorage").path]
    }

    public struct Mount: Sendable, Hashable {
        public let path: String
        public let name: String
        public let isNetwork: Bool
        public let isLocalDrive: Bool
    }

    /// Every mounted volume other than this Mac's own system and data volumes:
    /// external drives, disk images, network shares and automounts.
    ///
    /// Read from the kernel's mount table with `MNT_NOWAIT`, so it never contacts a
    /// network server or opens the volumes.
    public static func otherMounts() -> [Mount] {
        var buffer: UnsafeMutablePointer<statfs>?
        let count = getmntinfo(&buffer, MNT_NOWAIT)
        guard count > 0, let buffer else { return [] }

        let ownVolumes: Set<String> = ["/", "/System/Volumes/Data"]
        var result: [Mount] = []
        for i in 0..<Int(count) {
            var info = buffer[i]
            let path = withUnsafeBytes(of: &info.f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            let type = withUnsafeBytes(of: &info.f_fstypename) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            let flags = UInt32(info.f_flags)
            guard !ownVolumes.contains(path), type != "devfs" else { continue }
            // macOS's own helper volumes (Preboot, VM, Update, …) live under /System/Volumes.
            let isSystemHelper = path.hasPrefix("/System/Volumes/")
            let isNetwork = (flags & UInt32(MNT_LOCAL)) == 0 || ["smbfs", "afpfs", "nfs", "webdav", "autofs"].contains(type)
            result.append(Mount(
                path: path,
                name: (path as NSString).lastPathComponent,
                isNetwork: isNetwork,
                isLocalDrive: !isNetwork && !isSystemHelper && path.hasPrefix("/Volumes/")
            ))
        }
        return result
    }
}
