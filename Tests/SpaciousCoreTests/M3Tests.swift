import Foundation
import Testing
@testable import SpaciousCore

@Suite("System breakdown")
struct SystemBreakdownTests {
    @Test("Volumes in one APFS container share an ID")
    func containerIDs() {
        #expect(SystemBreakdown.containerID(of: "/dev/disk3s1s1") == "disk3")
        #expect(SystemBreakdown.containerID(of: "/dev/disk3s5") == "disk3")
        #expect(SystemBreakdown.containerID(of: "/dev/disk12s2") == "disk12")
        #expect(SystemBreakdown.containerID(of: "map auto_home") == nil)
    }

    @Test("Snapshot list is parsed from tmutil output")
    func snapshots() {
        let output = """
        Snapshots for disk /:
        com.apple.TimeMachine.2026-11-20-101500.local
        com.apple.TimeMachine.2026-11-21-101500.local
        """
        #expect(SystemBreakdown.parseSnapshots(output).count == 2)
        #expect(SystemBreakdown.parseSnapshots("Snapshots for disk /:\n").isEmpty)
    }

    @Test("This Mac's breakdown includes the macOS volume and never the data volume itself")
    func live() {
        let breakdown = SystemBreakdown.current(scannedDataSize: nil, unreadableFolders: 0, hasFullDiskAccess: true)
        #expect(breakdown.parts.contains { $0.id == "/" && $0.size > 1_000_000_000 })
        #expect(!breakdown.parts.contains { $0.id == "/System/Volumes/Data" })
    }

    @Test("Space hidden from a whole-disk scan is reported")
    func hidden() {
        let breakdown = SystemBreakdown.current(scannedDataSize: 0, unreadableFolders: 3, hasFullDiskAccess: false)
        let hidden = breakdown.parts.first { $0.id == "hidden" }
        #expect(hidden != nil)
        #expect(hidden?.detail.contains("Full Disk Access") == true)
    }
}

@Suite("Update check")
struct UpdateCheckerTests {
    @Test("Version comparison handles prefixes and different lengths")
    func compare() {
        #expect(UpdateChecker.isNewer("v0.2.0", than: "0.1.0"))
        #expect(UpdateChecker.isNewer("0.10.0", than: "0.9.9"))
        #expect(UpdateChecker.isNewer("1.0", than: "0.9.9"))
        #expect(!UpdateChecker.isNewer("0.1.0", than: "0.1.0"))
        #expect(!UpdateChecker.isNewer("0.1", than: "0.1.0"))
        #expect(!UpdateChecker.isNewer("0.0.9", than: "0.1.0"))
    }

    @Test("GitHub release JSON is parsed; drafts and pre-releases are ignored")
    func parse() throws {
        let release = #"{"tag_name":"v0.3.0","html_url":"https://github.com/sameerbhatt/SpaciousMac/releases/tag/v0.3.0","draft":false,"prerelease":false}"#
        let info = try UpdateChecker.parse(Data(release.utf8))
        #expect(info?.version == "0.3.0")
        #expect(info?.url.absoluteString.hasSuffix("v0.3.0") == true)

        let beta = #"{"tag_name":"v0.4.0-beta","html_url":"https://example.com","prerelease":true}"#
        #expect(try UpdateChecker.parse(Data(beta.utf8)) == nil)
    }
}
