import Foundation

public struct ReleaseInfo: Sendable, Equatable {
    public let version: String
    public let url: URL
}

/// Asks GitHub for the newest release. This is SpaciousMac's only network request,
/// and it sends nothing about your Mac or your files.
public enum UpdateChecker {
    public static let owner = "sameerbhatt"
    public static let repo = "SpaciousMac"

    public enum CheckError: Error {
        case badResponse
    }

    /// Latest published release, or nil when there are none yet.
    public static func latestRelease(session: URLSession = .shared) async throws -> ReleaseInfo? {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(owner)/\(repo)/releases/latest")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("SpaciousMac", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 15
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw CheckError.badResponse }
        if http.statusCode == 404 { return nil }
        guard http.statusCode == 200 else { throw CheckError.badResponse }
        return try parse(data)
    }

    struct Payload: Decodable {
        let tag_name: String
        let html_url: URL
        let draft: Bool?
        let prerelease: Bool?
    }

    static func parse(_ data: Data) throws -> ReleaseInfo? {
        let payload = try JSONDecoder().decode(Payload.self, from: data)
        if payload.draft == true || payload.prerelease == true { return nil }
        return ReleaseInfo(version: normalized(payload.tag_name), url: payload.html_url)
    }

    static func normalized(_ tag: String) -> String {
        tag.hasPrefix("v") || tag.hasPrefix("V") ? String(tag.dropFirst()) : tag
    }

    /// Compares dotted version numbers: "0.10.0" is newer than "0.9.2".
    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        let a = normalized(candidate).split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        let b = normalized(current).split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }
}
