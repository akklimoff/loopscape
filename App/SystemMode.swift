import Foundation

/// Decides what the system wallpaper mode does next; like ClipMode it returns effects and does
/// no I/O. The extension can vanish without a word (macOS kills it when the app is updated and
/// the wallpaper agent does not start it again), so its absence is checked, repaired once by
/// restarting the agent, and otherwise answered with the ordinary desktop windows.
struct SystemMode {
    enum State: Equatable {
        case off
        /// Just switched on: the windows stay until the extension is on screen.
        case enabling
        /// Expected on screen, not seen yet. The extension's still covers this.
        case waiting
        case attached
        /// The extension lives but another wallpaper is on screen, by the user's choice.
        case foreign
        case fallback
    }

    enum Effect: Equatable {
        case check(after: TimeInterval)
        case restartAgent
    }

    static let grace: TimeInterval = 5
    static let graceAfterRestart: TimeInterval = 10
    static let provenAfter: TimeInterval = 60

    private(set) var state = State.off
    private var restarted = false

    var isOn: Bool { state != .off }
    var showsWindows: Bool { state == .off || state == .enabling || state == .fallback }

    mutating func launched() -> [Effect] {
        state = .waiting
        restarted = false
        return [.check(after: Self.grace)]
    }

    /// Selecting the wallpaper restarts the agent already, so a second restart would not help.
    mutating func selected() -> [Effect] {
        if state != .attached, state != .waiting { state = .enabling }
        restarted = true
        return [.check(after: Self.graceAfterRestart)]
    }

    /// The user has asked for the wallpaper from before Loopscape.
    mutating func steppedAside() { state = .foreign }

    mutating func surfacesChanged(onScreen: Bool) -> [Effect] {
        guard isOn else { return [] }
        if onScreen {
            guard state != .attached else { return [] }
            state = .attached
            return [.check(after: Self.provenAfter)]
        }
        if state == .attached { state = .foreign }
        return []
    }

    /// With Loopscape chosen for every space this is no choice of the user's but a second or a
    /// restarted extension without surfaces, and the pending check repairs it.
    mutating func extensionIdle(isEverywhere: Bool) {
        if state == .waiting, !isEverywhere { state = .foreign }
    }

    mutating func extensionExited() -> [Effect] {
        guard state == .attached else { return [] }
        state = .waiting
        return [.check(after: Self.grace)]
    }

    mutating func woke() -> [Effect] {
        state == .waiting || state == .enabling ? [.check(after: Self.grace)] : []
    }

    /// Nothing is on screen while the displays sleep, so a check then proves nothing; waking
    /// asks for another.
    mutating func checked(isSelected: Bool, isEverywhere: Bool = true, displaysAsleep: Bool) -> [Effect] {
        switch state {
        case .attached:
            restarted = false
            return []
        case .waiting, .enabling:
            guard !displaysAsleep else { return [] }
            guard isSelected else {
                state = .foreign
                return []
            }
            guard !restarted else {
                // With another wallpaper chosen for some space, that may be the one on screen.
                state = isEverywhere ? .fallback : .foreign
                return []
            }
            restarted = true
            return [.restartAgent, .check(after: Self.graceAfterRestart)]
        case .off, .foreign, .fallback:
            return []
        }
    }
}
