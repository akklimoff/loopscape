import AppKit
import AVFoundation

/// AVPlayerLayer as the view's backing layer, so it always matches the window exactly.
final class PlayerView: NSView {
    let playerLayer = AVPlayerLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        playerLayer.videoGravity = .resizeAspectFill
        playerLayer.backgroundColor = NSColor.black.cgColor
        layer = playerLayer
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}

final class DesktopWindow {
    private let window: NSWindow
    private let view: PlayerView
    let scene: SceneLayer
    let curtain: CurtainView

    var playerLayer: AVPlayerLayer { view.playerLayer }

    init(screen: NSScreen) {
        let frame = screen.frame
        let bounds = NSRect(origin: .zero, size: frame.size)
        view = PlayerView(frame: bounds)
        view.autoresizingMask = [.width, .height]
        scene = SceneLayer(frame: bounds, scale: screen.backingScaleFactor, displayID: screen.displayID)
        let sceneView = NSView(frame: bounds)
        sceneView.wantsLayer = true
        sceneView.layer?.addSublayer(scene.layer)
        curtain = CurtainView(frame: bounds)
        // PlayerView hosts its own layer, and AppKit does not manage subviews of a
        // layer-hosting view, so the curtain sits beside it in a layer-backed container.
        let container = NSView(frame: bounds)
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.black.cgColor
        container.addSubview(view)
        container.addSubview(sceneView)
        container.addSubview(curtain)
        window = NSWindow(contentRect: frame,
                          styleMask: .borderless,
                          backing: .buffered,
                          defer: false)
        window.contentView = container
        // Below the desktop-icon layer, so icons and Stage Manager stay usable.
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        // .canJoinAllSpaces covers only desktop spaces; without .fullScreenAuxiliary the
        // window is absent from fullscreen spaces, and every backdrop glimpse there
        // (transitions, Split View gaps, menu bar reveal) shows the static poster instead.
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle,
                                     .fullScreenAuxiliary]
        window.ignoresMouseEvents = true
        window.isOpaque = true
        window.backgroundColor = .black
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.setFrame(frame, display: true)
    }

    func show() { window.orderFront(nil) }

    /// A desktop-level window is not always carried into a fullscreen space created after
    /// it was ordered in; re-ordering on every space change makes it show up there too.
    func raise() { window.orderFrontRegardless() }

    /// While displays detach and reattach around sleep the window server is free to move
    /// windows between screens, and the layout can come back identical to the one that
    /// bypasses a rebuild — so the frame is re-asserted rather than trusted.
    func align(to frame: NSRect) {
        if window.frame != frame { window.setFrame(frame, display: true) }
        window.orderFrontRegardless()
    }

    func close() {
        curtain.isActive = false
        scene.isRunning = false
        view.playerLayer.player = nil
        // macOS 26 keeps a stationary window on screen after it is ordered out and closed.
        window.collectionBehavior = []
        window.orderOut(nil)
        window.close()
    }
}

/// One pack file looping. Displays showing the same pack share it, so it is decoded once.
final class PackPlayer {
    let url: URL
    let player = AVQueuePlayer()
    private let looper: AVPlayerLooper

    init(url: URL) {
        self.url = url
        player.isMuted = true
        player.actionAtItemEnd = .none
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
    }

    deinit { player.pause() }

    var hasFailed: Bool { player.currentItem?.status == .failed }

    /// A looper's first item can take a beat to load; until then the window shows black.
    var isShowing: Bool {
        guard player.currentItem?.status == .readyToPlay else { return false }
        return player.rate == 0 || player.currentTime().seconds > 0.05
    }
}

/// What one display shows, in a desktop window, in system wallpaper surfaces, or, for the
/// moment one takes over from the other, in both.
final class ScreenWallpaper {
    /// A stall shorter than this is buffering; past it the network or the URL is gone, and
    /// the regular pack is better than a frozen frame.
    static let stallTimeout: TimeInterval = 20

    private enum Content {
        case nothing
        case pack(PackPlayer)
        /// A clip is one session on one player shared by every display, so the network and the
        /// decoder do the work once.
        case stream(StreamSession, AVPlayer)
        case scene(MusicScene)
    }

    let displayID: CGDirectDisplayID
    let displayKey: String
    private var screen: NSScreen
    private var desktop: DesktopWindow?
    private var surfaces: [SystemSurface] = []
    private var isSceneRunning = true
    private var content = Content.nothing {
        didSet { showContent() }
    }

    var pack: PackPlayer? {
        if case .pack(let pack) = content { return pack }
        return nil
    }

    var curtains: [CurtainSurface] {
        (desktop.map { [$0.curtain] } ?? []) + surfaces.map(\.curtain)
    }

    init(screen: NSScreen) {
        self.screen = screen
        displayID = screen.displayID
        displayKey = screen.displayKey
    }

    func setWindowed(_ windowed: Bool) {
        guard windowed != (desktop != nil) else { return }
        if windowed {
            let window = DesktopWindow(screen: screen)
            desktop = window
            showContent()
            window.show()
        } else {
            desktop?.close()
            desktop = nil
        }
    }

    func setSurfaces(_ surfaces: [SystemSurface]) {
        self.surfaces = surfaces
        showContent()
    }

    private func showContent() {
        var player: AVPlayer?
        var scene: MusicScene?
        switch content {
        case .nothing: break
        case .pack(let pack): player = pack.player
        case .stream(_, let shared): player = shared
        case .scene(let shown): scene = shown
        }
        let players = (desktop.map { [$0.playerLayer] } ?? []) + surfaces.map(\.playerLayer)
        for layer in players where layer.player !== player { layer.player = player }
        for layer in (desktop.map { [$0.scene] } ?? []) + surfaces.map(\.scene) {
            layer.scene = scene
            layer.isRunning = scene != nil && isSceneRunning
            layer.isShown = scene != nil
        }
    }

    func play(_ pack: PackPlayer) {
        content = .pack(pack)
        pack.player.play()
    }

    func show(stream session: StreamSession, on shared: AVPlayer) { content = .stream(session, shared) }

    func show(_ scene: MusicScene) {
        isSceneRunning = true
        scene.isPaused = false
        content = .scene(scene)
    }

    var isShowingPack: Bool { pack?.isShowing ?? false }

    func pause() {
        switch content {
        case .nothing: break
        case .pack(let pack): pack.player.pause()
        case .stream(let session, _): session.pause()
        case .scene(let scene):
            isSceneRunning = false
            scene.isPaused = true
            showContent()
        }
    }

    func resume() {
        switch content {
        case .nothing: break
        case .pack(let pack): pack.player.play()
        case .stream(let session, _): session.resume()
        case .scene(let scene):
            isSceneRunning = true
            scene.isPaused = false
            showContent()
        }
    }

    func raise() { desktop?.raise() }

    func align(to screen: NSScreen) {
        self.screen = screen
        desktop?.align(to: screen.frame)
    }

    func tearDown() {
        curtains.forEach { $0.isActive = false }
        content = .nothing
        surfaces = []
        desktop?.close()
        desktop = nil
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    /// Unlike the display id, the same after the display was unplugged or the Mac restarted.
    var displayKey: String {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() else { return "\(displayID)" }
        return CFUUIDCreateString(nil, uuid) as String
    }
}
