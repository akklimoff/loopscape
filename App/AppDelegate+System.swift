import AppKit
import AVFoundation
import os

/// Where the wallpaper is drawn: desktop windows, or the surfaces macOS asks the extension for.
extension AppDelegate {
    var storeFile: WallpaperStoreFile {
        WallpaperStoreFile(backup: root.appendingPathComponent("previous-wallpaper.plist"))
    }

    func resumeSystemMode() {
        guard SystemWallpaper.isSupported, defaults.bool(forKey: Key.system) else { return }
        connectSystemWallpaper()
        apply(systemMode.launched())
    }

    func connectSystemWallpaper() {
        guard system == nil else { return }
        let system = SystemWallpaper()
        system.onSurfacesChanged = { [weak self] in
            guard let self, let system = self.system else { return }
            self.apply(self.systemMode.surfacesChanged(onScreen: system.isOnScreen))
        }
        system.onExtensionIdle = { [weak self] in
            self?.systemMode.extensionIdle()
            self?.updateOutputs()
            self?.refreshMenu()
        }
        system.onExtensionExited = { [weak self] in
            guard let self else { return }
            self.apply(self.systemMode.extensionExited())
        }
        self.system = system
        system.show(still: desktopStill, displays: displayStills)
        system.start()
    }

    func apply(_ effects: [SystemMode.Effect]) {
        for effect in effects {
            switch effect {
            case .restartAgent: SystemWallpaper.restartAgent()
            case .check(let delay): checkSystemMode(after: delay)
            }
        }
        updateOutputs()
        refreshMenu()
    }

    func checkSystemMode(after delay: TimeInterval) {
        systemCheck += 1
        let token = systemCheck
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.systemCheck == token else { return }
            let before = self.systemMode.state
            let effects = self.systemMode.checked(isSelected: self.storeFile.isSelected,
                                                  displaysAsleep: self.displaysAsleep)
            os_log("system wallpaper: %{public}@ -> %{public}@", String(describing: before),
                   String(describing: self.systemMode.state))
            self.apply(effects)
        }
    }

    /// Surfaces come and go with spaces and the lock screen while the players run on.
    func updateOutputs() {
        let surfaces = system.map { Array($0.surfaces.values) } ?? []
        let known = Set(wallpapers.map(\.displayID))
        for (index, wallpaper) in wallpapers.enumerated() {
            wallpaper.setWindowed(systemMode.showsWindows)
            wallpaper.setSurfaces(surfaces.filter {
                $0.displayID == wallpaper.displayID || (index == 0 && !known.contains($0.displayID))
            })
        }
        curtain.attach(wallpapers.flatMap(\.curtains))
    }

    @objc func toggleSystemMode() {
        if systemMode.isOn { leaveSystemMode() } else { selectSystemWallpaper() }
    }

    @objc func selectSystemWallpaper() {
        do {
            try storeFile.select()
        } catch {
            os_log("system wallpaper: cannot select: %{public}@", error.localizedDescription)
            NSSound.beep()
            return
        }
        defaults.set(true, forKey: Key.system)
        connectSystemWallpaper()
        SystemWallpaper.restartAgent()
        apply(systemMode.selected())
    }

    func leaveSystemMode() {
        defaults.set(false, forKey: Key.system)
        systemMode.turnedOff()
        systemCheck += 1
        updateOutputs()
        do {
            try storeFile.restore()
        } catch {
            os_log("system wallpaper: cannot restore: %{public}@", error.localizedDescription)
        }
        system?.stop()
        system = nil
        SystemWallpaper.restartAgent()
        updateOutputs()
        refreshMenu()
        // The agent has to be back before it can take a desktop picture.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.repaintDesktopPicture() }
    }

    func appendSystemItems(to menu: NSMenu) {
        guard SystemWallpaper.isSupported else { return }
        let item = NSMenuItem(title: Lang.t("System wallpaper (experimental)", "Системные обои (эксперимент)"),
                              action: #selector(toggleSystemMode), keyEquivalent: "")
        item.target = self
        item.state = systemMode.isOn ? .on : .off
        menu.addItem(item)

        let hint: String
        switch systemMode.state {
        case .foreign:
            hint = Lang.t("Another wallpaper is chosen in System Settings — show Loopscape",
                          "В Настройках выбраны другие обои — показать Loopscape")
        case .fallback:
            hint = Lang.t("macOS did not load the wallpaper, showing a window — try again",
                          "macOS не загрузила обои, показано окно — повторить")
        case .off, .enabling, .waiting, .attached:
            return
        }
        let retry = NSMenuItem(title: hint, action: #selector(selectSystemWallpaper), keyEquivalent: "")
        retry.target = self
        menu.addItem(retry)
    }
}
