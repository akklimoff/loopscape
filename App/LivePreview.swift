import AVFoundation
import SwiftUI

/// Another layer on a player or scene that is already running, so a preview costs no decoder.
struct LivePreview: NSViewRepresentable {
    let source: PanelSource
    var curtain: CurtainLayer?

    func makeNSView(context: Context) -> LivePreviewView { LivePreviewView() }

    func updateNSView(_ view: LivePreviewView, context: Context) { view.show(source, under: curtain) }

    static func dismantleNSView(_ view: LivePreviewView, coordinator: ()) { view.show(.nothing, under: nil) }
}

final class LivePreviewView: NSView {
    private let video = AVPlayerLayer()
    private var scene: SceneLayer?
    private var curtain: CurtainLayer?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        video.videoGravity = .resizeAspectFill
        layer?.addSublayer(video)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        video.frame = bounds
        scene?.layer.frame = bounds
        curtain?.layer.frame = bounds
        CATransaction.commit()
    }

    func show(_ source: PanelSource, under curtain: CurtainLayer?) {
        var player: AVPlayer?
        var shown: MusicScene?
        switch source {
        case .nothing: break
        case .player(let playing): player = playing
        case .scene(let running): shown = running
        }
        if video.player !== player { video.player = player }
        if shown != nil, scene == nil { addScene() }
        scene?.scene = shown
        scene?.isRunning = shown != nil
        scene?.isShown = shown != nil
        if curtain !== self.curtain { hang(curtain) }
    }

    /// The preview is rebuilt on some page changes, and the new view can take the curtain before
    /// the old one lets go of it.
    private func hang(_ curtain: CurtainLayer?) {
        if let old = self.curtain?.layer, old.superlayer === layer { old.removeFromSuperlayer() }
        self.curtain = curtain
        guard let curtain else { return }
        curtain.layer.contentsGravity = .resizeAspectFill
        curtain.layer.masksToBounds = true
        curtain.layer.zPosition = 1
        layer?.addSublayer(curtain.layer)
        needsLayout = true
    }

    private func addScene() {
        let size = CGRect(origin: .zero, size: PanelView.pictureSize)
        let scene = SceneLayer(frame: size, scale: NSScreen.main?.backingScaleFactor ?? 2, displayID: CGMainDisplayID())
        scene.layer.contentsGravity = .resizeAspectFill
        scene.layer.masksToBounds = true
        layer?.addSublayer(scene.layer)
        self.scene = scene
        needsLayout = true
    }
}
