import CryptoKit
import Foundation

struct LaunchOptions: Equatable {
    var playURL: URL?
    var playAt: TimeInterval = 0
    var systemWallpaper: Bool?
    var playScene = false
    var showPanel: String?
    var updateFeed: URL?
    var replacedProcess: pid_t?

    static func parse(_ arguments: [String]) -> LaunchOptions {
        var options = LaunchOptions()
        for (index, argument) in arguments.enumerated() {
            let value = index + 1 < arguments.count ? arguments[index + 1] : nil
            switch argument {
            case "--play-url":
                options.playURL = value.flatMap { URL(string: $0) }
                    .flatMap { ["http", "https"].contains($0.scheme ?? "") ? $0 : nil }
            case "--play-at":
                options.playAt = max(0, value.flatMap { Double($0) } ?? 0)
            case "--play-scene":
                options.playScene = true
            case "--show-panel":
                options.showPanel = value.flatMap { $0.hasPrefix("--") ? nil : $0 } ?? "now"
            case "--update-feed":
                options.updateFeed = value.flatMap { URL(string: $0) }.flatMap { $0.scheme == nil ? nil : $0 }
            case LaunchOptions.replacing:
                options.replacedProcess = value.flatMap { pid_t($0) }.flatMap { $0 > 0 ? $0 : nil }
            case "--system-wallpaper":
                options.systemWallpaper = ["on": true, "off": false][value ?? ""]
            default:
                continue
            }
        }
        return options
    }

    static let replacing = "--replacing"

    private static let debugPrefix = "debug-"

    static func isDebugStill(_ id: String) -> Bool { id.hasPrefix(debugPrefix) }

    /// A debug still is keyed by its URL the way a clip's still is keyed by video id: the
    /// wallpaper agent caches by URL, so a still file is never rewritten with other pixels.
    static func stillID(for url: URL) -> String {
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
        return debugPrefix + digest.prefix(6).map { String(format: "%02x", $0) }.joined()
    }
}
