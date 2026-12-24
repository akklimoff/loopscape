import Foundation

/// Which player's track counts when both are open: the one that started playing last and,
/// once that one pauses or stops, the other if it is still playing.
struct ActivePlayer {
    private(set) var track: Track?
    private var player: Player?
    private var playing: [Player: (track: Track, since: Date)] = [:]
    private let now: () -> Date

    init(now: @escaping () -> Date = Date.init) {
        self.now = now
    }

    /// Returns whether `track` changed.
    mutating func report(_ new: Track?, from reporter: Player) -> Bool {
        let date = now()
        let isPlaying = new?.isPlaying == true
        playing[reporter] = isPlaying ? new.map { ($0, date) } : nil
        guard isPlaying || player == nil || player == reporter else { return false }
        if !isPlaying, let (other, last) = playing.first {
            var track = last.track
            track.position += date.timeIntervalSince(last.since)
            player = other
            return show(track)
        }
        player = new == nil ? nil : reporter
        return show(new)
    }

    private mutating func show(_ new: Track?) -> Bool {
        guard new != track else { return false }
        track = new
        return true
    }
}
