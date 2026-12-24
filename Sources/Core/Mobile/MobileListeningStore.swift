import Combine
import Foundation
import OSLog

protocol MobileListenBrainzClient {
    func update(settings: ListenBrainzSettings, token: String?) throws
    func clear()
    func validate() async throws -> ListenBrainzValidation
    func validate(token: String, baseURL: URL) async throws -> ListenBrainzValidation
    func fetchRecentListens(username: String, count: Int) async throws -> [ListenBrainzListen]
    func fetchListens(username: String, during period: ClosedRange<Date>, count: Int) async throws -> [ListenBrainzListen]
    func fetchCurrentPin(username: String) async throws -> ListenBrainzPinnedRecording?
    func deleteListen(listenedAt: Date, recordingMsid: String) async throws
    func loveRecording(recordingMbid: String) async throws
    func loveRecording(recordingMsid: String) async throws
    func unloveRecording(recordingMbid: String) async throws
    func unloveRecording(recordingMsid: String) async throws
    func pinRecording(recordingMbid: String, blurb: String?, pinnedUntil: Date?) async throws
    func pinRecording(recordingMsid: String, blurb: String?, pinnedUntil: Date?) async throws
    func unpinCurrentRecording() async throws
    func fetchStatsSnapshot(username: String, range: ListenBrainzStatsRange, count: Int) async throws -> ListenBrainzStatsSnapshot
    func fetchRecommendedRecordings(username: String, count: Int, offset: Int) async throws -> [ListenBrainzRecommendedRecording]
    func fetchSimilarArtists(
        seedArtistMBID: String,
        mode: ListenBrainzSimilarityMode,
        maxSimilarArtists: Int,
        maxRecordingsPerArtist: Int,
        popularityRange: ClosedRange<Int>
    ) async throws -> [ListenBrainzSimilarArtist]
    func fetchFollowers(username: String) async throws -> [String]
    func fetchFollowing(username: String) async throws -> [String]
    func fetchSimilarUsers(username: String, count: Int) async throws -> [ListenBrainzSimilarUser]
    func fetchSocialListenActivity(usernames: [String], countPerUser: Int) async throws -> [ListenBrainzSocialListen]
    func submitListenReportingFailure(_ track: Track) async throws
}

extension ListenBrainzService: MobileListenBrainzClient {}

protocol MobileOpenMetadataClient {
    func lookup(track: String?, artist: String, release: String?) async throws -> OpenMusicEntityDetails
    func search(query: String, kind: OpenMusicSearchKind, limit: Int) async throws -> [OpenMusicSearchResult]
}

extension MusicBrainzService: MobileOpenMetadataClient {}

public struct MobileListenSummary: Identifiable, Equatable {
    public let id: String
    public let trackName: String
    public let artistName: String
    public let releaseName: String?
    public let listenedAt: Date?
    public let artworkResolution: ArtworkResolution?
    public let recordingMBID: String?
    public let recordingMSID: String?
    public let artistMBID: String?
    public let releaseMBID: String?

    public var imageURL: String? {
        artworkResolution?.automaticArtworkResolution?.url
    }

    public init(
        id: String,
        trackName: String,
        artistName: String,
        releaseName: String?,
        listenedAt: Date?,
        imageURL: String? = nil,
        artworkResolution: ArtworkResolution? = nil,
        recordingMBID: String?,
        recordingMSID: String?,
        artistMBID: String?,
        releaseMBID: String?
    ) {
        self.id = id
        self.trackName = trackName
        self.artistName = artistName
        self.releaseName = releaseName
        self.listenedAt = listenedAt
        self.artworkResolution = artworkResolution
            ?? .legacy(url: imageURL, level: .track, provider: .listenBrainz)
        self.recordingMBID = recordingMBID
        self.recordingMSID = recordingMSID
        self.artistMBID = artistMBID
        self.releaseMBID = releaseMBID
    }

    func replacingArtworkResolution(_ resolution: ArtworkResolution) -> MobileListenSummary {
        MobileListenSummary(
            id: id,
            trackName: trackName,
            artistName: artistName,
            releaseName: releaseName,
            listenedAt: listenedAt,
            artworkResolution: resolution,
            recordingMBID: recordingMBID,
            recordingMSID: recordingMSID,
            artistMBID: artistMBID,
            releaseMBID: releaseMBID
        )
    }
}

public struct MobilePinnedRecording: Identifiable, Equatable {
    public let id: Int
    public let recordingMBID: String?
    public let recordingMSID: String?
    public let trackName: String
    public let artistName: String
    public let blurb: String?
}

public enum MobileMusicEntityKind: String, Equatable, Hashable {
    case track
    case release
    case artist

    public var title: String {
        switch self {
        case .track: return AppLocalization.string("Song")
        case .release: return AppLocalization.string("Release")
        case .artist: return AppLocalization.string("Artist")
        }
    }

    public var symbolName: String {
        switch self {
        case .track: return "music.note"
        case .release: return "opticaldisc"
        case .artist: return "person.wave.2"
        }
    }
}

public struct MobileMusicDetailSeed: Identifiable, Equatable, Hashable {
    public let id: String
    public let kind: MobileMusicEntityKind
    public let trackName: String?
    public let artistName: String
    public let releaseName: String?
    public let recordingMBID: String?
    public let recordingMSID: String?
    public let artistMBID: String?
    public let releaseMBID: String?
    public let artworkResolution: ArtworkResolution?

    public var imageURL: String? {
        artworkResolution?.automaticArtworkResolution?.url
    }

    public init(
        kind: MobileMusicEntityKind,
        trackName: String? = nil,
        artistName: String,
        releaseName: String? = nil,
        recordingMBID: String? = nil,
        recordingMSID: String? = nil,
        artistMBID: String? = nil,
        releaseMBID: String? = nil,
        imageURL: String? = nil,
        artworkResolution: ArtworkResolution? = nil
    ) {
        let normalizedTrackName = trackName?.nilIfBlank
        let normalizedArtistName = artistName.nilIfBlank ?? AppLocalization.string("Unknown artist")
        let normalizedReleaseName = releaseName?.nilIfBlank
        let normalizedRecordingMBID = recordingMBID?.nilIfBlank
        let normalizedRecordingMSID = recordingMSID?.nilIfBlank
        let normalizedArtistMBID = artistMBID?.nilIfBlank
        let normalizedReleaseMBID = releaseMBID?.nilIfBlank
        let normalizedImageURL = imageURL?.nilIfBlank

        self.kind = kind
        self.trackName = normalizedTrackName
        self.artistName = normalizedArtistName
        self.releaseName = normalizedReleaseName
        self.recordingMBID = normalizedRecordingMBID
        self.recordingMSID = normalizedRecordingMSID
        self.artistMBID = normalizedArtistMBID
        self.releaseMBID = normalizedReleaseMBID
        self.artworkResolution = artworkResolution
            ?? .legacy(
                url: normalizedImageURL,
                level: kind == .artist ? .artist : (kind == .release ? .album : .track)
            )
        let idParts: [String?] = [
            kind.rawValue,
            normalizedRecordingMBID,
            normalizedRecordingMSID,
            normalizedArtistMBID,
            normalizedReleaseMBID,
            normalizedTrackName,
            normalizedArtistName,
            normalizedReleaseName
        ]
        self.id = idParts
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "|")
    }

    public var displayTitle: String {
        switch kind {
        case .track:
            return trackName ?? releaseName ?? artistName
        case .release:
            return releaseName ?? trackName ?? artistName
        case .artist:
            return artistName
        }
    }
}

public struct MobileOpenMusicLink: Identifiable, Equatable {
    public let id: String
    public let title: String
    public let url: URL
}

public struct MobileMusicDetail: Equatable {
    public let seed: MobileMusicDetailSeed
    public let trackName: String?
    public let artistName: String
    public let releaseName: String?
    public let recordingMBID: String?
    public let recordingMSID: String?
    public let artistMBID: String?
    public let releaseMBID: String?
    public let artworkResolution: ArtworkResolution?
    public let artistArtworkResolution: ArtworkResolution?

    public var imageURL: String? {
        artworkResolution?.automaticArtworkResolution?.url
    }

    public var artistImageURL: String? {
        artistArtworkResolution?.automaticArtworkResolution?.url
    }
    public let artistSummary: String?
    public let artistSummaryURL: URL?
    public let artistSummaryLanguageCode: String?
    public let disambiguation: String?
    public let country: String?
    public let type: String?
    public let tags: [String]
    public let links: [MobileOpenMusicLink]
    public let fetchedAt: Date
}

public enum MobileDiscoverySearchScope: String, CaseIterable, Identifiable {
    case tracks
    case artists
    case releases

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .tracks: return AppLocalization.string("Songs")
        case .artists: return AppLocalization.string("Artists")
        case .releases: return AppLocalization.string("Releases")
        }
    }

    public var symbolName: String {
        switch self {
        case .tracks: return "music.note"
        case .artists: return "person.wave.2"
        case .releases: return "opticaldisc"
        }
    }
}

public struct MobileDiscoverySearchResult: Identifiable, Equatable {
    public let id: String
    public let scope: MobileDiscoverySearchScope
    public let title: String
    public let subtitle: String?
    public let detail: String?
    public let seed: MobileMusicDetailSeed
}

public struct MobileRadioSeed: Identifiable, Equatable {
    public let id: String
    public let artistName: String
    public let artistMBID: String?
}

public struct MobileRadioQueueItem: Identifiable, Equatable {
    public let id: String
    public let title: String
    public let artistName: String?
    public let releaseName: String?
    public let score: Double
    public let seed: MobileMusicDetailSeed
}

public struct MobileRadioArtist: Identifiable, Equatable {
    public let id: String
    public let name: String
    public let totalListenCount: Int
}

public enum MobileStatsRange: String, CaseIterable, Identifiable {
    case week
    case month
    case year
    case allTime

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .week: return AppLocalization.string("Week")
        case .month: return AppLocalization.string("Month")
        case .year: return AppLocalization.string("Year")
        case .allTime: return AppLocalization.string("All Time")
        }
    }
}

public struct MobileArtistStat: Identifiable, Equatable {
    public let id: String
    public let name: String
    public let listenCount: Int
    public let artistMBID: String?
}

public struct MobileRecordingStat: Identifiable, Equatable {
    public let id: String
    public let trackName: String
    public let artistName: String
    public let releaseName: String?
    public let listenCount: Int
}

public struct MobileReleaseStat: Identifiable, Equatable {
    public let id: String
    public let name: String
    public let artistName: String
    public let listenCount: Int
}

public struct MobileStatsSnapshot: Equatable {
    public let username: String
    public let range: MobileStatsRange
    public let totalListenCount: Int?
    public let topArtists: [MobileArtistStat]
    public let topReleases: [MobileReleaseStat]
    public let topRecordings: [MobileRecordingStat]
    public let fetchedAt: Date
}

public struct MobileRecommendedRecording: Identifiable, Equatable {
    public let id: String
    public let recordingMBID: String
    public let title: String
    public let artistName: String?
    public let releaseName: String?
    public let score: Double
}

public struct MobileSimilarUser: Identifiable, Equatable {
    public let id: String
    public let userName: String
    public let similarityScore: Double
}

public struct MobileSocialListen: Identifiable, Equatable {
    public let id: String
    public let userName: String
    public let trackName: String
    public let artistName: String
    public let releaseName: String?
    public let listenedAt: Date?
}

public struct MobileSocialSnapshot: Equatable {
    public let followers: [String]
    public let following: [String]
    public let similarUsers: [MobileSimilarUser]
    public let neighborListens: [MobileSocialListen]
    public let fetchedAt: Date
}

public struct MobileScrobbleSourceMetadata: Codable, Equatable {
    public let mediaPlayer: String?
    public let musicService: String?
    public let musicServiceName: String?
    public let originURL: String?
    public let spotifyID: String?
    public let durationPlayed: TimeInterval?
    public let originalSubmissionClient: String?

    public init(
        mediaPlayer: String? = nil,
        musicService: String? = nil,
        musicServiceName: String? = nil,
        originURL: String? = nil,
        spotifyID: String? = nil,
        durationPlayed: TimeInterval? = nil,
        originalSubmissionClient: String? = nil
    ) {
        self.mediaPlayer = mediaPlayer
        self.musicService = musicService
        self.musicServiceName = musicServiceName
        self.originURL = originURL
        self.spotifyID = spotifyID
        self.durationPlayed = durationPlayed
        self.originalSubmissionClient = originalSubmissionClient
    }
}

public struct MobileScrobbleCandidate: Codable, Equatable {
    public let title: String
    public let artist: String
    public let album: String?
    public let duration: TimeInterval
    public let listenedAt: Date
    /// When playback started, if the source knows it.
    public let startedAt: Date?
    public let source: String
    public let sourceMetadata: MobileScrobbleSourceMetadata?

    public init(
        title: String,
        artist: String,
        album: String?,
        duration: TimeInterval,
        listenedAt: Date,
        startedAt: Date? = nil,
        source: String,
        sourceMetadata: MobileScrobbleSourceMetadata? = nil
    ) {
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.listenedAt = listenedAt
        self.startedAt = startedAt
        self.source = source
        self.sourceMetadata = sourceMetadata
    }
}

@MainActor
public final class MobileListeningStore: ObservableObject {
    /// Whether an account is signed in. A request that fails for a passing
    /// reason is reported in `connectionIssue` and does not change this.
    public enum ConnectionState: Equatable {
        case disconnected
        case connected(username: String)
        case loading
        /// Connecting failed, or ListenBrainz refused the saved token.
        case failed(String)

        public var statusText: String {
            switch self {
            case .disconnected:
                return AppLocalization.string("Connect ListenBrainz")
            case let .connected(username):
                return AppLocalization.localizedStringWithFormat(AppLocalization.string("%@ on ListenBrainz"), username)
            case .loading:
                return AppLocalization.string("Loading ListenBrainz")
            case let .failed(message):
                return message
            }
        }
    }

    @Published public private(set) var connectionState: ConnectionState
    /// Why the last refresh or reconnection attempt failed, while signed in.
    @Published public private(set) var connectionIssue: String?
    @Published public private(set) var recentListens: [MobileListenSummary] = []
    @Published public private(set) var currentPin: MobilePinnedRecording?
    @Published public private(set) var statsSnapshot: MobileStatsSnapshot?
    @Published public private(set) var statsStatus = AppLocalization.string("Connect ListenBrainz to load stats")
    @Published public private(set) var recommendedRecordings: [MobileRecommendedRecording] = []
    @Published public private(set) var recommendationsStatus = AppLocalization.string("Connect ListenBrainz to load recommendations")
    @Published public private(set) var socialSnapshot: MobileSocialSnapshot?
    @Published public private(set) var socialStatus = AppLocalization.string("Connect ListenBrainz to load social activity")
    @Published public private(set) var searchResults: [MobileDiscoverySearchResult] = []
    @Published public private(set) var searchStatus = AppLocalization.string("Search MusicBrainz for songs, artists, and releases")
    @Published public private(set) var radioQueue: [MobileRadioQueueItem] = []
    @Published public private(set) var radioArtists: [MobileRadioArtist] = []
    @Published public private(set) var radioStatus = AppLocalization.string("Load a recommendation radio queue")
    @Published public private(set) var listenActionStatus = ""
    @Published public private(set) var isRefreshing = false
    @Published public private(set) var isRefreshingStats = false
    @Published public private(set) var isRefreshingRecommendations = false
    @Published public private(set) var isRefreshingSocial = false
    @Published public private(set) var isSearching = false
    @Published public private(set) var isRefreshingRadio = false
    @Published public private(set) var isUpdatingListenAction = false

    private let settingsStore: ListenBrainzSettingsStore
    private let listenBrainz: MobileListenBrainzClient
    private let openMetadata: MobileOpenMetadataClient
    private let widgetSnapshotStore: MobileWidgetSnapshotStore
    private let pendingScrobbleStore: MobilePendingScrobbleStoring
    private let automaticallyHydratesArtwork: Bool
    private var artworkHydrationTask: Task<Void, Never>?
    /// Changes when the user connects or disconnects, so a request started
    /// before that cannot bring the previous account's data back.
    private var session = 0
    private var statsRequest = 0
    private var searchRequest = 0
    private var listensLoadedAt: Date?
    private var hasLoadedRecommendations = false
    private let logger = Logger(subsystem: "org.listenscrobbler.app.ios", category: "listenbrainz")

    public convenience init() {
        let settingsStore = ListenBrainzSettingsStore()
        self.init(
            settingsStore: settingsStore,
            listenBrainz: ListenBrainzService(settingsStore: settingsStore),
            openMetadata: MusicBrainzService(),
            widgetSnapshotStore: MobileWidgetSnapshotStore(),
            pendingScrobbleStore: MobilePendingScrobbleStore(),
            automaticallyHydratesArtwork: true
        )
    }

    init(
        settingsStore: ListenBrainzSettingsStore,
        listenBrainz: MobileListenBrainzClient,
        openMetadata: MobileOpenMetadataClient = MusicBrainzService(),
        widgetSnapshotStore: MobileWidgetSnapshotStore,
        pendingScrobbleStore: MobilePendingScrobbleStoring,
        automaticallyHydratesArtwork: Bool = false
    ) {
        self.settingsStore = settingsStore
        self.listenBrainz = listenBrainz
        self.openMetadata = openMetadata
        self.widgetSnapshotStore = widgetSnapshotStore
        self.pendingScrobbleStore = pendingScrobbleStore
        self.automaticallyHydratesArtwork = automaticallyHydratesArtwork
        let settings = settingsStore.load()
        if let username = Self.nonBlank(settings.username), settingsStore.hasStoredToken() {
            self.connectionState = .connected(username: username)
            logger.info("Mobile listening store restored connected session for user \(username, privacy: .private)")
        } else {
            self.connectionState = .disconnected
            logger.info("Mobile listening store initialized disconnected")
        }
        updateWidgetSnapshot()
    }

    public var configuredUsername: String {
        switch connectionState {
        case let .connected(username):
            return username
        default:
            return settingsStore.load().username ?? ""
        }
    }

    public var hasStoredToken: Bool {
        settingsStore.hasStoredToken()
    }

    /// Returns whether the account is now connected with `token`. When it is
    /// not, an account that was connected before stays connected.
    @discardableResult
    public func connect(token: String, baseURL: URL = URL(string: "https://api.listenbrainz.org")!) async -> Bool {
        guard connectionState != .loading else { return false }
        let previousState = connectionState
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedToken.isEmpty else {
            logger.warning("ListenBrainz connect rejected empty token")
            reportConnectFailure(AppLocalization.string("Paste a ListenBrainz token."), previousState: previousState)
            return false
        }

        logger.info("ListenBrainz connect started")
        session += 1
        let session = session
        let previousSettings = settingsStore.load()
        connectionState = .loading

        let failure: String
        do {
            let validation = try await listenBrainz.validate(token: trimmedToken, baseURL: baseURL)
            guard session == self.session else { return false }

            if validation.isValid, let username = Self.nonBlank(validation.username) {
                try listenBrainz.update(
                    settings: ListenBrainzSettings(
                        isEnabled: true,
                        submitNowPlaying: true,
                        submitListens: true,
                        baseURL: baseURL,
                        username: username
                    ),
                    token: trimmedToken
                )

                if previousSettings.username?.caseInsensitiveCompare(username) != .orderedSame {
                    clearAccountData()
                }
                connectionState = .connected(username: username)
                connectionIssue = nil
                logger.info("ListenBrainz connect succeeded for user \(username, privacy: .private)")
                await refresh()
                await refreshStats()
                await refreshRecommendations()
                await refreshSocial()
                return session == self.session
            }
            logger.error("ListenBrainz token validation failed: \(validation.message, privacy: .private)")
            failure = validation.message
        } catch {
            logger.error("ListenBrainz connect failed: \(Self.kind(of: error), privacy: .public) \(error.localizedDescription, privacy: .private)")
            guard session == self.session else { return false }
            failure = error.localizedDescription
        }

        reportConnectFailure(failure, previousState: previousState)
        return false
    }

    private func reportConnectFailure(_ message: String, previousState: ConnectionState) {
        if case .connected = previousState {
            connectionState = previousState
            connectionIssue = message
        } else {
            connectionState = .failed(message)
            connectionIssue = nil
        }
        updateWidgetSnapshot()
    }

    public func disconnect() {
        logger.info("ListenBrainz disconnect requested")
        session += 1
        listenBrainz.clear()
        clearAccountData()
        connectionState = .disconnected
        connectionIssue = nil
        updateWidgetSnapshot()
    }

    private func clearAccountData() {
        artworkHydrationTask?.cancel()
        artworkHydrationTask = nil
        recentListens = []
        listensLoadedAt = nil
        currentPin = nil
        statsSnapshot = nil
        statsStatus = AppLocalization.string("Connect ListenBrainz to load stats")
        recommendedRecordings = []
        hasLoadedRecommendations = false
        recommendationsStatus = AppLocalization.string("Connect ListenBrainz to load recommendations")
        socialSnapshot = nil
        socialStatus = AppLocalization.string("Connect ListenBrainz to load social activity")
        searchResults = []
        searchStatus = AppLocalization.string("Search MusicBrainz for songs, artists, and releases")
        radioQueue = []
        radioArtists = []
        radioStatus = AppLocalization.string("Load a recommendation radio queue")
        listenActionStatus = ""
        widgetSnapshotStore.clear()
    }

    public func refresh() async {
        if case .failed = connectionState, hasStoredToken {
            await restoreConnection()
        }
        guard case let .connected(username) = connectionState else {
            updateWidgetSnapshot()
            return
        }

        artworkHydrationTask?.cancel()
        artworkHydrationTask = nil
        logger.info("ListenBrainz refresh started for user \(username, privacy: .private)")
        let session = session
        isRefreshing = true
        defer { isRefreshing = false }

        do {
            async let listens = listenBrainz.fetchRecentListens(username: username, count: 25)
            async let pin = listenBrainz.fetchCurrentPin(username: username)

            let loadedListens = try await listens.map(MobileListenSummary.init(listen:))
            guard session == self.session else { return }
            recentListens = loadedListens
            listensLoadedAt = .now
            let loadedPin = try await pin.map(MobilePinnedRecording.init(pin:))
            guard session == self.session else { return }
            currentPin = loadedPin
            connectionIssue = nil
            updateWidgetSnapshot()
            logger.info("ListenBrainz refresh succeeded with \(self.recentListens.count, privacy: .public) recent listens; pin present: \(self.currentPin != nil, privacy: .public)")
            scheduleRecentListenArtworkHydration(loadedListens)
        } catch {
            // Leaving the screen cancels a pull to refresh; that is no failure.
            guard session == self.session, !Self.isCancellation(error) else { return }
            logger.error("ListenBrainz refresh failed: \(Self.kind(of: error), privacy: .public) \(error.localizedDescription, privacy: .private)")
            connectionIssue = error.localizedDescription
            noteRejectedToken(error)
            updateWidgetSnapshot()
        }
    }

    /// Asks ListenBrainz again after it refused the saved token: it also does
    /// that while an account is paused or has no confirmed email address.
    private func restoreConnection() async {
        let session = session
        do {
            let validation = try await listenBrainz.validate()
            guard session == self.session,
                  validation.isValid,
                  let username = Self.nonBlank(validation.username) else { return }
            connectionState = .connected(username: username)
        } catch {
            logger.error("ListenBrainz still refuses the saved token: \(Self.kind(of: error), privacy: .public)")
        }
    }

    /// Only a refused or missing token ends the connection.
    private func noteRejectedToken(_ error: Error) {
        switch error {
        case ListenBrainzError.invalidToken, ListenBrainzError.missingToken:
            connectionState = .failed(
                AppLocalization.string("ListenBrainz did not accept the saved token. Connect again with a new token.")
            )
            connectionIssue = nil
            updateWidgetSnapshot()
        default:
            break
        }
    }

    private static func isCancellation(_ error: Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled || Task.isCancelled
    }

    /// A category for the log. The full message can quote a username or track.
    private static func kind(of error: Error) -> String {
        switch error {
        case ListenBrainzError.missingToken: return "missingToken"
        case ListenBrainzError.invalidToken: return "invalidToken"
        case ListenBrainzError.invalidResponse: return "invalidResponse"
        case ListenBrainzError.cannotCheckToken: return "cannotCheckToken"
        case ListenBrainzError.rateLimited: return "rateLimited"
        case ListenBrainzError.api: return "api"
        case ListenBrainzError.transport: return "transport"
        default: return String(describing: type(of: error))
        }
    }

    public func deleteListen(_ listen: MobileListenSummary) async -> Bool {
        guard let listenedAt = listen.listenedAt,
              let recordingMSID = Self.nonBlank(listen.recordingMSID) else {
            logger.error("ListenBrainz listen delete skipped because identity is missing")
            return false
        }

        logger.info("ListenBrainz listen delete requested for \(listen.trackName, privacy: .private)")
        do {
            try await listenBrainz.deleteListen(listenedAt: listenedAt, recordingMsid: recordingMSID)
            recentListens.removeAll { $0.id == listen.id }
            updateWidgetSnapshot()
            return true
        } catch {
            logger.error("ListenBrainz listen delete failed: \(Self.kind(of: error), privacy: .public) \(error.localizedDescription, privacy: .private)")
            listenActionStatus = AppLocalization.localizedStringWithFormat(AppLocalization.string("Could not delete %@"), listen.trackName)
            noteRejectedToken(error)
            return false
        }
    }

    public func love(_ seed: MobileMusicDetailSeed) async -> Bool {
        await submitFeedback(seed: seed, love: true)
    }

    public func unlove(_ seed: MobileMusicDetailSeed) async -> Bool {
        await submitFeedback(seed: seed, love: false)
    }

    public func loveListen(_ listen: MobileListenSummary) async -> Bool {
        await love(MobileMusicDetailSeed(listen: listen))
    }

    public func unloveListen(_ listen: MobileListenSummary) async -> Bool {
        await unlove(MobileMusicDetailSeed(listen: listen))
    }

    public func pin(_ seed: MobileMusicDetailSeed, blurb: String? = nil) async -> Bool {
        guard hasStoredToken else {
            listenActionStatus = AppLocalization.string("Connect ListenBrainz to pin recordings")
            return false
        }

        let recordingMBID = Self.nonBlank(seed.recordingMBID)
        let recordingMSID = Self.nonBlank(seed.recordingMSID)
        guard recordingMBID != nil || recordingMSID != nil else {
            listenActionStatus = AppLocalization.string("Missing recording identity for pin")
            return false
        }

        isUpdatingListenAction = true
        listenActionStatus = AppLocalization.localizedStringWithFormat(AppLocalization.string("Pinning %@"), seed.displayTitle)
        defer { isUpdatingListenAction = false }

        do {
            // ListenBrainz replaces the active pin by itself. Removing it first
            // would lose it if this request fails.
            if let recordingMBID {
                try await listenBrainz.pinRecording(recordingMbid: recordingMBID, blurb: blurb, pinnedUntil: nil)
            } else if let recordingMSID {
                try await listenBrainz.pinRecording(recordingMsid: recordingMSID, blurb: blurb, pinnedUntil: nil)
            }
            await refresh()
            listenActionStatus = AppLocalization.localizedStringWithFormat(AppLocalization.string("Pinned %@"), seed.displayTitle)
            return true
        } catch {
            logger.error("ListenBrainz pin failed: \(Self.kind(of: error), privacy: .public) \(error.localizedDescription, privacy: .private)")
            listenActionStatus = AppLocalization.localizedStringWithFormat(AppLocalization.string("Could not pin %@"), seed.displayTitle)
            noteRejectedToken(error)
            return false
        }
    }

    public func pinListen(_ listen: MobileListenSummary) async -> Bool {
        await pin(MobileMusicDetailSeed(listen: listen))
    }

    public func unpinCurrent() async -> Bool {
        guard hasStoredToken else {
            listenActionStatus = AppLocalization.string("Connect ListenBrainz to remove pins")
            return false
        }

        isUpdatingListenAction = true
        listenActionStatus = AppLocalization.string("Removing current pin")
        defer { isUpdatingListenAction = false }

        do {
            try await listenBrainz.unpinCurrentRecording()
            currentPin = nil
            updateWidgetSnapshot()
            listenActionStatus = AppLocalization.string("Current pin removed")
            return true
        } catch {
            logger.error("ListenBrainz unpin failed: \(Self.kind(of: error), privacy: .public) \(error.localizedDescription, privacy: .private)")
            listenActionStatus = AppLocalization.string("Could not remove current pin")
            noteRejectedToken(error)
            return false
        }
    }

    public func isCurrentPin(_ seed: MobileMusicDetailSeed) -> Bool {
        guard let currentPin else { return false }
        if let recordingMBID = Self.nonBlank(seed.recordingMBID),
           let pinMBID = Self.nonBlank(currentPin.recordingMBID) {
            return recordingMBID.caseInsensitiveCompare(pinMBID) == .orderedSame
        }
        if let recordingMSID = Self.nonBlank(seed.recordingMSID),
           let pinMSID = Self.nonBlank(currentPin.recordingMSID) {
            return recordingMSID.caseInsensitiveCompare(pinMSID) == .orderedSame
        }
        return currentPin.trackName.localizedCaseInsensitiveCompare(seed.trackName ?? seed.displayTitle) == .orderedSame &&
            currentPin.artistName.localizedCaseInsensitiveCompare(seed.artistName) == .orderedSame
    }

    public func isCurrentPin(_ listen: MobileListenSummary) -> Bool {
        isCurrentPin(MobileMusicDetailSeed(listen: listen))
    }

    public func refreshStats(range: MobileStatsRange = .week) async {
        guard case let .connected(username) = connectionState else {
            statsStatus = AppLocalization.string("Connect ListenBrainz to load stats")
            statsSnapshot = nil
            return
        }

        logger.info("ListenBrainz mobile stats refresh started for user \(username, privacy: .private)")
        let session = session
        statsRequest += 1
        let request = statsRequest
        isRefreshingStats = true
        statsStatus = AppLocalization.localizedStringWithFormat(AppLocalization.string("Loading %@ stats"), range.title.lowercased())
        defer {
            if request == statsRequest {
                isRefreshingStats = false
            }
        }

        do {
            let snapshot = try await listenBrainz.fetchStatsSnapshot(
                username: username,
                range: ListenBrainzStatsRange(mobile: range),
                count: 8
            )
            // A slower request for another range must not replace this one.
            guard session == self.session, request == statsRequest else { return }
            statsSnapshot = MobileStatsSnapshot(snapshot: snapshot, range: range)
            statsStatus = AppLocalization.localizedStringWithFormat(AppLocalization.string("Loaded %@ stats"), range.title.lowercased())
            logger.info("ListenBrainz mobile stats refresh succeeded with \(self.statsSnapshot?.topArtists.count ?? 0, privacy: .public) artists")
        } catch {
            logger.error("ListenBrainz mobile stats refresh failed: \(Self.kind(of: error), privacy: .public) \(error.localizedDescription, privacy: .private)")
            guard session == self.session, request == statsRequest else { return }
            statsStatus = AppLocalization.localizedStringWithFormat(AppLocalization.string("Failed to load stats: %@"), error.localizedDescription)
            noteRejectedToken(error)
        }
    }

    public func refreshRecommendations() async {
        guard case let .connected(username) = connectionState else {
            recommendationsStatus = AppLocalization.string("Connect ListenBrainz to load recommendations")
            recommendedRecordings = []
            return
        }

        logger.info("ListenBrainz mobile recommendations refresh started for user \(username, privacy: .private)")
        let session = session
        isRefreshingRecommendations = true
        recommendationsStatus = AppLocalization.string("Loading recommendations")
        defer { isRefreshingRecommendations = false }

        do {
            let recommendations = try await listenBrainz.fetchRecommendedRecordings(
                username: username,
                count: 12,
                offset: 0
            )
            guard session == self.session else { return }
            recommendedRecordings = recommendations.map(MobileRecommendedRecording.init(recommendation:))
            hasLoadedRecommendations = true
            recommendationsStatus = recommendedRecordings.isEmpty
                ? AppLocalization.string("No recommendations returned")
                : AppLocalization.localizedStringWithFormat(AppLocalization.string("%d recommendations loaded"), recommendedRecordings.count)
            updateWidgetSnapshot()
            logger.info("ListenBrainz mobile recommendations refresh succeeded with \(self.recommendedRecordings.count, privacy: .public) recordings")
        } catch {
            logger.error("ListenBrainz mobile recommendations refresh failed: \(Self.kind(of: error), privacy: .public) \(error.localizedDescription, privacy: .private)")
            guard session == self.session else { return }
            recommendationsStatus = AppLocalization.localizedStringWithFormat(AppLocalization.string("Failed to load recommendations: %@"), error.localizedDescription)
            noteRejectedToken(error)
            updateWidgetSnapshot()
        }
    }

    public func searchDiscovery(query: String, scope: MobileDiscoverySearchScope) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        searchRequest += 1
        let request = searchRequest
        guard !trimmed.isEmpty else {
            isSearching = false
            searchResults = []
            searchStatus = AppLocalization.string("Search MusicBrainz for songs, artists, and releases")
            return
        }

        logger.info("Mobile discovery search started for scope \(scope.rawValue, privacy: .public)")
        isSearching = true
        searchStatus = AppLocalization.localizedStringWithFormat(AppLocalization.string("Searching %@"), trimmed)
        defer {
            if request == searchRequest {
                isSearching = false
            }
        }

        do {
            let results = try await openMetadata.search(
                query: trimmed,
                kind: OpenMusicSearchKind(scope: scope),
                limit: 15
            )
            guard request == searchRequest else { return }
            searchResults = results.map { MobileDiscoverySearchResult(result: $0, scope: scope) }
            searchStatus = searchResults.isEmpty
                ? AppLocalization.string("No open music results found")
                : AppLocalization.localizedStringWithFormat(AppLocalization.string("%d open music results found"), searchResults.count)
        } catch {
            logger.error("Mobile discovery search failed: \(Self.kind(of: error), privacy: .public) \(error.localizedDescription, privacy: .private)")
            guard request == searchRequest else { return }
            searchResults = []
            searchStatus = AppLocalization.localizedStringWithFormat(AppLocalization.string("Search failed: %@"), error.localizedDescription)
        }
    }

    public func loadDetail(for seed: MobileMusicDetailSeed) async throws -> MobileMusicDetail {
        logger.info("Mobile open metadata detail started for \(seed.displayTitle, privacy: .private)")
        let details = try await openMetadata.lookup(
            track: seed.kind == .track ? seed.trackName : nil,
            artist: seed.artistName,
            release: seed.kind == .release ? (seed.releaseName ?? seed.trackName) : seed.releaseName
        )
        return MobileMusicDetail(seed: seed, details: details)
    }

    /// Keeps iOS list rows on the same metadata resolver as detail, search, and
    /// macOS. Lookups are deliberately capped and deduplicated so loading a
    /// history page cannot fan out one request per repeated listen.
    private func scheduleRecentListenArtworkHydration(_ listens: [MobileListenSummary]) {
        guard automaticallyHydratesArtwork else { return }
        artworkHydrationTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.hydrateRecentListenArtwork(listens)
        }
    }

    private func hydrateRecentListenArtwork(_ listens: [MobileListenSummary]) async {
        var seen = Set<String>()
        let unresolved = listens.filter { listen in
            guard listen.artworkResolution?.automaticArtworkResolution == nil else { return false }
            return seen.insert(Self.artworkIdentity(for: listen)).inserted
        }

        await withTaskGroup(of: (String, ArtworkResolution?).self) { group in
            for listen in unresolved.prefix(12) {
                group.addTask { [openMetadata] in
                    let details = try? await openMetadata.lookup(
                        track: listen.trackName,
                        artist: listen.artistName,
                        release: listen.releaseName
                    )
                    let resolution = details?.effectiveArtworkResolution
                        ?? details?.effectiveArtistArtworkResolution
                    return (Self.artworkIdentity(for: listen), resolution)
                }
            }

            for await (identity, resolution) in group {
                guard !Task.isCancelled else { continue }
                guard let resolution = resolution?.automaticArtworkResolution else { continue }
                recentListens = recentListens.map { listen in
                    guard Self.artworkIdentity(for: listen) == identity else { return listen }
                    return listen.replacingArtworkResolution(resolution)
                }
            }
        }
        guard !Task.isCancelled else { return }
        updateWidgetSnapshot()
    }

    func waitForArtworkHydration() async {
        await artworkHydrationTask?.value
    }

    nonisolated private static func artworkIdentity(for listen: MobileListenSummary) -> String {
        [listen.artistName, listen.trackName, listen.releaseName ?? ""]
            .map {
                $0.folding(
                    options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                    locale: .current
                )
                .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            .joined(separator: "::")
    }

    public func refreshRadio(seed: MobileRadioSeed? = nil) async {
        guard case let .connected(username) = connectionState else {
            radioStatus = AppLocalization.string("Connect ListenBrainz to load radio")
            radioQueue = []
            radioArtists = []
            return
        }

        logger.info("Mobile radio refresh started for user \(username, privacy: .private)")
        let session = session
        isRefreshingRadio = true
        radioStatus = seed.map {
            AppLocalization.localizedStringWithFormat(AppLocalization.string("Loading %@ radio"), $0.artistName)
        } ?? AppLocalization.string("Loading recommendation radio")
        defer { isRefreshingRadio = false }

        do {
            async let recommendations = listenBrainz.fetchRecommendedRecordings(
                username: username,
                count: 18,
                offset: 0
            )
            let similarArtists: [ListenBrainzSimilarArtist]
            if let artistMBID = seed?.artistMBID.flatMap(Self.nonBlank) {
                similarArtists = try await listenBrainz.fetchSimilarArtists(
                    seedArtistMBID: artistMBID,
                    mode: .easy,
                    maxSimilarArtists: 12,
                    maxRecordingsPerArtist: 3,
                    popularityRange: 0...100
                )
            } else {
                similarArtists = []
            }

            let resolvedRecommendations = try await recommendations
            guard session == self.session else { return }
            radioQueue = resolvedRecommendations.map(MobileRadioQueueItem.init(recommendation:))
            radioArtists = similarArtists.map(MobileRadioArtist.init(artist:))
            radioStatus = seed.map {
                AppLocalization.localizedStringWithFormat(
                    AppLocalization.string("%d queued recordings and %d related artists for %@"),
                    radioQueue.count,
                    radioArtists.count,
                    $0.artistName
                )
            } ?? AppLocalization.localizedStringWithFormat(
                AppLocalization.string("%d recommendation radio recordings loaded"),
                radioQueue.count
            )
        } catch {
            logger.error("Mobile radio refresh failed: \(Self.kind(of: error), privacy: .public) \(error.localizedDescription, privacy: .private)")
            guard session == self.session else { return }
            radioQueue = []
            radioArtists = []
            radioStatus = AppLocalization.localizedStringWithFormat(AppLocalization.string("Radio failed: %@"), error.localizedDescription)
            noteRejectedToken(error)
        }
    }

    public func refreshSocial() async {
        guard case let .connected(username) = connectionState else {
            socialStatus = AppLocalization.string("Connect ListenBrainz to load social activity")
            socialSnapshot = nil
            return
        }

        logger.info("ListenBrainz mobile social refresh started for user \(username, privacy: .private)")
        let session = session
        isRefreshingSocial = true
        socialStatus = AppLocalization.string("Loading social activity")
        defer { isRefreshingSocial = false }

        do {
            async let followers = listenBrainz.fetchFollowers(username: username)
            async let following = listenBrainz.fetchFollowing(username: username)
            async let similarUsers = listenBrainz.fetchSimilarUsers(username: username, count: 8)

            let resolvedFollowers = try await followers.sorted {
                $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
            }
            let resolvedFollowing = try await following.sorted {
                $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
            }
            let resolvedSimilarUsers = try await similarUsers
            let neighbors = Self.socialNeighbors(
                followers: resolvedFollowers,
                following: resolvedFollowing,
                similarUsers: resolvedSimilarUsers
            )
            let listens = try await listenBrainz.fetchSocialListenActivity(
                usernames: neighbors,
                countPerUser: 2
            )
            guard session == self.session else { return }

            socialSnapshot = MobileSocialSnapshot(
                followers: resolvedFollowers,
                following: resolvedFollowing,
                similarUsers: resolvedSimilarUsers.map(MobileSimilarUser.init(user:)),
                neighborListens: listens.map(MobileSocialListen.init(listen:)),
                fetchedAt: .now
            )
            socialStatus = AppLocalization.localizedStringWithFormat(
                AppLocalization.string("%d followers, %d following, and %d neighbor listens loaded"),
                resolvedFollowers.count,
                resolvedFollowing.count,
                listens.count
            )
            logger.info("ListenBrainz mobile social refresh succeeded with \(listens.count, privacy: .public) neighbor listens")
        } catch {
            logger.error("ListenBrainz mobile social refresh failed: \(Self.kind(of: error), privacy: .public) \(error.localizedDescription, privacy: .private)")
            guard session == self.session else { return }
            socialStatus = AppLocalization.localizedStringWithFormat(AppLocalization.string("Failed to load social activity: %@"), error.localizedDescription)
            noteRejectedToken(error)
        }
    }

    /// - Parameter account: The account the listen belongs to. Nothing is sent
    ///   when another one is connected.
    public func submitScrobble(_ candidate: MobileScrobbleCandidate, for account: String? = nil) async throws {
        guard case let .connected(username) = connectionState,
              account == nil || account?.caseInsensitiveCompare(username) == .orderedSame else {
            logger.warning("Mobile scrobble rejected because its ListenBrainz account is not connected")
            throw MobileListeningError.listenBrainzDisconnected
        }
        // ListenBrainz allows for clock differences, but a later date is a slip.
        guard candidate.listenedAt <= Date().addingTimeInterval(60) else {
            throw MobileListeningError.futureListen
        }

        logger.info("Mobile scrobble submit started from source \(candidate.source, privacy: .public)")
        let startedAt = candidate.startedAt
            ?? approximateStartDate(listenedAt: candidate.listenedAt, duration: candidate.duration)
        let track = Track(
            title: candidate.title,
            artist: candidate.artist,
            album: candidate.album,
            duration: candidate.duration,
            startedAt: startedAt,
            sourceApp: candidate.source,
            sourceMetadata: candidate.sourceMetadata.map(TrackSourceMetadata.init(mobile:))
        )
        let session = session
        do {
            try await listenBrainz.submitListenReportingFailure(track)
        } catch {
            let failure = error as? ListenBrainzRequestFailure
            let error = failure?.error ?? error
            logger.error("Mobile scrobble submit failed: \(Self.kind(of: error), privacy: .public) \(error.localizedDescription, privacy: .private)")
            if session == self.session {
                noteRejectedToken(error)
            }
            if failure?.isPermanentRejection == true {
                throw MobileListeningError.listenRefused(error.localizedDescription)
            }
            throw error
        }
        updateWidgetSnapshot()
        logger.info("Mobile scrobble submit succeeded from source \(candidate.source, privacy: .public)")
    }

    /// The account's latest listens, reaching back to `date` if ListenBrainz
    /// returns enough of them. `completeSince` says how far they really go.
    public func submittedHistory(since date: Date, for account: String) async throws -> MobileSubmittedHistory {
        guard case let .connected(username) = connectionState,
              account.caseInsensitiveCompare(username) == .orderedSame else {
            throw MobileListeningError.listenBrainzDisconnected
        }

        func fetch(count: Int) async throws -> MobileSubmittedHistory {
            let listens = try await listenBrainz.fetchRecentListens(username: username, count: count)
            // Fewer than requested means there are no older ones.
            let completeSince = listens.count < count
                ? Date.distantPast
                : listens.compactMap(\.listenedAt).min()?.addingTimeInterval(1) ?? .distantFuture
            return MobileSubmittedHistory(
                listens: listens.map(MobileListenSummary.init(listen:)),
                completeSince: completeSince
            )
        }

        let recent = try await fetch(count: 100)
        // 1000 is the most ListenBrainz returns at once.
        return recent.completeSince <= date ? recent : try await fetch(count: 1000)
    }

    /// The account's listens that started within `period`, for a play older than
    /// what `submittedHistory(since:for:)` returns.
    public func submittedHistory(during period: ClosedRange<Date>, for account: String) async throws -> MobileSubmittedHistory {
        guard case let .connected(username) = connectionState,
              account.caseInsensitiveCompare(username) == .orderedSame else {
            throw MobileListeningError.listenBrainzDisconnected
        }
        let count = 1000
        let listens = try await listenBrainz.fetchListens(username: username, during: period, count: count)
        return MobileSubmittedHistory(
            listens: listens.map(MobileListenSummary.init(listen:)),
            completeSince: listens.count < count ? period.lowerBound : .distantFuture
        )
    }

    public var radioSeeds: [MobileRadioSeed] {
        var seeds: [MobileRadioSeed] = []
        var seen = Set<String>()

        func append(name: String, mbid: String?) {
            let normalizedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !normalizedName.isEmpty else { return }
            let normalizedMBID = mbid?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfBlank
            let key = normalizedMBID?.lowercased() ?? normalizedName.lowercased()
            guard seen.insert(key).inserted else { return }
            seeds.append(
                MobileRadioSeed(
                    id: key,
                    artistName: normalizedName,
                    artistMBID: normalizedMBID
                )
            )
        }

        statsSnapshot?.topArtists.forEach { append(name: $0.name, mbid: $0.artistMBID) }
        recentListens.forEach { append(name: $0.artistName, mbid: $0.artistMBID) }
        return seeds
    }

    public func widgetSnapshot(updatedAt: Date = .now) -> MobileWidgetSnapshot {
        let username: String?
        let widgetConnectionState: MobileWidgetConnectionState
        switch connectionState {
        case let .connected(resolvedUsername):
            username = resolvedUsername
            widgetConnectionState = .connected
        case .disconnected:
            username = Self.nonBlank(settingsStore.load().username)
            widgetConnectionState = .disconnected
        case .loading:
            username = Self.nonBlank(settingsStore.load().username)
            widgetConnectionState = .loading
        case .failed:
            username = Self.nonBlank(settingsStore.load().username)
            widgetConnectionState = .failed
        }

        return MobileWidgetSnapshot(
            connectionStatus: connectionState.statusText,
            connectionState: widgetConnectionState,
            username: username,
            recentListen: recentListens.first.map {
                MobileWidgetListen(
                    trackName: $0.trackName,
                    artistName: $0.artistName,
                    releaseName: $0.releaseName,
                    listenedAt: $0.listenedAt
                )
            },
            currentPin: currentPin.map {
                MobileWidgetPin(
                    trackName: $0.trackName,
                    artistName: $0.artistName,
                    blurb: $0.blurb
                )
            },
            recommendation: recommendedRecordings.first.map {
                MobileWidgetRecommendation(
                    title: $0.title,
                    artistName: $0.artistName,
                    releaseName: $0.releaseName
                )
            },
            pendingCount: ((try? pendingScrobbleStore.load()) ?? [])
                .filter { $0.belongs(to: configuredUsername) }
                .count,
            updatedAt: updatedAt
        )
    }

    private static func nonBlank(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed?.isEmpty == false ? trimmed : nil
    }

    /// Saves what the widgets show. Parts this store has not loaded yet, right
    /// after launch or in a shortcut, keep the values saved earlier.
    public func updateWidgetSnapshot() {
        let current = widgetSnapshot(updatedAt: listensLoadedAt ?? .distantPast)
        let saved = widgetSnapshotStore.load()
        guard connectionState != .disconnected, saved.username == current.username else {
            widgetSnapshotStore.save(current)
            return
        }

        widgetSnapshotStore.save(
            MobileWidgetSnapshot(
                connectionStatus: current.connectionStatus,
                connectionState: current.connectionState,
                username: current.username,
                recentListen: listensLoadedAt == nil ? saved.recentListen : current.recentListen,
                currentPin: listensLoadedAt == nil ? saved.currentPin : current.currentPin,
                recommendation: hasLoadedRecommendations ? current.recommendation : saved.recommendation,
                pendingCount: current.pendingCount,
                updatedAt: listensLoadedAt ?? saved.updatedAt
            )
        )
    }

    private func approximateStartDate(listenedAt: Date, duration: TimeInterval) -> Date {
        guard duration > 0 else { return listenedAt }
        return listenedAt.addingTimeInterval(-min(duration, 4 * 60))
    }

    private func submitFeedback(seed: MobileMusicDetailSeed, love: Bool) async -> Bool {
        guard hasStoredToken else {
            listenActionStatus = AppLocalization.string("Connect ListenBrainz to update feedback")
            return false
        }

        let recordingMBID = Self.nonBlank(seed.recordingMBID)
        let recordingMSID = Self.nonBlank(seed.recordingMSID)
        guard recordingMBID != nil || recordingMSID != nil else {
            listenActionStatus = AppLocalization.string("Missing recording identity for feedback")
            return false
        }

        isUpdatingListenAction = true
        listenActionStatus = love
            ? AppLocalization.localizedStringWithFormat(AppLocalization.string("Loving %@"), seed.displayTitle)
            : AppLocalization.localizedStringWithFormat(AppLocalization.string("Removing love from %@"), seed.displayTitle)
        defer { isUpdatingListenAction = false }

        do {
            if let recordingMBID {
                if love {
                    try await listenBrainz.loveRecording(recordingMbid: recordingMBID)
                } else {
                    try await listenBrainz.unloveRecording(recordingMbid: recordingMBID)
                }
            } else if let recordingMSID {
                if love {
                    try await listenBrainz.loveRecording(recordingMsid: recordingMSID)
                } else {
                    try await listenBrainz.unloveRecording(recordingMsid: recordingMSID)
                }
            }
            listenActionStatus = love
                ? AppLocalization.localizedStringWithFormat(AppLocalization.string("Loved %@"), seed.displayTitle)
                : AppLocalization.localizedStringWithFormat(AppLocalization.string("Unloved %@"), seed.displayTitle)
            return true
        } catch {
            logger.error("ListenBrainz feedback failed: \(Self.kind(of: error), privacy: .public) \(error.localizedDescription, privacy: .private)")
            listenActionStatus = AppLocalization.localizedStringWithFormat(AppLocalization.string("Could not update %@"), seed.displayTitle)
            noteRejectedToken(error)
            return false
        }
    }

    private static func socialNeighbors(
        followers: [String],
        following: [String],
        similarUsers: [ListenBrainzSimilarUser]
    ) -> [String] {
        var seenUsers = Set<String>()
        return (following + followers + similarUsers.map(\.userName))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .filter { seenUsers.insert($0.lowercased()).inserted }
    }
}

public enum MobileListeningError: LocalizedError, Equatable {
    case listenBrainzDisconnected
    /// The listen is older than the history ListenBrainz returns.
    case historyUnavailable
    case futureListen
    /// ListenBrainz will never accept this listen. Carries its explanation.
    case listenRefused(String)

    public var errorDescription: String? {
        switch self {
        case .listenBrainzDisconnected:
            return AppLocalization.string("Connect ListenBrainz before submitting listens.")
        case .historyUnavailable:
            return AppLocalization.string("Could not check whether ListenBrainz already has this listen.")
        case .futureListen:
            return AppLocalization.string("The listening time is in the future.")
        case let .listenRefused(message):
            return message
        }
    }
}

private extension ListenBrainzStatsRange {
    init(mobile range: MobileStatsRange) {
        switch range {
        case .week:
            self = .week
        case .month:
            self = .month
        case .year:
            self = .year
        case .allTime:
            self = .allTime
        }
    }
}

private extension MobileListenSummary {
    init(listen: ListenBrainzListen) {
        self.init(
            id: listen.id,
            trackName: listen.trackName,
            artistName: listen.artistName,
            releaseName: listen.releaseName,
            listenedAt: listen.listenedAt,
            artworkResolution: listen.artworkResolution,
            recordingMBID: listen.recordingMBID,
            recordingMSID: listen.recordingMSID,
            artistMBID: listen.artistMBID,
            releaseMBID: listen.releaseMBID
        )
    }
}

private extension MobilePinnedRecording {
    init(pin: ListenBrainzPinnedRecording) {
        self.init(
            id: pin.id,
            recordingMBID: pin.recordingMbid,
            recordingMSID: pin.recordingMsid,
            trackName: pin.trackName,
            artistName: pin.artistName,
            blurb: pin.blurb
        )
    }
}

private extension MobileStatsSnapshot {
    init(snapshot: ListenBrainzStatsSnapshot, range: MobileStatsRange) {
        self.init(
            username: snapshot.username,
            range: range,
            totalListenCount: snapshot.totalListenCount,
            topArtists: snapshot.topArtists.map(MobileArtistStat.init(stat:)),
            topReleases: snapshot.topReleases.map(MobileReleaseStat.init(stat:)),
            topRecordings: snapshot.topRecordings.map(MobileRecordingStat.init(stat:)),
            fetchedAt: snapshot.fetchedAt
        )
    }
}

private extension MobileArtistStat {
    init(stat: ListenBrainzArtistStat) {
        self.init(id: stat.id, name: stat.name, listenCount: stat.listenCount, artistMBID: stat.mbid)
    }
}

private extension MobileReleaseStat {
    init(stat: ListenBrainzReleaseStat) {
        self.init(
            id: stat.id,
            name: stat.name,
            artistName: stat.artistName,
            listenCount: stat.listenCount
        )
    }
}

private extension MobileRecordingStat {
    init(stat: ListenBrainzRecordingStat) {
        self.init(
            id: stat.id,
            trackName: stat.trackName,
            artistName: stat.artistName,
            releaseName: stat.releaseName,
            listenCount: stat.listenCount
        )
    }
}

private extension MobileRecommendedRecording {
    init(recommendation: ListenBrainzRecommendedRecording) {
        self.init(
            id: recommendation.id,
            recordingMBID: recommendation.recordingMbid,
            title: recommendation.title,
            artistName: recommendation.artistName,
            releaseName: recommendation.releaseName,
            score: recommendation.score
        )
    }
}

private extension MobileSimilarUser {
    init(user: ListenBrainzSimilarUser) {
        self.init(
            id: user.id,
            userName: user.userName,
            similarityScore: user.similarityScore
        )
    }
}

private extension MobileSocialListen {
    init(listen: ListenBrainzSocialListen) {
        self.init(
            id: listen.id,
            userName: listen.userName,
            trackName: listen.listen.trackName,
            artistName: listen.listen.artistName,
            releaseName: listen.listen.releaseName,
            listenedAt: listen.listen.listenedAt
        )
    }
}

private extension MobileMusicDetailSeed {
    init(listen: MobileListenSummary) {
        self.init(
            kind: .track,
            trackName: listen.trackName,
            artistName: listen.artistName,
            releaseName: listen.releaseName,
            recordingMBID: listen.recordingMBID,
            recordingMSID: listen.recordingMSID,
            artistMBID: listen.artistMBID,
            releaseMBID: listen.releaseMBID,
            artworkResolution: listen.artworkResolution
        )
    }

    init(recommendation: MobileRecommendedRecording) {
        self.init(
            kind: .track,
            trackName: recommendation.title,
            artistName: recommendation.artistName ?? AppLocalization.string("Unknown artist"),
            releaseName: recommendation.releaseName,
            recordingMBID: recommendation.recordingMBID
        )
    }
}

private extension MobileMusicDetail {
    init(seed: MobileMusicDetailSeed, details: OpenMusicEntityDetails) {
        self.init(
            seed: seed,
            trackName: details.trackName ?? seed.trackName,
            artistName: details.artistName.nilIfBlank ?? seed.artistName,
            releaseName: details.releaseName ?? seed.releaseName,
            recordingMBID: details.recordingMBID ?? seed.recordingMBID,
            recordingMSID: seed.recordingMSID,
            artistMBID: details.artistMBID ?? seed.artistMBID,
            releaseMBID: details.releaseMBID ?? seed.releaseMBID,
            artworkResolution: details.artworkResolution ?? seed.artworkResolution,
            artistArtworkResolution: details.artistArtworkResolution,
            artistSummary: details.artistSummary,
            artistSummaryURL: details.artistSummaryURL,
            artistSummaryLanguageCode: details.artistSummaryLanguageCode,
            disambiguation: details.disambiguation,
            country: details.country,
            type: details.type,
            tags: details.tags,
            links: details.links.map {
                MobileOpenMusicLink(id: $0.id, title: $0.title, url: $0.url)
            },
            fetchedAt: .now
        )
    }
}

private extension MobileDiscoverySearchResult {
    init(result: OpenMusicSearchResult, scope: MobileDiscoverySearchScope) {
        let seedKind: MobileMusicEntityKind
        switch result.kind {
        case .recording:
            seedKind = .track
        case .artist:
            seedKind = .artist
        case .release:
            seedKind = .release
        }

        let seed = MobileMusicDetailSeed(
            kind: seedKind,
            trackName: result.kind == .recording ? result.title : nil,
            artistName: result.kind == .artist ? result.title : (result.subtitle ?? AppLocalization.string("Unknown artist")),
            // An artist's detail is a type and country, not a release.
            releaseName: result.kind == .release ? result.title : (result.kind == .recording ? result.detail : nil),
            recordingMBID: result.recordingMBID,
            artistMBID: result.artistMBID,
            releaseMBID: result.releaseMBID,
            artworkResolution: result.artworkResolution
        )

        self.init(
            id: result.id,
            scope: scope,
            title: result.title,
            subtitle: result.subtitle,
            detail: result.detail,
            seed: seed
        )
    }
}

private extension MobileRadioQueueItem {
    init(recommendation: ListenBrainzRecommendedRecording) {
        let seed = MobileMusicDetailSeed(
            kind: .track,
            trackName: recommendation.title,
            artistName: recommendation.artistName ?? AppLocalization.string("Unknown artist"),
            releaseName: recommendation.releaseName,
            recordingMBID: recommendation.recordingMbid
        )
        self.init(
            id: recommendation.id,
            title: recommendation.title,
            artistName: recommendation.artistName,
            releaseName: recommendation.releaseName,
            score: recommendation.score,
            seed: seed
        )
    }
}

private extension MobileRadioArtist {
    init(artist: ListenBrainzSimilarArtist) {
        self.init(
            id: artist.id,
            name: artist.name,
            totalListenCount: artist.totalListenCount
        )
    }
}

private extension OpenMusicSearchKind {
    init(scope: MobileDiscoverySearchScope) {
        switch scope {
        case .tracks:
            self = .recording
        case .artists:
            self = .artist
        case .releases:
            self = .release
        }
    }
}

private extension TrackSourceMetadata {
    init(mobile: MobileScrobbleSourceMetadata) {
        self.init(
            mediaPlayer: mobile.mediaPlayer,
            musicService: mobile.musicService,
            musicServiceName: mobile.musicServiceName,
            originURL: mobile.originURL,
            spotifyID: mobile.spotifyID,
            durationPlayed: mobile.durationPlayed,
            originalSubmissionClient: mobile.originalSubmissionClient
        )
    }
}
