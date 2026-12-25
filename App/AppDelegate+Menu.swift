import AppKit
import ServiceManagement

extension AppDelegate {
    // MARK: - menu bar icon

    /// The logo's stacked cards, redrawn at menu bar scale: the artwork itself is colored and
    /// its card offsets disappear below ~20pt, while the status bar needs a monochrome template
    /// so macOS can tint it for the light, dark and highlighted states.
    func statusIcon() -> NSImage {
        let side: CGFloat = 18
        let box: CGFloat = 12
        let radius: CGFloat = 3
        let offset: CGFloat = 4.6
        let gap: CGFloat = 1.4
        let line: CGFloat = 1.4

        let image = NSImage(size: NSSize(width: side, height: side))
        image.lockFocus()

        let margin = (side - box - offset) / 2
        let front = NSRect(x: margin + offset, y: margin, width: box, height: box)
        let back = front.offsetBy(dx: -offset, dy: offset)

        NSColor.black.setStroke()
        let outline = NSBezierPath(roundedRect: back.insetBy(dx: line / 2, dy: line / 2),
                                   xRadius: radius, yRadius: radius)
        outline.lineWidth = line
        outline.stroke()

        NSGraphicsContext.current?.compositingOperation = .clear
        NSBezierPath(roundedRect: front.insetBy(dx: -gap, dy: -gap),
                     xRadius: radius + gap, yRadius: radius + gap).fill()

        NSGraphicsContext.current?.compositingOperation = .sourceOver
        NSColor.black.setFill()
        NSBezierPath(roundedRect: front, xRadius: radius, yRadius: radius).fill()

        image.unlockFocus()
        image.isTemplate = true
        image.accessibilityDescription = "Loopscape"
        return image
    }

    func buildStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item
        setUpPanel()
        guard let button = item.button else { return }
        button.image = statusIcon()
        button.target = self
        button.action = #selector(iconClicked)
        button.sendAction(on: [.leftMouseDown, .rightMouseDown])
        iconDrop.onEntered = { [weak self] in self?.panel.open(under: button) }
        iconDrop.onDrop = { [weak self] in self?.perform(.add($0)) }
        iconDrop.attach(to: button)
    }

    @objc func iconClicked() {
        guard let button = statusItem?.button else { return }
        let event = NSApp.currentEvent
        if event?.type == .rightMouseDown || event?.modifierFlags.contains(.control) == true {
            panel.close()
            showIconMenu(from: button)
        } else {
            panel.toggle(under: button)
        }
    }

    /// An item with a menu opens it on any click, so it has one only for this click.
    private func showIconMenu(from button: NSStatusBarButton) {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector) {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        add(isPaused ? Lang.t("Resume", "Продолжить") : Lang.t("Pause", "Пауза"), #selector(togglePause))
        if packs.count > 1 { add(Lang.t("Next wallpaper", "Следующий фон"), #selector(nextPack)) }
        if case .available(let version) = updater.state {
            add(Lang.t("Update to \(version)", "Обновить до \(version)"), #selector(installUpdate))
        }
        menu.addItem(.separator())
        add(Lang.t("Quit Loopscape", "Выйти из Loopscape"), #selector(quit))
        statusItem?.menu = menu
        button.performClick(nil)
        statusItem?.menu = nil
    }

    // MARK: - what the panel and the menu do

    /// With rotation on, picking a pack means "show this one now" and the countdown starts
    /// over; with the interval off it is the pack that survives the next launch.
    func choosePack(_ slug: String) {
        if let selectedDisplay { return assignPack(slug, to: selectedDisplay) }
        clipMode.packChosen()
        defaults.set(false, forKey: Key.paused)
        if !isTrackOnScreen || everyDisplayHasOwnPack { releaseConnectedDisplays() }
        restartTimer()
        switchPack(to: slug)
    }

    /// The icon's menu names no display, whatever was chosen in the panel before.
    @objc func nextPack() {
        panelTarget = nil
        stepPack(by: 1)
    }

    /// Unlike a pack picked for all displays, a step leaves the ones with their own pack alone,
    /// the way rotation does.
    func stepPack(by step: Int) {
        guard packs.count > 1 else { return }
        func neighbour(of slug: String?) -> String {
            let index = packs.firstIndex { $0.slug == slug } ?? (step > 0 ? -1 : 0)
            return packs[(index + step + packs.count) % packs.count].slug
        }
        if let selectedDisplay {
            return assignPack(neighbour(of: ownPack(on: selectedDisplay) ?? currentSlug), to: selectedDisplay)
        }
        let next = neighbour(of: pendingSlug ?? shownPack)
        clipMode.packChosen()
        defaults.set(false, forKey: Key.paused)
        if everyDisplayHasOwnPack { releaseConnectedDisplays() }
        restartTimer()
        switchPack(to: next)
    }

    func returnToPack() {
        guard isTrackOnScreen, !packs.isEmpty else { return }
        clipMode.packChosen()
        switchPack(to: currentSlug ?? pick())
    }

    func setInterval(_ minutes: Int) {
        defaults.set(minutes, forKey: Key.minutes)
        restartTimer()
        if let slug = currentSlug { rememberPin(slug) }
        refreshPanel()
    }

    /// Without an interval there is nothing to rotate to, so the pack on screen is held
    /// across launches instead of letting the next one pick at random.
    func rememberPin(_ slug: String) {
        if defaults.integer(forKey: Key.minutes) > 0 {
            defaults.removeObject(forKey: Key.pinned)
        } else {
            defaults.set(slug, forKey: Key.pinned)
        }
    }

    @objc func togglePause() {
        defaults.set(!isPaused, forKey: Key.paused)
        if isPaused {
            wallpapers.forEach { $0.pause() }
            stopListening()
        } else if stream != nil {
            // The song played on while the wallpaper was paused; resuming the frozen frame
            // would leave the clip behind it by the whole pause.
            restorePlayback(clipAt: streamPosition)
        } else {
            if shouldPlay { wallpapers.forEach { $0.resume() } }
            if scene != nil { hearForScene() }
            repaintDesktopPicture()
        }
        restartTimer()
        refreshPanel()
    }

    func toggleClips() {
        let enabled = !clipMode.isEnabled
        defaults.set(enabled, forKey: Key.clips)
        apply(clipMode.setEnabled(enabled))
        askForPermissions()
        prepareClipTools()
        refreshPanel()
    }

    func toggleSimilarClips() {
        let enabled = !defaults.bool(forKey: Key.similarClips)
        defaults.set(enabled, forKey: Key.similarClips)
        if let resolver { clipQueue.async { resolver.findsSimilar = enabled } }
        if enabled { apply(clipMode.searchAgain()) }
        refreshPanel()
    }

    func toggleLoginItem() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try service.unregister()
            } else {
                try service.register()
            }
        } catch {
            NSSound.beep()
        }
        if service.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
        refreshPanel()
    }

    @objc func quit() {
        wallpapers.forEach { $0.tearDown() }
        NSApp.terminate(nil)
    }
}
