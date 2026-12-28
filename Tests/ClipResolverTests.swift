import Foundation

private final class FakeSource: ClipSource {
    var candidates: [Candidate] = []
    var streamResult: Result<ClipStream, ClipError> = .failure(.unplayable)
    var searchError: ClipError?
    /// Overrides `streamResult` for single videos.
    var streams: [String: Result<ClipStream, ClipError>] = [:]
    var changes: [String: Double] = [:]
    var small: Set<String> = []
    private(set) var searches: [String] = []
    private(set) var streamRequests: [String] = []

    func search(_ query: String) throws -> [Candidate] {
        searches.append(query)
        if let searchError { throw searchError }
        return candidates
    }

    func stream(videoID: String) throws -> ClipStream {
        streamRequests.append(videoID)
        return try (streams[videoID] ?? streamResult).get()
    }

    func motion(of videoIDs: [String]) -> [String: Double] { changes.filter { videoIDs.contains($0.key) } }
    func withoutLargePreview(among videoIDs: [String]) -> Set<String> { small.intersection(videoIDs) }
}

func resolverTests() {
    let track = TrackQuery(id: "spotify:track:1", artist: "Rick Astley",
                           name: "Never Gonna Give You Up", seconds: 213)
    let official = Candidate(id: "dQw4w9WgXcQ",
                             title: "Rick Astley - Never Gonna Give You Up (Official Video)",
                             channel: "Rick Astley", duration: 214, isVerified: true)
    let url = URL(string: "https://manifest.googlevideo.com/expire/1800003600/index.m3u8")!
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    func makeStore() throws -> (ClipStore, URL) {
        let file = try temporaryDirectory().appendingPathComponent("clips.json")
        return (ClipStore(file: file), file)
    }

    test("an unknown track is searched, streamed and remembered") {
        let (store, _) = try makeStore()
        let source = FakeSource()
        source.candidates = [official]
        source.streamResult = .success(ClipStream(url: url, expires: start + 3600))
        let resolver = ClipResolver(store: store, source: source, now: { start })

        expectEqual(try resolver.resolve(track), .stream(videoID: "dQw4w9WgXcQ", url: url))
        expectEqual(source.searches, ["Rick Astley Never Gonna Give You Up official video"])
        expectEqual(store.lookup(track.id), .video("dQw4w9WgXcQ"))
    }

    test("a repeat within the URL's lifetime touches nothing") {
        let (store, _) = try makeStore()
        let source = FakeSource()
        source.candidates = [official]
        source.streamResult = .success(ClipStream(url: url, expires: start + 3600))
        let resolver = ClipResolver(store: store, source: source, now: { start })

        _ = try resolver.resolve(track)
        _ = try resolver.resolve(track)
        expectEqual(source.searches.count, 1)
        expectEqual(source.streamRequests, ["dQw4w9WgXcQ"])
    }

    test("a URL inside the expiry margin is resolved again") {
        let (store, _) = try makeStore()
        let source = FakeSource()
        source.candidates = [official]
        source.streamResult = .success(ClipStream(url: url, expires: start + 3600))
        var clock = start
        let resolver = ClipResolver(store: store, source: source, now: { clock })

        _ = try resolver.resolve(track)
        clock = start + 3600 - 599
        _ = try resolver.resolve(track)
        expectEqual(source.searches.count, 1)
        expectEqual(source.streamRequests.count, 2)
    }

    test("a mapped track skips the search after a relaunch") {
        let (store, file) = try makeStore()
        store.record(.video("dQw4w9WgXcQ"), for: track.id)
        let source = FakeSource()
        source.streamResult = .success(ClipStream(url: url, expires: start + 3600))
        let resolver = ClipResolver(store: ClipStore(file: file), source: source, now: { start })

        expectEqual(try resolver.resolve(track), .stream(videoID: "dQw4w9WgXcQ", url: url))
        expectEqual(source.searches, [])
    }

    test("an unplayable pinned video is left alone") {
        let (store, file) = try makeStore()
        store.record(.video("dQw4w9WgXcQ"), for: track.id)
        let source = FakeSource()
        source.streamResult = .failure(.unplayable)
        let resolver = ClipResolver(store: ClipStore(file: file), source: source, now: { start })

        expectEqual(try resolver.resolve(track), ClipResolution.none)
        expectEqual(store.lookup(track.id), .video("dQw4w9WgXcQ"))
        expectEqual(source.searches, [])
    }

    test("a mapped track does not rewrite the mapping") {
        let file = try temporaryDirectory().appendingPathComponent("clips.json")
        ClipStore(file: file, now: { start }).record(.video("dQw4w9WgXcQ"), for: track.id)
        let before = try Data(contentsOf: file)
        let source = FakeSource()
        source.streamResult = .success(ClipStream(url: url, expires: start + 3600))
        let later = ClipStore(file: file, now: { start + 3600 })
        let resolver = ClipResolver(store: later, source: source, now: { start })

        expectEqual(try resolver.resolve(track), .stream(videoID: "dQw4w9WgXcQ", url: url))
        expectEqual(try Data(contentsOf: file), before)
    }

    test("no acceptable candidate is remembered as a miss") {
        let (store, _) = try makeStore()
        let source = FakeSource()
        source.candidates = [Candidate(id: "x", title: "Rick Astley - Never Gonna Give You Up (Lyrics)",
                                       channel: "7clouds", duration: 213, isVerified: true)]
        let resolver = ClipResolver(store: store, source: source, now: { start })

        expectEqual(try resolver.resolve(track), ClipResolution.none)
        expectEqual(try resolver.resolve(track), ClipResolution.none)
        expectEqual(source.searches.count, 1)
        expectEqual(source.streamRequests, [])
    }

    test("an empty search result is a tool failure") {
        let (store, _) = try makeStore()
        let source = FakeSource()
        let resolver = ClipResolver(store: store, source: source, now: { start })

        do {
            _ = try resolver.resolve(track)
            expect(false, "expected a throw")
        } catch ClipError.toolFailed {
        }
        expectEqual(store.lookup(track.id), nil)
        expectEqual(source.streamRequests, [])
    }

    test("a video with no stream in range is skipped for hours, not remembered") {
        let (store, _) = try makeStore()
        let source = FakeSource()
        source.candidates = [official]
        source.streamResult = .failure(.noFormat)
        var clock = start
        let resolver = ClipResolver(store: store, source: source, now: { clock })

        expectEqual(try resolver.resolve(track), ClipResolution.none)
        expectEqual(try resolver.resolve(track), ClipResolution.none)
        expectEqual(source.streamRequests.count, 1)
        expectEqual(store.lookup(track.id), .video("dQw4w9WgXcQ"))
        clock = start + ClipResolver.formatMissLifetime + 1
        _ = try? resolver.resolve(track)
        expectEqual(source.streamRequests.count, 2)
    }

    test("a removed or private video is remembered as a miss") {
        let (store, _) = try makeStore()
        let source = FakeSource()
        source.candidates = [official]
        source.streamResult = .failure(.unplayable)
        let resolver = ClipResolver(store: store, source: source, now: { start })

        expectEqual(try resolver.resolve(track), ClipResolution.none)
        expectEqual(store.lookup(track.id), ClipStore.Entry.none)
    }

    test("tool failures propagate and are not remembered") {
        let (store, _) = try makeStore()
        let source = FakeSource()
        source.searchError = .toolFailed("network down")
        let resolver = ClipResolver(store: store, source: source, now: { start })

        do {
            _ = try resolver.resolve(track)
            expect(false, "expected a throw")
        } catch ClipError.toolFailed {
        }
        expectEqual(store.lookup(track.id), nil)
    }

    test("after a network change every stream is fetched afresh") {
        let (store, _) = try makeStore()
        let source = FakeSource()
        source.candidates = [official]
        source.streamResult = .success(ClipStream(url: url, expires: start + 3600))
        let resolver = ClipResolver(store: store, source: source, now: { start })

        _ = try resolver.resolve(track)
        resolver.forgetAllStreams()
        _ = try resolver.resolve(track)
        expectEqual(source.streamRequests, ["dQw4w9WgXcQ", "dQw4w9WgXcQ"])
    }

    test("a forgotten stream is fetched afresh") {
        let (store, _) = try makeStore()
        let source = FakeSource()
        source.candidates = [official]
        source.streamResult = .success(ClipStream(url: url, expires: start + 3600))
        let resolver = ClipResolver(store: store, source: source, now: { start })

        _ = try resolver.resolve(track)
        resolver.forgetStream(of: "dQw4w9WgXcQ")
        _ = try resolver.resolve(track)
        expectEqual(source.streamRequests, ["dQw4w9WgXcQ", "dQw4w9WgXcQ"])
    }

    let lyrics = Candidate(id: "lyrics", title: "Rick Astley - Never Gonna Give You Up (Lyrics)",
                           channel: "7clouds", duration: 213, isVerified: true)
    let live = Candidate(id: "live", title: "Rick Astley - Never Gonna Give You Up (Live)",
                         channel: "fan", duration: 215, isVerified: false)
    let playable = Result<ClipStream, ClipError>.success(ClipStream(url: url, expires: start + 3600))

    func makeSimilar(_ store: ClipStore, _ source: FakeSource, motion: [String: Double] = [:]) -> ClipResolver {
        source.changes = motion
        let resolver = ClipResolver(store: store, source: source, now: { start })
        resolver.findsSimilar = true
        return resolver
    }

    test("a stand-in is played and remembered as one, and a real clip still wins") {
        let (store, _) = try makeStore()
        let source = FakeSource()
        source.streamResult = playable
        source.candidates = [lyrics]
        expectEqual(try makeSimilar(store, source).resolve(track), .stream(videoID: "lyrics", url: url))
        expectEqual(store.lookup(track.id), nil)
        expectEqual(store.lookup(track.id, similar: true), .video("lyrics"))

        let (other, _) = try makeStore()
        source.candidates = [lyrics, official]
        expectEqual(try makeSimilar(other, source).resolve(track), .stream(videoID: "dQw4w9WgXcQ", url: url))
        expectEqual(other.lookup(track.id), .video("dQw4w9WgXcQ"))
    }

    test("a cover picture is never a stand-in, and a calm one yields to a moving one") {
        let (store, _) = try makeStore()
        let source = FakeSource()
        source.streamResult = playable
        source.candidates = [lyrics, live]
        expectEqual(try makeSimilar(store, source, motion: ["lyrics": 0.4, "live": 1]).resolve(track), ClipResolution.none)
        expectEqual(source.streamRequests, [])
        expectEqual(store.lookup(track.id, similar: true), ClipStore.Entry.none)

        let (other, _) = try makeStore()
        expectEqual(try makeSimilar(other, source, motion: ["lyrics": 5, "live": 40]).resolve(track), .stream(videoID: "live", url: url))
    }

    test("an official upload that is only a cover gives way to a stand-in") {
        let (store, _) = try makeStore()
        let source = FakeSource()
        source.streamResult = playable
        source.candidates = [official, live]
        expectEqual(try makeSimilar(store, source, motion: ["dQw4w9WgXcQ": 0, "live": 40]).resolve(track), .stream(videoID: "live", url: url))
    }

    test("a miss recorded before stand-ins were wanted is searched again, once") {
        let (store, _) = try makeStore()
        store.record(.none, for: track.id)
        let source = FakeSource()
        source.candidates = [official]
        source.streamResult = .failure(.unplayable)
        let resolver = makeSimilar(store, source)
        expectEqual(try resolver.resolve(track), ClipResolution.none)
        expectEqual(try resolver.resolve(track), ClipResolution.none)
        expectEqual(source.searches.count, 1)
    }

    test("a known video without a usable format gives way to a stand-in") {
        let (store, _) = try makeStore()
        store.record(.video("dQw4w9WgXcQ"), for: track.id)
        let source = FakeSource()
        source.candidates = [official, live]
        source.streams = ["dQw4w9WgXcQ": .failure(.noFormat), "live": playable]
        expectEqual(try makeSimilar(store, source).resolve(track), .stream(videoID: "live", url: url))
        expectEqual(source.streamRequests, ["dQw4w9WgXcQ", "live"])
    }

    test("when no video has a usable format, the search is not repeated and the clip is kept") {
        let (store, _) = try makeStore()
        let source = FakeSource()
        source.candidates = [official, live]
        source.streamResult = .failure(.noFormat)
        let resolver = makeSimilar(store, source)
        expectEqual(try resolver.resolve(track), ClipResolution.none)
        expectEqual(try resolver.resolve(track), ClipResolution.none)
        expectEqual(source.searches.count, 1)
        expectEqual(store.lookup(track.id), .video("dQw4w9WgXcQ"))
    }

    test("after a refusal YouTube is left alone for a while, what is known still resolves") {
        let (store, _) = try makeStore()
        let source = FakeSource()
        source.candidates = [official]
        source.streamResult = .success(ClipStream(url: url, expires: start + 7200))
        var clock = start
        let resolver = ClipResolver(store: store, source: source, now: { clock })
        _ = try resolver.resolve(track)
        let missed = TrackQuery(id: "spotify:track:2", artist: "a", name: "b", seconds: 100)
        store.record(.none, for: missed.id)
        let unknown = TrackQuery(id: "spotify:track:3", artist: "Rick Astley", name: "Never Gonna Give You Up", seconds: 213)

        func isRefused() throws -> Bool {
            do { _ = try resolver.resolve(unknown) } catch ClipError.refused { return true }
            return false
        }
        source.streamResult = .failure(.refused)
        source.streams = [:]
        resolver.forgetStream(of: "none")
        source.searchError = .refused
        expect(try isRefused())
        expectEqual(resolver.refusedUntil, start + ClipResolver.refusalPause)
        expectEqual(store.lookup(unknown.id), nil)

        let asked = source.searches.count + source.streamRequests.count
        clock = start + ClipResolver.refusalPause - 1
        expect(try isRefused())
        expectEqual(source.searches.count + source.streamRequests.count, asked)
        expectEqual(try resolver.resolve(track), .stream(videoID: "dQw4w9WgXcQ", url: url))
        expectEqual(try resolver.resolve(missed), ClipResolution.none)

        source.searchError = nil
        source.streamResult = .success(ClipStream(url: url, expires: start + 7200))
        clock = start + ClipResolver.refusalPause
        expectEqual(try resolver.resolve(unknown), .stream(videoID: "dQw4w9WgXcQ", url: url))
    }

    test("a refused stream is not a miss, and another network is asked at once") {
        let (store, _) = try makeStore()
        let source = FakeSource()
        source.candidates = [official]
        source.streamResult = .failure(.refused)
        let resolver = ClipResolver(store: store, source: source, now: { start })
        do {
            _ = try resolver.resolve(track)
            expect(false, "expected a refusal")
        } catch ClipError.refused {}
        expectEqual(store.lookup(track.id), nil)
        source.streamResult = .success(ClipStream(url: url, expires: start + 3600))
        resolver.forgetAllStreams()
        expectEqual(try resolver.resolve(track), .stream(videoID: "dQw4w9WgXcQ", url: url))
    }

    func upload(_ id: String, title: String = "Rick Astley - Never Gonna Give You Up", channel: String = "Rick Astley") -> Candidate {
        Candidate(id: id, title: title, channel: channel, duration: 213, isVerified: channel == "Rick Astley")
    }
    func sized(lines: Int) -> Result<ClipStream, ClipError> {
        .success(ClipStream(url: url, expires: start + 3600, lines: lines))
    }

    test("a blurry upload gives way to a sharp one of the same clip") {
        let (store, _) = try makeStore()
        let source = FakeSource()
        source.candidates = [official, upload("small"), upload("other"), upload("hd")]
        source.small = ["dQw4w9WgXcQ", "small", "other"]
        source.streams = ["dQw4w9WgXcQ": sized(lines: 480), "hd": sized(lines: 1080)]
        let resolver = ClipResolver(store: store, source: source, now: { start })
        expectEqual(try resolver.resolve(track), .stream(videoID: "hd", url: url))
        expectEqual(source.streamRequests, ["dQw4w9WgXcQ", "hd"])
        expectEqual(store.lookup(track.id), .video("hd"))
    }

    test("a cover never replaces a clip, with stand-ins off too") {
        let (store, _) = try makeStore()
        let source = FakeSource()
        source.candidates = [official, upload("cover"), upload("clip")]
        source.changes = ["cover": 0, "clip": 40]
        source.streams = ["dQw4w9WgXcQ": .failure(.noFormat), "cover": sized(lines: 1080), "clip": sized(lines: 1080)]
        expectEqual(try ClipResolver(store: store, source: source, now: { start }).resolve(track), .stream(videoID: "clip", url: url))
    }

    test("a clip in full HD is taken even without a large preview") {
        let (store, _) = try makeStore()
        let source = FakeSource()
        source.candidates = [official, upload("hd")]
        source.small = ["dQw4w9WgXcQ"]
        source.streamResult = sized(lines: 1080)
        expectEqual(try makeSimilar(store, source).resolve(track), .stream(videoID: "dQw4w9WgXcQ", url: url))
        expectEqual(source.streamRequests, ["dQw4w9WgXcQ"])
    }

    test("short of 1080p the sharpest upload is taken, and a sharp clip is not second-guessed") {
        let (store, _) = try makeStore()
        let source = FakeSource()
        source.candidates = [official, upload("a"), upload("b")]
        source.streams = ["dQw4w9WgXcQ": sized(lines: 720), "a": sized(lines: 480), "b": sized(lines: 900)]
        expectEqual(try ClipResolver(store: store, source: source, now: { start }).resolve(track), .stream(videoID: "b", url: url))

        let (other, _) = try makeStore()
        source.streams["dQw4w9WgXcQ"] = sized(lines: 1080)
        expectEqual(try ClipResolver(store: other, source: source, now: { start }).resolve(track), .stream(videoID: "dQw4w9WgXcQ", url: url))
        expectEqual(source.streamRequests, ["dQw4w9WgXcQ", "a", "b", "dQw4w9WgXcQ"])
    }

    test("a blurry clip still beats sharp lyrics, and stands when nothing else plays") {
        let (store, _) = try makeStore()
        let source = FakeSource()
        source.candidates = [official, lyrics]
        source.small = ["dQw4w9WgXcQ"]
        source.streams = ["dQw4w9WgXcQ": sized(lines: 480), "lyrics": sized(lines: 1080)]
        expectEqual(try makeSimilar(store, source).resolve(track), .stream(videoID: "dQw4w9WgXcQ", url: url))
        expectEqual(store.lookup(track.id), .video("dQw4w9WgXcQ"))
    }

    test("a refusal midway keeps the clip already found") {
        let (store, _) = try makeStore()
        let source = FakeSource()
        source.candidates = [official, upload("a")]
        source.streams = ["dQw4w9WgXcQ": sized(lines: 720), "a": .failure(.toolFailed("not a bot?"))]
        expectEqual(try ClipResolver(store: store, source: source, now: { start }).resolve(track), .stream(videoID: "dQw4w9WgXcQ", url: url))
    }
}
