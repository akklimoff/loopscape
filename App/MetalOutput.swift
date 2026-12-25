import AppKit
import QuartzCore

/// A Metal layer that draws itself on its display's refresh. Unlike MTKView it needs no window,
/// so it works in the system wallpaper's layer trees as well.
class MetalOutput: NSObject {
    let layer = CAMetalLayer()
    private let displayID: CGDirectDisplayID
    private let framesPerSecond: Float
    private var stopTicking: (() -> Void)?

    var isShown = false {
        didSet {
            guard isShown != oldValue else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.isHidden = !isShown
            CATransaction.commit()
        }
    }

    var isRunning = false {
        didSet {
            guard isRunning != oldValue else { return }
            stopTicking?()
            stopTicking = isRunning ? tick() : nil
        }
    }

    init(device: MTLDevice?, frame: CGRect, scale: CGFloat, displayID: CGDirectDisplayID, widestDrawable: CGFloat,
         framesPerSecond: Float) {
        self.displayID = displayID
        self.framesPerSecond = framesPerSecond
        super.init()
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.isOpaque = false
        layer.isHidden = true
        layer.contentsScale = scale
        layer.frame = frame
        let shrink = min(1, widestDrawable / max(1, frame.width * scale))
        layer.drawableSize = CGSize(width: (frame.width * scale * shrink).rounded(),
                                    height: (frame.height * scale * shrink).rounded())
    }

    func render(pass: MTLRenderPassDescriptor, drawable: CAMetalDrawable) {}

    private func tick() -> (() -> Void)? {
        guard #available(macOS 14, *),
              let screen = NSScreen.screens.first(where: { $0.displayID == displayID }) ?? NSScreen.main
        else { return nil }
        let link = screen.displayLink(target: self, selector: #selector(draw))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: framesPerSecond * 0.75, maximum: framesPerSecond * 1.25,
                                                        preferred: framesPerSecond)
        link.add(to: .main, forMode: .common)
        return { link.invalidate() }
    }

    @objc private func draw() {
        guard let drawable = layer.nextDrawable() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        render(pass: pass, drawable: drawable)
    }
}
