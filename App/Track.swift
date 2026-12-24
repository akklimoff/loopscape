import Foundation

struct Track: Equatable {
    let id: String
    let name: String
    let artist: String
    let duration: TimeInterval
    var position: TimeInterval
    let isPlaying: Bool
    /// False when the player announced the track without saying where in the song it is.
    var reportsPosition = true

    private static let menuTitleLimit = 60

    /// nil for what has no music video to find: ads, podcast episodes and local files.
    var player: Player? { Player.allCases.first { id.hasPrefix($0.songPrefix) } }

    /// Spotify lists several artists with ", ", which is what the matcher takes apart; Music
    /// joins the last two with " & ".
    var listedArtists: String {
        player == .appleMusic ? artist.replacingOccurrences(of: " & ", with: ", ") : artist
    }

    var menuTitle: String {
        let label = artist.isEmpty ? name : "\(artist) — \(name)"
        guard label.count > Self.menuTitleLimit else { return "♪ " + label }
        return "♪ " + label.prefix(Self.menuTitleLimit - 1) + "…"
    }
}

extension Track {
    /// Spotify's PlaybackStateChanged payload: `Duration` is in milliseconds while
    /// `Playback Position` is in seconds.
    init?(spotifyInfo info: [AnyHashable: Any]) {
        let state = info["Player State"] as? String
        guard state == "Playing" || state == "Paused",
              let id = info["Track ID"] as? String, !id.isEmpty,
              let name = info["Name"] as? String, !name.isEmpty else { return nil }
        self.init(id: id,
                  name: name,
                  artist: info["Artist"] as? String ?? "",
                  duration: ((info["Duration"] as? NSNumber)?.doubleValue ?? 0) / 1000,
                  position: (info["Playback Position"] as? NSNumber)?.doubleValue ?? 0,
                  isPlaying: state == "Playing")
    }

    /// Music's playerInfo payload: `Total Time` is in milliseconds, there is no position, and a
    /// stop comes as events without a name. The persistent ID is a signed number here and the
    /// same 64 bits in hexadecimal over Apple Events.
    init?(musicInfo info: [AnyHashable: Any]) {
        let state = info["Player State"] as? String
        guard state == "Playing" || state == "Paused",
              let persistentID = (info["PersistentID"] as? NSNumber)?.int64Value,
              let name = info["Name"] as? String, !name.isEmpty else { return nil }
        self.init(id: Self.musicID(String(format: "%016llX", persistentID)),
                  name: name,
                  artist: info["Artist"] as? String ?? "",
                  duration: ((info["Total Time"] as? NSNumber)?.doubleValue ?? 0) / 1000,
                  position: 0,
                  isPlaying: state == "Playing",
                  reportsPosition: false)
    }

    static func musicID(_ persistentID: String) -> String {
        Player.appleMusic.songPrefix + persistentID
    }
}
