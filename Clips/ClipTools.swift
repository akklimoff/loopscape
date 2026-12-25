import Foundation

/// The yt-dlp and deno builds Loopscape downloads for itself: yt-dlp
/// finds videos and stream URLs, and needs deno to run YouTube's player JavaScript.
/// Both come from their projects' own GitHub releases and are checked against the
/// checksums published beside them.
enum ClipTools {
    struct Tool: Equatable {
        let name: String
        let archive: URL
        let checksums: URL
        let archiveName: String
        /// Path of the executable inside the unpacked archive.
        let executable: String
    }

    /// The one-folder build rather than the single-file one: the single file unpacks itself
    /// to a temporary folder on every run, ~16 s each, where the folder starts in 0.3 s.
    static let ytDlp = Tool(
        name: "yt-dlp",
        archive: URL(string: "https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp_macos.zip")!,
        checksums: URL(string: "https://github.com/yt-dlp/yt-dlp/releases/latest/download/SHA2-256SUMS")!,
        archiveName: "yt-dlp_macos.zip",
        executable: "yt-dlp_macos")

    static let deno = Tool(
        name: "deno",
        archive: URL(string: "https://github.com/denoland/deno/releases/latest/download/deno-aarch64-apple-darwin.zip")!,
        checksums: URL(string: "https://github.com/denoland/deno/releases/latest/download/deno-aarch64-apple-darwin.zip.sha256sum")!,
        archiveName: "deno-aarch64-apple-darwin.zip",
        executable: "deno")

    /// deno first: yt-dlp's link is what tells the app the tools are there, and yt-dlp
    /// without deno finds no YouTube formats at all.
    static let all = [deno, ytDlp]

    /// YouTube changes break yt-dlp every few weeks and a fixed release follows within days.
    static let updateInterval: TimeInterval = 24 * 3600
    /// A failed search may be such a change, so the fix is looked for sooner.
    static let updateIntervalAfterFailure: TimeInterval = 3 * 3600

    static func isUpdateDue(lastChecked: Date?, now: Date, afterFailure: Bool = false) -> Bool {
        guard let lastChecked else { return true }
        return now.timeIntervalSince(lastChecked) >= (afterFailure ? updateIntervalAfterFailure : updateInterval)
    }

    /// Reads `sha256sum` output: "<hex>  <name>", or "<hex> *<name>" for binary mode.
    static func checksum(of archiveName: String, in listing: String) -> String? {
        for line in listing.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: " ", omittingEmptySubsequences: true)
            guard fields.count == 2 else { continue }
            let name = fields[1].hasPrefix("*") ? fields[1].dropFirst() : fields[1]
            let hash = fields[0].lowercased()
            guard name == archiveName, hash.count == 64,
                  hash.allSatisfy({ $0.isHexDigit }) else { continue }
            return hash
        }
        return nil
    }
}
