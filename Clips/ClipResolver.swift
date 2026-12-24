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
    static let attempts = 3
    static let calmPenalty = 2
    static let blurPenalty = 2

    /// Whether a track without a music video gets the closest thing to one.
    var findsSimilar = false

    private let store: ClipStore
    private let source: ClipSource
    private let now: () -> Date
    /// Kept in memory only: a googlevideo URL is signed for the client's IP, so one saved
    /// before a network change would fail to play after it.
    private var streams: [String: ClipStream] = [:]
    private var formatMisses: [String: Date] = [:]
    private(set) var refusedUntil: Date?

    init(store: ClipStore, source: ClipSource, now: @escaping () -> Date = Date.init) {
        self.store = store
        self.source = source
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
        let picked = known == nil
            ? ClipMatching.pick(for: track, from: Array(candidates.prefix(ClipMatching.pickDepth)))?.id : nil
        if let choice = try choose(for: track, from: candidates, picked: picked, except: failed) {
            store.record(.video(choice.videoID), for: track.id, similar: choice.isStandIn)
            return found(choice.videoID, choice.stream, for: track)
        }
        if let picked, isMissingFormat(picked) {
            store.record(.video(picked), for: track.id)
        } else if known == nil {
            store.record(.none, for: track.id, similar: findsSimilar)
        }
        return .none
    }

    private func found(_ videoID: String, _ stream: ClipStream, for track: TrackQuery) -> ClipResolution {
        .stream(videoID: videoID, url: stream.url, offsets: store.offsets(for: track.id) ?? OffsetMap())
    }

    private struct Choice {
        let videoID: String
        let stream: ClipStream
        var isStandIn = false
    }

    /// The picked video as it is when it is sharp; otherwise the sharpest upload of the clip, and
    /// failing any clip, the best stand-in. Previews are asked about first, since every stream
    /// looked up is a yt-dlp run.
    private func choose(for track: TrackQuery, from candidates: [Candidate],
                        picked: String?, except failed: String?) throws -> Choice? {
        var clips: [String] = []
        var isBlurry = false
        if let picked, !findsSimilar || !isStill(picked) {
            clips = [picked]
            isBlurry = source.blurry(among: clips).contains(picked)
            if !isBlurry {
                let choice = try sharpest(of: clips)
                if let choice, choice.stream.lines >= ClipStream.fullHD { return choice }
                if choice == nil { clips = [] }
            }
        }

        let similar = findsSimilar ? standIns(for: track, from: candidates, except: failed) : []
        if let picked {
            let qualified = ClipMatching.qualified(for: track, from: candidates).map(\.id)
            var others = qualified
            // A stranger's upload is worth more than a blur, not more than a clear 720p.
            if isBlurry || clips.isEmpty { others += similar.filter(\.isClip).map(\.id).filter { !qualified.contains($0) } }
            others.removeAll { $0 == picked }
            let blurry = source.blurry(among: others)
            let motion = findsSimilar ? source.motion(of: others) : [:]
            others.removeAll { blurry.contains($0) || motion[$0] ?? .infinity < VideoFrames.stillBelow }
            clips = isBlurry ? others.prefix(Self.attempts - 1) + clips : clips + others
            if var choice = try sharpest(of: clips) {
                choice.isStandIn = choice.videoID != picked && !qualified.contains(choice.videoID)
                return choice
            }
        }
        var choice = try sharpest(of: similar.map(\.id))
        choice?.isStandIn = true
        return choice
    }

    /// The first in full HD, or else the best there is.
    private func sharpest(of videoIDs: [String]) throws -> Choice? {
        var best: Choice?
        for videoID in videoIDs.prefix(Self.attempts) {
            do {
                guard case .playable(let stream) = try attempt(videoID) else { continue }
                if stream.lines > best?.stream.lines ?? 0 { best = Choice(videoID: videoID, stream: stream) }
                if stream.lines >= ClipStream.fullHD { break }
            } catch {
                guard best != nil else { throw error }
                break
            }
        }
        return best
    }

    /// A still picture is no better than the wallpaper it would cover, so covers are dropped;
    /// a lyric sheet over a photograph and a blur give way to anything about as good.
    private func standIns(for track: TrackQuery, from candidates: [Candidate], except failed: String?) -> [Ranked] {
        let similar = ClipMatching.similar(for: track, from: candidates).filter { $0.id != failed }
        let motion = source.motion(of: similar.map(\.id))
        let blurry = source.blurry(among: similar.map(\.id))
        return similar.compactMap { candidate -> Ranked? in
            var candidate = candidate
            let change = motion[candidate.id] ?? .infinity
            guard change >= VideoFrames.stillBelow else { return nil }
            if change < VideoFrames.calmBelow {
                candidate.points -= Self.calmPenalty
                candidate.isClip = false
            }
            if blurry.contains(candidate.id) { candidate.points -= Self.blurPenalty }
            return candidate
        }.bestFirst()
    }

    /// The artist's own upload can pass for a clip and be the cover all the same.
    private func isStill(_ videoID: String) -> Bool {
        source.motion(of: [videoID])[videoID].map { $0 < VideoFrames.stillBelow } ?? false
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
