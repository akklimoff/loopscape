import Foundation

func displayPacksTests() {
    let all: Set<String> = ["rain", "sky"]

    test("a display without a pack of its own follows the rest") {
        expectEqual(DisplayPacks().ownPack(on: "A", among: all), nil)
    }

    test("a pack is kept for the display it was given to only") {
        var packs = DisplayPacks()
        packs.assign("rain", to: "A")
        expectEqual(packs.ownPack(on: "A", among: all), "rain")
        expectEqual(packs.ownPack(on: "B", among: all), nil)
        packs.assign(nil, to: "A")
        expectEqual(packs, DisplayPacks())
    }

    test("a pack whose file is gone waits for it") {
        let packs = DisplayPacks(["A": "gone"])
        expectEqual(packs.ownPack(on: "A", among: all), nil)
        expectEqual(packs.ownPack(on: "A", among: ["gone"]), "gone")
    }

    test("all displays are covered only when each has a pack that exists") {
        expect(DisplayPacks(["A": "rain", "B": "sky"]).coverAll(["A", "B"], among: all))
        expect(!DisplayPacks(["A": "rain", "B": "gone"]).coverAll(["A", "B"], among: all))
        expect(!DisplayPacks(["A": "rain"]).coverAll(["A", "B"], among: all))
        expect(!DisplayPacks().coverAll([], among: all))
    }
}

func sceneTests() {
    let rate = 12_000.0
    let step: Float = 1.0 / 60

    func tone(_ hertz: Double, amplitude: Float) -> [Float] {
        (0..<SceneMeter.window).map { amplitude * Float(sin(2 * .pi * hertz * Double($0) / rate)) }
    }

    func settled(_ samples: [Float]) -> SceneMeter {
        var meter = SceneMeter()
        for _ in 0..<60 { meter.update(samples, sampleRate: rate, elapsed: step) }
        return meter
    }

    test("a tone lifts its own band and no other") {
        for (band, hertz) in [90.0, 300, 1000, 3500].enumerated() {
            let levels = settled(tone(hertz, amplitude: 0.3)).levels
            expect(levels[band] > 0.9, "\(hertz) Hz: \(levels)")
            for other in 0..<4 where other != band { expect(levels[other] < 0.3, "\(hertz) Hz: \(levels)") }
        }
    }

    test("a quiet song moves as much as a loud one, silence not at all") {
        expect(settled(tone(90, amplitude: 0.03)).levels[0] > 0.9)
        expect(settled([Float](repeating: 0, count: SceneMeter.window)).levels == .zero)
        expect(settled([]).levels == .zero)
    }

    test("levels fall slower than they rise") {
        var meter = SceneMeter()
        let loud = tone(90, amplitude: 0.3), quiet = [Float](repeating: 0, count: SceneMeter.window)
        for _ in 0..<6 { meter.update(loud, sampleRate: rate, elapsed: step) }
        let top = meter.levels[0]
        expect(top > 0.9, "rose to \(top)")
        for _ in 0..<6 { meter.update(quiet, sampleRate: rate, elapsed: step) }
        expect(meter.levels[0] > 0.6 && meter.levels[0] < top, "fell to \(meter.levels[0])")
    }

    test("each bass hit pulses once, a held note does not keep pulsing") {
        var meter = SceneMeter()
        let hit = tone(80, amplitude: 0.4), rest = [Float](repeating: 0, count: SceneMeter.window)
        var pulses = 0, before: Float = 0
        for frame in 0..<240 {
            meter.update(frame % 60 < 12 ? hit : rest, sampleRate: rate, elapsed: step)
            if meter.pulse > before { pulses += 1 }
            before = meter.pulse
        }
        expectEqual(pulses, 4)
        expect(settled(hit).pulse < 0.05)
    }

    test("a cover's palette leads with its strongest colour") {
        let red = SIMD3<Float>(0.9, 0.1, 0.1), blue = SIMD3<Float>(0.1, 0.2, 0.9), grey = SIMD3<Float>(0.5, 0.5, 0.5)
        let palette = ScenePalette(pixels: Array(repeating: red, count: 60) + Array(repeating: blue, count: 30)
            + Array(repeating: grey, count: 200))
        expect(palette.first.x > palette.first.z)
        expect(palette.second.z > palette.second.x)
        expect(palette.deep.max() < 0.1)
    }

    test("a black and white cover gets a near-grey palette") {
        let palette = ScenePalette(pixels: (0..<100).map { SIMD3(repeating: Float($0) / 100) })
        for color in [palette.first, palette.second, palette.third] {
            expect(ScenePalette.hsv(color).saturation < 0.2)
        }
        expect(ScenePalette(pixels: []) == palette)
    }

    test("a seeded palette is stable and differs between tracks") {
        expectEqual(ScenePalette(seed: "spotify:track:a"), ScenePalette(seed: "spotify:track:a"))
        expect(ScenePalette(seed: "spotify:track:a") != ScenePalette(seed: "spotify:track:b"))
        expect(ScenePalette(seed: "spotify:track:a").key != ScenePalette(seed: "spotify:track:b").key)
    }
}

func clipSceneTests() {
    var clock = Date(timeIntervalSince1970: 1_900_000_000)
    func song(_ id: String, playing: Bool = true) -> Track {
        Track(id: "spotify:track:\(id)", name: id, artist: "artist", duration: 200, position: 0, isPlaying: playing)
    }
    func generation(_ effects: [ClipEffect]) -> Int {
        if case .resolve(_, let generation)? = effects.first { return generation }
        return -1
    }
    func inScene() -> ClipMode {
        var mode = ClipMode(isEnabled: true, hasScenes: true, now: { clock })
        _ = mode.resolved(.notFound, generation: generation(mode.trackChanged(song("a"))))
        return mode
    }
    let url = URL(string: "https://example.com/a.m3u8")!

    test("a track without a clip gets a scene, or the pack when scenes are off") {
        var mode = ClipMode(isEnabled: true, hasScenes: true, now: { clock })
        expectEqual(mode.resolved(.notFound, generation: generation(mode.trackChanged(song("a")))),
                    [.scene(trackID: "spotify:track:a")])
        expect(mode.isSceneShown)
        var plain = ClipMode(isEnabled: true, now: { clock })
        expectEqual(plain.resolved(.notFound, generation: generation(plain.trackChanged(song("a")))), [])
    }

    test("a failed search is not a missing clip") {
        var mode = ClipMode(isEnabled: true, hasScenes: true, now: { clock })
        let effects = mode.resolved(.failed, generation: generation(mode.trackChanged(song("a"))))
        expect(!mode.isSceneShown && !effects.contains(.scene(trackID: "spotify:track:a")))
    }

    test("a scene stays while the next track is looked up, then follows the outcome") {
        var clip = inScene()
        let found = clip.resolved(.found(videoID: "v", url: url), generation: generation(clip.trackChanged(song("b"))))
        expect(!found.contains(.leave) && !clip.isSceneShown)
        var next = inScene()
        expectEqual(next.resolved(.notFound, generation: generation(next.trackChanged(song("b")))),
                    [.scene(trackID: "spotify:track:b")])
        var failed = inScene()
        expect(failed.resolved(.failed, generation: generation(failed.trackChanged(song("b")))).contains(.leave))
    }

    test("a clip gives way to a scene without passing through the pack") {
        var mode = ClipMode(isEnabled: true, hasScenes: true, now: { clock })
        _ = mode.resolved(.found(videoID: "v", url: url), generation: generation(mode.trackChanged(song("a"))))
        expectEqual(mode.resolved(.notFound, generation: generation(mode.trackChanged(song("b")))),
                    [.scene(trackID: "spotify:track:b")])
    }

    test("a paused scene leaves after the limit and the song brings it back") {
        var mode = inScene()
        expectEqual(mode.trackChanged(song("a", playing: false)), [.pause, .pauseTimeout(after: ClipMode.pauseLimit)])
        clock.addTimeInterval(ClipMode.pauseLimit)
        expectEqual(mode.pauseTimedOut(), [.leave])
        let again = mode.trackChanged(song("a"))
        expectEqual(mode.resolved(.notFound, generation: generation(again)), [.scene(trackID: "spotify:track:a")])
    }

    test("a short pause keeps the scene") {
        var mode = inScene()
        _ = mode.trackChanged(song("a", playing: false))
        expectEqual(mode.trackChanged(song("a")), [.resume])
    }

    test("switching scenes off and on takes effect at once") {
        var mode = inScene()
        expectEqual(mode.setScenes(false), [.leave])
        expectEqual(mode.setScenes(true), [.scene(trackID: "spotify:track:a")])
    }

    test("a track in a scene is searched again on request, one whose clip was sent away is not") {
        var mode = inScene()
        let again = mode.searchAgain()
        expect(generation(again) > 0)
        expect(mode.isSceneShown)
        expect(!mode.resolved(.found(videoID: "v", url: url), generation: generation(again)).contains(.leave))
        expect(!mode.isSceneShown)
        mode.packChosen()
        expectEqual(mode.searchAgain(), [])
    }

    test("a scene goes on when the song moves to the other player") {
        var mode = inScene()
        let music = Track(id: Track.musicID("F87C53CFB234CD7C"), name: "b", artist: "artist", duration: 200,
                          position: 0, isPlaying: true, reportsPosition: false)
        let effects = mode.resolved(.notFound, generation: generation(mode.trackChanged(music)))
        expectEqual(effects, [.scene(trackID: music.id)])
        expectEqual(mode.player, .appleMusic)
        expectEqual(mode.trackChanged(Track(id: music.id, name: "b", artist: "artist", duration: 200, position: 0,
                                            isPlaying: false, reportsPosition: false)),
                    [.pause, .pauseTimeout(after: ClipMode.pauseLimit)])
    }

    test("a pack picked over a scene stays for the rest of the track") {
        var mode = inScene()
        mode.packChosen()
        expect(!mode.isSceneShown)
        expectEqual(mode.setScenes(true), [])
        expectEqual(mode.trackChanged(song("a")), [])
    }

    test("switching clips off takes the scene away") {
        var mode = inScene()
        expectEqual(mode.setEnabled(false), [.leave])
    }
}
