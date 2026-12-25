import Foundation

enum ClipResolution: Equatable {
    case stream(videoID: String, url: URL, offsets: OffsetMap = OffsetMap())
    case none
}

/// Blocking by design: a resolve is two yt-dlp runs of a few seconds each, so the caller
/// owns the queue it runs on — a single serial queue, since the cached streams are
/// unsynchronised — and decides what to do with a result that arrives too late.
final class ClipResolver {
    /// A stream that dies mid-clip is worse than a fresh resolve, so a URL close to its
    /// deadline is not handed out.
    static let expiryMargin: TimeInterval = 600

    /// A missing format is as likely a yt-dlp or YouTube change that hits every video at once
    /// as a property of this one, so it is held in memory for hours rather than written down
    /// as a miss for a month.
    static let formatMissLifetime: TimeInterval = 6 * 3600

    /// Asking on while YouTube refuses only prolongs it.
    static let refusalPause: TimeInterval = 5 * 60

    /// Each attempt is a yt-dlp run of a few seconds, and the song is playing meanwhile.
    static let standInAttempts = 3
    static let calmPenalty = 2

    /// Whether a track without a music video gets the closest thing to one.
    var findsSimilar = false

    private let store: ClipStore
    private let source: ClipSource
    private let motion: ([String]) -> [String: Double]
    private let now: () -> Date
    /// Kept in memory only: a googlevideo URL is signed for the client's IP, so one saved
    /// before a network change would fail to play after it.
    private var streams: [String: ClipStream] = [:]
    private var formatMisses: [String: Date] = [:]
    private(set) var refusedUntil: Date?

    init(store: ClipStore, source: ClipSource, motion: @escaping ([String]) -> [String: Double] = VideoFrames.motion,
         now: @escaping () -> Date = Date.init) {
        self.store = store
        self.source = source
        self.motion = motion
        self.now = now
    }

    /// A URL that failed to play would fail again, so the next resolve fetches a new one.
    func forgetStream(of videoID: String) {
        streams[videoID] = nil
    }

    /// For a new network, where YouTube sees another address.
    func forgetAllStreams() {
        streams = [:]
        refusedUntil = nil
    }

    /// For a search the user asks for: nothing concluded about the track before counts.
    func forget(_ trackID: String) {
        store.forget(trackID)
        formatMisses = [:]
    }

    func resolve(_ track: TrackQuery) throws -> ClipResolution {
        let known = store.lookup(track.id, similar: findsSimilar)
        var failed: String?
        switch known {
        case .some(.none):
            return .none
        case .some(.video(let videoID)):
            guard !isMissingFormat(videoID) else { return .none }
            if case .playable(let stream) = try attempt(videoID) { return found(videoID, stream, for: track) }
            guard findsSimilar else { return .none }
            failed = videoID
        case nil:
            break
        }

        let candidates = try ask { try source.search(ClipMatching.searchQuery(for: track)) }
        guard !candidates.isEmpty else { throw ClipError.toolFailed("empty search result") }
        // What to remember if no stand-in is found: a video short of formats may get them back.
        var fallback = known ?? ClipStore.Entry.none
        if known == nil,
           let picked = ClipMatching.pick(for: track, from: Array(candidates.prefix(ClipMatching.pickDepth))),
           !findsSimilar || !isStill(picked.id) {
            switch try attempt(picked.id) {
            case .playable(let stream):
                store.record(.video(picked.id), for: track.id)
                return found(picked.id, stream, for: track)
            case .noFormat: fallback = .video(picked.id)
            case .unplayable: break
            }
            failed = picked.id
        }
        if findsSimilar, let (videoID, stream) = try standIn(for: track, from: candidates, except: failed) {
            store.record(.video(videoID), for: track.id, similar: true)
            return found(videoID, stream, for: track)
        }
        if known == nil { store.record(fallback, for: track.id, similar: findsSimilar && fallback == .none) }
        return .none
    }

    private func found(_ videoID: String, _ stream: ClipStream, for track: TrackQuery) -> ClipResolution {
        .stream(videoID: videoID, url: stream.url, offsets: store.offsets(for: track.id) ?? OffsetMap())
    }

    /// A still picture is no better than the wallpaper it would cover, so covers are dropped,
    /// and a lyric sheet over a photograph gives way to anything about as good that moves.
    private func standIn(for track: TrackQuery, from candidates: [Candidate],
                         except failed: String?) throws -> (String, ClipStream)? {
        let similar = ClipMatching.similar(for: track, from: candidates).filter { $0.id != failed }
        let motion = self.motion(similar.map(\.id))
        let ranked = similar.compactMap { id, points -> (id: String, points: Int)? in
            let change = motion[id] ?? .infinity
            guard change >= VideoFrames.stillBelow else { return nil }
            return (id, change < VideoFrames.calmBelow ? points - Self.calmPenalty : points)
        }.rankedByPoints()
        for (videoID, _) in ranked.prefix(Self.standInAttempts) {
            if case .playable(let stream) = try attempt(videoID) { return (videoID, stream) }
        }
        return nil
    }

    /// The artist's own upload can pass for a clip and be the cover all the same.
    private func isStill(_ videoID: String) -> Bool {
        motion([videoID])[videoID].map { $0 < VideoFrames.stillBelow } ?? false
    }

    private enum Attempt {
        case playable(ClipStream)
        case unplayable
        case noFormat
    }

    private func attempt(_ videoID: String) throws -> Attempt {
        do {
            return .playable(try liveStream(for: videoID))
        } catch ClipError.unplayable {
            return .unplayable
        } catch ClipError.noFormat {
            if !isMissingFormat(videoID) { formatMisses[videoID] = now() }
            return .noFormat
        }
    }

    private func isMissingFormat(_ videoID: String) -> Bool {
        formatMisses[videoID].map { now().timeIntervalSince($0) < Self.formatMissLifetime } ?? false
    }

    private func liveStream(for videoID: String) throws -> ClipStream {
        if isMissingFormat(videoID) { throw ClipError.noFormat }
        if let cached = streams[videoID],
           cached.expires.timeIntervalSince(now()) > Self.expiryMargin {
            return cached
        }
        let fresh = try ask { try source.stream(videoID: videoID) }
        streams[videoID] = fresh
        return fresh
    }

    private func ask<Answer>(_ request: () throws -> Answer) throws -> Answer {
        if let refusedUntil, now() < refusedUntil { throw ClipError.refused }
        do {
            return try request()
        } catch ClipError.refused {
            refusedUntil = now().addingTimeInterval(Self.refusalPause)
            throw ClipError.refused
        }
    }
}
