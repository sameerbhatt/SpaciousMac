import Darwin
import Foundation

/// Explains the space that a scan of your files can't account for: the read-only
/// macOS volume, virtual memory, startup and update files, and data hidden from the scan.
public struct SystemBreakdown: Sendable {
    public struct Part: Sendable, Identifiable {
        public let id: String
        public let title: String
        public let detail: String
        public let size: Int64
    }

    public var parts: [Part]
    /// Names of local Time Machine snapshots on the startup disk.
    public var localSnapshots: [String]
    public var swapUsed: Int64

    public var total: Int64 { parts.reduce(0) { $0 + $1.size } }

    /// - Parameters:
    ///   - scannedDataSize: total of a whole-disk scan, used to show what the scan couldn't see.
    public static func current(
        scannedDataSize: Int64?, unreadableFolders: Int, hasFullDiskAccess: Bool
    ) -> SystemBreakdown {
        let volumes = containerVolumes()
        let swap = swapUsed()
        let snapshots = localSnapshots()
        var parts: [Part] = []

        for volume in volumes where volume.mountPath != "/System/Volumes/Data" {
            let info = describe(volume.mountPath, swap: swap)
            parts.append(Part(id: volume.mountPath, title: info.title, detail: info.detail, size: volume.used))
        }

        if let data = volumes.first(where: { $0.mountPath == "/System/Volumes/Data" }), let scannedDataSize {
            let hidden = max(0, data.used - scannedDataSize)
            var detail = "Space on your data volume the scan couldn't see"
            if !snapshots.isEmpty {
                detail += ", including \(snapshots.count) local Time Machine snapshot\(snapshots.count == 1 ? "" : "s") macOS removes on its own when space runs low"
            }
            if !hasFullDiskAccess || unreadableFolders > 0 {
                detail += ", and \(unreadableFolders.formatted()) folder\(unreadableFolders == 1 ? "" : "s") it wasn't allowed to read"
            }
            detail += "."
            if !hasFullDiskAccess { detail += " Turning on Full Disk Access shows more of it." }
            parts.append(Part(id: "hidden", title: "Hidden from the scan", detail: detail, size: hidden))
        }

        parts.sort { $0.size > $1.size }
        return SystemBreakdown(parts: parts.filter { $0.size > 0 }, localSnapshots: snapshots, swapUsed: swap)
    }

    // MARK: - Volumes

    struct VolumeUsage {
        let mountPath: String
        let device: String
        let used: Int64
    }

    /// APFS volumes that share a container with the startup volume.
    static func containerVolumes() -> [VolumeUsage] {
        var buffer: UnsafeMutablePointer<statfs>?
        let count = getmntinfo(&buffer, MNT_NOWAIT)
        guard count > 0, let buffer else { return [] }

        var all: [VolumeUsage] = []
        for i in 0..<Int(count) {
            var info = buffer[i]
            let path = cString(&info.f_mntonname)
            let device = cString(&info.f_mntfromname)
            let type = cString(&info.f_fstypename)
            // statfs reports the whole APFS container; each volume's own usage comes from getattrlist.
            guard type == "apfs", let used = spaceUsed(path) else { continue }
            all.append(VolumeUsage(mountPath: path, device: device, used: used))
        }
        guard let startup = all.first(where: { $0.mountPath == "/" }), let container = containerID(of: startup.device) else { return [] }
        return all.filter { containerID(of: $0.device) == container }
    }

    /// Space one APFS volume uses, not counting the rest of its container.
    static func spaceUsed(_ path: String) -> Int64? {
        var list = attrlist(
            bitmapcount: u_short(ATTR_BIT_MAP_COUNT), reserved: 0, commonattr: 0,
            volattr: attrgroup_t(ATTR_VOL_INFO) | attrgroup_t(ATTR_VOL_SPACEUSED),
            dirattr: 0, fileattr: 0, forkattr: 0
        )
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: 64, alignment: 8)
        defer { buffer.deallocate() }
        guard getattrlist(path, &list, buffer, 64, 0) == 0 else { return nil }
        // Layout: UInt32 length, then the off_t value (4-byte aligned).
        return buffer.loadUnaligned(fromByteOffset: 4, as: Int64.self)
    }

    /// "/dev/disk3s1s1" → "disk3": volumes in one APFS container share this.
    static func containerID(of device: String) -> String? {
        let name = (device as NSString).lastPathComponent
        guard name.hasPrefix("disk"), let s = name.dropFirst(4).firstIndex(of: "s") else { return nil }
        return String(name[..<s])
    }

    static func describe(_ mountPath: String, swap: Int64) -> (title: String, detail: String) {
        switch mountPath {
        case "/":
            return ("macOS", "The operating system itself. It's sealed and read-only, so nothing here can or should be removed.")
        case "/System/Volumes/VM":
            let swapText = swap > 0 ? " About \(ByteFormat.string(swap)) is swap in use right now." : ""
            return ("Virtual memory", "Swap files macOS uses when apps need more memory than your Mac has, plus the sleep image.\(swapText) It shrinks after a restart.")
        case "/System/Volumes/Preboot":
            return ("Startup files", "What your Mac needs to start up and unlock the disk, for each installed macOS version.")
        case "/Volumes/Recovery", "/System/Volumes/Recovery":
            return ("macOS Recovery", "The recovery system you can start up from to repair or reinstall macOS.")
        case "/System/Volumes/Update":
            return ("macOS update files", "Downloaded or staged macOS updates. macOS clears them after installing.")
        default:
            return ("Other system volumes", "Small volumes macOS uses for hardware and security data (\((mountPath as NSString).lastPathComponent)).")
        }
    }

    // MARK: - Swap and snapshots

    static func swapUsed() -> Int64 {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 else { return 0 }
        return Int64(usage.xsu_used)
    }

    static func localSnapshots() -> [String] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tmutil")
        process.arguments = ["listlocalsnapshots", "/"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do {
            try process.run()
        } catch {
            return []
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return parseSnapshots(String(decoding: data, as: UTF8.self))
    }

    static func parseSnapshots(_ output: String) -> [String] {
        output.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("com.apple.TimeMachine.") }
    }

    private static func cString<T>(_ value: inout T) -> String {
        withUnsafeBytes(of: &value) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}
