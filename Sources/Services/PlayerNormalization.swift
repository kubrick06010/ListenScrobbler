import Foundation

struct PlayerMetadata {
    let title: String
    let artist: String
    let album: String?
    let duration: TimeInterval
    let artworkURL: String?
    let playbackPosition: TimeInterval?

    init(
        title: String,
        artist: String,
        album: String?,
        duration: TimeInterval,
        artworkURL: String? = nil,
        playbackPosition: TimeInterval? = nil
    ) {
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.artworkURL = artworkURL
        self.playbackPosition = playbackPosition
    }
}

protocol PlayerMetadataProviding {
    func fetchMetadata(for sourceApp: String) -> PlayerMetadata?
    /// Whether the last lookup failed because macOS denied Automation access.
    func isAutomationDenied(for sourceApp: String) -> Bool
}

extension PlayerMetadataProviding {
    func isAutomationDenied(for sourceApp: String) -> Bool { false }
}

enum PlayerNotificationNormalizer {
    static func event(
        from info: [AnyHashable: Any],
        sourceApp: String,
        metadataProvider: PlayerMetadataProviding?,
        now: () -> Date = Date.init
    ) -> PlayerEvent? {
        let fallback = needsMetadataLookup(for: info, sourceApp: sourceApp)
            ? metadataProvider?.fetchMetadata(for: sourceApp)
            : nil
        return event(from: info, sourceApp: sourceApp, fallback: fallback, now: now)
    }

    static func isPlaying(_ info: [AnyHashable: Any]) -> Bool {
        normalizedState(from: info) == .playing
    }

    /// Whether asking the player could add something the notification lacks.
    /// Only Spotify exposes an artwork URL, so its absence is no reason to ask
    /// Apple Music.
    static func needsMetadataLookup(for info: [AnyHashable: Any], sourceApp: String) -> Bool {
        switch normalizedState(from: info) {
        case .paused, .stopped:
            return false
        case .playing, .unknown:
            return title(from: info) == nil
                || artist(from: info) == nil
                || album(from: info) == nil
                || durationSeconds(from: info) == nil
                || (sourceApp == "Spotify" && artworkURL(from: info) == nil)
        }
    }

    static func event(
        from info: [AnyHashable: Any],
        sourceApp: String,
        fallback: PlayerMetadata?,
        now: () -> Date = Date.init
    ) -> PlayerEvent? {
        let state = normalizedState(from: info)
        switch state {
        case .paused:
            return .paused(sourceApp: sourceApp)
        case .stopped:
            return .stopped(sourceApp: sourceApp)
        case .playing, .unknown:
            break
        }

        var title = title(from: info) ?? ""
        var artist = artist(from: info) ?? ""
        var album = album(from: info)
        var duration = durationSeconds(from: info) ?? 0
        var artworkURL = artworkURL(from: info)

        // The lookup describes whatever is playing by the time it runs, which
        // after a quick skip is no longer the track in this notification.
        if let fallback, title.isEmpty || title == fallback.title {
            if title.isEmpty { title = fallback.title }
            if artist.isEmpty { artist = fallback.artist }
            if album == nil { album = fallback.album }
            if duration == 0 { duration = fallback.duration }
            if artworkURL == nil { artworkURL = fallback.artworkURL }
        }

        guard !title.isEmpty, !artist.isEmpty else {
            // A podcast, a stream or an untagged file plays now, so whatever
            // this player played before is over.
            return state == .playing ? .stopped(sourceApp: sourceApp) : nil
        }

        // "Playing" is sent for new tracks, resumes and replays alike. This type is
        // stateless, so ScrobbleService decides which one it is.
        let track = Track(
            title: title,
            artist: artist,
            album: album,
            duration: duration,
            startedAt: now(),
            sourceApp: sourceApp,
            artworkURL: artworkURL
        )
        let position = position(from: info)
            ?? fallback.flatMap { $0.title == title ? $0.playbackPosition : nil }
        return position.map { .playing(track, position: $0) } ?? .trackStarted(track)
    }

    private enum State {
        case playing
        case paused
        case stopped
        case unknown
    }

    static func title(from info: [AnyHashable: Any]) -> String? {
        firstString(in: info, keys: ["Name", "Track Name", "itemName", "title"])
    }

    /// Only Spotify reports it, in seconds.
    private static func position(from info: [AnyHashable: Any]) -> TimeInterval? {
        let seconds = (info["Playback Position"] as? NSNumber)?.doubleValue
            ?? (info["Playback Position"] as? String).flatMap(Double.init)
        return seconds.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
    }

    private static func normalizedState(from info: [AnyHashable: Any]) -> State {
        let raw = firstString(in: info, keys: ["Player State", "player state", "state"])?.lowercased() ?? ""
        switch raw {
        case "playing":
            return .playing
        case "paused":
            return .paused
        case "stopped":
            return .stopped
        default:
            return .unknown
        }
    }

    private static func artist(from info: [AnyHashable: Any]) -> String? {
        firstString(in: info, keys: ["Artist", "artist"])
    }

    private static func album(from info: [AnyHashable: Any]) -> String? {
        firstString(in: info, keys: ["Album", "album"])
    }

    private static func artworkURL(from info: [AnyHashable: Any]) -> String? {
        firstString(
            in: info,
            keys: ["Artwork URL", "ArtworkURL", "artworkURL", "artworkUrl", "Album Artwork URL"]
        )?.nilIfBlank
    }

    private static func firstString(in info: [AnyHashable: Any], keys: [String]) -> String? {
        for key in keys {
            if let value = info[key] as? String, !value.isEmpty {
                return value
            }
            if let number = info[key] as? NSNumber {
                return number.stringValue
            }
        }
        return nil
    }

    /// Both players report milliseconds in their notifications: Apple Music as
    /// "Total Time" and Spotify as "Duration". Streams have no duration.
    private static func durationSeconds(from info: [AnyHashable: Any]) -> TimeInterval? {
        for key in ["Total Time", "Duration", "duration"] {
            let milliseconds = (info[key] as? NSNumber)?.doubleValue
                ?? (info[key] as? String).flatMap(Double.init)
            if let milliseconds, milliseconds.isFinite, milliseconds > 0 {
                return milliseconds / 1000
            }
        }
        return nil
    }
}
