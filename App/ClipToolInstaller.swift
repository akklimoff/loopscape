import Foundation
import os

/// Keeps a copy of yt-dlp and deno in Application Support so that clips need no
/// setup and keep up with YouTube. `bin/` holds a link per tool; yt-dlp is run through its link, which puts deno on
/// the PATH beside it.
final class ClipToolInstaller {
    enum State: Equatable {
        case idle
        case installing(percent: Int)
        case failed
    }

    private typealias Failure = Download.Failure

    let directory: URL
    var binDirectory: URL { directory.appendingPathComponent("bin") }
    private(set) var state = State.idle {
        didSet { if state != oldValue { onChange?() } }
    }
    var onChange: (() -> Void)?
    /// Called on main after a run that put a new copy of either tool in place.
    var onInstalled: (() -> Void)?

    private let queue = DispatchQueue(label: "com.aklimoff.loopscape.tools")
    /// The queue yt-dlp runs on: a tool is swapped there, so never under a running copy.
    private let swapQueue: DispatchQueue
    private let defaults: UserDefaults
    private var running = false
    private static let lastCheckedKey = "clipToolsChecked"
    private static let weights = [0.4, 0.6]
    /// Each step redraws the panel, possibly while it is open.
    private static let progressStep = 5

    init(directory: URL, swapQueue: DispatchQueue, defaults: UserDefaults = .standard) {
        self.directory = directory
        self.swapQueue = swapQueue
        self.defaults = defaults
    }

    var isInstalled: Bool {
        ClipTools.all.allSatisfy {
            FileManager.default.isExecutableFile(atPath: binDirectory.appendingPathComponent($0.name).path)
        }
    }

    func install(visibly: Bool = true) {
        guard !running else { return }
        if visibly { state = .installing(percent: 0) }
        run(visibly: visibly)
    }

    /// Silent: the copy in place keeps working while a newer one downloads beside it.
    func updateIfDue(afterFailure: Bool = false) {
        let lastChecked = defaults.object(forKey: Self.lastCheckedKey) as? Date
        guard !running, isInstalled,
              ClipTools.isUpdateDue(lastChecked: lastChecked, now: Date(), afterFailure: afterFailure) else { return }
        run(visibly: false)
    }

    private func run(visibly: Bool) {
        running = true
        queue.async { [weak self] in
            guard let self else { return }
            let result = Result { try self.installAll { percent in
                guard visibly else { return }
                DispatchQueue.main.async { if case .installing = self.state { self.state = .installing(percent: percent) } }
            } }
            DispatchQueue.main.async {
                self.running = false
                switch result {
                case .success(let changed):
                    self.defaults.set(Date(), forKey: Self.lastCheckedKey)
                    os_log("tools: %{public}@", changed ? "yt-dlp and deno installed" : "yt-dlp and deno up to date")
                    self.state = .idle
                    if changed { self.onInstalled?() }
                case .failure(let error):
                    os_log("tools: %{public}@ failed: %{public}@", visibly ? "install" : "update", String(describing: error))
                    self.state = visibly ? .failed : .idle
                }
            }
        }
    }

    private func installAll(progress: @escaping (Int) -> Void) throws -> Bool {
        try FileManager.default.createDirectory(at: binDirectory, withIntermediateDirectories: true)
        var changed = false
        var done = 0.0
        var reported = -1
        for (tool, weight) in zip(ClipTools.all, Self.weights) {
            let base = done
            if try install(tool, progress: { fraction in
                let percent = Int((base + weight * fraction) * 100) / Self.progressStep * Self.progressStep
                guard percent != reported else { return }
                reported = percent
                progress(percent)
            }) { changed = true }
            done += weight
        }
        return changed
    }

    private func install(_ tool: ClipTools.Tool, progress: @escaping (Double) -> Void) throws -> Bool {
        let files = FileManager.default
        let listing = String(decoding: try Download.data(tool.checksums), as: UTF8.self)
        guard let expected = ClipTools.checksum(of: tool.archiveName, in: listing) else {
            throw Failure(description: "no checksum published for \(tool.archiveName)")
        }
        let recorded = directory.appendingPathComponent("\(tool.name).sha256")
        let link = binDirectory.appendingPathComponent(tool.name)
        if (try? String(contentsOf: recorded, encoding: .utf8)) == expected, files.isExecutableFile(atPath: link.path) {
            return false
        }

        let archive = try Download.file(tool.archive, into: directory, progress: progress)
        defer { try? files.removeItem(at: archive) }
        guard try Download.sha256(of: archive) == expected else {
            throw Failure(description: "\(tool.archiveName) does not match its published checksum")
        }
        let staging = directory.appendingPathComponent(".\(tool.name)-new")
        try? files.removeItem(at: staging)
        try Self.unzip(archive, to: staging)
        guard files.isExecutableFile(atPath: staging.appendingPathComponent(tool.executable).path) else {
            try? files.removeItem(at: staging)
            throw Failure(description: "\(tool.archiveName) has no \(tool.executable)")
        }
        try swapQueue.sync { try self.put(staging, as: tool) }
        try expected.write(to: recorded, atomically: true, encoding: .utf8)
        Self.warmUp(link)
        return true
    }

    /// Every yt-dlp run is on the swap queue, so none is reading the old folder when it goes.
    /// The link is replaced by rename, so it never goes missing in between.
    private func put(_ staging: URL, as tool: ClipTools.Tool) throws {
        let files = FileManager.default
        let target = directory.appendingPathComponent(tool.name)
        let old = directory.appendingPathComponent(".\(tool.name)-old")
        try? files.removeItem(at: old)
        let hadOld = files.fileExists(atPath: target.path)
        if hadOld { try files.moveItem(at: target, to: old) }
        do {
            try files.moveItem(at: staging, to: target)
        } catch {
            if hadOld { try? files.moveItem(at: old, to: target) }
            throw error
        }
        let link = binDirectory.appendingPathComponent(tool.name)
        let newLink = binDirectory.appendingPathComponent(".\(tool.name)-link")
        try? files.removeItem(at: newLink)
        try files.createSymbolicLink(atPath: newLink.path, withDestinationPath: "../\(tool.name)/\(tool.executable)")
        guard rename(newLink.path, link.path) == 0 else {
            throw Failure(description: "could not link \(tool.name) (errno \(errno))")
        }
        try? files.removeItem(at: old)
    }

    /// macOS assesses every library of a freshly unpacked yt-dlp on its first run, ~17 s once;
    /// paying that here keeps it off the first clip.
    private static func warmUp(_ executable: URL) {
        let process = Process()
        process.executableURL = executable
        process.arguments = ["--version"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return }
        let deadline = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 90, execute: deadline)
        process.waitUntilExit()
        deadline.cancel()
    }

    private static func unzip(_ archive: URL, to destination: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", archive.path, destination.path]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw Failure(description: "could not unpack \(archive.lastPathComponent) (\(process.terminationStatus))")
        }
    }
}
