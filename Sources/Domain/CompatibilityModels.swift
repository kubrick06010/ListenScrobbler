import Foundation

// The names come from the provider these models were first written for. They now
// carry ListenBrainz and MusicBrainz data.

struct CompatibilitySimilarArtist: Equatable, Identifiable {
    let id: String
    let name: String
    let imageURL: String?
    let url: String?
}

struct CompatibilityArtistDetails: Equatable {
    let name: String
    let imageURL: String?
    let listeners: Int?
    let playcount: Int?
    let userPlaycount: Int?
    let url: String?
    let summary: String?
    let tags: [String]
    let similarArtists: [CompatibilitySimilarArtist]
}

struct CompatibilityRecentScrobble: Equatable, Identifiable {
    let id: String
    let track: String
    let artist: String
    let album: String?
    let artworkResolution: ArtworkResolution?
    let url: String?
    let loved: Bool
    let playedAt: Date?
    let nowPlaying: Bool
    let recordingMbid: String?
    let recordingMsid: String?

    var imageURL: String? { artworkResolution?.automaticArtworkResolution?.url }

    init(
        id: String,
        track: String,
        artist: String,
        album: String?,
        imageURL: String? = nil,
        artworkResolution: ArtworkResolution? = nil,
        url: String?,
        loved: Bool,
        playedAt: Date?,
        nowPlaying: Bool,
        recordingMbid: String?,
        recordingMsid: String?
    ) {
        self.id = id
        self.track = track
        self.artist = artist
        self.album = album
        self.artworkResolution = artworkResolution
            ?? .legacy(url: imageURL, level: .track, provider: .compatibilityAPI)
        self.url = url
        self.loved = loved
        self.playedAt = playedAt
        self.nowPlaying = nowPlaying
        self.recordingMbid = recordingMbid
        self.recordingMsid = recordingMsid
    }
}

extension CompatibilitySimilarArtist {
    var artworkResolution: ArtworkResolution? {
        .legacy(url: imageURL, level: .artist, provider: .compatibilityAPI)
    }
}

extension CompatibilityArtistDetails {
    var artworkResolution: ArtworkResolution? {
        .legacy(url: imageURL, level: .artist, provider: .compatibilityAPI)
    }
}
