import AppKit

final class NowPlaying {
    /// Music announces a single start as Stopped, Paused and Playing up to a tenth of a second
    /// apart, and a stop as three events within 0.3 s.
    private static let musicSettles: TimeInterval = 0.3

    var track: Track? { active.track }
    var onChange: ((Track?) -> Void)?
    private var active = ActivePlayer()
    private var settling: DispatchWorkItem?
    private var observers: [(center: NotificationCenter, token: NSObjectProtocol)] = []

    func start() {
        let distributed = DistributedNotificationCenter.default()
        for player in Player.allCases {
            observers.append((distributed, distributed.addObserver(
                forName: player.stateChanged, object: nil, queue: .main
            ) { [weak self] note in
                self?.announced(player.track(from: note.userInfo ?? [:]), by: player)
            }))
        }

        // A crash or a force quit posts no Stopped event, so the player's termination clears the line.
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append((workspace, workspace.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard let player = Player.allCases.first(where: { $0.bundleID == app?.bundleIdentifier }) else { return }
            self?.announced(nil, by: player)
        }))
    }

    deinit {
        observers.forEach { $0.center.removeObserver($0.token) }
    }

    /// Playing counts at once; anything else from Music only when nothing follows it, or every
    /// skip would take the clip off and bring the pack up for a moment.
    private func announced(_ track: Track?, by player: Player) {
        guard player == .appleMusic else { return report(track, from: player) }
        settling?.cancel()
        guard track?.isPlaying != true else { return report(track, from: player) }
        let work = DispatchWorkItem { [weak self] in self?.report(track, from: player) }
        settling = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.musicSettles, execute: work)
    }

    private func report(_ track: Track?, from player: Player) {
        guard active.report(track, from: player) else { return }
        onChange?(active.track)
    }
}
