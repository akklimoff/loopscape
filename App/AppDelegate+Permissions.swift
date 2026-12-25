import AppKit

extension AppDelegate {
    // MARK: - permissions

    /// Asked for when Loopscape opens or clips are switched on, rather than in the middle of the
    /// first song. Without clips neither is needed. One prompt follows the other.
    func askForPermissions() {
        guard clipMode.isEnabled else { return }
        listenQueue.async { [weak self] in
            if #available(macOS 14.2, *) { PlayerAudio.requestAccess() }
            DispatchQueue.main.async { Player.allCases.forEach { self?.askToRead($0) } }
        }
    }

    func askToRead(_ player: Player) {
        guard clipMode.isEnabled else { return }
        syncQueue.async { PlayerPosition.requestAccess(to: player) }
    }

    @objc func appLaunched(_ note: Notification) {
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        if let player = Player.allCases.first(where: { $0.bundleID == app?.bundleIdentifier }) { askToRead(player) }
    }
}
