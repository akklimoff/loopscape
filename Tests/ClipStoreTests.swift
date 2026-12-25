import Foundation

func storeTests() {
    test("store round-trips videos and misses through the file") {
        let file = try temporaryDirectory().appendingPathComponent("clips.json")
        let store = ClipStore(file: file)
        expectEqual(store.lookup("a"), nil)
        store.record(.video("AtKMvNUEPMM"), for: "a")
        store.record(.none, for: "b")

        let reopened = ClipStore(file: file)
        expectEqual(reopened.lookup("a"), .video("AtKMvNUEPMM"))
        expectEqual(reopened.lookup("b"), ClipStore.Entry.none)
        expectEqual(reopened.lookup("c"), nil)
    }

    test("a measured offset is kept with the track's video until a new video is recorded") {
        let file = try temporaryDirectory().appendingPathComponent("clips.json")
        let store = ClipStore(file: file)
        store.record(.video("v"), for: "a")
        expectEqual(store.offsets(for: "a"), nil)
        var offsets = OffsetMap()
        offsets.set(2.05, at: 15)
        offsets.set(4, at: 90)
        store.recordOffsets(offsets, for: "a")
        expectEqual(ClipStore(file: file).offsets(for: "a"), offsets)
        expectEqual(store.lookup("a"), .video("v"))
        store.record(.video("w"), for: "a")
        expectEqual(store.offsets(for: "a"), nil)
    }

    test("a single offset written by an earlier version still loads") {
        let file = try temporaryDirectory().appendingPathComponent("clips.json")
        let edited = #"{ "a": { "video": "v", "checked": "2026-10-01T10:17:30Z", "offset": 1.71 } }"#
        try edited.write(to: file, atomically: true, encoding: .utf8)
        expectEqual(ClipStore(file: file).offsets(for: "a")?.offset(at: 100), 1.71)
    }

    test("an offset is not recorded for a track without a video") {
        let file = try temporaryDirectory().appendingPathComponent("clips.json")
        let store = ClipStore(file: file)
        store.recordOffsets(OffsetMap(stored: 1), for: "a")
        expectEqual(store.lookup("a"), nil)
    }

    test("a miss lapses after 30 days, a video never does") {
        let file = try temporaryDirectory().appendingPathComponent("clips.json")
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        let store = ClipStore(file: file, now: { clock })
        store.record(.video("v"), for: "a")
        store.record(.none, for: "b")

        clock += 29 * 24 * 3600
        expectEqual(store.lookup("b"), ClipStore.Entry.none)
        clock += 2 * 24 * 3600
        expectEqual(store.lookup("b"), nil)
        expectEqual(store.lookup("a"), .video("v"))
    }

    test("a hand-edited file without dates' precision still loads") {
        let file = try temporaryDirectory().appendingPathComponent("clips.json")
        let edited = #"{ "spotify:track:1": { "video": "dQw4w9WgXcQ", "checked": "2026-09-18T00:00:00Z" } }"#
        try Data(edited.utf8).write(to: file)
        expectEqual(ClipStore(file: file).lookup("spotify:track:1"), .video("dQw4w9WgXcQ"))
    }

    test("a video id that is not a usable string makes the entry unreadable") {
        let file = try temporaryDirectory().appendingPathComponent("clips.json")
        let clock = Date(timeIntervalSince1970: 1_800_000_000)
        let fresh = ISO8601DateFormatter().string(from: clock)
        let edited = """
        {
          "empty": { "video": "", "checked": "\(fresh)" },
          "numeric": { "video": 5, "checked": "\(fresh)" }
        }
        """
        try Data(edited.utf8).write(to: file)
        let store = ClipStore(file: file, now: { clock })
        expectEqual(store.lookup("empty"), nil)
        expectEqual(store.lookup("numeric"), nil)
    }

    test("a corrupt file starts empty and is kept aside, not written over") {
        let directory = try temporaryDirectory()
        let file = directory.appendingPathComponent("clips.json")
        let slip = #"{ "a": { "video": "v" } "b": { "video": "w" } }"#
        try Data(slip.utf8).write(to: file)
        let store = ClipStore(file: file, now: { Date(timeIntervalSince1970: 1_800_000_000) })
        expectEqual(store.lookup("a"), nil)
        store.record(.video("v"), for: "c")
        expectEqual(ClipStore(file: file).lookup("c"), .video("v"))
        let kept = directory.appendingPathComponent("clips-damaged-1800000000.json")
        expectEqual(String(decoding: try Data(contentsOf: kept), as: UTF8.self), slip)
    }

    test("one malformed entry does not take the others down, and survives a write") {
        let file = try temporaryDirectory().appendingPathComponent("clips.json")
        let edited = #"""
        {
          "pinned": { "video": "dQw4w9WgXcQ" },
          "broken": { "video": 5, "checked": "yesterday" },
          "miss-without-date": {}
        }
        """#
        try Data(edited.utf8).write(to: file)
        let store = ClipStore(file: file)
        expectEqual(store.lookup("pinned"), .video("dQw4w9WgXcQ"))
        expectEqual(store.lookup("broken"), nil)
        expectEqual(store.lookup("miss-without-date"), nil)

        store.record(.video("v"), for: "new")
        let reopened = ClipStore(file: file)
        expectEqual(reopened.lookup("pinned"), .video("dQw4w9WgXcQ"))
        expectEqual(reopened.lookup("new"), .video("v"))
        let raw = String(decoding: try Data(contentsOf: file), as: UTF8.self)
        expect(raw.contains("\"broken\""), "the entry that could not be read was dropped from the file")
    }

    test("an edit made while the store is open is honoured and survives the next write") {
        let file = try temporaryDirectory().appendingPathComponent("clips.json")
        let store = ClipStore(file: file)
        store.record(.video("found"), for: "a")

        let pinned = #"{ "a": { "video": "pinned" } }"#
        try Data(pinned.utf8).write(to: file)
        expectEqual(store.lookup("a"), .video("pinned"))

        store.record(.none, for: "b")
        expectEqual(ClipStore(file: file).lookup("a"), .video("pinned"))
        expectEqual(ClipStore(file: file).lookup("b"), ClipStore.Entry.none)
    }

    test("a stand-in and a plain miss count only while they match the setting") {
        let store = ClipStore(file: try temporaryDirectory().appendingPathComponent("clips.json"))
        store.record(.video("official"), for: "a")
        store.record(.none, for: "b")
        store.record(.video("stand-in"), for: "c", similar: true)
        store.record(.none, for: "d", similar: true)

        expectEqual(["a", "b", "c", "d"].map { store.lookup($0) }, [.video("official"), ClipStore.Entry.none, nil, ClipStore.Entry.none])
        expectEqual(["a", "b", "c", "d"].map { store.lookup($0, similar: true) }, [.video("official"), nil, .video("stand-in"), ClipStore.Entry.none])
    }
}
