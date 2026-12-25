import Foundation

enum ResolveOutcome: Equatable {
    case found(videoID: String, url: URL, offsets: OffsetMap = OffsetMap())
    case notFound
    case failed
    /// YouTube asked to wait; nothing is asked of it before then.
    case refused(until: Date)
    /// Not a failure of YouTube or the network: the panel offers the download, and the next play
    /// after `brew install yt-dlp` finds the tool.
    case toolMissing
}

enum ClipEffect: Equatable {
    case resolve(TrackQuery, generation: Int)
    case play(videoID: String, url: URL, position: TimeInterval)
    case seek(position: TimeInterval)
    case retryLater(trackID: String, after: TimeInterval)
    case pauseTimeout(after: TimeInterval)
    case pause
    case resume
    /// The track has no clip: a scene moved by the music itself takes the screen.
    case scene(trackID: String)
    case leave
}

struct ClipMode {
    /// A starting clip is sought this far ahead of the song and held on that frame until the
    /// song gets there. An exact seek plus the first frame took 1.0–2.6 s in the live runs;
    /// running short only costs a nudge, running long a still frame under the curtain.
    static let startLead: TimeInterval = 2.5
    /// A seek within a stream that is already playing lands in a few tenths of a second.
    static let seekLead: TimeInterval = 0.8
    /// Extrapolation drifts by a few hundred milliseconds; beyond this the song was scrubbed
    /// or restarted, and a seek is worth its frozen second.
    static let driftAllowance: TimeInterval = 2
    /// Failures in a row usually mean YouTube is refusing yt-dlp ("confirm you're not a
    /// bot") or yt-dlp is broken; asking again on every track only prolongs a rate limit.
    static let failuresBeforeBackoff = 3
    static let backoff: TimeInterval = 15 * 60
    static let retryDelay: TimeInterval = 15
    /// A search asked for by hand goes to YouTube past the back-off, and a run of them is what
    /// makes it refuse.
    static let handPause: TimeInterval = 60
    /// A frozen frame reads as "the clip is paused" for a moment; past this it reads as a
    /// broken wallpaper, and the pack is better until the song plays again.
    static let pauseLimit: TimeInterval = 10
    private enum Phase: Equatable {
        case idle
        case resolving(trackID: String, generation: Int)
        case showing(trackID: String)
        case missing(trackID: String)
        /// Put away for a pack while it was on screen.
        case dismissed(trackID: String, Shown)
        /// Searched for and not found, unlike a track whose clip broke or was sent away.
        case clipless(trackID: String)
        /// A network or tool failure says nothing about the track, so the next play event of
        /// the same track tries again.
        case failed(trackID: String)
    }

    typealias Shown = PanelStatus.Shown

    private(set) var isEnabled: Bool
    private(set) var hasScenes: Bool
    private var phase = Phase.idle
    private var generation = 0
    private var track: Track?
    private var trackSeen = Date.distantPast
    /// The last time the song moved other than by playing on: an event, or a seek that only
    /// a reading revealed. Before it, where the song was cannot be told from where it is.
    private var lastMoved = Date.distantPast
    private static let readingJump: TimeInterval = 0.3
    private(set) var shown = Shown.pack
    private var clipOnScreen: Bool { shown == .clip }
    private(set) var offsets = OffsetMap()
    private var retriedTrackID: String?
    private var laterRetriedTrackID: String?
    private var failuresInRow = 0
    private var backoffUntil: Date?
    private var searchedByHand: Date?
    /// Set while the track goes without a clip because YouTube refuses to answer.
    private(set) var refusedUntil: Date?
    private let now: () -> Date

    init(isEnabled: Bool, hasScenes: Bool = false, now: @escaping () -> Date = Date.init) {
        self.isEnabled = isEnabled
        self.hasScenes = hasScenes
        self.now = now
    }

    /// Where a restarted clip should begin; nil when the clip on screen is not this track's.
    var clipPosition: TimeInterval? {
        guard case .showing = phase, clipOnScreen, let track else { return nil }
        return startPosition(of: track)
    }

    var trackID: String? { track?.id }
    var player: Player? { track?.player }

    /// Where in the clip the song is now, for lining a playing clip up with it; nil unless
    /// this track's clip is on screen and playing.
    var trackPosition: TimeInterval? {
        guard case .showing = phase, clipOnScreen, let track, track.isPlaying else { return nil }
        let position = position(of: track)
        return position + offsets.offset(at: position)
    }

    /// Covers the clip still on screen while the next track resolves too, which has no
    /// playback position of its own but must still follow the player's pause.
    var isClipPaused: Bool {
        clipOnScreen && track?.isPlaying == false
    }

    var isSceneShown: Bool { shown == .scene }

    /// What the playing track had on screen before a pack was picked over it.
    var dismissed: Shown? {
        guard case .dismissed(_, let shown) = phase, track?.isPlaying == true else { return nil }
        return shown
    }

    var hasFailed: Bool {
        if case .failed = phase { return true }
        return false
    }

    var isResolving: Bool {
        if case .resolving = phase { return true }
        return false
    }

    func isCurrent(_ generation: Int) -> Bool {
        if case .resolving(_, let current) = phase { return current == generation }
        return false
    }

    mutating func setEnabled(_ enabled: Bool) -> [ClipEffect] {
        guard enabled != isEnabled else { return [] }
        isEnabled = enabled
        guard enabled else { return leave() }
        guard let track, track.isPlaying else { return [] }
        return start(track)
    }

    mutating func setScenes(_ enabled: Bool) -> [ClipEffect] {
        hasScenes = enabled
        if !enabled { return shown == .scene ? takeOff() : [] }
        guard isEnabled, case .clipless = phase, let track, track.isPlaying else { return [] }
        return showScene(for: track)
    }

    mutating func trackChanged(_ new: Track?) -> [ClipEffect] {
        let sameTrack = new != nil && new?.id == track?.id
        let expected = track.map(position(of:))
        var new = new
        if sameTrack, let expected, new?.reportsPosition == false { new?.position = expected }
        track = new
        trackSeen = now()
        lastMoved = trackSeen
        guard isEnabled else { return [] }
        guard let new else { return leave() }
        if sameTrack {
            switch phase {
            case .showing:
                let toggle = new.isPlaying ? [ClipEffect.resume] : [.pause, .pauseTimeout(after: Self.pauseLimit)]
                guard let expected, abs(new.position - expected) > Self.driftAllowance else { return toggle }
                return [.seek(position: startPosition(of: new, lead: Self.seekLead))] + toggle
            case .resolving:
                guard shown != .pack else { return [] }
                return new.isPlaying ? [.resume] : [.pause, .pauseTimeout(after: Self.pauseLimit)]
            case .idle:
                return new.isPlaying ? start(new) : []
            case .missing, .dismissed:
                return []
            case .clipless:
                if new.isPlaying { return shown == .scene ? [.resume] : showScene(for: new) }
                return shown == .scene ? [.pause, .pauseTimeout(after: Self.pauseLimit)] : []
            case .failed:
                return new.isPlaying ? start(new) : []
            }
        }
        laterRetriedTrackID = nil
        guard new.isPlaying else { return leave() }
        return start(new)
    }

    mutating func resolved(_ outcome: ResolveOutcome, generation: Int) -> [ClipEffect] {
        guard isCurrent(generation), case .resolving(let trackID, _) = phase,
              let track, track.id == trackID else { return [] }
        switch outcome {
        case .found, .notFound:
            failuresInRow = 0
            backoffUntil = nil
        case .failed, .refused, .toolMissing:
            break
        }
        switch outcome {
        case .found(let videoID, let url, let offsets):
            phase = .showing(trackID: trackID)
            shown = .clip
            self.offsets = offsets
            let play = ClipEffect.play(videoID: videoID, url: url, position: startPosition(of: track))
            guard !track.isPlaying else { return [play] }
            return [play, .pauseTimeout(after: Self.pauseLimit - now().timeIntervalSince(trackSeen))]
        case .notFound:
            phase = .clipless(trackID: trackID)
            return track.isPlaying ? showScene(for: track) : takeOff()
        case .toolMissing:
            phase = .failed(trackID: trackID)
            return takeOff()
        case .refused(let until):
            phase = .failed(trackID: trackID)
            refusedUntil = until
            return takeOff() + [.retryLater(trackID: trackID, after: max(0, until.timeIntervalSince(now())) + 1)]
        case .failed:
            phase = .failed(trackID: trackID)
            var effects = takeOff()
            failuresInRow += 1
            if failuresInRow >= Self.failuresBeforeBackoff {
                backoffUntil = now().addingTimeInterval(Self.backoff)
                return effects
            }
            // The network can report a path before DNS or routing works (a wake), and no
            // path change follows to retry on; one delayed attempt per track covers that
            // without looping on an outage or a rate limit.
            if track.isPlaying, laterRetriedTrackID != trackID {
                laterRetriedTrackID = trackID
                effects.append(.retryLater(trackID: trackID, after: Self.retryDelay))
            }
            return effects
        }
    }

    /// The players post nothing for a seek, so their own reading is the only way the extrapolation
    /// learns that the song moved.
    mutating func positionRead(_ position: TimeInterval, trackID: String, at date: Date) {
        guard let track, track.id == trackID, track.isPlaying, date >= trackSeen else { return }
        if abs(position - (track.position + date.timeIntervalSince(trackSeen))) > Self.readingJump {
            lastMoved = date
        }
        self.track?.position = position
        trackSeen = date
    }

    func songPosition(at date: Date) -> TimeInterval? {
        guard let track, date >= lastMoved else { return nil }
        return track.isPlaying ? track.position + date.timeIntervalSince(trackSeen) : track.position
    }

    /// The sync loop sees the clip off its mark at its next check and moves it there.
    mutating func offsetMeasured(_ offset: TimeInterval, at position: TimeInterval, trackID: String) -> Bool {
        guard case .showing(let shown) = phase, shown == trackID, clipOnScreen else { return false }
        offsets.set(offset, at: position)
        return true
    }

    /// A player sends nothing while it stays paused, so the timer armed by the pause asks
    /// back; a newer event since then has armed its own.
    mutating func pauseTimedOut() -> [ClipEffect] {
        guard shown != .pack, let track, !track.isPlaying,
              now().timeIntervalSince(trackSeen) >= Self.pauseLimit - 0.05 else { return [] }
        generation += 1
        phase = .idle
        return takeOff()
    }

    /// A pack picked in the panel replaces the clip, and the track playing now does not bring
    /// it back; the next track does.
    mutating func packChosen() {
        generation += 1
        defer { shown = .pack }
        guard let track else { return phase = .idle }
        if case .dismissed = phase { return }
        // No clip was turned down, so the song brings its own when it plays on.
        if shown == .pack, !isEnabled || !track.isPlaying { return phase = .idle }
        phase = shown == .pack ? .missing(trackID: track.id) : .dismissed(trackID: track.id, shown)
    }

    mutating func bringBack() -> [ClipEffect] {
        guard isEnabled, dismissed != nil, let track else { return [] }
        return start(track)
    }

    /// Called after the wallpaper has already fallen back to the pack. Offline a search would
    /// fail too, so the clip waits for the network, and the one retry is kept for a stream
    /// that is actually broken.
    mutating func streamFailed(offline: Bool = false) -> [ClipEffect] {
        guard case .showing(let trackID) = phase, let track else { return [] }
        shown = .pack
        if offline {
            phase = .failed(trackID: trackID)
            return []
        }
        guard retriedTrackID != trackID, let query = Self.query(for: track) else {
            phase = .missing(trackID: trackID)
            return []
        }
        retriedTrackID = trackID
        generation += 1
        phase = .resolving(trackID: trackID, generation: generation)
        return [.resolve(query, generation: generation)]
    }

    var canSearchAgain: Bool {
        guard isEnabled, case .clipless = phase else { return false }
        return track?.isPlaying == true
    }

    var mustWaitToSearch: Bool {
        searchedByHand.map { now().timeIntervalSince($0) < Self.handPause } ?? false
    }

    /// The failures counted so far stay, so one more of them backs off again.
    mutating func searchByHand() -> [ClipEffect] {
        guard isEnabled, canSearchAgain || hasFailed, !mustWaitToSearch, let track, track.isPlaying else { return [] }
        searchedByHand = now()
        backoffUntil = nil
        return start(track)
    }

    /// For a track that had nothing to show under the previous settings, or is being searched
    /// for under them.
    mutating func searchAgain() -> [ClipEffect] {
        guard isEnabled, canSearchAgain || isResolving, let track, track.isPlaying else { return [] }
        return start(track)
    }

    /// nil retries whatever track failed; a delayed retry names the track it was armed for.
    mutating func retryFailed(trackID wanted: String? = nil) -> [ClipEffect] {
        if wanted == nil {
            failuresInRow = 0
            backoffUntil = nil
        }
        guard isEnabled, case .failed(let trackID) = phase, let track, track.id == trackID,
              wanted == nil || wanted == trackID, track.isPlaying else { return [] }
        return start(track)
    }

    /// Ads, podcast episodes and local files have no music video to find, and the matcher
    /// rejects every candidate for an empty artist, so none of them is worth a yt-dlp run.
    private static func query(for track: Track) -> TrackQuery? {
        guard track.player != nil, !track.artist.isEmpty, track.duration > 0 else {
            return nil
        }
        return TrackQuery(id: track.id, artist: track.listedArtists, name: track.name,
                          seconds: Int(track.duration.rounded()))
    }

    private mutating func start(_ track: Track) -> [ClipEffect] {
        generation += 1
        retriedTrackID = nil
        refusedUntil = nil
        guard let query = Self.query(for: track) else {
            phase = .missing(trackID: track.id)
            return takeOff()
        }
        if let backoffUntil, now() < backoffUntil {
            phase = .failed(trackID: track.id)
            return takeOff() + [.retryLater(trackID: track.id, after: backoffUntil.timeIntervalSince(now()))]
        }
        phase = .resolving(trackID: track.id, generation: generation)
        return [.resolve(query, generation: generation)]
    }

    private mutating func leave() -> [ClipEffect] {
        generation += 1
        phase = .idle
        return takeOff()
    }

    private mutating func takeOff() -> [ClipEffect] {
        guard shown != .pack else { return [] }
        shown = .pack
        return [.leave]
    }

    private mutating func showScene(for track: Track) -> [ClipEffect] {
        guard hasScenes else { return takeOff() }
        shown = .scene
        return [.scene(trackID: track.id)]
    }

    private func startPosition(of track: Track, lead: TimeInterval = startLead) -> TimeInterval {
        let position = position(of: track)
        return position + offsets.offset(at: position) + (track.isPlaying ? lead : 0)
    }

    /// A position is reported only when something changes, if at all, so a playing track's
    /// position is extrapolated from the last event.
    private func position(of track: Track) -> TimeInterval {
        track.isPlaying ? track.position + now().timeIntervalSince(trackSeen) : track.position
    }
}
