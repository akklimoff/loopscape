import AppKit
import AVFoundation
import os

/// Where the wallpaper is drawn: desktop windows, or the surfaces macOS asks the extension for.
extension AppDelegate {
    var storeFile: WallpaperStoreFile {
        WallpaperStoreFile(backup: root.appendingPathComponent("previous-wallpaper.plist"))
    }

    func resumeSystemMode() {
        guard SystemWallpaper.isSupported else { return }
        if options.systemWallpaper == false { return stayInWindows() }
        SystemWallpaper.whenChosen { [weak self] in self?.adoptSystemMode() }
        guard defaults.bool(forKey: Key.system), options.systemWallpaper == nil else { return }
        connectSystemWallpaper()
        apply(systemMode.launched())
    }

    /// Where macOS can draw Loopscape itself, it does. Without packs there is nothing to show between
    /// two songs in place of the user's own wallpaper, so that one stays until the first pack.
    /// Has to come before the first desktop picture, or the backup would hold ours.
    func takeOverWallpaper() {
        guard SystemWallpaper.isSupported, options.systemWallpaper != false, !systemMode.isOn, !packs.isEmpty else { return }
        selectSystemWallpaper()
    }

    /// For trying the windows of older systems on a newer one.
    private func stayInWindows() {
        defaults.removeObject(forKey: Key.system)
        guard storeFile.isSelected else { return }
        try? storeFile.restore()
        SystemWallpaper.restartAgent()
        // The agent has to be back before it can take a desktop picture.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.repaintDesktopPicture() }
    }

    /// Loopscape was picked in System Settings rather than here. The agent writes its record of
    /// that a moment after it shows the wallpaper.
    private func adoptSystemMode(attempts: Int = 5) {
        guard !systemMode.isOn, attempts > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, !self.systemMode.isOn else { return }
            guard self.storeFile.isSelected else { return self.adoptSystemMode(attempts: attempts - 1) }
            os_log("system wallpaper: chosen in System Settings")
            self.defaults.set(true, forKey: Key.system)
            self.connectSystemWallpaper()
            self.apply(self.systemMode.launched())
        }
    }

    func connectSystemWallpaper() {
        guard system == nil else { return }
        let system = SystemWallpaper()
        system.onSurfacesChanged = { [weak self] in
            guard let self, let system = self.system else { return }
            self.apply(self.systemMode.surfacesChanged(onScreen: system.isOnScreen))
        }
        system.onExtensionIdle = { [weak self] in
            guard let self else { return }
            self.systemMode.extensionIdle(isEverywhere: self.storeFile.isSelectedEverywhere)
            self.updateOutputs()
            self.refreshPanel()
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
        refreshPanel()
    }

    func checkSystemMode(after delay: TimeInterval) {
        systemCheck += 1
        let token = systemCheck
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.systemCheck == token else { return }
            let before = self.systemMode.state
            let effects = self.systemMode.checked(isSelected: self.storeFile.isSelected,
                                                  isEverywhere: self.storeFile.isSelectedEverywhere,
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
        attachCurtains()
    }

    func attachCurtains() {
        curtain.attach(wallpapers.flatMap(\.curtains) + [panel.model.curtain].compactMap { $0 })
    }

    @discardableResult
    func selectSystemWallpaper() -> Bool {
        do {
            try storeFile.select()
        } catch {
            os_log("system wallpaper: cannot select: %{public}@", error.localizedDescription)
            return false
        }
        defaults.set(true, forKey: Key.system)
        connectSystemWallpaper()
        SystemWallpaper.restartAgent()
        apply(systemMode.selected())
        return true
    }

    /// Loopscape then stays off the screen, as when another wallpaper is chosen in System Settings.
    func restorePreviousWallpaper() {
        do {
            try storeFile.restore()
        } catch {
            os_log("system wallpaper: cannot restore: %{public}@", error.localizedDescription)
        }
        guard !storeFile.isSelected else {
            NSSound.beep()
            if let settings = URL(string: "x-apple.systempreferences:com.apple.Wallpaper-Settings.extension") {
                NSWorkspace.shared.open(settings)
            }
            return
        }
        systemMode.steppedAside()
        SystemWallpaper.restartAgent()
        updateOutputs()
        refreshPanel()
    }
}
