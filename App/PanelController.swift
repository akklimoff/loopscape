import AppKit
import SwiftUI

private final class PanelWindow: NSPanel {
    var onCancel: (() -> Void)?

    override var canBecomeKey: Bool { true }

    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

private final class PanelHostingView: NSHostingView<PanelView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The panel under the menu bar icon. It takes the keyboard without activating the app, so the
/// window the user was working in stays the active one.
final class PanelController: NSObject, NSWindowDelegate {
    private static let corner: CGFloat = 18
    private static let gap: CGFloat = 6
    /// A click on the icon closes the panel first by taking its focus away; without this the
    /// same click would open it again.
    private static let reopenDelay: TimeInterval = 0.25

    let model = PanelModel()
    /// Called before the panel appears and every few seconds while it is open.
    var onRefresh: (() -> Void)?
    var onOpen: ((NSScreen?) -> Void)?
    var onClose: (() -> Void)?
    var isOpen: Bool { model.isOpen }

    private let window: PanelWindow
    private weak var button: NSStatusBarButton?
    private var outsideClicks: Any?
    private var clock: Timer?
    private var closedAt = Date.distantPast

    override init() {
        window = PanelWindow(contentRect: CGRect(origin: .zero, size: PanelView.size),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        super.init()
        window.level = .popUpMenu
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle, .transient]
        window.appearance = NSAppearance(named: .darkAqua)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.title = "Loopscape"
        window.delegate = self
        window.onCancel = { [weak self] in self?.cancel() }
        model.onPageChange = { [weak self] in self?.fitPage() }

        let content = NSView(frame: CGRect(origin: .zero, size: PanelView.size))
        content.wantsLayer = true
        content.layer?.cornerRadius = Self.corner
        content.layer?.cornerCurve = .continuous
        content.layer?.masksToBounds = true
        content.layer?.borderWidth = 0.5
        content.layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor
        let hosting = PanelHostingView(rootView: PanelView(model: model))
        hosting.sizingOptions = []
        hosting.frame = content.bounds
        hosting.autoresizingMask = [.width, .height]
        content.addSubview(hosting)
        window.contentView = content

        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(spaceChanged), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
    }

    func toggle(under button: NSStatusBarButton) {
        if isOpen { return close() }
        guard Date().timeIntervalSince(closedAt) > Self.reopenDelay else { return }
        open(under: button)
    }

    func open(under button: NSStatusBarButton, page: PanelModel.Page = .now) {
        guard !isOpen else { return }
        self.button = button
        model.isOpen = true
        model.show(page)
        onOpen?(button.window?.screen ?? NSScreen.main)
        onRefresh?()
        window.setFrame(frame(for: page), display: true)
        window.alphaValue = 0
        window.makeKeyAndOrderFront(nil)
        window.invalidateShadow()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            window.animator().alphaValue = 1
        }
        // The button drops its highlight when its click ends, and the default mode is back only then.
        RunLoop.main.perform(inModes: [.default]) { [weak self] in self?.button?.highlight(self?.isOpen == true) }

        outsideClicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, self.iconFrame?.contains(NSEvent.mouseLocation) != true else { return }
            self.close()
        }
        let clock = Timer(timeInterval: 5, repeats: true) { [weak self] _ in self?.onRefresh?() }
        RunLoop.main.add(clock, forMode: .common)
        self.clock = clock
    }

    func close() {
        guard isOpen else { return }
        closedAt = Date()
        model.isOpen = false
        clock?.invalidate()
        clock = nil
        if let outsideClicks { NSEvent.removeMonitor(outsideClicks) }
        outsideClicks = nil
        button?.highlight(false)
        window.orderOut(nil)
        onClose?()
        model.show(.now)
        onRefresh?()
    }

    func windowDidResignKey(_ notification: Notification) { close() }

    @objc private func spaceChanged() { close() }

    private func cancel() {
        if model.page == .now { close() } else { model.show(.now) }
    }

    private var iconFrame: CGRect? {
        guard let button, let host = button.window else { return nil }
        return host.convertToScreen(button.convert(button.bounds, to: nil))
    }

    private func frame(for page: PanelModel.Page) -> CGRect {
        let icon = iconFrame ?? .zero
        let screen = button?.window?.screen ?? NSScreen.main
        let area = screen?.visibleFrame ?? CGRect(origin: .zero, size: PanelView.size)
        let top = min(icon.minY, (screen?.frame ?? area).maxY) - Self.gap
        let height = page == .library ? min(PanelView.libraryHeight, top - area.minY - Self.gap) : PanelView.size.height
        let x = min(max(icon.midX - PanelView.size.width / 2, area.minX + 8), area.maxX - PanelView.size.width - 8)
        return CGRect(x: x.rounded(), y: (top - height).rounded(), width: PanelView.size.width, height: height)
    }

    private func fitPage() {
        guard isOpen, window.isVisible else { return }
        let frame = frame(for: model.page)
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            window.setFrame(frame, display: true)
            return window.invalidateShadow()
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.25
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            window.animator().setFrame(frame, display: true)
        }, completionHandler: { [weak self] in self?.window.invalidateShadow() })
    }
}

/// Lets a video be dragged to the menu bar icon: the panel opens under it, and either takes
/// the drop. The panel closes on a click elsewhere, so it could not be dragged to otherwise.
final class IconDrop: NSObject, NSWindowDelegate, NSDraggingDestination {
    var onEntered: (() -> Void)?
    var onDrop: (([URL]) -> Void)?

    func attach(to button: NSStatusBarButton) {
        button.window?.registerForDraggedTypes([.fileURL])
        button.window?.delegate = self
    }

    func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        onEntered?()
        return .copy
    }

    func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let files = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                          options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard !files.isEmpty else { return false }
        onDrop?(files)
        return true
    }
}
