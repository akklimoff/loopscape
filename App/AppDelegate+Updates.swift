import AppKit

extension AppDelegate {
    // MARK: - updates of the app itself

    var updatesItself: Bool { defaults.object(forKey: Key.updatesItself) as? Bool ?? true }

    func setUpUpdates() {
        updater.onChange = { [weak self] in
            self?.refreshPanel()
            self?.installWhenCalm()
        }
        updater.onReplaced = { [weak self] in
            self?.updater.startAgainAfterExit()
            self?.quit()
        }
        updater.checkIfDue()
    }

    /// An update restarts the app: the wallpaper blinks, and a playing song is lost until its
    /// player announces the next one. So it waits until neither would be noticed.
    func installWhenCalm() {
        guard updatesItself, case .available = updater.state, updater.canReplace else { return }
        guard !panel.isOpen, panel.model.notice == nil, nowPlaying.track?.isPlaying != true else {
            calmWait?.cancel()
            let wait = DispatchWorkItem { [weak self] in self?.installWhenCalm() }
            calmWait = wait
            return DispatchQueue.main.asyncAfter(deadline: .now() + 5 * 60, execute: wait)
        }
        updater.install()
    }

    func toggleUpdates() {
        defaults.set(!updatesItself, forKey: Key.updatesItself)
        installWhenCalm()
    }

    @objc func installUpdate() {
        if updater.canReplace { updater.install() } else { openReleasePage() }
    }

    func openReleasePage() {
        panel.close()
        NSWorkspace.shared.open(AppUpdater.page)
    }
}
