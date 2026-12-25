import Foundation

/// The newest release as GitHub's API describes it.
struct AppRelease: Equatable {
    let version: String
    let image: URL
    let sha256: String

    /// nil unless the release is tagged `v<version>` and carries `Loopscape-<version>.dmg` with a digest.
    init?(latest reply: Data) {
        struct Reply: Decodable {
            struct Asset: Decodable {
                let name: String
                let digest: String?
                let browser_download_url: URL
            }
            let tag_name: String
            let assets: [Asset]
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: reply), reply.tag_name.hasPrefix("v") else { return nil }
        let version = String(reply.tag_name.dropFirst())
        guard Self.numbers(in: version) != nil,
              let asset = reply.assets.first(where: { $0.name == "Loopscape-\(version).dmg" }),
              let digest = asset.digest, digest.hasPrefix("sha256:") else { return nil }
        self.version = version
        image = asset.browser_download_url
        sha256 = String(digest.dropFirst("sha256:".count)).lowercased()
    }

    func isNewer(than current: String) -> Bool {
        guard let new = Self.numbers(in: version), let old = Self.numbers(in: current) else { return false }
        for index in 0..<max(new.count, old.count) {
            let (a, b) = (index < new.count ? new[index] : 0, index < old.count ? old[index] : 0)
            if a != b { return a > b }
        }
        return false
    }

    private static func numbers(in version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        return parts.contains(nil) ? nil : parts.compactMap { $0 }
    }
}
