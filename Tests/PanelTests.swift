import Foundation

func panelTests() {
    let now = Date(timeIntervalSince1970: 1_900_000_000)

    func status(_ change: (inout PanelStatus.Facts) -> Void) -> PanelStatus {
        var facts = PanelStatus.Facts()
        change(&facts)
        return PanelStatus(facts, now: now)
    }

    test("the next change is counted in whole minutes and never reaches zero") {
        for (seconds, minutes) in [(900.0, 15), (601, 11), (30, 1), (-20, 1)] {
            let text = status { $0.minutes = 15; $0.nextChange = now.addingTimeInterval(seconds) }.text
            expect(text.contains(" \(minutes) "), "\(seconds) s: \(text)")
        }
    }

    test("a clip names the artist and the player it follows") {
        let clip = status { $0.shown = .clip; $0.artist = "Rick Astley"; $0.player = "Spotify" }
        expect(clip.text.hasPrefix("Rick Astley · ") && clip.text.hasSuffix(" · Spotify"), clip.text)
        expectEqual(clip.action, nil)
        let bare = status { $0.shown = .scene }
        expect(!bare.text.contains("·"), bare.text)
    }

    test("pause comes first, whatever is on screen") {
        for shown in [PanelStatus.Shown.pack, .clip, .scene] {
            expectEqual(status { $0.shown = shown; $0.isPaused = true; $0.isResolving = true }.action, .resume)
        }
    }

    test("what was put away can be brought back, a search cut short cannot") {
        expectEqual(status { $0.dismissed = .clip }.action, .bringBack)
        expectEqual(status { $0.dismissed = .scene }.action, .bringBack)
        expectEqual(status { $0.dismissed = .pack }.action, nil)
    }

    test("a display's own pack can be reset, and trouble with clips retried") {
        expectEqual(status { $0.display = .own }.action, .followOthers)
        expectEqual(status { $0.display = .following }.action, nil)
        expectEqual(status { $0.tools = .failed; $0.searchFailed = true }.action, .installTools)
        expectEqual(status { $0.searchFailed = true }.action, .retrySearch)
        expect(status { $0.tools = .installing(percent: 40) }.text.contains("40"))
    }

    test("the accent is readable on the panel for every hue") {
        func luminance(_ color: SIMD3<Float>) -> Float {
            let linear = (0..<3).map { color[$0] <= 0.04045 ? color[$0] / 12.92 : pow((color[$0] + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
        }
        for step in 0..<36 {
            let sector = Float(step) / 6
            func channel(_ offset: Float) -> Float {
                let k = (offset + sector).truncatingRemainder(dividingBy: 6)
                return 1 - max(0, min(k, 4 - k, 1))
            }
            let tint = PanelTint(ScenePalette(pixels: [SIMD3(channel(5), channel(3), channel(1))]))
            let contrast = (luminance(tint.accent) + 0.05) / (luminance(tint.ground) + 0.05)
            expect(contrast > 6, "hue \(step * 10): \(contrast)")
        }
    }

    test("the panel takes the picture's hue, a black and white one gets the neutral tint") {
        let red = PanelTint(ScenePalette(pixels: Array(repeating: SIMD3(0.8, 0.1, 0.1), count: 50)))
        expect(red.accent.x > red.accent.z && red.ground.x > red.ground.z)
        let grey = ScenePalette(pixels: (0..<100).map { SIMD3(repeating: Float($0) / 100) })
        expectEqual(PanelTint(grey), .neutral)
    }

    test("a file name reads as a title") {
        expectEqual(PackName.readable("black-hole"), "Black hole")
        expectEqual(PackName.readable("broken-window-the-last-of-us.1920x1080"), "Broken window the last of us")
        expectEqual(PackName.readable("Меч_гатса"), "Меч гатса")
        expectEqual(PackName.readable("lucy2"), "Lucy2")
        expectEqual(PackName.readable("1920x1080"), "1920x1080")
    }

    test("an added video never takes the name of one already there") {
        expectEqual(PackName.free("rain", taken: ["sky"]), "rain")
        expectEqual(PackName.free("Rain", taken: ["rain"]), "Rain-2")
        expectEqual(PackName.free("rain", taken: ["rain", "rain-2"]), "rain-3")
    }

    let url = URL(string: "https://example.com/a.m3u8")!
    func song(_ id: String, playing: Bool = true) -> Track {
        Track(id: "spotify:track:\(id)", name: id, artist: "artist", duration: 200, position: 0, isPlaying: playing)
    }
    func generation(_ effects: [ClipEffect]) -> Int {
        if case .resolve(_, let generation)? = effects.first { return generation }
        return -1
    }
    func showing(_ outcome: ResolveOutcome) -> ClipMode {
        var mode = ClipMode(isEnabled: true, hasScenes: true, now: { now })
        _ = mode.resolved(outcome, generation: generation(mode.trackChanged(song("a"))))
        return mode
    }

    test("a clip or a scene put away for a pack comes back on request") {
        for (outcome, shown) in [(ResolveOutcome.found(videoID: "v", url: url), PanelStatus.Shown.clip), (.notFound, .scene)] {
            var mode = showing(outcome)
            expectEqual(mode.dismissed, nil)
            mode.packChosen()
            expectEqual(mode.dismissed, shown)
            expectEqual(mode.trackChanged(song("a")), [])
            let again = generation(mode.bringBack())
            expect(again > 0)
            expectEqual(mode.dismissed, nil)
            expect(!mode.resolved(outcome, generation: again).isEmpty)
            expectEqual(mode.shown, shown)
        }
    }

    test("a second pack picked over the first still remembers what was put away") {
        var mode = showing(.found(videoID: "v", url: url))
        mode.packChosen()
        mode.packChosen()
        expectEqual(mode.dismissed, .clip)
    }

    test("nothing is brought back while the song is paused or after it") {
        var mode = showing(.found(videoID: "v", url: url))
        mode.packChosen()
        _ = mode.trackChanged(song("a", playing: false))
        expectEqual(mode.dismissed, nil)
        expectEqual(mode.bringBack(), [])
        _ = mode.trackChanged(song("a"))
        expectEqual(mode.dismissed, .clip)
        _ = mode.trackChanged(song("b"))
        expectEqual(mode.dismissed, nil)
    }

    test("a failed search shows as one until it is tried again") {
        var mode = showing(.failed)
        expect(mode.hasFailed)
        _ = mode.retryFailed()
        expect(!mode.hasFailed && mode.isResolving)
        expect(!showing(.notFound).hasFailed)
    }

    test("forgetting a miss searches again, a known video stays") {
        let store = ClipStore(file: try temporaryDirectory().appendingPathComponent("clips.json"))
        store.record(.none, for: "a")
        store.record(.video("v"), for: "b")
        store.forgetMiss("a")
        store.forgetMiss("b")
        store.forgetMiss("c")
        expectEqual(store.lookup("a"), nil)
        expectEqual(store.lookup("b"), .video("v"))
    }

    func imported(_ file: URL, into root: URL) throws -> String {
        let library = VideoImport(library: root.appendingPathComponent("Wallpapers"), staging: root,
                                  playableExtensions: ["mp4"])
        var result: Result<String, Error>!
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            do { result = .success(try await library.add(file)) } catch { result = .failure(error) }
            done.signal()
        }
        done.wait()
        return try result.get()
    }

    func library() throws -> URL {
        let root = try temporaryDirectory()
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Wallpapers"), withIntermediateDirectories: true)
        return root
    }

    func files(in directory: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
    }

    test("an added video is copied whole and nothing is left beside the library") {
        let root = try library()
        expectEqual(try imported(fixturesDirectory.appendingPathComponent("tiny.mp4"), into: root), "tiny")
        expectEqual(try imported(fixturesDirectory.appendingPathComponent("tiny.mp4"), into: root), "tiny-2")
        expectEqual(try files(in: root.appendingPathComponent("Wallpapers")), ["tiny-2.mp4", "tiny.mp4"])
        expectEqual(try files(in: root), ["Wallpapers"])
    }

    test("a video already in the library is not copied again") {
        let root = try library()
        _ = try imported(fixturesDirectory.appendingPathComponent("tiny.mp4"), into: root)
        expectEqual(try imported(root.appendingPathComponent("Wallpapers/tiny.mp4"), into: root), "tiny")
        expectEqual(try files(in: root.appendingPathComponent("Wallpapers")), ["tiny.mp4"])
    }

    test("a file that only looks like a video is refused and leaves nothing behind") {
        let root = try library()
        let fake = root.appendingPathComponent("fake.mp4")
        try "text".write(to: fake, atomically: true, encoding: .utf8)
        for file in [fake, fixturesDirectory.appendingPathComponent("505.json")] {
            do {
                _ = try imported(file, into: root)
                expect(false, "\(file.lastPathComponent) was accepted")
            } catch {}
        }
        expectEqual(try files(in: root.appendingPathComponent("Wallpapers")), [])
        expectEqual(try files(in: root), ["Wallpapers", "fake.mp4"])
    }
}
