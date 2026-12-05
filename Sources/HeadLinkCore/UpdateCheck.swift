import Foundation

/// "Is there a newer HeadLink?" from the repository's latest GitHub release. No automatic
/// install: the menu app only shows a link to the release page.
public enum UpdateCheck {
    /// GitHub repository the releases are published in (the app's Info.plist `HeadLinkUpdateRepo`
    /// overrides it).
    public static let defaultRepository = "efegunay/HeadLink"

    public struct Release: Equatable {
        public let version: String
        public let page: URL
    }

    /// Latest published release, or nil (no release yet, offline, rate-limited, bad reply).
    public static func latestRelease(repository: String = defaultRepository,
                                     session: URLSession = .shared) async -> Release? {
        guard let url = URL(string: "https://api.github.com/repos/\(repository)/releases/latest") else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("HeadLink", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return parse(data)
    }

    /// Reads `tag_name` ("v1.2.0") and `html_url` from a GitHub release JSON.
    public static func parse(_ data: Data) -> Release? {
        struct Reply: Decodable { let tag_name: String; let html_url: URL; let draft: Bool?; let prerelease: Bool? }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data),
              reply.draft != true, reply.prerelease != true else { return nil }
        let version = reply.tag_name.hasPrefix("v") ? String(reply.tag_name.dropFirst()) : reply.tag_name
        return Release(version: version, page: reply.html_url)
    }

    /// True when `candidate` is a higher dotted version than `current` ("1.10.0" > "1.9.2",
    /// "1.1" == "1.1.0"). Text after a "-" (e.g. "-beta") is ignored.
    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        func parts(_ v: String) -> [Int] {
            let core = v.split(separator: "-", maxSplits: 1).first.map(String.init) ?? v
            return core.split(separator: ".").map { Int($0) ?? 0 }
        }
        let a = parts(candidate), b = parts(current)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }
}
