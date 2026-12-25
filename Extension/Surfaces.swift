import CoreGraphics
import Foundation
import ImageIO
import IOSurface
import QuartzCore

/// The agent gets a context owned by the extension, never the app's own: the app's context is
/// hosted inside it, so the app can quit, crash and return while the still underneath stays up
/// and the agent notices nothing.
final class Surfaces {
    static let shared = Surfaces()

    private struct Surface {
        let context: CAContext
        let root: CALayer
        let display: UInt32
        let size: CGSize
        let scale: CGFloat
        let preview: Bool
        var host: CALayer?
    }

    private let queue = DispatchQueue(label: "loopscape.surfaces")
    private var surfaces: [String: Surface] = [:]
    private var pendingRelease: [String: DispatchWorkItem] = [:]
    private var port: CFMessagePort?
    private var stills: [UInt32: IOSurface] = [:]
    /// A still read back from disk may be older than what the app shows now.
    private var current: Set<UInt32> = []
    /// This macOS lays its classes out differently, so there is nothing to answer the agent with.
    private var isUnusable = false

    func observeRenderer() {
        for name in ["ready", "still"] {
            CFNotificationCenterAddObserver(
                CFNotificationCenterGetDarwinNotifyCenter(), nil,
                { _, _, name, _, _ in Surfaces.shared.rendererPosted(name?.rawValue as String? ?? "") },
                "com.aklimoff.loopscape.\(name)" as CFString, nil, .deliverImmediately)
        }
    }

    func acquire(_ id: String, display: UInt32, size: CGSize, scale: CGFloat, preview: Bool,
                 completion: @escaping (UInt32?) -> Void) {
        queue.async {
            // Found out before the app is asked for a layer: it would take that for being on
            // screen and close its windows.
            guard remoteContextXPC(0) != nil else {
                self.isUnusable = true
                return completion(nil)
            }
            self.pendingRelease.removeValue(forKey: id)?.cancel()
            if let existing = self.surfaces[id], existing.size == size, existing.scale == scale {
                log.notice("acquire \(id, privacy: .public) reused")
                return completion(existing.context.contextId)
            }
            self.drop(id)
            guard let context = CAContext.remoteContext(withOptions: ["displayId": display]) as? CAContext,
                  context.contextId != 0 else { return completion(nil) }
            let root = CALayer()
            root.frame = CGRect(origin: .zero, size: size)
            root.contentsScale = scale
            root.contentsGravity = .resizeAspectFill
            root.masksToBounds = true
            context.layer = root
            self.surfaces[id] = Surface(context: context, root: root, display: display, size: size,
                                        scale: scale, preview: preview)
            self.refreshStill(of: display)
            self.attach(id)
            log.notice("acquire \(id, privacy: .public) display=\(display) \(Int(size.width))x\(Int(size.height))@\(scale) preview=\(preview) context=\(context.contextId)")
            completion(context.contextId)
        }
    }

    /// The agent drops and re-acquires a surface around display sleep and Space switches.
    func invalidate(_ id: String) {
        queue.async {
            log.notice("invalidate \(id, privacy: .public)")
            self.pendingRelease[id]?.cancel()
            let release = DispatchWorkItem { self.drop(id) }
            self.pendingRelease[id] = release
            self.queue.asyncAfter(deadline: .now() + 15, execute: release)
        }
    }

    func snapshot(_ id: String?, completion: @escaping (IOSurface?) -> Void) {
        queue.async {
            let display = id.flatMap { self.surfaces[$0]?.display }
            completion(display.flatMap { self.stills[$0] } ?? self.stills.values.first)
        }
    }

    func thumbnail(_ completion: @escaping (URL?) -> Void) {
        queue.async {
            let display = self.surfaces.values.first?.display ?? 0
            self.refreshStill(of: display)
            let file = Self.file(of: display)
            completion(FileManager.default.fileExists(atPath: file.path) ? file : nil)
        }
    }

    private func drop(_ id: String) {
        pendingRelease[id] = nil
        guard let surface = surfaces.removeValue(forKey: id) else { return }
        log.notice("drop \(id, privacy: .public)")
        surface.context.layer = nil
        CATransaction.flush()
        _ = send(["op": "release", "surface": id])
    }

    private func attach(_ id: String) {
        guard var surface = surfaces[id] else { return }
        let reply = send(["op": "acquire", "surface": id, "display": surface.display, "width": surface.size.width,
                          "height": surface.size.height, "scale": surface.scale, "preview": surface.preview,
                          "pid": getpid()])
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        surface.host?.removeFromSuperlayer()
        surface.host = nil
        if let context = (reply?["context"] as? NSNumber)?.uint32Value, context != 0 {
            let host = CALayerHost()
            host.contextId = context
            host.anchorPoint = .zero
            host.position = .zero
            surface.root.addSublayer(host)
            surface.host = host
            log.notice("attach \(id, privacy: .public) renderer context=\(context)")
        } else {
            log.notice("attach \(id, privacy: .public) no renderer, still only")
            if reply == nil, let port, CFMessagePortIsValid(port) {
                // The app is there but was too busy to answer in time.
                queue.asyncAfter(deadline: .now() + 5) {
                    if let waiting = self.surfaces[id], waiting.host == nil { self.attach(id) }
                }
            } else if reply == nil, !surface.preview {
                // It may be running with this mode off, and the user has just chosen it in Settings.
                CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                                     CFNotificationName("com.aklimoff.loopscape.chosen" as CFString),
                                                     nil, nil, true)
            }
        }
        CATransaction.commit()
        CATransaction.flush()
        surfaces[id] = surface
    }

    private func rendererPosted(_ name: String) {
        queue.async {
            log.notice("renderer posted \(name, privacy: .public)")
            self.current = []
            Set(self.surfaces.values.map(\.display)).forEach(self.refreshStill)
            guard name.hasSuffix("ready") else { return }
            // Tells an app that has just started that the extension is alive but not on screen.
            if self.surfaces.isEmpty, !self.isUnusable { _ = self.send(["op": "idle", "pid": getpid()]) }
            self.surfaces.keys.forEach(self.attach)
        }
    }

    private func rendererDied() {
        queue.async {
            // After a quick relaunch this can run once the new app has been attached already.
            if let port = self.port, CFMessagePortIsValid(port) { return }
            log.notice("renderer gone, \(self.surfaces.count) surface(s) fall back to the still")
            self.port = nil
            self.current = []
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for id in self.surfaces.keys {
                self.surfaces[id]?.host?.removeFromSuperlayer()
                self.surfaces[id]?.host = nil
            }
            CATransaction.commit()
            CATransaction.flush()
        }
    }

    private static func file(of display: UInt32) -> URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/still-\(display).jpg")
    }

    private func refreshStill(of display: UInt32) {
        if !current.contains(display) {
            if let encoded = send(["op": "still", "display": display])?["jpeg"] as? String,
               let data = Data(base64Encoded: encoded), let surface = Self.surface(data) {
                stills[display] = surface
                current.insert(display)
                try? data.write(to: Self.file(of: display), options: .atomic)
            } else if stills[display] == nil {
                // Neither a pack nor a clip has been shown yet; no picture at all would be black.
                stills[display] = [Self.file(of: display), URL(fileURLWithPath: "/System/Library/CoreServices/DefaultDesktop.heic")]
                    .lazy.compactMap { (try? Data(contentsOf: $0)).flatMap(Self.surface) }.first
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for surface in surfaces.values where surface.display == display { surface.root.contents = stills[display] }
        CATransaction.commit()
        CATransaction.flush()
    }

    private func send(_ message: [String: Any]) -> [String: Any]? {
        if port == nil || !CFMessagePortIsValid(port) {
            port = CFMessagePortCreateRemote(nil, "com.aklimoff.loopscape.renderer" as CFString)
            if let port {
                CFMessagePortSetInvalidationCallBack(port) { _, _ in Surfaces.shared.rendererDied() }
            }
        }
        guard let port, let body = try? JSONSerialization.data(withJSONObject: message) else { return nil }
        var reply: Unmanaged<CFData>?
        let status = CFMessagePortSendRequest(port, 0, body as CFData, 1, 2, CFRunLoopMode.defaultMode.rawValue, &reply)
        guard status == kCFMessagePortSuccess, let data = reply?.takeRetainedValue() as Data? else {
            log.error("send \(message["op"] as? String ?? "", privacy: .public) failed: \(status)")
            return nil
        }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    /// A CGImage set as layer contents is reported to stay black once another process hosts the
    /// context; an IOSurface is not.
    private static func surface(_ jpeg: Data) -> IOSurface? {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let surface = IOSurface(properties: [.width: image.width, .height: image.height, .bytesPerElement: 4,
                                                   .pixelFormat: 0x4247_5241]) else { return nil }
        surface.lock(options: [], seed: nil)
        defer { surface.unlock(options: [], seed: nil) }
        let context = CGContext(data: surface.baseAddress, width: image.width, height: image.height,
                                bitsPerComponent: 8, bytesPerRow: surface.bytesPerRow,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                    | CGBitmapInfo.byteOrder32Little.rawValue)
        context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context == nil ? nil : surface
    }
}
