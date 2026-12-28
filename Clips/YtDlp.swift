import Foundation
import VideoToolbox

enum ClipError: Error, Equatable {
    case toolMissing
    case unplayable
    case noFormat
    /// YouTube takes the requests for a bot's, or for too many. It passes in minutes to an hour.
    case refused
    case toolFailed(String)
}

struct ClipStream: Equatable {
    static let fullHD = 1080

    let url: URL
    let expires: Date
    /// Picture height as a 16:9 frame would have it: a 1920×800 film is as sharp as 1080p.
    var lines = ClipStream.fullHD
}

protocol ClipSource {
    func search(_ query: String) throws -> [Candidate]
    func stream(videoID: String) throws -> ClipStream
    /// How much the picture changes over each video; one it cannot tell for is left out.
    func motion(of videoIDs: [String]) -> [String: Double]
    /// A hint of a low resolution and no more: some 1080p videos have no large preview either.
    func withoutLargePreview(among videoIDs: [String]) -> Set<String>
}

extension ClipSource {
    func motion(of videoIDs: [String]) -> [String: Double] { VideoFrames.motion(of: videoIDs) }
    func withoutLargePreview(among videoIDs: [String]) -> Set<String> {
        VideoFrames.withoutLargePreview(among: videoIDs)
    }
}

struct YtDlp: ClipSource {
    static let minimumHeight = 480
    static let timeout: TimeInterval = 20

    /// VP9 first: YouTube serves it over HLS above 1080p, AVFoundation decodes it there in
    /// hardware on Apple silicon, while H.264 stops at 1080p. Capped at 1440p: 4K took 2.5–5 s
    /// to its first frame against ~1.9 s. No AV1: no hardware decoder before M3. HLS only: the
    /// https DASH variants take ~14 s to start and report a doubled duration.
    static func format(allowingVP9: Bool) -> String {
        let codecs = allowingVP9 ? "[vcodec~='^(vp09|avc1)']" : "[vcodec^=avc1]"
        return "bv\(codecs)[height>=\(minimumHeight)][height<=1440][protocol^=m3u8]"
    }

    /// Resolution before codec: some videos have 1080p in H.264 only and VP9 far below it.
    static let formatOrder = "res,vcodec:vp9"

    /// VP9 was only measured on an M1 Max; a Mac that cannot decode it would show a black
    /// wallpaper with no error at all. VideoToolbox answers false until the supplemental
    /// decoder is registered, so registering comes first.
    static func decodesVP9() -> Bool {
        VTRegisterSupplementalVideoDecoderIfAvailable(kCMVideoCodecType_VP9)
        return VTIsHardwareDecodeSupported(kCMVideoCodecType_VP9)
    }

    /// An app started from Finder or at login gets a bare PATH without the Homebrew prefix.
    static let homebrewDirectories = ["/opt/homebrew/bin", "/usr/local/bin"]

    let executable: URL
    private let format: String
    private let now: () -> Date

    init(directories: [String] = YtDlp.defaultDirectories(),
         format: String = YtDlp.format(allowingVP9: YtDlp.decodesVP9()),
         now: @escaping () -> Date = Date.init) throws {
        guard let found = YtDlp.locate(in: directories) else { throw ClipError.toolMissing }
        executable = found
        self.format = format
        self.now = now
    }

    private static let running = RunningProcesses()

    /// A resolve blocks its queue for seconds and nothing else would stop the child when the
    /// app quits, so it would finish the run for nobody.
    static func terminateRunning() {
        running.terminateAll()
    }

    static func defaultDirectories() -> [String] {
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        return homebrewDirectories + path.split(separator: ":").map(String.init)
    }

    static func locate(in directories: [String]) -> URL? {
        directories
            .map { URL(fileURLWithPath: $0).appendingPathComponent("yt-dlp") }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    func search(_ query: String) throws -> [Candidate] {
        try YtDlp.parseSearch(run(["--flat-playlist", "-J", "ytsearch10:\(query)"]))
    }

    func stream(videoID: String) throws -> ClipStream {
        let output = try run(["-f", format, "-S", YtDlp.formatOrder, "--print", "%(width)s %(height)s",
                              "--print", "url", "https://www.youtube.com/watch?v=\(videoID)"])
        return try YtDlp.parseSizedStream(output, now: now())
    }

    /// The smallest m4a is plenty for finding onsets and downloads in about a second.
    func audio(videoID: String) throws -> URL {
        let output = try run(["-f", "139/wa[ext=m4a]/ba[ext=m4a]", "--print", "url",
                              "https://www.youtube.com/watch?v=\(videoID)"])
        return try YtDlp.parseStream(output, now: now()).url
    }

    static func parseSearch(_ data: Data) throws -> [Candidate] {
        struct Listing: Decodable { let entries: [Candidate] }
        do {
            return try JSONDecoder().decode(Listing.self, from: data).entries
        } catch {
            throw ClipError.toolFailed("unreadable search result: \(error)")
        }
    }

    static func parseStream(_ data: Data, now: Date) throws -> ClipStream {
        let line = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: line), url.scheme == "https" else {
            throw ClipError.toolFailed("unexpected output: \(line.prefix(200))")
        }
        return ClipStream(url: url, expires: expiry(of: url) ?? now.addingTimeInterval(3600))
    }

    static func parseSizedStream(_ data: Data, now: Date) throws -> ClipStream {
        let lines = data.split(separator: UInt8(ascii: "\n"), maxSplits: 1)
        guard lines.count == 2 else { return try parseStream(data, now: now) }
        var stream = try parseStream(Data(lines[1]), now: now)
        let size = String(decoding: lines[0], as: UTF8.self).split(separator: " ").compactMap { Int($0) }
        if size.count == 2 { stream.lines = max(size[1], size[0] * 9 / 16) }
        return stream
    }

    static func failure(from complaint: String) -> ClipError {
        // Before the others: a rate limit is worded as "Video unavailable", with the reason after it.
        let refusals = ["not a bot", "rate-limited", "try again later", "HTTP Error 429"]
        if refusals.contains(where: complaint.contains) { return .refused }
        let gone = ["Video unavailable", "Private video", "confirm your age"]
        if gone.contains(where: complaint.contains) { return .unplayable }
        if complaint.contains("Requested format is not available") { return .noFormat }
        let reason = complaint.range(of: "ERROR:").map { complaint[$0.lowerBound...] } ?? complaint[...]
        return .toolFailed(String(reason.prefix(300)))
    }

    /// googlevideo URLs carry their own deadline, as "/expire/<unix>/" in HLS manifests and
    /// "expire=<unix>" in direct links.
    static func expiry(of url: URL) -> Date? {
        let text = url.absoluteString
        guard let match = text.range(of: #"[/?&]expire[/=]\d+"#, options: .regularExpression),
              let seconds = TimeInterval(text[match].drop { !$0.isNumber }) else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    /// yt-dlp needs a JavaScript runtime for YouTube; Homebrew installs deno beside it, and
    /// yt-dlp finds it through PATH — which a Finder-launched app does not have.
    static func environment(for executable: URL, inherited: [String: String]) -> [String: String] {
        var environment = inherited
        let path = inherited["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        environment["PATH"] = ([executable.deletingLastPathComponent().path]
                               + homebrewDirectories + [path]).joined(separator: ":")
        return environment
    }

    private func run(_ arguments: [String]) throws -> Data {
        let process = Process()
        process.executableURL = executable
        process.arguments = ["--no-warnings", "--ignore-config", "--socket-timeout", "10",
                             "--retries", "1", "--extractor-retries", "1"] + arguments
        process.environment = YtDlp.environment(for: executable,
                                                inherited: ProcessInfo.processInfo.environment)

        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        do { try process.run() } catch { throw ClipError.toolMissing }
        YtDlp.running.insert(process)
        defer { YtDlp.running.remove(process) }

        // yt-dlp retries on its own and runs YouTube's player JS in a separate runtime, and
        // --socket-timeout bounds neither, so the run needs a deadline of its own.
        let lock = NSLock()
        var expired = false
        let watchdog = DispatchWorkItem {
            lock.lock()
            defer { lock.unlock() }
            guard process.isRunning else { return }
            expired = true
            process.terminate()
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + YtDlp.timeout, execute: watchdog)

        var complaint = ""
        let reading = DispatchGroup()
        DispatchQueue.global().async(group: reading) {
            complaint = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        reading.wait()
        process.waitUntilExit()
        watchdog.cancel()

        lock.lock()
        let timedOut = expired
        lock.unlock()
        if timedOut { throw ClipError.toolFailed("yt-dlp timed out after 20 s") }

        guard process.terminationStatus == 0 else { throw YtDlp.failure(from: complaint) }
        return data
    }
}

/// yt-dlp may be installed while the app runs, so it is looked up on every call rather than
/// once at launch.
struct OnDemandYtDlp: ClipSource {
    var directories: () -> [String] = YtDlp.defaultDirectories
    var format = YtDlp.format(allowingVP9: false)

    func search(_ query: String) throws -> [Candidate] {
        try YtDlp(directories: directories(), format: format).search(query)
    }

    func stream(videoID: String) throws -> ClipStream {
        try YtDlp(directories: directories(), format: format).stream(videoID: videoID)
    }

    func audio(videoID: String) throws -> URL {
        try YtDlp(directories: directories(), format: format).audio(videoID: videoID)
    }
}

private final class RunningProcesses {
    private let lock = NSLock()
    private var processes: [ObjectIdentifier: Process] = [:]

    func insert(_ process: Process) {
        lock.lock()
        defer { lock.unlock() }
        processes[ObjectIdentifier(process)] = process
    }

    func remove(_ process: Process) {
        lock.lock()
        defer { lock.unlock() }
        processes[ObjectIdentifier(process)] = nil
    }

    func terminateAll() {
        lock.lock()
        let all = Array(processes.values)
        lock.unlock()
        all.filter(\.isRunning).forEach { $0.terminate() }
    }
}
