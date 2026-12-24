import Foundation

/// The desktop players whose tracks bring clips. A track's ID says which one it came from.
enum Player: CaseIterable {
    case spotify
    case appleMusic

    var name: String {
        switch self {
        case .spotify: return "Spotify"
        case .appleMusic: return "Music"
        }
    }

    var bundleID: String {
        switch self {
        case .spotify: return "com.spotify.client"
        case .appleMusic: return "com.apple.Music"
        }
    }

    var stateChanged: Notification.Name {
        switch self {
        case .spotify: return Notification.Name("com.spotify.client.PlaybackStateChanged")
        case .appleMusic: return Notification.Name("com.apple.Music.playerInfo")
        }
    }

    /// What the IDs of its songs start with; ads, episodes and local files start otherwise.
    var songPrefix: String {
        switch self {
        case .spotify: return "spotify:track:"
        case .appleMusic: return "apple-music:track:"
        }
    }

    func track(from info: [AnyHashable: Any]) -> Track? {
        switch self {
        case .spotify: return Track(spotifyInfo: info)
        case .appleMusic: return Track(musicInfo: info)
        }
    }
}
