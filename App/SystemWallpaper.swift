import AppKit
import AVFoundation
import os

/// One place the system shows the wallpaper: a space, the lock screen, the Settings preview.
/// A context can be hosted in one place only, so each surface has its own; the video behind
/// them comes from one player.
final class SystemSurface {
    let displayID: CGDirectDisplayID
    let isPreview: Bool
    let playerLayer = AVPlayerLayer()
    let scene: SceneLayer
    let curtain: CurtainLayer
    private let context: CAContext

    var contextID: UInt32 { context.contextId }

    init?(displayID: CGDirectDisplayID, size: CGSize, scale: CGFloat, isPreview: Bool) {
        guard let context = CAContext.remoteContext(withOptions: ["displayId": displayID]) as? CAContext,
              context.contextId != 0 else { return nil }
        self.context = context
        self.displayID = displayID
        self.isPreview = isPreview
        let bounds = CGRect(origin: .zero, size: size)
        scene = SceneLayer(frame: bounds, scale: scale, displayID: displayID)
        curtain = CurtainLayer(frame: bounds, scale: scale, displayID: displayID)
        // No background: until the video has a frame, the extension's still shows through.
        let root = CALayer()
        root.frame = bounds
        playerLayer.videoGravity = .resizeAspectFill
        playerLayer.contentsScale = scale
        playerLayer.frame = bounds
        root.addSublayer(playerLayer)
        root.addSublayer(scene.layer)
        root.addSublayer(curtain.layer)
        context.layer = root
    }

    func close() {
        curtain.isActive = false
        scene.isRunning = false
        playerLayer.player = nil
        context.layer = nil
    }
}

/// The app's end of the wallpaper extension. The extension is what macOS loads; it asks here
/// for a layer per surface and shows the still by itself whenever the app is not running.
final class SystemWallpaper {
    static let bundledExtension = Bundle.main.bundleURL
        .appendingPathComponent("Contents/Extensions/LoopscapeWallpaper.appex")

    static var isSupported: Bool {
        guard #available(macOS 26, *) else { return false }
        // Opened from the disk image, or from a download macOS runs out of a read-only copy, the app
        // is gone after the image is ejected and the wallpaper with it.
        let volume = try? Bundle.main.bundleURL.resourceValues(forKeys: [.volumeIsReadOnlyKey])
        return volume?.volumeIsReadOnly != true && FileManager.default.fileExists(atPath: bundledExtension.path)
    }

    private static let portName = "com.aklimoff.loopscape.renderer"

    private(set) var surfaces: [String: SystemSurface] = [:]
    private var still: URL?
    private var displayStills: [CGDirectDisplayID: URL] = [:]
    var onSurfacesChanged: (() -> Void)?
    var onExtensionIdle: (() -> Void)?
    var onExtensionExited: (() -> Void)?

    var isOnScreen: Bool { surfaces.values.contains { !$0.isPreview } }

    private var port: CFMessagePort?
    private var extensionExit: DispatchSourceProcess?
    private var extensionPID: pid_t = 0
    private var activity: NSObjectProtocol?
    /// Displays whose surfaces have not fetched the newest still yet.
    private var stillsOwed: Set<CGDirectDisplayID> = []

    func start() {
        guard port == nil else { return }
        var context = CFMessagePortContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        port = CFMessagePortCreateLocal(nil, Self.portName as CFString, { _, _, data, info in
            let wallpaper = Unmanaged<SystemWallpaper>.fromOpaque(info!).takeUnretainedValue()
            let message = (data as Data?).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let reply = try? JSONSerialization.data(withJSONObject: wallpaper.handle(message ?? [:]))
            return reply.map { Unmanaged.passRetained($0 as CFData) }
        }, &context, nil)
        guard let port else {
            os_log("system wallpaper: message port refused")
            return
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMessagePortCreateRunLoopSource(nil, port, 0), .commonModes)
        // Without a window of its own the app is a candidate for App Nap, which would stall
        // the timers that keep a clip in step with the song.
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                         reason: "Drawing the system wallpaper")
        post("ready")
    }

    func stop() {
        if let port { CFMessagePortInvalidate(port) }
        port = nil
        dropSurfaces()
        extensionExit?.cancel()
        extensionExit = nil
        extensionPID = 0
        activity.map(ProcessInfo.processInfo.endActivity)
        activity = nil
    }

    func show(still: URL?, displays: [CGDirectDisplayID: URL]) {
        guard still != self.still || displays != displayStills else { return }
        self.still = still
        displayStills = displays
        stillsOwed = Set(surfaces.values.map(\.displayID))
        post("still")
    }

    /// The extension fetches the still over the port, which dies with the app.
    func finishServingStill() {
        let deadline = Date().addingTimeInterval(0.5)
        while !stillsOwed.isEmpty, extensionPID != 0, Date() < deadline {
            CFRunLoopRunInMode(.defaultMode, 0.05, true)
        }
    }

    /// Posted by the extension when macOS puts it on screen and no app answers.
    static func whenChosen(_ chosen: @escaping () -> Void) {
        onChosen = chosen
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), nil, { _, _, _, _, _ in
            DispatchQueue.main.async { SystemWallpaper.onChosen?() }
        }, "com.aklimoff.loopscape.chosen" as CFString, nil, .deliverImmediately)
    }

    private static var onChosen: (() -> Void)?

    static func restartAgent() {
        os_log("system wallpaper: restarting WallpaperAgent")
        let killall = Process()
        killall.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        killall.arguments = ["WallpaperAgent"]
        try? killall.run()
    }

    private func post(_ name: String) {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName("com.aklimoff.loopscape.\(name)" as CFString),
                                             nil, nil, true)
    }

    private func handle(_ message: [String: Any]) -> [String: Any] {
        // Any local process can write to the port, and a process source traps on a pid below 1.
        if let pid = (message["pid"] as? NSNumber)?.int32Value, pid > 0 { watch(pid) }
        let id = message["surface"] as? String ?? ""
        switch message["op"] as? String {
        case "acquire":
            return ["context": acquire(id, message)]
        case "release":
            guard let surface = surfaces.removeValue(forKey: id) else { break }
            surface.close()
            onSurfacesChanged?()
        case "still":
            let display = (message["display"] as? NSNumber)?.uint32Value ?? 0
            stillsOwed.remove(display)
            guard let still = displayStills[display] ?? still, let data = try? Data(contentsOf: still) else { break }
            return ["jpeg": data.base64EncodedString()]
        case "idle":
            onExtensionIdle?()
        default:
            break
        }
        return [:]
    }

    private func acquire(_ id: String, _ message: [String: Any]) -> UInt32 {
        let size = CGSize(width: message["width"] as? Double ?? 0, height: message["height"] as? Double ?? 0)
        guard size.width > 0, size.height > 0,
              let surface = SystemSurface(displayID: (message["display"] as? NSNumber)?.uint32Value ?? 0,
                                          size: size, scale: message["scale"] as? Double ?? 2,
                                          isPreview: message["preview"] as? Bool ?? false) else { return 0 }
        surfaces.updateValue(surface, forKey: id)?.close()
        onSurfacesChanged?()
        // The extension hosts the context as soon as it has the reply.
        CATransaction.flush()
        os_log("system wallpaper: %d surface(s)", surfaces.count)
        return surface.contextID
    }

    private func watch(_ pid: pid_t) {
        guard pid != extensionPID else { return }
        extensionPID = pid
        extensionExit?.cancel()
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        source.setEventHandler { [weak self] in
            guard let self, self.extensionPID == pid else { return }
            os_log("system wallpaper: extension exited")
            self.extensionPID = 0
            self.onExtensionExited?()
            self.dropSurfaces()
            self.onSurfacesChanged?()
        }
        source.resume()
        extensionExit = source
    }

    private func dropSurfaces() {
        surfaces.values.forEach { $0.close() }
        surfaces = [:]
    }
}
