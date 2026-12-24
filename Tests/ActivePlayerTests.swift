import Foundation

func activePlayerTests() {
    func track(_ player: Player, _ name: String = "A", at position: TimeInterval = 0, playing: Bool = true) -> Track {
        Track(id: player.songPrefix + name, name: name, artist: "Artist", duration: 200, position: position,
              isPlaying: playing)
    }

    test("one player's tracks, pauses and stops go straight through, repeats do not") {
        for player in Player.allCases {
            var active = ActivePlayer()
            expect(active.report(track(player), from: player))
            expect(!active.report(track(player), from: player))
            expect(active.report(track(player, playing: false), from: player))
            expectEqual(active.track, track(player, playing: false))
            expect(active.report(nil, from: player))
            expectEqual(active.track, nil)
            expect(!active.report(nil, from: player))
        }
    }

    test("the player that started last counts, and the other's pause or stop is not its own") {
        var active = ActivePlayer()
        _ = active.report(track(.spotify), from: .spotify)
        expect(active.report(track(.appleMusic), from: .appleMusic))
        expectEqual(active.track, track(.appleMusic))
        expect(!active.report(track(.spotify, playing: false), from: .spotify))
        expect(!active.report(nil, from: .spotify))
        expectEqual(active.track, track(.appleMusic))
    }

    test("a paused player does not take over from a playing one") {
        var active = ActivePlayer()
        _ = active.report(track(.appleMusic), from: .appleMusic)
        expect(!active.report(track(.spotify, playing: false), from: .spotify))
        expectEqual(active.track, track(.appleMusic))
    }

    test("when one goes quiet the other plays on from where it has got to") {
        var now = Date(timeIntervalSince1970: 1_900_000_000)
        for quiet in [nil, track(.appleMusic, playing: false)] {
            var active = ActivePlayer(now: { now })
            _ = active.report(track(.spotify, at: 30), from: .spotify)
            _ = active.report(track(.appleMusic), from: .appleMusic)
            now += 12
            expect(active.report(quiet, from: .appleMusic))
            expectEqual(active.track, track(.spotify, at: 42))
            expect(active.report(nil, from: .spotify))
            expectEqual(active.track, nil)
        }
    }

    test("a player paused before the other stopped is not brought back") {
        var active = ActivePlayer()
        _ = active.report(track(.spotify), from: .spotify)
        _ = active.report(track(.appleMusic), from: .appleMusic)
        _ = active.report(track(.spotify, playing: false), from: .spotify)
        expect(active.report(nil, from: .appleMusic))
        expectEqual(active.track, nil)
    }
}
