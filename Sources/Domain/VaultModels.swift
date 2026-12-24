import Foundation

extension Track {
    var persistableArtworkResolution: ArtworkResolution? {
        artworkResolution?.persistableArtworkResolution
    }

    func replacingArtworkResolution(_ resolution: ArtworkResolution?) -> Track {
        Track(
            id: id,
            title: title,
            artist: artist,
            album: album,
            duration: duration,
            startedAt: startedAt,
            sourceApp: sourceApp,
            sourceMetadata: sourceMetadata,
            artworkResolution: resolution?.persistableArtworkResolution
        )
    }
}

enum VaultImportLimits {
    static let maximumFileSize = 50_000_000
    static let maximumRecordCount = 50_000
    static let maximumNameLength = 1_000
    static let maximumTextLength = 50_000
    static let maximumRecipientCount = 500
}

/// Vault files are exchanged between people, so an imported link or image
/// address was chosen by someone else and is not trusted as it stands.
enum VaultLinkPolicy {
    /// Hosts of the providers in `ArtworkProvider` that need no credentials,
    /// plus the image hosts of the supported players. Loading an image tells
    /// its server who is looking, so imported entries load from these only.
    private static let artworkDomains = [
        "coverartarchive.org", "archive.org", "wikimedia.org", "wikipedia.org",
        "musicbrainz.org", "listenbrainz.org", "metabrainz.org",
        "deezer.com", "dzcdn.net", "discogs.com",
        "scdn.co", "spotifycdn.com", "mzstatic.com"
    ]

    /// Only http(s) with a host. A user name in the address is refused because
    /// it is used to pass one site off as another.
    static func webURL(_ string: String?) -> URL? {
        guard let string = string?.nilIfBlank, string.utf8.count <= 4_096,
              let url = URL(string: string),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              url.host?.nilIfBlank != nil,
              url.user == nil, url.password == nil else {
            return nil
        }
        return url
    }

    static func webLink(_ string: String?) -> String? {
        webURL(string) == nil ? nil : string?.nilIfBlank
    }

    static func displayArtworkURL(_ resolution: ArtworkResolution?, isImported: Bool) -> URL? {
        guard let address = resolution?.automaticArtworkResolution?.url else { return nil }
        return isImported ? trustedArtworkURL(address) : URL(string: address)
    }

    /// Artwork as it may leave or enter this Mac: never the path of a file.
    static func portableArtwork(_ resolution: ArtworkResolution?) -> ArtworkResolution? {
        guard let resolution, webURL(resolution.url) != nil else { return nil }
        return ArtworkResolution(
            url: resolution.url,
            level: resolution.level,
            provider: resolution.provider,
            sourceURL: webLink(resolution.sourceURL)
        )
    }

    /// An image on an unknown host is kept as an address without provenance,
    /// which is never loaded automatically.
    static func importedArtwork(_ resolution: ArtworkResolution?) -> ArtworkResolution? {
        guard let resolution = portableArtwork(resolution) else { return nil }
        return trustedArtworkURL(resolution.url) == nil
            ? .legacy(url: resolution.url, level: resolution.level)
            : resolution
    }

    private static func trustedArtworkURL(_ address: String) -> URL? {
        guard let url = webURL(address), let host = url.host?.lowercased(),
              artworkDomains.contains(where: { host == $0 || host.hasSuffix(".\($0)") }) else {
            return nil
        }
        return url
    }
}

private extension String {
    func cut(to length: Int) -> String {
        String(unicodeScalars.prefix(length))
    }
}

struct SharedMusicEntry: Codable, Identifiable, Equatable {
    /// Values of `apiStatus` and of nameless imported tracks. They are stored
    /// and exported, so they stay in English and are translated when shown.
    static let archivedLocallyStatus = "Archived locally"
    static let importedFromJSPFStatus = "Imported from JSPF"
    static let unknownArtist = "Unknown artist"
    static let unknownTrack = "Unknown track"

    enum EntityKind: String, Codable, CaseIterable, Identifiable {
        case track
        case artist
        case album

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .track: return AppLocalization.string("Track")
            case .artist: return AppLocalization.string("Artist")
            case .album: return AppLocalization.string("Album")
            }
        }
    }

    enum Direction: String, Codable, CaseIterable, Identifiable {
        case sent
        case received
        case imported

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .sent: return AppLocalization.string("Sent")
            case .received: return AppLocalization.string("Received")
            case .imported: return AppLocalization.string("Imported")
            }
        }
    }

    enum Source: String, Codable {
        case appLocal
        case legacyServiceImport = "legacyCompatibilityAttempt"
        case webImport
        case fileImport

        var displayName: String {
            switch self {
            case .appLocal: return AppLocalization.string("Local")
            case .legacyServiceImport: return AppLocalization.string("Legacy import")
            case .webImport: return AppLocalization.string("Web import")
            case .fileImport: return AppLocalization.string("File import")
            }
        }
    }

    var id: UUID
    var ownerUsername: String
    var direction: Direction
    var source: Source
    var entityKind: EntityKind
    var artist: String
    var track: String?
    var album: String?
    var recipients: [String]
    var sender: String?
    var message: String?
    var isPublic: Bool
    var compatibilityURL: String?
    var musicBrainzArtistID: String?
    var musicBrainzRecordingID: String?
    var musicBrainzReleaseID: String?
    var artworkResolution: ArtworkResolution?
    var createdAt: Date
    var sentAt: Date?
    var receivedAt: Date?
    var apiStatus: String?

    /// Compatibility accessor for existing vault UI and JSPF export. The
    /// persisted source of truth is the typed resolution above.
    var imageURL: String? {
        artworkResolution?.automaticArtworkResolution?.url
    }

    init(
        id: UUID,
        ownerUsername: String,
        direction: Direction,
        source: Source,
        entityKind: EntityKind,
        artist: String,
        track: String?,
        album: String?,
        recipients: [String],
        sender: String?,
        message: String?,
        isPublic: Bool,
        compatibilityURL: String?,
        musicBrainzArtistID: String?,
        musicBrainzRecordingID: String?,
        musicBrainzReleaseID: String?,
        imageURL: String? = nil,
        artworkResolution: ArtworkResolution? = nil,
        createdAt: Date,
        sentAt: Date?,
        receivedAt: Date?,
        apiStatus: String?
    ) {
        self.id = id
        self.ownerUsername = ownerUsername
        self.direction = direction
        self.source = source
        self.entityKind = entityKind
        self.artist = artist
        self.track = track
        self.album = album
        self.recipients = recipients
        self.sender = sender
        self.message = message
        self.isPublic = isPublic
        self.compatibilityURL = compatibilityURL
        self.musicBrainzArtistID = musicBrainzArtistID
        self.musicBrainzRecordingID = musicBrainzRecordingID
        self.musicBrainzReleaseID = musicBrainzReleaseID
        let hasTypedResolution = artworkResolution != nil
        self.artworkResolution = artworkResolution?.automaticArtworkResolution
            ?? (hasTypedResolution ? nil : .legacy(
                url: imageURL,
                level: entityKind == .artist ? .artist : (entityKind == .album ? .album : .track)
            ))
        self.createdAt = createdAt
        self.sentAt = sentAt
        self.receivedAt = receivedAt
        self.apiStatus = apiStatus
    }

    private enum CodingKeys: String, CodingKey {
        case id, ownerUsername, direction, source, entityKind, artist, track, album
        case recipients, sender, message, isPublic, compatibilityURL
        case musicBrainzArtistID, musicBrainzRecordingID, musicBrainzReleaseID
        case imageURL, artworkResolution, createdAt, sentAt, receivedAt, apiStatus
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        ownerUsername = try container.decode(String.self, forKey: .ownerUsername)
        direction = try container.decode(Direction.self, forKey: .direction)
        source = try container.decode(Source.self, forKey: .source)
        entityKind = try container.decode(EntityKind.self, forKey: .entityKind)
        artist = try container.decode(String.self, forKey: .artist)
        track = try container.decodeIfPresent(String.self, forKey: .track)
        album = try container.decodeIfPresent(String.self, forKey: .album)
        recipients = try container.decode([String].self, forKey: .recipients)
        sender = try container.decodeIfPresent(String.self, forKey: .sender)
        message = try container.decodeIfPresent(String.self, forKey: .message)
        isPublic = try container.decode(Bool.self, forKey: .isPublic)
        compatibilityURL = try container.decodeIfPresent(String.self, forKey: .compatibilityURL)
        musicBrainzArtistID = try container.decodeIfPresent(String.self, forKey: .musicBrainzArtistID)
        musicBrainzRecordingID = try container.decodeIfPresent(String.self, forKey: .musicBrainzRecordingID)
        musicBrainzReleaseID = try container.decodeIfPresent(String.self, forKey: .musicBrainzReleaseID)
        let hasTypedResolution = container.contains(.artworkResolution)
        artworkResolution = try container.decodeIfPresent(ArtworkResolution.self, forKey: .artworkResolution)?.persistableArtworkResolution
            ?? (hasTypedResolution ? nil : .legacy(
                url: try container.decodeIfPresent(String.self, forKey: .imageURL),
                level: entityKind == .artist ? .artist : (entityKind == .album ? .album : .track)
            ))
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        sentAt = try container.decodeIfPresent(Date.self, forKey: .sentAt)
        receivedAt = try container.decodeIfPresent(Date.self, forKey: .receivedAt)
        apiStatus = try container.decodeIfPresent(String.self, forKey: .apiStatus)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(ownerUsername, forKey: .ownerUsername)
        try container.encode(direction, forKey: .direction)
        try container.encode(source, forKey: .source)
        try container.encode(entityKind, forKey: .entityKind)
        try container.encode(artist, forKey: .artist)
        try container.encodeIfPresent(track, forKey: .track)
        try container.encodeIfPresent(album, forKey: .album)
        try container.encode(recipients, forKey: .recipients)
        try container.encodeIfPresent(sender, forKey: .sender)
        try container.encodeIfPresent(message, forKey: .message)
        try container.encode(isPublic, forKey: .isPublic)
        try container.encodeIfPresent(compatibilityURL, forKey: .compatibilityURL)
        try container.encodeIfPresent(musicBrainzArtistID, forKey: .musicBrainzArtistID)
        try container.encodeIfPresent(musicBrainzRecordingID, forKey: .musicBrainzRecordingID)
        try container.encodeIfPresent(musicBrainzReleaseID, forKey: .musicBrainzReleaseID)
        try container.encodeIfPresent(artworkResolution, forKey: .artworkResolution)
        try container.encodeIfPresent(imageURL, forKey: .imageURL)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encodeIfPresent(sentAt, forKey: .sentAt)
        try container.encodeIfPresent(receivedAt, forKey: .receivedAt)
        try container.encodeIfPresent(apiStatus, forKey: .apiStatus)
    }

    var title: String {
        switch entityKind {
        case .track:
            return track?.nilIfBlank ?? artist
        case .artist:
            return artist
        case .album:
            return album?.nilIfBlank ?? artist
        }
    }

    var participantSummary: String {
        let joined = recipients.filter { !$0.isBlank }.joined(separator: ", ")
        if let sender = sender?.nilIfBlank, direction != .sent {
            return joined.isEmpty ? sender : "\(sender) -> \(joined)"
        }
        return joined.isEmpty ? ownerUsername : joined
    }

    var apiStatusDisplayName: String {
        switch apiStatus {
        case Self.archivedLocallyStatus:
            return AppLocalization.string("Archived locally")
        case Self.importedFromJSPFStatus:
            return AppLocalization.string("Imported from JSPF")
        default:
            return apiStatus?.nilIfBlank ?? source.displayName
        }
    }

    /// The web page of the entry, or nil when the stored value is not one.
    var sourceURL: String? {
        VaultLinkPolicy.webLink(compatibilityURL)
    }

    var displayArtworkURL: URL? {
        VaultLinkPolicy.displayArtworkURL(artworkResolution, isImported: source != .appLocal)
    }

    var preparedForExport: SharedMusicEntry {
        var copy = self
        copy.compatibilityURL = sourceURL
        copy.artworkResolution = VaultLinkPolicy.portableArtwork(artworkResolution)
        return copy
    }

    var preparedForImport: SharedMusicEntry {
        let name = VaultImportLimits.maximumNameLength
        var copy = self
        copy.artist = artist.cut(to: name)
        copy.track = track?.cut(to: name)
        copy.album = album?.cut(to: name)
        copy.recipients = recipients.prefix(VaultImportLimits.maximumRecipientCount).map { $0.cut(to: name) }
        copy.sender = sender?.cut(to: name)
        copy.message = message?.cut(to: VaultImportLimits.maximumTextLength)
        copy.compatibilityURL = sourceURL
        copy.musicBrainzArtistID = musicBrainzArtistID?.cut(to: name)
        copy.musicBrainzRecordingID = musicBrainzRecordingID?.cut(to: name)
        copy.musicBrainzReleaseID = musicBrainzReleaseID?.cut(to: name)
        copy.artworkResolution = VaultLinkPolicy.importedArtwork(artworkResolution)
        copy.apiStatus = apiStatus?.cut(to: name)
        return copy
    }
}

struct ObsessionEntry: Codable, Identifiable, Equatable {
    enum Source: String, Codable {
        case userCaptured
        case webImport
        case manualImport
        case listenBrainzPin

        var displayName: String {
            switch self {
            case .userCaptured: return AppLocalization.string("Local")
            case .webImport: return AppLocalization.string("Web import")
            case .manualImport: return AppLocalization.string("File import")
            case .listenBrainzPin: return AppLocalization.string("ListenBrainz pin")
            }
        }
    }

    var id: UUID
    var ownerUsername: String
    var artist: String
    var track: String
    var album: String?
    var note: String?
    var artworkResolution: ArtworkResolution?
    var compatibilityURL: String?
    var musicBrainzArtistID: String?
    var musicBrainzRecordingID: String?
    var musicBrainzReleaseID: String?
    var firstSeenAt: Date
    var setAt: Date?
    var endedAt: Date?
    var rankMarker: String?
    var source: Source

    var imageURL: String? {
        artworkResolution?.automaticArtworkResolution?.url
    }

    init(
        id: UUID,
        ownerUsername: String,
        artist: String,
        track: String,
        album: String?,
        note: String?,
        imageURL: String? = nil,
        artworkResolution: ArtworkResolution? = nil,
        compatibilityURL: String?,
        musicBrainzArtistID: String?,
        musicBrainzRecordingID: String?,
        musicBrainzReleaseID: String?,
        firstSeenAt: Date,
        setAt: Date?,
        endedAt: Date?,
        rankMarker: String?,
        source: Source
    ) {
        self.id = id
        self.ownerUsername = ownerUsername
        self.artist = artist
        self.track = track
        self.album = album
        self.note = note
        let hasTypedResolution = artworkResolution != nil
        self.artworkResolution = artworkResolution?.persistableArtworkResolution
            ?? (hasTypedResolution ? nil : .legacy(url: imageURL, level: .track))
        self.compatibilityURL = compatibilityURL
        self.musicBrainzArtistID = musicBrainzArtistID
        self.musicBrainzRecordingID = musicBrainzRecordingID
        self.musicBrainzReleaseID = musicBrainzReleaseID
        self.firstSeenAt = firstSeenAt
        self.setAt = setAt
        self.endedAt = endedAt
        self.rankMarker = rankMarker
        self.source = source
    }

    private enum CodingKeys: String, CodingKey {
        case id, ownerUsername, artist, track, album, note, imageURL, artworkResolution
        case compatibilityURL, musicBrainzArtistID, musicBrainzRecordingID, musicBrainzReleaseID
        case firstSeenAt, setAt, endedAt, rankMarker, source
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        ownerUsername = try container.decode(String.self, forKey: .ownerUsername)
        artist = try container.decode(String.self, forKey: .artist)
        track = try container.decode(String.self, forKey: .track)
        album = try container.decodeIfPresent(String.self, forKey: .album)
        note = try container.decodeIfPresent(String.self, forKey: .note)
        let hasTypedResolution = container.contains(.artworkResolution)
        artworkResolution = try container.decodeIfPresent(ArtworkResolution.self, forKey: .artworkResolution)?.persistableArtworkResolution
            ?? (hasTypedResolution ? nil : .legacy(url: try container.decodeIfPresent(String.self, forKey: .imageURL), level: .track))
        compatibilityURL = try container.decodeIfPresent(String.self, forKey: .compatibilityURL)
        musicBrainzArtistID = try container.decodeIfPresent(String.self, forKey: .musicBrainzArtistID)
        musicBrainzRecordingID = try container.decodeIfPresent(String.self, forKey: .musicBrainzRecordingID)
        musicBrainzReleaseID = try container.decodeIfPresent(String.self, forKey: .musicBrainzReleaseID)
        firstSeenAt = try container.decode(Date.self, forKey: .firstSeenAt)
        setAt = try container.decodeIfPresent(Date.self, forKey: .setAt)
        endedAt = try container.decodeIfPresent(Date.self, forKey: .endedAt)
        rankMarker = try container.decodeIfPresent(String.self, forKey: .rankMarker)
        source = try container.decode(Source.self, forKey: .source)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(ownerUsername, forKey: .ownerUsername)
        try container.encode(artist, forKey: .artist)
        try container.encode(track, forKey: .track)
        try container.encodeIfPresent(album, forKey: .album)
        try container.encodeIfPresent(note, forKey: .note)
        try container.encodeIfPresent(artworkResolution, forKey: .artworkResolution)
        try container.encodeIfPresent(imageURL, forKey: .imageURL)
        try container.encodeIfPresent(compatibilityURL, forKey: .compatibilityURL)
        try container.encodeIfPresent(musicBrainzArtistID, forKey: .musicBrainzArtistID)
        try container.encodeIfPresent(musicBrainzRecordingID, forKey: .musicBrainzRecordingID)
        try container.encodeIfPresent(musicBrainzReleaseID, forKey: .musicBrainzReleaseID)
        try container.encode(firstSeenAt, forKey: .firstSeenAt)
        try container.encodeIfPresent(setAt, forKey: .setAt)
        try container.encodeIfPresent(endedAt, forKey: .endedAt)
        try container.encodeIfPresent(rankMarker, forKey: .rankMarker)
        try container.encode(source, forKey: .source)
    }

    /// The web page of the entry, or nil when the stored value is not one.
    var sourceURL: String? {
        VaultLinkPolicy.webLink(compatibilityURL)
    }

    var displayArtworkURL: URL? {
        VaultLinkPolicy.displayArtworkURL(
            artworkResolution,
            isImported: source == .manualImport || source == .webImport
        )
    }

    var preparedForExport: ObsessionEntry {
        var copy = self
        copy.compatibilityURL = sourceURL
        copy.artworkResolution = VaultLinkPolicy.portableArtwork(artworkResolution)
        return copy
    }

    var preparedForImport: ObsessionEntry {
        let name = VaultImportLimits.maximumNameLength
        var copy = self
        copy.artist = artist.cut(to: name)
        copy.track = track.cut(to: name)
        copy.album = album?.cut(to: name)
        copy.note = note?.cut(to: VaultImportLimits.maximumTextLength)
        copy.compatibilityURL = sourceURL
        copy.musicBrainzArtistID = musicBrainzArtistID?.cut(to: name)
        copy.musicBrainzRecordingID = musicBrainzRecordingID?.cut(to: name)
        copy.musicBrainzReleaseID = musicBrainzReleaseID?.cut(to: name)
        copy.rankMarker = rankMarker?.cut(to: name)
        copy.artworkResolution = VaultLinkPolicy.importedArtwork(artworkResolution)
        return copy
    }
}

struct SharedMusicVaultBundle: Codable, Equatable {
    static let schemaName = "org.openmusic.listenscrobbler.shared"
    static let legacySchemaName = "org.listenscrobbler.shared"

    var schema: String
    var schemaVersion: Int
    var exportedBy: String
    var ownerUsername: String
    var exportedAt: Date
    var records: [SharedMusicEntry]

    init(ownerUsername: String, records: [SharedMusicEntry]) {
        self.schema = Self.schemaName
        self.schemaVersion = 1
        self.exportedBy = "ListenScrobbler"
        self.ownerUsername = ownerUsername
        self.exportedAt = Date()
        self.records = records
    }
}

struct ObsessionVaultBundle: Codable, Equatable {
    static let schemaName = "org.openmusic.listenscrobbler.obsessions"
    static let legacySchemaName = "org.listenscrobbler.obsessions"

    var schema: String
    var schemaVersion: Int
    var exportedBy: String
    var ownerUsername: String
    var exportedAt: Date
    var records: [ObsessionEntry]

    init(ownerUsername: String, records: [ObsessionEntry]) {
        self.schema = Self.schemaName
        self.schemaVersion = 1
        self.exportedBy = "ListenScrobbler"
        self.ownerUsername = ownerUsername
        self.exportedAt = Date()
        self.records = records
    }
}

extension String {
    var isBlank: Bool {
        trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var nilIfBlank: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

struct OpenPlaylistBundle: Codable, Equatable {
    var playlist: OpenPlaylistJSPF
}

struct OpenPlaylistJSPF: Codable, Equatable {
    var title: String
    var creator: String
    var annotation: String?
    var identifier: String?
    var date: Date
    var track: [OpenPlaylistTrack]
    var `extension`: [String: OpenPlaylistExtensionPayload]?
}

struct OpenPlaylistTrack: Codable, Equatable {
    var identifier: String?
    var title: String?
    var creator: String?
    var album: String?
    var annotation: String?
    var image: String?
    var duration: Int?
    var `extension`: [String: OpenPlaylistExtensionPayload]?
}

struct OpenPlaylistExtensionPayload: Codable, Equatable {
    var artistMbid: String?
    var recordingMbid: String?
    var releaseMbid: String?
    var publicFlag: Bool?

    enum CodingKeys: String, CodingKey {
        case artistMbid = "artist_mbid"
        case recordingMbid = "recording_mbid"
        case releaseMbid = "release_mbid"
        case publicFlag = "public"
    }
}

// Playlists written by other applications leave out fields, use a list of
// identifiers as the JSPF specification does, and carry their own extensions.
// Only a missing track list makes a playlist unusable.
extension OpenPlaylistJSPF {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = (try? container.decode(String.self, forKey: .title)) ?? ""
        creator = (try? container.decode(String.self, forKey: .creator)) ?? ""
        annotation = try? container.decode(String.self, forKey: .annotation)
        identifier = try? container.decode(String.self, forKey: .identifier)
        date = (try? container.decode(Date.self, forKey: .date))
            ?? (try? container.decode(String.self, forKey: .date)).flatMap(Self.dateWithFractionalSeconds)
            ?? Date()
        track = try container.decode([OpenPlaylistTrack].self, forKey: .track)
        self.extension = OpenPlaylistExtensionPayload.readable(in: container, forKey: .extension)
    }

    private static func dateWithFractionalSeconds(_ string: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: string)
    }
}

extension OpenPlaylistTrack {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        identifier = (try? container.decode(String.self, forKey: .identifier))
            ?? (try? container.decode([String].self, forKey: .identifier))?.first
        title = try? container.decode(String.self, forKey: .title)
        creator = try? container.decode(String.self, forKey: .creator)
        album = try? container.decode(String.self, forKey: .album)
        annotation = try? container.decode(String.self, forKey: .annotation)
        image = try? container.decode(String.self, forKey: .image)
        duration = try? container.decode(Int.self, forKey: .duration)
        self.extension = OpenPlaylistExtensionPayload.readable(in: container, forKey: .extension)
    }
}

private extension OpenPlaylistExtensionPayload {
    static func readable<Key: CodingKey>(
        in container: KeyedDecodingContainer<Key>,
        forKey key: Key
    ) -> [String: OpenPlaylistExtensionPayload]? {
        (try? container.decode([String: LossyDecodable<OpenPlaylistExtensionPayload>].self, forKey: key))?
            .compactMapValues(\.value)
    }
}

/// Lets one unreadable element be skipped instead of failing its whole list.
struct LossyDecodable<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: Decoder) throws {
        value = try? Value(from: decoder)
    }
}
