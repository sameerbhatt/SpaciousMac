import Foundation

/// Capacity numbers for a volume, as macOS reports them.
public struct VolumeInfo: Sendable, Equatable {
    public var name: String
    public var total: Int64
    /// Free right now, without macOS clearing anything.
    public var freeNow: Int64
    /// Free including "purgeable" space macOS can clear on its own
    /// (local snapshots, iCloud-evictable files). This is what Finder shows.
    public var available: Int64

    public init(name: String, total: Int64, freeNow: Int64, available: Int64) {
        self.name = name
        self.total = total
        self.freeNow = freeNow
        self.available = available
    }

    public var used: Int64 { max(0, total - available) }
    public var purgeable: Int64 { max(0, available - freeNow) }
    public var usedFraction: Double { total > 0 ? Double(used) / Double(total) : 0 }

    public static func current(for url: URL = URL(fileURLWithPath: "/")) throws -> VolumeInfo {
        let values = try url.resourceValues(forKeys: [
            .volumeLocalizedNameKey,
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
        ])
        let total = Int64(values.volumeTotalCapacity ?? 0)
        let freeNow = Int64(values.volumeAvailableCapacity ?? 0)
        let available = values.volumeAvailableCapacityForImportantUsage ?? freeNow
        return VolumeInfo(
            name: values.volumeLocalizedName ?? "Macintosh HD",
            total: total,
            freeNow: freeNow,
            available: max(available, freeNow)
        )
    }
}

public enum ByteFormat {
    /// Decimal units, matching Finder ("12.4 GB").
    public static func string(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
