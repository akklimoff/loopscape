import Foundation

func matchingTests() {
    let expectedPicks: [(slug: String, videoID: String?)] = [
        ("get-lucky", "of1XzU7-PHk"),
        ("luchshaya-noch", "AtKMvNUEPMM"),
        ("505", "iIfl5k2nQBQ"),
        ("blinding-lights", "4NRXx6U8ABQ"),
        ("treefingers", nil),
        ("bad-guy", "DyDfgMOUjCI"),
        ("gruppa-krovi", "MAn_WoXZ-hk"),
        ("never-gonna", "dQw4w9WgXcQ"),
        ("audio", "tjA7nAHOAww"),
        ("live-forever", "TDe1DqxwJoc"),
        ("it-never-ends", "E_Vez_aKIyI"),
        ("vybirat-chudo", "RjObnc58fAM"),
        ("espresso-cover", "afGqwfRPU58"),
        ("stay-at-your-house", "_AAdae7diOU"),
        ("bag-of-grins", nil),
        ("ne-otdam", "a0s6pmQVjtk"),
    ]
    for (slug, videoID) in expectedPicks {
        test("pick: \(slug)") {
            let fixture = try loadFixture(slug)
            expectEqual(ClipMatching.pick(for: fixture.track, from: fixture.candidates)?.id, videoID)
        }
    }

    test("normalize folds case, diacritics and punctuation") {
        expectEqual(ClipMatching.normalize("  Beyoncé — P!nk / AC/DC  "), "beyonce p nk ac dc")
        expectEqual(ClipMatching.normalize("МакSим - Лучшая НОЧЬ"), ClipMatching.normalize("MakSim - Luchshaya noch"))
        expectEqual(ClipMatching.normalize("МакSим"), ClipMatching.normalize("Maksim"))
    }

    test("cleanTrackName drops Spotify decorations") {
        expectEqual(ClipMatching.cleanTrackName("Get Lucky (feat. Pharrell Williams & Nile Rodgers)"), "Get Lucky")
        expectEqual(ClipMatching.cleanTrackName("Live Forever - Remastered"), "Live Forever")
        expectEqual(ClipMatching.cleanTrackName("Song [Bonus Track] - 2011 Remaster"), "Song")
        expectEqual(ClipMatching.cleanTrackName("(Untitled)"), "(Untitled)")
    }

    test("searchQuery uses the cleaned name") {
        let track = TrackQuery(id: "t", artist: "Oasis", name: "Live Forever - Remastered", seconds: 276)
        expectEqual(ClipMatching.searchQuery(for: track), "Oasis Live Forever official video")
    }

    let audio = TrackQuery(id: "t", artist: "LSD", name: "Audio", seconds: 191)

    test("a rejected word in the track's own name is forgiven once") {
        let video = Candidate(id: "v", title: "LSD - Audio (Official Video)", channel: "Sia",
                              duration: 226, isVerified: true)
        let cover = Candidate(id: "a", title: "LSD - Audio (Official Audio)", channel: "Sia",
                              duration: 191, isVerified: true)
        expectEqual(ClipMatching.score(video, for: audio), 4)
        expectEqual(ClipMatching.score(cover, for: audio), nil)
    }

    test("art tracks on Topic channels are rejected") {
        let artTrack = Candidate(id: "v", title: "LSD - Audio (Official Video)", channel: "LSD - Topic",
                                 duration: 191, isVerified: true)
        expectEqual(ClipMatching.score(artTrack, for: audio), nil)
    }

    test("the same title by another artist is rejected") {
        let other = Candidate(id: "v", title: "Audio (Official Music Video)", channel: "Somebody Else",
                              duration: 191, isVerified: true)
        expectEqual(ClipMatching.score(other, for: audio), nil)
    }

    test("durations far from the track are rejected, unknown track length is not") {
        let loop = Candidate(id: "v", title: "LSD - Audio (Official Video) 1 Hour", channel: "LSD",
                             duration: 3600, isVerified: false)
        let video = Candidate(id: "v", title: "LSD - Audio (Official Video)", channel: "LSD",
                              duration: 3600, isVerified: false)
        let unknownLength = TrackQuery(id: "t", artist: "LSD", name: "Audio", seconds: 0)
        expectEqual(ClipMatching.score(loop, for: audio), nil)
        expectEqual(ClipMatching.score(video, for: audio), nil)
        expectEqual(ClipMatching.score(video, for: unknownLength), 6)
    }

    test("an official channel upload without a marker clears the threshold") {
        let track = TrackQuery(id: "t", artist: "Billie Eilish", name: "bad guy", seconds: 194)
        let upload = Candidate(id: "v", title: "Billie Eilish - bad guy", channel: "Billie Eilish",
                               duration: 206, isVerified: false)
        let stranger = Candidate(id: "s", title: "Billie Eilish - bad guy", channel: "Some Fan",
                                 duration: 194, isVerified: true)
        expectEqual(ClipMatching.score(upload, for: track), 3)
        expectEqual(ClipMatching.score(stranger, for: track), nil)
    }

    test("a remastered or 4K upload beats the original on the same channel") {
        let track = TrackQuery(id: "t", artist: "Rick Astley", name: "Never Gonna Give You Up", seconds: 213)
        let original = Candidate(id: "o", title: "Rick Astley - Never Gonna Give You Up (Official Video)",
                                 channel: "Rick Astley", duration: 213, isVerified: true)
        let remaster = Candidate(id: "r", title: "Rick Astley - Never Gonna Give You Up (Official Video) (4K Remaster)",
                                 channel: "Rick Astley", duration: 213, isVerified: true)
        expectEqual(ClipMatching.pick(for: track, from: [original, remaster])?.id, "r")
    }

    test("a bare verified upload counts only as YouTube's top result") {
        let track = TrackQuery(id: "t", artist: "Bring Me The Horizon", name: "It Never Ends", seconds: 274)
        let label = Candidate(id: "l", title: "Bring Me The Horizon - \"It Never Ends\"",
                              channel: "Epitaph Records", duration: 281, isVerified: true)
        let fan = Candidate(id: "f", title: "Bring Me The Horizon - It Never Ends (HQ)",
                            channel: "Some Fan", duration: 276, isVerified: false)
        expectEqual(ClipMatching.pick(for: track, from: [label, fan])?.id, "l")
        expectEqual(ClipMatching.pick(for: track, from: [fan, label])?.id, nil)
    }

    test("the first of several Spotify artists counts only through its own channel") {
        let track = TrackQuery(id: "t", artist: "Samuel Kim, Lorien", name: "Stay", seconds: 200)
        let own = Candidate(id: "v", title: "Stay (Official Video)", channel: "Samuel Kim",
                            duration: 200, isVerified: true)
        let stranger = Candidate(id: "s", title: "Samuel Kim - Stay (Official Video)", channel: "Someone",
                                 duration: 200, isVerified: false)
        expectEqual(ClipMatching.score(own, for: track), 8)
        expectEqual(ClipMatching.score(stranger, for: track), nil)
    }

    test("an artist with a comma in the name is not cut to its first word") {
        let track = TrackQuery(id: "t", artist: "Tyler, The Creator", name: "EARFQUAKE", seconds: 190)
        let own = Candidate(id: "o", title: "Tyler, The Creator - EARFQUAKE (Official Video)",
                            channel: "Tyler, The Creator", duration: 190, isVerified: true)
        let other = Candidate(id: "x", title: "Tyler Joseph - EARFQUAKE (Official Video)",
                              channel: "Someone", duration: 190, isVerified: false)
        expectEqual(ClipMatching.score(own, for: track), 8)
        expectEqual(ClipMatching.score(other, for: track), nil)
    }

    test("a label named like the artist plus Music still needs the artist in the title") {
        let track = TrackQuery(id: "t", artist: "Ultra", name: "Stay", seconds: 200)
        let label = Candidate(id: "l", title: "Kygo - Stay (Official Video)", channel: "Ultra Music",
                              duration: 200, isVerified: true)
        expectEqual(ClipMatching.score(label, for: track), nil)
    }

    test("a quality marker breaks ties but never lifts a stranger over the threshold") {
        let track = TrackQuery(id: "t", artist: "Billie Eilish", name: "bad guy", seconds: 194)
        let stranger = Candidate(id: "s", title: "Billie Eilish - bad guy (HD)", channel: "Some Fan",
                                 duration: 194, isVerified: true)
        expectEqual(ClipMatching.score(stranger, for: track), nil)
    }

    test("a cover is fine on the artist's own channel only") {
        let track = TrackQuery(id: "t", artist: "First to Eleven", name: "Espresso", seconds: 175)
        let own = Candidate(id: "o", title: "Espresso - Sabrina Carpenter (Cover by First To Eleven)",
                            channel: "First To Eleven", duration: 210, isVerified: true)
        let other = Candidate(id: "x", title: "Espresso - Sabrina Carpenter (Cover by First To Eleven)",
                              channel: "Fan Covers", duration: 210, isVerified: true)
        expectEqual(ClipMatching.score(own, for: track), 4)
        expectEqual(ClipMatching.score(other, for: track), nil)
    }

    test("a featured artist may be credited any way in the title") {
        let track = TrackQuery(id: "t", artist: "Calvin Harris, Dua Lipa", name: "One Kiss", seconds: 214)
        let label = Candidate(id: "l", title: "Calvin Harris ft. Dua Lipa - One Kiss (Official Video)",
                              channel: "Some Label", duration: 214, isVerified: false)
        expectEqual(ClipMatching.score(label, for: track), 4)
    }

    test("a verified channel of any listed artist is the artist's own") {
        let track = TrackQuery(id: "t", artist: "Calvin Harris, Dua Lipa", name: "One Kiss", seconds: 214)
        let featured = Candidate(id: "d", title: "Dua Lipa - One Kiss (Official Video)",
                                 channel: "Dua Lipa", duration: 214, isVerified: true)
        expectEqual(ClipMatching.score(featured, for: track), 8)
    }

    test("a channel named after a fragment of a comma name is a stranger") {
        let track = TrackQuery(id: "t", artist: "Tyler, The Creator", name: "See You Again", seconds: 180)
        let cover = Candidate(id: "c", title: "See You Again (Cover)", channel: "Tyler",
                              duration: 180, isVerified: false)
        expectEqual(ClipMatching.score(cover, for: track), nil)
    }

    test("an unverified channel of a listed artist counts with an official-video title") {
        let track = TrackQuery(id: "t", artist: "Sia, Sean Paul", name: "Cheap Thrills", seconds: 211)
        let featured = Candidate(id: "s", title: "Sean Paul - Cheap Thrills (Official Video)",
                                 channel: "Sean Paul", duration: 211, isVerified: false)
        expectEqual(ClipMatching.score(featured, for: track), 7)
    }

    test("a cover is forgiven only on the channel of the whole artist") {
        let track = TrackQuery(id: "t", artist: "Calvin Harris, Dua Lipa", name: "One Kiss", seconds: 214)
        let cover = Candidate(id: "c", title: "One Kiss (Cover)", channel: "Dua Lipa",
                              duration: 214, isVerified: true)
        expectEqual(ClipMatching.score(cover, for: track), nil)
    }

    let stream = Candidate(id: "s", title: "Freya Ridings - Castles (Live)", channel: "fan", duration: 200, isVerified: false)
    func similar(_ name: String, _ candidates: Candidate...) -> [String] {
        let track = TrackQuery(id: "t", artist: "Freya Ridings, Arcane", name: name, seconds: 200)
        return ClipMatching.similar(for: track, from: candidates).map(\.id)
    }

    test("similar: a video crediting some of the listed artists beats the rest of the page") {
        let fixture = try loadFixture("sad-story")
        let ranked = ClipMatching.similar(for: fixture.track, from: fixture.candidates).map(\.id)
        expectEqual(ranked.first, "8GotXeCwUnc")
        expect(!ranked.contains("tRVOm8AvReU"), "a refix is another song")
    }

    test("similar: with no video at all, the artist's own upload comes first") {
        let fixture = try loadFixture("i-will-remember-you")
        let ranked = ClipMatching.similar(for: fixture.track, from: fixture.candidates).map(\.id)
        expectEqual(ranked.first, "-Hm8PSnSGyE")
        expect(!ranked.contains("ltdmNfXMljY"), "somebody else's song of the same name")
    }

    test("similar: a stranger's song, a cover and another title are left out") {
        expectEqual(similar("Castles",
                            Candidate(id: "a", title: "Castles (Official Video)", channel: "Somebody", duration: 200, isVerified: true),
                            Candidate(id: "b", title: "Freya Ridings - Castles (cover)", channel: "fan", duration: 200, isVerified: false),
                            Candidate(id: "c", title: "Freya Ridings - Lost Without You", channel: "Freya Ridings", duration: 200, isVerified: true),
                            Candidate(id: "d", title: "Freya Ridings - Castles 10 hours", channel: "fan", duration: 36_000, isVerified: false)), [])
    }

    test("similar: a word in the track's own name is not held against a video") {
        let studio = Candidate(id: "v", title: "Freya Ridings - Castles", channel: "fan", duration: 200, isVerified: false)
        expectEqual(similar("Castles", stream, studio), ["v", "s"])
        expectEqual(similar("Castles (Live)", stream, studio), ["s", "v"])
    }

    test("similar: equals keep YouTube's order") {
        let first = Candidate(id: "1", title: "Freya Ridings - Castles", channel: "x", duration: 200, isVerified: false)
        let second = Candidate(id: "2", title: "Freya Ridings - Castles", channel: "y", duration: 200, isVerified: false)
        expectEqual(similar("Castles", first, second), ["1", "2"])
    }

    test("a clip announced as a premiere beats the artist's other upload of the song") {
        let track = TrackQuery(id: "t", artist: "Дора", name: "ЁК", seconds: 159)
        let visualizer = Candidate(id: "v", title: "Дора — ЁК", channel: "дора", duration: 160, isVerified: true)
        let clip = Candidate(id: "c", title: "Дора — ЁК (Премьера клипа, 2025)", channel: "дора", duration: 208, isVerified: true)
        expectEqual(ClipMatching.pick(for: track, from: [visualizer, clip])?.id, "c")
    }

    test("a plain frame says nothing about the video") {
        expect(VideoFrames.isBlank([UInt8](repeating: 128, count: 4)))
        expect(!VideoFrames.isBlank([10, 60, 128, 200]))
    }

    test("three equal frames are a still picture") {
        let dark = [UInt8](repeating: 10, count: 4), light = [UInt8](repeating: 60, count: 4)
        expectEqual(VideoFrames.change(between: [dark, dark, dark]), 0)
        expectEqual(VideoFrames.change(between: [dark, dark, light]), 50)
    }
}
