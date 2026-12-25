import CoreServices
import Foundation
import Security
import os

/// Puts the newest GitHub release in place of the running app. The download has to match the
/// digest listed there and be signed by whoever signed the running app, so that access to the
/// GitHub account alone is not enough to reach every installed copy.
final class AppUpdater {
    enum State: Equatable {
        case none
        case available(version: String)
        case installing(percent: Int)
        case failed(version: String)
    }

    static let feed = URL(string: "https://api.github.com/repos/akklimoff/loopscape/releases/latest")!
    static let page = URL(string: "https://github.com/akklimoff/loopscape/releases/latest")!
    private static let checkInterval: TimeInterval = 24 * 3600
    /// Each step redraws the panel, possibly while it is open.
    private static let progressStep = 5

    private(set) var state = State.none {
        didSet { if state != oldValue { onChange?() } }
    }
    var onChange: (() -> Void)?
    /// Called on main once the new app is in place and only a restart is left.
    var onReplaced: (() -> Void)?

    private let app: URL
    private let feed: URL
    private let queue = DispatchQueue(label: "com.aklimoff.loopscape.update")
    private var release: AppRelease?
    private var checkedAt: Date?
    private var isBusy = false

    init(app: URL = Bundle.main.bundleURL, feed: URL = AppUpdater.feed) {
        self.app = app
        self.feed = feed
    }

    /// False when run from the disk image or the read-only place macOS moves a quarantined app to.
    var canReplace: Bool {
        [app, app.deletingLastPathComponent()].allSatisfy { FileManager.default.isWritableFile(atPath: $0.path) }
    }

    func checkIfDue() {
        guard !isBusy, checkedAt.map({ Date().timeIntervalSince($0) >= Self.checkInterval }) ?? true else { return }
        isBusy = true
        queue.async { [weak self, feed] in
            let reply = Result { try Download.data(feed) }
            DispatchQueue.main.async { self?.checked(reply) }
        }
    }

    private func checked(_ reply: Result<Data, Error>) {
        isBusy = false
        switch reply {
        case .failure(let error):
            os_log("update: cannot check: %{public}@", String(describing: error))
        case .success(let data):
            checkedAt = Date()
            guard let latest = AppRelease(latest: data) else { return os_log("update: the latest release has no usable image") }
            let current = Self.info(of: app)["CFBundleShortVersionString"] as? String ?? ""
            let isNewer = latest.isNewer(than: current)
            os_log("update: running %{public}@, latest is %{public}@", current, latest.version)
            release = isNewer ? latest : nil
            state = isNewer ? .available(version: latest.version) : .none
        }
    }

    func install() {
        guard !isBusy, let release else { return }
        isBusy = true
        state = .installing(percent: 0)
        queue.async { [weak self] in
            guard let self else { return }
            let result = Result { try self.replace(with: release) { fraction in
                let percent = Int(fraction * 100) / Self.progressStep * Self.progressStep
                DispatchQueue.main.async { if case .installing = self.state { self.state = .installing(percent: percent) } }
            } }
            DispatchQueue.main.async {
                self.isBusy = false
                switch result {
                case .success:
                    os_log("update: %{public}@ is in place", release.version)
                    self.onReplaced?()
                case .failure(let error):
                    os_log("update: cannot install %{public}@: %{public}@", release.version, String(describing: error))
                    self.state = .failed(version: release.version)
                }
            }
        }
    }

    /// Everything that can go wrong does so beside the app; the last step swaps the two whole.
    func replace(with release: AppRelease, progress: @escaping (Double) -> Void = { _ in }) throws {
        let files = FileManager.default
        let work = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? files.removeItem(at: work) }
        let image = try Download.file(release.image, into: work, progress: progress)
        guard try Download.sha256(of: image) == release.sha256 else {
            throw Download.Failure(description: "the image does not match its published digest")
        }
        let fresh = work.appendingPathComponent(app.lastPathComponent)
        try Self.copyApp(from: image, to: fresh)
        try check(fresh, against: release)
        _ = try files.replaceItemAt(app, withItemAt: fresh, options: .usingNewMetadataOnly)
        // macOS finds the wallpaper extension inside through this registration.
        LSRegisterURL(app as CFURL, true)
    }

    private static func copyApp(from image: URL, to destination: URL) throws {
        // Not in the replacement directory beside the image: macOS lets nobody read a volume there.
        let mount = FileManager.default.temporaryDirectory.appendingPathComponent("loopscape-update-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        defer { rmdir(mount.path) }
        try run("/usr/bin/hdiutil", "attach", image.path, "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path)
        defer { try? run("/usr/bin/hdiutil", "detach", mount.path, "-force") }
        let contents = try FileManager.default.contentsOfDirectory(at: mount, includingPropertiesForKeys: nil)
        guard let app = contents.first(where: { $0.pathExtension == "app" }) else {
            throw Download.Failure(description: "no app in the image")
        }
        try run("/usr/bin/ditto", app.path, destination.path)
    }

    private func check(_ fresh: URL, against release: AppRelease) throws {
        let (old, new) = (Self.info(of: app), Self.info(of: fresh))
        func value(_ key: String, in info: [String: Any]) -> String? { info[key] as? String }
        guard let id = value("CFBundleIdentifier", in: new), id == value("CFBundleIdentifier", in: old),
              value("CFBundleShortVersionString", in: new) == release.version else {
            throw Download.Failure(description: "the image holds another app or version")
        }
        let minimum = (value("LSMinimumSystemVersion", in: new) ?? "0").split(separator: ".").map { Int($0) ?? 0 } + [0, 0, 0]
        let needed = OperatingSystemVersion(majorVersion: minimum[0], minorVersion: minimum[1], patchVersion: minimum[2])
        guard ProcessInfo.processInfo.isOperatingSystemAtLeast(needed) else {
            throw Download.Failure(description: "it needs macOS \(minimum[0]).\(minimum[1])")
        }
        var code: SecStaticCode?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        guard SecStaticCodeCreateWithPath(fresh as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess else {
            throw Download.Failure(description: "the signature is broken")
        }
        if let signer = try Self.signer(of: app), SecStaticCodeCheckValidity(code, flags, signer) != errSecSuccess {
            throw Download.Failure(description: "it is signed by someone else")
        }
    }

    /// nil for an ad-hoc signature, which names no one: a copy built from source.
    private static func signer(of app: URL) throws -> SecRequirement? {
        var code: SecStaticCode?
        var info: CFDictionary?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess else {
            throw Download.Failure(description: "the running app's signature cannot be read")
        }
        let certificates = (info as? [String: Any])?[kSecCodeInfoCertificates as String] as? [SecCertificate] ?? []
        guard !certificates.isEmpty else { return nil }
        var requirement: SecRequirement?
        guard SecCodeCopyDesignatedRequirement(code, [], &requirement) == errSecSuccess, let requirement else {
            throw Download.Failure(description: "the running app's signer cannot be read")
        }
        return requirement
    }

    /// Read from the file: Bundle would go on answering for the app that was there at launch.
    private static func info(of app: URL) -> [String: Any] {
        NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) as? [String: Any] ?? [:]
    }

    /// A second copy exits while the first is still running, so the start waits for this one to end.
    func startAgainAfterExit() {
        let waiter = Process()
        waiter.executableURL = URL(fileURLWithPath: "/bin/sh")
        waiter.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; exec /usr/bin/open \"$2\"",
                            "loopscape-restart", String(ProcessInfo.processInfo.processIdentifier), app.path]
        do { try waiter.run() } catch { os_log("update: cannot start again: %{public}@", String(describing: error)) }
    }

    private static func run(_ tool: String, _ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw Download.Failure(description: "\(tool) \(arguments[0]) ended with \(process.terminationStatus)")
        }
    }
}
