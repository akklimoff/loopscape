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
        SystemWallpaper.whenChosen { [weak self] in self?.adoptSystemMode() }
        guard defaults.bool(forKey: Key.system) else { return }
        connectSystemWallpaper()
        apply(systemMode.launched())
    }

    /// Loopscape was picked in System Settings rather than here. The agent writes its record of
    /// that a moment after it shows the wallpaper.
    private func adoptSystemMode(attempts: Int = 5) {
        guard !systemMode.isOn, !wasSystemModeStuck, attempts > 0 else { return }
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

    func toggleSystemMode() {
        if systemMode.isOn { leaveSystemMode() } else { selectSystemWallpaper() }
    }

    func selectSystemWallpaper() {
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
        wasSystemModeStuck = true
        systemCheck += 1
        updateOutputs()
        do {
            try storeFile.restore()
        } catch {
            os_log("system wallpaper: cannot restore: %{public}@", error.localizedDescription)
            // Loopscape is still chosen there and shows nothing now, so another has to be picked.
            NSSound.beep()
            if let settings = URL(string: "x-apple.systempreferences:com.apple.Wallpaper-Settings.extension") {
                NSWorkspace.shared.open(settings)
            }
        }
        system?.stop()
        system = nil
        SystemWallpaper.restartAgent()
        updateOutputs()
        refreshPanel()
        // The agent has to be back before it can take a desktop picture.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, !self.systemMode.isOn else { return }
            self.wasSystemModeStuck = self.storeFile.isSelected
            self.repaintDesktopPicture()
        }
    }
}
