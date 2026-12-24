import Foundation

struct SocialGraphNode: Identifiable, Equatable {
    let id: String
    let displayName: String
    let degree: Int
    let isTarget: Bool
    let isSource: Bool
}

struct SocialGraphEdge: Identifiable, Equatable {
    let id: String
    let from: String
    let to: String
}

struct SocialGraphSnapshot: Equatable {
    let sourceUser: String
    let nodes: [SocialGraphNode]
    let edges: [SocialGraphEdge]
    let generatedAt: Date
}

struct ArtistAffinityNode: Identifiable, Equatable {
    let id: String
    let displayName: String
    let strength: Int
    let isSeed: Bool
    let connectionCount: Int
}

struct ArtistAffinityEdge: Identifiable, Equatable {
    let id: String
    let from: String
    let to: String
    let weight: Int
}

struct ArtistAffinityGraphSnapshot: Equatable {
    let range: ListenBrainzStatsRange
    let nodes: [ArtistAffinityNode]
    let edges: [ArtistAffinityEdge]
    let generatedAt: Date
}

// Contributor map:
// This value is the bridge between MusicBrainz identity resolution and the
// ListenBrainz ecosystem. Add new open-data context here when it should appear
// consistently in dashboard, detail panels, charts, and sharing surfaces.
struct OpenListeningEnrichment: Equatable {
    let userRecordingListenCount: Int?
    let userArtistListenCount: Int?
    let userReleaseListenCount: Int?
    let globalRecordingListenCount: Int?
    let globalRecordingListenerCount: Int?
    let globalArtistListenCount: Int?
    let globalArtistListenerCount: Int?
    let globalReleaseListenCount: Int?
    let globalReleaseListenerCount: Int?
    let artistProfile: ListenBrainzArtistProfile?
    let topArtistRecordings: [ListenBrainzPopularRecording]
    let similarArtists: [ListenBrainzSimilarArtist]

    static let empty = OpenListeningEnrichment(
        userRecordingListenCount: nil,
        userArtistListenCount: nil,
        userReleaseListenCount: nil,
        globalRecordingListenCount: nil,
        globalRecordingListenerCount: nil,
        globalArtistListenCount: nil,
        globalArtistListenerCount: nil,
        globalReleaseListenCount: nil,
        globalReleaseListenerCount: nil,
        artistProfile: nil,
        topArtistRecordings: [],
        similarArtists: []
    )

    var hasUsefulData: Bool {
        userRecordingListenCount != nil ||
            userArtistListenCount != nil ||
            userReleaseListenCount != nil ||
            globalRecordingListenCount != nil ||
            globalArtistListenCount != nil ||
            globalReleaseListenCount != nil ||
            artistProfile != nil ||
            !topArtistRecordings.isEmpty ||
            !similarArtists.isEmpty
    }
}

private struct OpenArtistFallback {
    let name: String
    let imageURL: String?
    let summary: String?
    let listeners: Int?
    let playcount: Int?
    let userPlaycount: Int?
    let tags: [String]
    let profile: ListenBrainzArtistProfile?
    let similarArtists: [ListenBrainzSimilarArtist]
}

@MainActor
final class ScrobbleService: ObservableObject {
    // ScrobbleService intentionally owns the app's high-level listening state.
    // UI views should read these published snapshots and call focused methods
    // below; provider-specific networking belongs in the service clients.
    @Published private(set) var currentTrack: Track?
    @Published private(set) var currentTrackArtworkResolution: ArtworkResolution?
    var currentTrackArtworkURL: String? { currentTrackArtworkResolution?.url }
    @Published private(set) var queuedScrobbles: [Track] = []
    @Published private(set) var queuedSubmissionJobs: [ScrobbleSubmissionJob] = []
    @Published private(set) var scrobblingEnabled = true
    @Published private(set) var isAuthenticated = false
    @Published private(set) var apiConfigured = false
    @Published private(set) var backendName = "Stub"
    @Published private(set) var authError: String?
    @Published private(set) var lastAPIError: String?
    @Published private(set) var monitorStatus = ""
    @Published private(set) var playbackState = "Stopped"
    @Published private(set) var lastSubmittedAt: Date?
    @Published private(set) var queueFilePath = ""
    @Published private(set) var queueStorageStatus = ScrobbleQueueStorageStatus()
    @Published private(set) var sessionStatus = AppLocalization.string("Not authenticated")
    @Published private(set) var sessionUsername: String?
    @Published private(set) var listenBrainzEnabled = false
    @Published private(set) var listenBrainzAuthenticated = false
    @Published private(set) var listenBrainzUsername: String?
    @Published private(set) var listenBrainzBaseURL = URL(string: "https://api.listenbrainz.org")!
    @Published private(set) var listenBrainzSubmitNowPlaying = true
    @Published private(set) var listenBrainzSubmitListens = true
    @Published private(set) var listenBrainzStatus = AppLocalization.string("Not configured")
    @Published private(set) var listenBrainzLastError: String?
    @Published private(set) var listenBrainzStatsStatus = AppLocalization.string("Not loaded")
    @Published private(set) var listenBrainzStats: ListenBrainzStatsSnapshot?
    @Published private(set) var listenBrainzArtistMap: [ListenBrainzArtistMapEntry] = []
    @Published private(set) var listenBrainzArtistMapStatus = AppLocalization.string("Not loaded")
    @Published private(set) var listenBrainzArtistAffinityGraph: ArtistAffinityGraphSnapshot?
    @Published private(set) var listenBrainzArtistAffinityStatus = AppLocalization.string("Not loaded")
    @Published private(set) var listenBrainzFollowers: [String] = []
    @Published private(set) var listenBrainzFollowing: [String] = []
    @Published private(set) var listenBrainzSimilarUsers: [ListenBrainzSimilarUser] = []
    @Published private(set) var listenBrainzSocialListens: [ListenBrainzSocialListen] = []
    @Published private(set) var listenBrainzCompatibility: ListenBrainzUserCompatibility?
    @Published private(set) var listenBrainzCompatibilityTarget: String?
    @Published private(set) var listenBrainzCompatibilityStatus = AppLocalization.string("Not loaded")
    @Published private(set) var listenBrainzSocialStatus = AppLocalization.string("Not loaded")
    @Published private(set) var listenBrainzRecommendations: [ListenBrainzRecommendedRecording] = []
    @Published private(set) var listenBrainzRecommendationsStatus = AppLocalization.string("Not loaded")
    @Published private(set) var listenBrainzRecommendationShareStatus = AppLocalization.string("Pick a recommendation to share")
    @Published private(set) var listenBrainzCurrentPin: ListenBrainzPinnedRecording?
    @Published private(set) var listenBrainzPinnedHistory: [ListenBrainzPinnedRecording] = []
    @Published private(set) var listenBrainzFollowingPins: [ListenBrainzPinnedRecording] = []
    @Published private(set) var listenBrainzPinsStatus = AppLocalization.string("Not loaded")
    @Published private(set) var listenBrainzPlaylists: [ListenBrainzPlaylistSummary] = []
    @Published private(set) var listenBrainzRecommendationPlaylists: [ListenBrainzPlaylistSummary] = []
    @Published private(set) var listenBrainzPlaylistsStatus = AppLocalization.string("Not loaded")
    @Published private(set) var listenBrainzCurrentTrackLoved = false
    @Published private(set) var listenBrainzFeedbackStatus = AppLocalization.string("Pick a track to love")
    @Published private(set) var isUpdatingListenBrainzFeedback = false
    @Published private(set) var storedAccounts: [CompatibilitySession] = []
    @Published private(set) var capabilitiesStatus = AppLocalization.string("Unknown")
    @Published private(set) var validationSource = "Live"
    @Published private(set) var lastRecoveryHint: String?
    @Published private(set) var elapsedForCurrentTrack: TimeInterval = 0
    @Published private(set) var scrobbleThreshold: TimeInterval = 0
    @Published private(set) var scrobbleProgress: Double = 0
    @Published private(set) var retryDelaySeconds = 2
    @Published private(set) var isRetryScheduled = false
    @Published private(set) var nextRetryAt: Date?
    @Published private(set) var nowPlayingDelaySeconds = 10
    @Published private(set) var queueSubmitAttempts = 0
    @Published private(set) var queueSubmitFailures = 0
    @Published private(set) var playerEventCount = 0
    @Published private(set) var currentTrackDetails: CompatibilityTrackDetails?
    @Published private(set) var currentArtistDetails: CompatibilityArtistDetails?
    @Published private(set) var currentOpenEntityDetails: OpenMusicEntityDetails?
    @Published private(set) var currentOpenEnrichment: OpenListeningEnrichment?
    @Published private(set) var inspectedTrackDetails: CompatibilityTrackDetails?
    @Published private(set) var inspectedArtistDetails: CompatibilityArtistDetails?
    @Published private(set) var inspectedOpenEntityDetails: OpenMusicEntityDetails?
    @Published private(set) var inspectedOpenEnrichment: OpenListeningEnrichment?
    @Published private(set) var inspectedSimilarTracks: [CompatibilitySimilarTrack] = []
    @Published private(set) var inspectedSimilarAlbums: [CompatibilitySimilarAlbum] = []
    @Published private(set) var inspectStatus = AppLocalization.string("Select a listen to inspect")
    @Published private(set) var profile: CompatibilityUserProfile?
    @Published private(set) var latestScrobbles: [CompatibilityRecentScrobble] = []
    private var listenArtworkCache: [String: ArtworkResolution] = [:]
    private var listenArtworkTasks: [String: (id: UUID, task: Task<ArtworkResolution?, Never>)] = [:]
    @Published private(set) var friendsListening: [CompatibilityFriendListening] = []
    @Published private(set) var neighbours: [CompatibilityNeighbour] = []
    @Published private(set) var separationByUser: [String: Int] = [:]
    @Published private(set) var separationStatus = AppLocalization.string("Not calculated")
    @Published private(set) var socialGraph: SocialGraphSnapshot?
    @Published private(set) var weeklyTopArtists: [CompatibilityTopArtist] = []
    @Published private(set) var monthlyTopArtists: [CompatibilityTopArtist] = []
    @Published private(set) var yearlyTopArtists: [CompatibilityTopArtist] = []
    @Published private(set) var overallTopArtists: [CompatibilityTopArtist] = []
    @Published private(set) var globalTopArtistNames: [String] = []
    @Published private(set) var lovedTracksCount: Int?
    @Published private(set) var tracksPerDayAverage: Int?
    @Published private(set) var isSubscriber = false
    @Published private(set) var exploreStatus = AppLocalization.string("Waiting for track")
    @Published private(set) var profileStatus = AppLocalization.string("Not loaded")
    @Published private(set) var scrobblesStatus = AppLocalization.string("Not loaded")
    @Published private(set) var friendsStatus = AppLocalization.string("Not loaded")
    @Published private(set) var neighboursStatus = AppLocalization.string("Not loaded")

    private var api: CompatibilityAPI
    private let listenBrainz: ListenBrainzService
    private let musicBrainz: MusicBrainzService
    private let monitor: PlayerMonitor
    private let sessionStore: CompatibilityAccountsStoring
    private let queueStore: ScrobbleQueueStoring
    private let defaults: UserDefaults
    private static let scrobblingEnabledKey = "scrobbling.enabled"

    // Play time is measured with `playbackClock`, which stands still while the
    // Mac sleeps and ignores clock corrections. `Date` is only for `startedAt`.
    private var currentTrackStart: TimeInterval?
    /// When playback last started or resumed, used to spot duplicate notifications.
    /// The track was already playing when it was detected.
    private var wasCurrentTrackDetectedMidway = false
    private var accumulatedPlayTime: TimeInterval = 0
    private var thresholdTask: Task<Void, Never>?
    private var nowPlayingTask: Task<Void, Never>?
    private var retryTask: Task<Void, Never>?
    private var connectivityRetryTask: Task<Void, Never>?
    private var proxyRetryTask: Task<Void, Never>?
    private var proxySettingsObserver: NSObjectProtocol?
    private var isSubmittingQueue = false
    private struct RetryHold {
        let until: Date
        /// The service or the connection failed, not this listen in particular.
        let isServiceWide: Bool
    }
    private struct ServicePause {
        let until: Date
        /// The service asked for the wait, so a new connection does not end it.
        let isRequiredByServer: Bool
    }
    /// Not persisted: after a relaunch every job gets a prompt first attempt,
    /// and `attempts` puts one that keeps failing back on its long delay.
    private var retryHolds: [UUID: RetryHold] = [:]
    private var servicePauses: [ScrobbleBackend: ServicePause] = [:]
    private let initialRetryDelaySeconds = 2
    private let maximumRetryDelaySeconds = 7200
    /// The credentials ListenBrainz last answered with 401. Submissions stay
    /// paused while these are the ones in use, so a queue does not keep sending
    /// a token that is known to be bad.
    private var rejectedListenBrainzCredentials: ListenBrainzCredentials?
    /// Credentials the server accepted, or could not check, without saying whose
    /// they are. Some compatible servers have no accounts.
    private var anonymousListenBrainzCredentials: ListenBrainzCredentials?
    private var progressTask: Task<Void, Never>?
    private var exploreTask: Task<Void, Never>?
    /// Identifies the detail panel being loaded. Results for another one are
    /// discarded.
    private var inspectionID = UUID()
    /// The range last chosen for the charts, and the request that is allowed to
    /// fill each of them. Answers to earlier requests are discarded.
    private var selectedStatsRange = ListenBrainzStatsRange.week
    private var statsRequestID = UUID()
    private var artistMapRequestID = UUID()
    private var artistAffinityRequestID = UUID()
    private var profileTask: Task<Void, Never>?
    private var friendsRefreshTask: Task<Void, Never>?
    private var separationTask: Task<Void, Never>?
    private var hasQueuedCurrentTrack = false
    private var hasSentNowPlayingForCurrentTrack = false
    private var currentListenBrainzRecordingMSID: String?
    /// Songs loved in this session. ListenBrainz does not include feedback in
    /// the listens it returns.
    private var lovedSongs: Set<String> = []
    private var recentScrobbles: [String: Date] = [:]
    private var friendGraphCache: [String: [String]] = [:]
    // Two graph depths are kept on purpose: quick probes keep list rows cheap,
    // while the detailed inspector can spend more requests to explain a path.
    private let inferredNowPlayingWindow: TimeInterval = 30 * 60
    private let quickSeparationDepth = 6
    private let detailedSeparationDepth = 24
    private let retryJitter: () -> Double
    private let retryClock: () -> Date
    private let playbackClock: () -> TimeInterval
    private let sleepFunction: @Sendable (UInt64) async -> Void
    private let reachabilityMonitor: NetworkReachabilityMonitoring
    private let notificationCenter: NotificationCenter
    private let proxyRetryDebounceNanoseconds: UInt64

    var accountFooterText: String {
        if listenBrainzEnabled, let username = listenBrainzUsername?.nilIfBlank {
            return "\(username) (ListenBrainz)"
        }
        let connectionState = isAuthenticated
            ? AppLocalization.string("Online")
            : AppLocalization.string("Offline")
        if let name = profile?.name.nilIfBlank {
            return "\(name) (\(connectionState))"
        }
        if let username = sessionUsername?.nilIfBlank {
            return "\(username) (\(connectionState))"
        }
        return AppLocalization.string("Guest (Offline)")
    }

    var localizedPlaybackState: String {
        switch playbackState {
        case "Playing": AppLocalization.string("Playing")
        case "Paused": AppLocalization.string("Paused")
        case "Stopped": AppLocalization.string("Stopped")
        default: playbackState
        }
    }

    var localizedBackendName: String {
        switch backendName {
        case "Stub": AppLocalization.string("Stub")
        case "ListenBrainz + compatibility adapter": AppLocalization.string("ListenBrainz + compatibility adapter")
        case "ListenBrainz": "ListenBrainz"
        case "Compatibility adapter": AppLocalization.string("Compatibility adapter")
        case "Local preview": AppLocalization.string("Local preview")
        default: backendName
        }
    }

    var localizedValidationSource: String {
        switch validationSource {
        case "Cache": AppLocalization.string("Cache")
        case "Live": AppLocalization.string("Live")
        default: validationSource
        }
    }

    init(
        api: CompatibilityAPI? = nil,
        listenBrainz: ListenBrainzService = ListenBrainzService(
            sessionProvider: { ProxyAwareURLSessionCache.shared.currentSession() }
        ),
        musicBrainz: MusicBrainzService = MusicBrainzService(
            sessionProvider: { ProxyAwareURLSessionCache.shared.currentSession() }
        ),
        monitor: PlayerMonitor = makeDefaultPlayerMonitor(),
        sessionStore: CompatibilityAccountsStoring = CompatibilitySessionStore(),
        queueStore: ScrobbleQueueStoring = ScrobbleQueueStore(),
        defaults: UserDefaults = .standard,
        retryJitter: @escaping () -> Double = { Double.random(in: 0.85...1.15) },
        retryClock: @escaping () -> Date = { Date() },
        playbackClock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        sleepFunction: @escaping @Sendable (UInt64) async -> Void = { nanos in
            try? await Task.sleep(nanoseconds: nanos)
        },
        reachabilityMonitor: NetworkReachabilityMonitoring = NetworkReachabilityMonitor(),
        notificationCenter: NotificationCenter = .default,
        // Settings saves on every keystroke in the proxy fields, so wait for
        // typing to settle before retrying against the new proxy.
        proxyRetryDebounceNanoseconds: UInt64 = 1_500_000_000
    ) {
        if let api {
            self.api = api
        } else if let config = CompatibilityAPIConfig.fromEnvironment() {
            self.api = CompatibilityAPIClient(
                config: config,
                sessionProvider: {
                    ProxyAwareURLSessionCache.shared.currentSession()
                }
            )
        } else {
            self.api = CompatibilityAPIStub()
        }

        self.monitor = monitor
        self.listenBrainz = listenBrainz
        self.musicBrainz = musicBrainz
        self.sessionStore = sessionStore
        self.queueStore = queueStore
        self.defaults = defaults
        self.retryJitter = retryJitter
        self.retryClock = retryClock
        self.playbackClock = playbackClock
        self.sleepFunction = sleepFunction
        self.reachabilityMonitor = reachabilityMonitor
        self.notificationCenter = notificationCenter
        self.proxyRetryDebounceNanoseconds = proxyRetryDebounceNanoseconds
        self.scrobblingEnabled = defaults.object(forKey: Self.scrobblingEnabledKey) as? Bool ?? true
        self.queuedSubmissionJobs = queueStore.loadJobs()
        self.queueStorageStatus = queueStore.storageStatus
        self.queuedScrobbles = uniqueQueuedTracks(from: self.queuedSubmissionJobs)
        self.apiConfigured = self.api.isConfigured
        self.monitorStatus = monitor.statusDescription
        self.queueFilePath = queueStore.queueFileURL.path
        self.storedAccounts = sessionStore.allSessions()
        refreshListenBrainzState()
        refreshBackendName()
        adoptOwnerlessJobs()

        if let session = sessionStore.load() {
            self.api.restoreSession(session)
        }
        self.isAuthenticated = self.api.isAuthenticated
        self.sessionUsername = self.api.sessionUsername
        self.sessionStatus = self.isAuthenticated
            ? AppLocalization.string("Authenticated (not yet validated)")
            : AppLocalization.string("Not authenticated")

        self.monitor.onEvent = { [weak self] event in
            Task { @MainActor in
                self?.handlePlayerEvent(event)
            }
        }
        self.monitor.start()

        self.reachabilityMonitor.onConnectivityRestored = { [weak self] in
            Task { @MainActor in
                self?.handleConnectivityRestored()
            }
        }
        self.reachabilityMonitor.start()
        self.proxySettingsObserver = notificationCenter.addObserver(
            forName: .proxySettingsDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleProxySettingsChanged()
            }
        }

        if self.isAuthenticated {
            Task {
                await validateSessionOnStartup()
                await refreshProfileData()
                await refreshScrobblesData()
                await refreshFriendsData()
                await refreshNeighboursData()
                startFriendsAutoRefresh()
            }
        }

        if !self.queuedScrobbles.isEmpty {
            scheduleRetryIfNeeded()
        }
    }

    deinit {
        thresholdTask?.cancel()
        nowPlayingTask?.cancel()
        retryTask?.cancel()
        connectivityRetryTask?.cancel()
        proxyRetryTask?.cancel()
        reachabilityMonitor.stop()
        if let proxySettingsObserver {
            notificationCenter.removeObserver(proxySettingsObserver)
        }
        progressTask?.cancel()
        exploreTask?.cancel()
        profileTask?.cancel()
        friendsRefreshTask?.cancel()
        separationTask?.cancel()
        monitor.stop()
    }

    func toggleScrobbling() {
        scrobblingEnabled.toggle()
        defaults.set(scrobblingEnabled, forKey: Self.scrobblingEnabledKey)
        if scrobblingEnabled {
            scheduleRetryIfNeeded()
        } else {
            cancelRetrySchedule()
        }
    }

    func configureListenBrainz(
        token: String?,
        baseURL: URL,
        isEnabled: Bool,
        submitNowPlaying: Bool,
        submitListens: Bool
    ) async {
        listenBrainzLastError = nil
        let previousCredentials = listenBrainzCredentials
        let normalizedBaseURL = baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let newBaseURL = URL(string: normalizedBaseURL) ?? ListenBrainzSettings.default.baseURL
        // Another token or server means another account until it is validated.
        let newToken = token?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfBlank ?? previousCredentials?.token
        let isNewAccount = previousCredentials != newToken.map { ListenBrainzCredentials(token: $0, baseURL: newBaseURL) }
        let settings = ListenBrainzSettings(
            isEnabled: isEnabled,
            submitNowPlaying: submitNowPlaying,
            submitListens: submitListens,
            baseURL: newBaseURL,
            username: isNewAccount ? nil : listenBrainzUsername
        )

        let previouslySubmittable = submittableBackends
        do {
            try listenBrainz.update(settings: settings, token: token)
            if token?.nilIfBlank != nil {
                // The user entered a token on purpose, so give it a fresh try.
                rejectedListenBrainzCredentials = nil
            }
            if isNewAccount {
                clearListenBrainzAccountData(status: AppLocalization.string("Not loaded"))
                // The pause belonged to the old server or account.
                resetRetryBackoff(includingServerPauses: true)
            }
            refreshListenBrainzState()
            refreshBackendName()
            if !isEnabled {
                listenBrainzAuthenticated = false
                listenBrainzStatus = AppLocalization.string("Configured but disabled")
            }
            updateRetrySchedule(previouslySubmittable: previouslySubmittable)
        } catch {
            handleListenBrainz(error: error)
        }
    }

    func validateListenBrainz() async {
        listenBrainzLastError = nil
        guard listenBrainzEnabled else {
            listenBrainzAuthenticated = false
            listenBrainzStatus = AppLocalization.string("Disabled")
            return
        }

        let previouslySubmittable = submittableBackends
        let credentials = listenBrainzCredentials
        do {
            let validation = try await listenBrainz.validate()
            guard credentials == listenBrainzCredentials else {
                forgetListenBrainzUsername()
                return
            }
            if validation.isValid, rejectedListenBrainzCredentials == credentials {
                rejectedListenBrainzCredentials = nil
            }
            listenBrainzAuthenticated = validation.isValid
            handleIdentified(username: validation.username, credentials: credentials)
            listenBrainzStatus = validation.isValid
                ? AppLocalization.string("Session valid")
                : validation.message
            refreshListenBrainzState()
            refreshBackendName()
            updateRetrySchedule(previouslySubmittable: previouslySubmittable)
            await refreshListenBrainzStats()
            await refreshListenBrainzArtistMap()
            await refreshListenBrainzArtistAffinity()
            await refreshListenBrainzSocial()
            await refreshListenBrainzCompatibility()
            await refreshListenBrainzRecommendations()
            await refreshListenBrainzPins()
            await refreshListenBrainzPlaylists()
        } catch {
            if error as? ListenBrainzError == .invalidToken {
                rejectedListenBrainzCredentials = credentials
            }
            listenBrainzAuthenticated = false
            handleListenBrainz(error: error)
            updateRetrySchedule(previouslySubmittable: previouslySubmittable)
        }
    }

    func refreshListenBrainzStats(range: ListenBrainzStatsRange? = nil) async {
        let range = range ?? selectedStatsRange
        selectedStatsRange = range
        let requestID = UUID()
        statsRequestID = requestID
        refreshListenBrainzState()
        guard listenBrainzEnabled, let username = listenBrainzUsername?.nilIfBlank else {
            listenBrainzStats = nil
            listenBrainzStatsStatus = AppLocalization.string("Connect ListenBrainz to load charts")
            return
        }
        let previousStatus = listenBrainzStatsStatus
        listenBrainzStatsStatus = AppLocalization.localizedStringWithFormat(
            AppLocalization.string("Loading %@ charts..."),
            range.title.lowercased()
        )
        do {
            let stats = try await listenBrainz.fetchStatsSnapshot(
                username: username,
                range: range,
                count: 30
            )
            guard statsRequestID == requestID else { return }
            listenBrainzStats = stats
            listenBrainzStatsStatus = AppLocalization.localizedStringWithFormat(
                AppLocalization.string("Loaded %@ charts"),
                range.title.lowercased()
            )
        } catch {
            guard statsRequestID == requestID else { return }
            guard !isCancellation(error) else {
                listenBrainzStatsStatus = previousStatus
                return
            }
            handleListenBrainz(error: error)
            listenBrainzStatsStatus = AppLocalization.string("Failed to load ListenBrainz charts")
        }
    }

    func disconnectListenBrainz() {
        listenBrainz.clear()
        listenBrainzLastError = nil
        clearListenBrainzAccountData(status: AppLocalization.string("Not configured"))
        listenBrainzFeedbackStatus = AppLocalization.string("Connect ListenBrainz to love tracks")
        refreshListenBrainzState()
        refreshBackendName()
    }

    /// Removes everything that was loaded for the account used until now.
    private func clearListenBrainzAccountData(status: String) {
        // Answers still on their way belong to the old account too.
        statsRequestID = UUID()
        artistMapRequestID = UUID()
        artistAffinityRequestID = UUID()
        listenBrainzAuthenticated = false
        listenBrainzStats = nil
        listenBrainzStatsStatus = status
        listenBrainzArtistMap = []
        listenBrainzArtistMapStatus = status
        listenBrainzArtistAffinityGraph = nil
        listenBrainzArtistAffinityStatus = status
        listenBrainzFollowers = []
        listenBrainzFollowing = []
        listenBrainzSimilarUsers = []
        listenBrainzSocialListens = []
        listenBrainzCompatibility = nil
        listenBrainzCompatibilityTarget = nil
        listenBrainzCompatibilityStatus = status
        listenBrainzSocialStatus = status
        listenBrainzRecommendations = []
        listenBrainzRecommendationsStatus = status
        listenBrainzRecommendationShareStatus = AppLocalization.string("Pick a recommendation to share")
        listenBrainzCurrentPin = nil
        listenBrainzPinnedHistory = []
        listenBrainzFollowingPins = []
        listenBrainzPinsStatus = status
        listenBrainzPlaylists = []
        listenBrainzRecommendationPlaylists = []
        listenBrainzPlaylistsStatus = status
        listenBrainzCurrentTrackLoved = false
        isUpdatingListenBrainzFeedback = false
        lovedSongs = []
        latestScrobbles = []
        scrobblesStatus = status
    }

    func refreshListenBrainzSocial() async {
        refreshListenBrainzState()
        guard listenBrainzEnabled, let username = listenBrainzUsername?.nilIfBlank else {
            listenBrainzFollowers = []
            listenBrainzFollowing = []
            listenBrainzSimilarUsers = []
            listenBrainzSocialListens = []
            listenBrainzSocialStatus = AppLocalization.string("Connect ListenBrainz to load your social graph")
            return
        }

        let previousStatus = listenBrainzSocialStatus
        listenBrainzSocialStatus = AppLocalization.string("Loading followers, following, and similar users...")
        do {
            async let followers = listenBrainz.fetchFollowers(username: username)
            async let following = listenBrainz.fetchFollowing(username: username)
            async let similarUsers = listenBrainz.fetchSimilarUsers(username: username, count: 12)
            let loaded = try await (followers: followers, following: following, similarUsers: similarUsers)
            guard isCurrentListenBrainzUser(username) else { return }
            listenBrainzFollowers = loaded.followers.sorted {
                $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
            }
            listenBrainzFollowing = loaded.following.sorted {
                $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
            }
            listenBrainzSimilarUsers = loaded.similarUsers
            let neighbors = Array(Set(listenBrainzFollowing + listenBrainzFollowers)).sorted {
                $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
            }
            let socialListens = try await listenBrainz.fetchSocialListenActivity(
                usernames: neighbors,
                countPerUser: 3
            )
            guard isCurrentListenBrainzUser(username) else { return }
            listenBrainzSocialListens = socialListens
            listenBrainzSocialStatus = AppLocalization.string("Loaded \(listenBrainzFollowers.count) followers, \(listenBrainzFollowing.count) following, \(listenBrainzSimilarUsers.count) similar users, and \(listenBrainzSocialListens.count) neighbor listens")
        } catch {
            guard isCurrentListenBrainzUser(username) else { return }
            guard !isCancellation(error) else {
                listenBrainzSocialStatus = previousStatus
                return
            }
            handleListenBrainz(error: error)
            listenBrainzSocialStatus = AppLocalization.string("Failed to load ListenBrainz social graph")
        }
    }

    func refreshListenBrainzCompatibility(targetUser: String? = nil) async {
        refreshListenBrainzState()
        guard listenBrainzEnabled, let sourceUser = listenBrainzUsername?.nilIfBlank else {
            listenBrainzCompatibility = nil
            listenBrainzCompatibilityTarget = nil
            listenBrainzCompatibilityStatus = AppLocalization.string("Connect ListenBrainz to compare archives")
            return
        }

        let resolvedTarget = targetUser?.nilIfBlank
            ?? listenBrainzCompatibilityTarget?.nilIfBlank
            ?? listenBrainzSimilarUsers.first?.userName
            ?? listenBrainzFollowing.first
            ?? listenBrainzFollowers.first

        guard let resolvedTarget, resolvedTarget.caseInsensitiveCompare(sourceUser) != .orderedSame else {
            listenBrainzCompatibility = nil
            listenBrainzCompatibilityTarget = nil
            listenBrainzCompatibilityStatus = AppLocalization.string("Choose another user to compare archives")
            return
        }

        listenBrainzCompatibilityTarget = resolvedTarget
        let previousStatus = listenBrainzCompatibilityStatus
        listenBrainzCompatibilityStatus = AppLocalization.string("Comparing \(sourceUser) and \(resolvedTarget)...")
        do {
            let compatibility = try await listenBrainz.fetchCompatibility(
                sourceUsername: sourceUser,
                targetUsername: resolvedTarget
            )
            guard isCurrentListenBrainzUser(sourceUser),
                  listenBrainzCompatibilityTarget == resolvedTarget else { return }
            listenBrainzCompatibility = compatibility
            listenBrainzCompatibilityStatus = AppLocalization.string("Loaded compatibility with \(resolvedTarget)")
        } catch {
            guard isCurrentListenBrainzUser(sourceUser), listenBrainzCompatibilityTarget == resolvedTarget else { return }
            guard !isCancellation(error) else {
                listenBrainzCompatibilityStatus = previousStatus
                return
            }
            handleListenBrainz(error: error)
            listenBrainzCompatibility = nil
            listenBrainzCompatibilityStatus = AppLocalization.string("Failed to load compatibility")
        }
    }

    func refreshListenBrainzArtistMap(range: ListenBrainzStatsRange? = nil) async {
        // The charts load one after another, starting with the stats. If another
        // range was chosen in the meantime, the rest of the old round is void.
        guard range == nil || range == selectedStatsRange else { return }
        let range = selectedStatsRange
        let requestID = UUID()
        artistMapRequestID = requestID
        refreshListenBrainzState()
        guard listenBrainzEnabled, let username = listenBrainzUsername?.nilIfBlank else {
            listenBrainzArtistMap = []
            listenBrainzArtistMapStatus = AppLocalization.string("Connect ListenBrainz to load artist origins")
            return
        }

        let previousStatus = listenBrainzArtistMapStatus
        listenBrainzArtistMapStatus = AppLocalization.string("Loading artist origins...")
        do {
            let artistMap = try await listenBrainz.fetchArtistMap(username: username, range: range)
            guard artistMapRequestID == requestID else { return }
            listenBrainzArtistMap = artistMap
            listenBrainzArtistMapStatus = listenBrainzArtistMap.isEmpty
                ? AppLocalization.string("No artist origin data available")
                : AppLocalization.string("Loaded \(listenBrainzArtistMap.count) countries")
        } catch {
            guard artistMapRequestID == requestID else { return }
            guard !isCancellation(error) else {
                listenBrainzArtistMapStatus = previousStatus
                return
            }
            handleListenBrainz(error: error)
            listenBrainzArtistMapStatus = AppLocalization.string("Failed to load artist origins")
        }
    }

    func refreshListenBrainzArtistAffinity(range: ListenBrainzStatsRange? = nil) async {
        // The charts load one after another, starting with the stats. If another
        // range was chosen in the meantime, the rest of the old round is void.
        guard range == nil || range == selectedStatsRange else { return }
        let range = selectedStatsRange
        let requestID = UUID()
        artistAffinityRequestID = requestID
        refreshListenBrainzState()
        guard listenBrainzEnabled, let username = listenBrainzUsername?.nilIfBlank else {
            listenBrainzArtistAffinityGraph = nil
            listenBrainzArtistAffinityStatus = AppLocalization.string("Connect ListenBrainz to load artist affinity")
            return
        }

        let previousStatus = listenBrainzArtistAffinityStatus
        listenBrainzArtistAffinityStatus = AppLocalization.string("Loading artist affinity...")
        do {
            let topArtists: [ListenBrainzArtistStat]
            if let snapshot = listenBrainzStats, snapshot.range == range, !snapshot.topArtists.isEmpty {
                topArtists = snapshot.topArtists
            } else {
                topArtists = try await listenBrainz.fetchTopArtists(username: username, range: range, count: 6)
                guard artistAffinityRequestID == requestID else { return }
            }

            let seeds = Array(topArtists.filter { ($0.mbid?.isEmpty == false) }.prefix(4))
            guard !seeds.isEmpty else {
                listenBrainzArtistAffinityGraph = nil
                listenBrainzArtistAffinityStatus = AppLocalization.string("Top artists need MusicBrainz IDs before we can draw affinity")
                return
            }

            var neighborLists: [(seed: ListenBrainzArtistStat, neighbors: [ListenBrainzSimilarArtist])] = []
            for seed in seeds {
                let neighbors = try await listenBrainz.fetchSimilarArtists(
                    seedArtistMBID: seed.mbid ?? "",
                    mode: .easy,
                    maxSimilarArtists: 8,
                    maxRecordingsPerArtist: 3
                )
                guard artistAffinityRequestID == requestID else { return }
                neighborLists.append((seed, neighbors))
            }

            var nodeStrengths: [String: Int] = [:]
            var nodeNames: [String: String] = [:]
            var seedIDs = Set<String>()
            var connectionCounts: [String: Int] = [:]
            var edges: [ArtistAffinityEdge] = []

            for seed in seeds {
                guard let seedID = seed.mbid else { continue }
                seedIDs.insert(seedID)
                nodeNames[seedID] = seed.name
                nodeStrengths[seedID] = max(nodeStrengths[seedID] ?? 0, seed.listenCount)
            }

            for result in neighborLists {
                guard let seedID = result.seed.mbid else { continue }
                for neighbor in result.neighbors where !neighbor.isSeedArtist {
                    nodeNames[neighbor.artistMbid] = neighbor.name
                    nodeStrengths[neighbor.artistMbid] = max(nodeStrengths[neighbor.artistMbid] ?? 0, neighbor.totalListenCount)
                    connectionCounts[neighbor.artistMbid, default: 0] += 1
                    edges.append(
                        ArtistAffinityEdge(
                            id: "\(seedID)->\(neighbor.artistMbid)",
                            from: seedID,
                            to: neighbor.artistMbid,
                            weight: neighbor.totalListenCount
                        )
                    )
                }
            }

            let allowedNeighborIDs = Set(
                nodeStrengths
                    .filter { !seedIDs.contains($0.key) }
                    .sorted { lhs, rhs in
                        if lhs.value == rhs.value {
                            return (nodeNames[lhs.key] ?? lhs.key) < (nodeNames[rhs.key] ?? rhs.key)
                        }
                        return lhs.value > rhs.value
                    }
                    .prefix(16)
                    .map(\.key)
            )

            let allowedNodeIDs = seedIDs.union(allowedNeighborIDs)
            let filteredEdges = edges.filter { allowedNodeIDs.contains($0.from) && allowedNodeIDs.contains($0.to) }
            let nodes = allowedNodeIDs.compactMap { id -> ArtistAffinityNode? in
                guard let displayName = nodeNames[id] else { return nil }
                return ArtistAffinityNode(
                    id: id,
                    displayName: displayName,
                    strength: nodeStrengths[id] ?? 0,
                    isSeed: seedIDs.contains(id),
                    connectionCount: connectionCounts[id, default: 0]
                )
            }
            .sorted { lhs, rhs in
                if lhs.isSeed != rhs.isSeed {
                    return lhs.isSeed && !rhs.isSeed
                }
                if lhs.strength == rhs.strength {
                    return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
                }
                return lhs.strength > rhs.strength
            }

            listenBrainzArtistAffinityGraph = ArtistAffinityGraphSnapshot(
                range: range,
                nodes: nodes,
                edges: filteredEdges,
                generatedAt: .now
            )
            listenBrainzArtistAffinityStatus = filteredEdges.isEmpty
                ? AppLocalization.string("No artist affinity edges available yet")
                : AppLocalization.string("Loaded \(filteredEdges.count) affinity connections")
        } catch {
            guard artistAffinityRequestID == requestID else { return }
            guard !isCancellation(error) else {
                listenBrainzArtistAffinityStatus = previousStatus
                return
            }
            handleListenBrainz(error: error)
            listenBrainzArtistAffinityGraph = nil
            listenBrainzArtistAffinityStatus = AppLocalization.string("Failed to load artist affinity")
        }
    }

    func refreshListenBrainzRecommendations() async {
        refreshListenBrainzState()
        guard listenBrainzEnabled, let username = listenBrainzUsername?.nilIfBlank else {
            listenBrainzRecommendations = []
            listenBrainzRecommendationsStatus = AppLocalization.string("Connect ListenBrainz to load recommendations")
            return
        }

        let previousStatus = listenBrainzRecommendationsStatus
        listenBrainzRecommendationsStatus = AppLocalization.string("Loading recommendations...")
        do {
            let recommendations = try await listenBrainz.fetchRecommendedRecordings(
                username: username,
                count: 24
            )
            guard isCurrentListenBrainzUser(username) else { return }
            listenBrainzRecommendations = recommendations
            listenBrainzRecommendationsStatus = AppLocalization.string("Loaded \(listenBrainzRecommendations.count) recommendations")
        } catch {
            guard isCurrentListenBrainzUser(username) else { return }
            guard !isCancellation(error) else {
                listenBrainzRecommendationsStatus = previousStatus
                return
            }
            handleListenBrainz(error: error)
            listenBrainzRecommendationsStatus = AppLocalization.string("Failed to load recommendations")
        }
    }

    func refreshListenBrainzPins() async {
        refreshListenBrainzState()
        guard listenBrainzEnabled, let username = listenBrainzUsername?.nilIfBlank else {
            listenBrainzCurrentPin = nil
            listenBrainzPinnedHistory = []
            listenBrainzFollowingPins = []
            listenBrainzPinsStatus = AppLocalization.string("Connect ListenBrainz to load pins")
            return
        }

        let previousStatus = listenBrainzPinsStatus
        listenBrainzPinsStatus = AppLocalization.string("Loading pins...")
        var failures: [String] = []

        do {
            let loaded = try await listenBrainz.fetchCurrentPin(username: username)
            guard isCurrentListenBrainzUser(username) else { return }
            listenBrainzCurrentPin = loaded
        } catch {
            guard isCurrentListenBrainzUser(username) else { return }
            guard !isCancellation(error) else {
                listenBrainzPinsStatus = previousStatus
                return
            }
            handleListenBrainz(error: error)
            listenBrainzCurrentPin = nil
            failures.append(AppLocalization.string("current pin"))
        }

        do {
            let loaded = try await listenBrainz.fetchPins(username: username, count: 12)
            guard isCurrentListenBrainzUser(username) else { return }
            listenBrainzPinnedHistory = loaded
        } catch {
            guard isCurrentListenBrainzUser(username) else { return }
            guard !isCancellation(error) else {
                listenBrainzPinsStatus = previousStatus
                return
            }
            handleListenBrainz(error: error)
            listenBrainzPinnedHistory = []
            failures.append(AppLocalization.string("pin history"))
        }

        do {
            let loaded = try await listenBrainz.fetchFollowingPins(username: username, count: 12)
            guard isCurrentListenBrainzUser(username) else { return }
            listenBrainzFollowingPins = loaded
        } catch {
            guard isCurrentListenBrainzUser(username) else { return }
            guard !isCancellation(error) else {
                listenBrainzPinsStatus = previousStatus
                return
            }
            handleListenBrainz(error: error)
            listenBrainzFollowingPins = []
            failures.append(AppLocalization.string("following pins"))
        }

        if failures.isEmpty {
            listenBrainzPinsStatus = AppLocalization.string("Loaded \(listenBrainzPinnedHistory.count) pins and \(listenBrainzFollowingPins.count) following pins")
        } else {
            listenBrainzPinsStatus = AppLocalization.string("Loaded \(listenBrainzPinnedHistory.count) pins; failed: \(failures.joined(separator: ", "))")
        }
    }

    func refreshListenBrainzPlaylists() async {
        refreshListenBrainzState()
        guard listenBrainzEnabled, let username = listenBrainzUsername?.nilIfBlank else {
            listenBrainzPlaylists = []
            listenBrainzRecommendationPlaylists = []
            listenBrainzPlaylistsStatus = AppLocalization.string("Connect ListenBrainz to load playlists")
            return
        }

        let previousStatus = listenBrainzPlaylistsStatus
        listenBrainzPlaylistsStatus = AppLocalization.string("Loading playlists...")
        do {
            async let own = listenBrainz.fetchPlaylists(username: username, count: 16)
            async let recommended = listenBrainz.fetchRecommendationPlaylists(username: username, count: 16)
            let loaded = try await (own: own, recommended: recommended)
            guard isCurrentListenBrainzUser(username) else { return }
            listenBrainzPlaylists = loaded.own
            listenBrainzRecommendationPlaylists = loaded.recommended
            listenBrainzPlaylistsStatus = AppLocalization.string("Loaded \(listenBrainzPlaylists.count) playlists")
        } catch {
            guard isCurrentListenBrainzUser(username) else { return }
            guard !isCancellation(error) else {
                listenBrainzPlaylistsStatus = previousStatus
                return
            }
            handleListenBrainz(error: error)
            listenBrainzPlaylistsStatus = AppLocalization.string("Failed to load playlists")
        }
    }

    func followListenBrainz(user: String) async {
        let normalized = user.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else {
            listenBrainzSocialStatus = AppLocalization.string("Enter a username to follow")
            return
        }

        do {
            try await listenBrainz.follow(username: normalized)
            await refreshListenBrainzSocial()
            listenBrainzSocialStatus = AppLocalization.string("Now following \(normalized)")
        } catch {
            handleListenBrainz(error: error)
            listenBrainzSocialStatus = AppLocalization.string("Could not follow \(normalized)")
        }
    }

    func unfollowListenBrainz(user: String) async {
        let normalized = user.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else {
            listenBrainzSocialStatus = AppLocalization.string("Choose someone to unfollow")
            return
        }

        do {
            try await listenBrainz.unfollow(username: normalized)
            await refreshListenBrainzSocial()
            listenBrainzSocialStatus = AppLocalization.string("Unfollowed \(normalized)")
        } catch {
            handleListenBrainz(error: error)
            listenBrainzSocialStatus = AppLocalization.string("Could not unfollow \(normalized)")
        }
    }

    func shareListenBrainzRecommendation(
        _ recommendation: ListenBrainzRecommendedRecording,
        to recipients: [String],
        blurb: String
    ) async -> Bool {
        let users = recipients
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard let username = listenBrainzUsername?.nilIfBlank else {
            listenBrainzRecommendationShareStatus = AppLocalization.string("Validate ListenBrainz before sending recommendations")
            return false
        }
        guard !users.isEmpty else {
            listenBrainzRecommendationShareStatus = AppLocalization.string("Select at least one follower")
            return false
        }

        listenBrainzRecommendationShareStatus = AppLocalization.string("Sending recommendation...")
        do {
            try await listenBrainz.recommendRecording(
                recordingMbid: recommendation.recordingMbid,
                to: users,
                blurb: blurb,
                from: username
            )
            listenBrainzRecommendationShareStatus = users.count == 1
                ? AppLocalization.string("Sent to 1 follower")
                : AppLocalization.string("Sent to \(users.count) followers")
            return true
        } catch {
            handleListenBrainz(error: error)
            listenBrainzRecommendationShareStatus = AppLocalization.string("Could not send recommendation")
            return false
        }
    }

    func pinListenBrainzRecommendation(_ recommendation: ListenBrainzRecommendedRecording, blurb: String? = nil) async -> Bool {
        listenBrainzPinsStatus = AppLocalization.string("Pinning recording...")
        do {
            try await listenBrainz.pinRecording(recordingMbid: recommendation.recordingMbid, blurb: blurb)
            await refreshListenBrainzPins()
            listenBrainzPinsStatus = AppLocalization.string("Pinned \(recommendation.title)")
            return true
        } catch {
            handleListenBrainz(error: error)
            listenBrainzPinsStatus = AppLocalization.string("Could not pin recording")
            return false
        }
    }

    func pinListenBrainzRecording(recordingMbid: String, title: String, blurb: String? = nil) async -> Bool {
        refreshListenBrainzState()
        guard listenBrainzEnabled else {
            listenBrainzPinsStatus = AppLocalization.string("Connect ListenBrainz to pin recordings")
            return false
        }

        let trimmedMbid = recordingMbid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedMbid.isEmpty else {
            listenBrainzPinsStatus = AppLocalization.string("Missing recording MBID for pin")
            return false
        }

        let displayTitle = title.nilIfBlank ?? "recording"
        listenBrainzPinsStatus = AppLocalization.string("Pinning \(displayTitle)...")
        do {
            if let currentPinMBID = listenBrainzCurrentPin?.recordingMbid?.nilIfBlank,
               currentPinMBID.caseInsensitiveCompare(trimmedMbid) != .orderedSame {
                listenBrainzPinsStatus = AppLocalization.string("Replacing current ListenBrainz pin...")
                try await listenBrainz.unpinCurrentRecording()
                listenBrainzCurrentPin = nil
            }
            try await listenBrainz.pinRecording(recordingMbid: trimmedMbid, blurb: blurb)
            await refreshListenBrainzPins()
            listenBrainzPinsStatus = AppLocalization.string("Pinned \(displayTitle)")
            return true
        } catch {
            handleListenBrainz(error: error)
            listenBrainzPinsStatus = AppLocalization.string("Could not pin \(displayTitle)")
            return false
        }
    }

    func pinListenBrainzRecording(recordingMsid: String, title: String, blurb: String? = nil) async -> Bool {
        refreshListenBrainzState()
        guard listenBrainzEnabled else {
            listenBrainzPinsStatus = AppLocalization.string("Connect ListenBrainz to pin recordings")
            return false
        }

        let trimmedMsid = recordingMsid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedMsid.isEmpty else {
            listenBrainzPinsStatus = AppLocalization.string("Missing recording MSID for pin")
            return false
        }

        let displayTitle = title.nilIfBlank ?? "recording"
        listenBrainzPinsStatus = AppLocalization.string("Pinning \(displayTitle)...")
        do {
            if let currentPinMSID = listenBrainzCurrentPin?.recordingMsid?.nilIfBlank,
               currentPinMSID.caseInsensitiveCompare(trimmedMsid) != .orderedSame {
                listenBrainzPinsStatus = AppLocalization.string("Replacing current ListenBrainz pin...")
                try await listenBrainz.unpinCurrentRecording()
                listenBrainzCurrentPin = nil
            } else if listenBrainzCurrentPin?.recordingMbid?.nilIfBlank != nil {
                listenBrainzPinsStatus = AppLocalization.string("Replacing current ListenBrainz pin...")
                try await listenBrainz.unpinCurrentRecording()
                listenBrainzCurrentPin = nil
            }
            try await listenBrainz.pinRecording(recordingMsid: trimmedMsid, blurb: blurb)
            await refreshListenBrainzPins()
            listenBrainzPinsStatus = AppLocalization.string("Pinned \(displayTitle)")
            return true
        } catch {
            handleListenBrainz(error: error)
            listenBrainzPinsStatus = AppLocalization.string("Could not pin \(displayTitle)")
            return false
        }
    }

    func pinListenBrainzTrack(
        title: String,
        artist: String,
        album: String?,
        recordingMbid: String?,
        blurb: String? = nil
    ) async -> Bool {
        if let recordingMbid = recordingMbid?.nilIfBlank {
            return await pinListenBrainzRecording(recordingMbid: recordingMbid, title: title, blurb: blurb)
        }

        refreshListenBrainzState()
        guard listenBrainzEnabled else {
            listenBrainzPinsStatus = AppLocalization.string("Connect ListenBrainz to pin recordings")
            return false
        }

        if let recordingMSID = await listenBrainzRecentRecordingMSID(title: title, artist: artist) {
            return await pinListenBrainzRecording(recordingMsid: recordingMSID, title: title, blurb: blurb)
        }

        listenBrainzPinsStatus = AppLocalization.string("Resolving \(title) in MusicBrainz...")
        do {
            let details = try await musicBrainz.lookup(track: title, artist: artist, release: album)
            guard let resolvedRecordingMBID = details.recordingMBID?.nilIfBlank else {
                if let recordingMSID = await listenBrainzRecentRecordingMSID(title: title, artist: artist, forceRefresh: true) {
                    return await pinListenBrainzRecording(recordingMsid: recordingMSID, title: title, blurb: blurb)
                }
                listenBrainzPinsStatus = AppLocalization.string("No ListenBrainz recording identity found for \(title)")
                return false
            }
            return await pinListenBrainzRecording(
                recordingMbid: resolvedRecordingMBID,
                title: details.trackName ?? title,
                blurb: blurb
            )
        } catch {
            handleListenBrainz(error: error)
            if let recordingMSID = await listenBrainzRecentRecordingMSID(title: title, artist: artist, forceRefresh: true) {
                return await pinListenBrainzRecording(recordingMsid: recordingMSID, title: title, blurb: blurb)
            }
            listenBrainzPinsStatus = AppLocalization.string("No ListenBrainz recording identity found for \(title)")
            return false
        }
    }

    func unpinListenBrainzCurrent() async -> Bool {
        listenBrainzPinsStatus = AppLocalization.string("Removing current pin...")
        do {
            try await listenBrainz.unpinCurrentRecording()
            await refreshListenBrainzPins()
            listenBrainzPinsStatus = AppLocalization.string("Current pin removed")
            return true
        } catch {
            handleListenBrainz(error: error)
            listenBrainzPinsStatus = AppLocalization.string("Could not remove current pin")
            return false
        }
    }

    func deleteListenBrainzPin(rowID: Int, title: String) async -> Bool {
        let displayTitle = title.nilIfBlank ?? "pin"
        listenBrainzPinsStatus = AppLocalization.string("Deleting \(displayTitle)...")
        do {
            try await listenBrainz.deletePin(rowID: rowID)
            await refreshListenBrainzPins()
            listenBrainzPinsStatus = AppLocalization.string("Deleted \(displayTitle)")
            return true
        } catch {
            handleListenBrainz(error: error)
            listenBrainzPinsStatus = AppLocalization.string("Could not delete \(displayTitle)")
            return false
        }
    }

    func deleteListenBrainzListen(_ scrobble: CompatibilityRecentScrobble) async -> Bool {
        let displayTitle = scrobble.track.nilIfBlank ?? "listen"
        refreshListenBrainzState()
        guard listenBrainzEnabled else {
            scrobblesStatus = AppLocalization.string("Connect ListenBrainz to delete listens")
            return false
        }
        guard let listenedAt = scrobble.playedAt,
              let recordingMsid = scrobble.recordingMsid?.nilIfBlank else {
            scrobblesStatus = AppLocalization.string("Cannot delete \(displayTitle): missing ListenBrainz listen identity")
            return false
        }

        scrobblesStatus = AppLocalization.string("Deleting \(displayTitle)...")
        do {
            try await listenBrainz.deleteListen(listenedAt: listenedAt, recordingMsid: recordingMsid)
            latestScrobbles.removeAll {
                $0.id == scrobble.id || ($0.playedAt == listenedAt && $0.recordingMsid == recordingMsid)
            }
            listenBrainzStats = listenBrainzStats?.removingRecentListen {
                $0.listenedAt == listenedAt && $0.recordingMSID == recordingMsid
            }
            scrobblesStatus = AppLocalization.string("Queued deletion for \(displayTitle)")
            return true
        } catch {
            handleListenBrainz(error: error)
            scrobblesStatus = AppLocalization.string("Could not delete \(displayTitle)")
            return false
        }
    }

    func toggleCurrentTrackLove() async {
        guard let track = currentTrack else {
            listenBrainzFeedbackStatus = AppLocalization.string("Pick a track to love")
            return
        }
        guard !isUpdatingListenBrainzFeedback else { return }

        refreshListenBrainzState()
        guard listenBrainzEnabled else {
            listenBrainzFeedbackStatus = AppLocalization.string("Connect ListenBrainz to love tracks")
            return
        }

        isUpdatingListenBrainzFeedback = true
        let shouldLove = !listenBrainzCurrentTrackLoved
        listenBrainzFeedbackStatus = shouldLove
            ? AppLocalization.string("Loving \(track.title)...")
            : AppLocalization.string("Removing love for \(track.title)...")
        // If the track changes meanwhile, the state on screen belongs to the
        // new one, which starts with its own.
        func isCurrent() -> Bool { currentTrack?.id == track.id }
        defer {
            if isCurrent() { isUpdatingListenBrainzFeedback = false }
        }

        do {
            let identity = try await listenBrainzFeedbackIdentity(for: track)
            switch identity {
            case let .recordingMBID(mbid):
                if shouldLove {
                    try await listenBrainz.loveRecording(recordingMbid: mbid)
                } else {
                    try await listenBrainz.unloveRecording(recordingMbid: mbid)
                }
            case let .recordingMSID(msid):
                if shouldLove {
                    try await listenBrainz.loveRecording(recordingMsid: msid)
                } else {
                    try await listenBrainz.unloveRecording(recordingMsid: msid)
                }
            }
            rememberLove(title: track.title, artist: track.artist, loved: shouldLove)
            guard isCurrent() else { return }
            listenBrainzCurrentTrackLoved = shouldLove
            listenBrainzFeedbackStatus = shouldLove
                ? AppLocalization.string("Loved \(track.title)")
                : AppLocalization.string("Removed love for \(track.title)")
        } catch {
            handleListenBrainz(error: error)
            guard isCurrent() else { return }
            listenBrainzFeedbackStatus = shouldLove
                ? AppLocalization.string("Could not love \(track.title)")
                : AppLocalization.string("Could not remove love for \(track.title)")
        }
    }

    func createListenBrainzPlaylist(title: String, from recommendations: [ListenBrainzRecommendedRecording]) async -> Bool {
        let mbids = recommendations.map(\.recordingMbid)
        guard !mbids.isEmpty else {
            listenBrainzPlaylistsStatus = AppLocalization.string("Choose at least one recommendation")
            return false
        }

        listenBrainzPlaylistsStatus = AppLocalization.string("Creating playlist...")
        do {
            try await listenBrainz.createPlaylist(title: title, recordingMBIDs: mbids)
            await refreshListenBrainzPlaylists()
            listenBrainzPlaylistsStatus = AppLocalization.string("Created playlist \(title)")
            return true
        } catch {
            handleListenBrainz(error: error)
            listenBrainzPlaylistsStatus = AppLocalization.string("Could not create playlist")
            return false
        }
    }

    func signIn(username: String, password: String) async {
        authError = nil
        guard !username.isEmpty, !password.isEmpty else {
            authError = AppLocalization.string("Username and password are required.")
            return
        }

        let previouslySubmittable = submittableBackends
        do {
            let session = try await api.authenticate(username: username, password: password)
            sessionStore.save(session)
            storedAccounts = sessionStore.allSessions()
            isAuthenticated = api.isAuthenticated
            sessionUsername = session.name
            friendGraphCache = [:]
            separationByUser = [:]
            separationStatus = AppLocalization.string("Not calculated")
            socialGraph = nil
            updateRetrySchedule(previouslySubmittable: previouslySubmittable)
            await validateSessionOnStartup()
            await refreshProfileData()
            await refreshScrobblesData()
            await refreshFriendsData()
            await refreshNeighboursData()
            startFriendsAutoRefresh()
        } catch {
            handle(error: error)
            authError = lastAPIError
        }
    }

    func signOut() {
        api.clearSession()
        sessionStore.clear()
        storedAccounts = sessionStore.allSessions()
        isAuthenticated = false
        sessionUsername = nil
        authError = nil
        sessionStatus = AppLocalization.string("Not authenticated")
        capabilitiesStatus = AppLocalization.string("Unknown")
        validationSource = "Live"
        profile = nil
        inspectedTrackDetails = nil
        inspectedArtistDetails = nil
        inspectedOpenEntityDetails = nil
        inspectStatus = AppLocalization.string("Select a listen to inspect")
        latestScrobbles = []
        weeklyTopArtists = []
        monthlyTopArtists = []
        yearlyTopArtists = []
        overallTopArtists = []
        globalTopArtistNames = []
        lovedTracksCount = nil
        tracksPerDayAverage = nil
        profileStatus = AppLocalization.string("Not loaded")
        scrobblesStatus = AppLocalization.string("Not loaded")
        isSubscriber = false
        friendsListening = []
        friendsStatus = AppLocalization.string("Not loaded")
        neighbours = []
        neighboursStatus = AppLocalization.string("Not loaded")
        listenBrainzFollowers = []
        listenBrainzFollowing = []
        listenBrainzSimilarUsers = []
        listenBrainzSocialListens = []
        listenBrainzCompatibility = nil
        listenBrainzCompatibilityTarget = nil
        listenBrainzCompatibilityStatus = AppLocalization.string("Not loaded")
        listenBrainzSocialStatus = AppLocalization.string("Not loaded")
        listenBrainzArtistMap = []
        listenBrainzArtistMapStatus = AppLocalization.string("Not loaded")
        listenBrainzArtistAffinityGraph = nil
        listenBrainzArtistAffinityStatus = AppLocalization.string("Not loaded")
        listenBrainzRecommendations = []
        listenBrainzRecommendationsStatus = AppLocalization.string("Not loaded")
        listenBrainzRecommendationShareStatus = AppLocalization.string("Pick a recommendation to share")
        listenBrainzCurrentPin = nil
        listenBrainzPinnedHistory = []
        listenBrainzFollowingPins = []
        listenBrainzPinsStatus = AppLocalization.string("Not loaded")
        listenBrainzPlaylists = []
        listenBrainzRecommendationPlaylists = []
        listenBrainzPlaylistsStatus = AppLocalization.string("Not loaded")
        listenBrainzCurrentTrackLoved = false
        listenBrainzFeedbackStatus = AppLocalization.string("Connect ListenBrainz to love tracks")
        isUpdatingListenBrainzFeedback = false
        currentListenBrainzRecordingMSID = nil
        separationByUser = [:]
        separationStatus = AppLocalization.string("Not calculated")
        socialGraph = nil
        separationTask?.cancel()
        separationTask = nil
        friendGraphCache = [:]
        friendsRefreshTask?.cancel()
        friendsRefreshTask = nil
        cancelRetrySchedule()
        scheduleRetryIfNeeded()
    }

    func switchAccount(username: String) async {
        guard let targetSession = sessionStore.allSessions().first(where: {
            $0.name.caseInsensitiveCompare(username) == .orderedSame
        }) else {
            return
        }
        let previouslySubmittable = submittableBackends
        sessionStore.setActive(username: targetSession.name)
        api.restoreSession(targetSession)
        storedAccounts = sessionStore.allSessions()
        isAuthenticated = api.isAuthenticated
        sessionUsername = targetSession.name
        authError = nil
        friendGraphCache = [:]
        separationByUser = [:]
        separationStatus = AppLocalization.string("Not calculated")
        socialGraph = nil
        updateRetrySchedule(previouslySubmittable: previouslySubmittable)
        await validateSessionOnStartup()
        await refreshProfileData()
        await refreshScrobblesData()
        await refreshFriendsData()
        await refreshNeighboursData()
        startFriendsAutoRefresh()
    }

    func removeAccount(username: String) async {
        let removingActive = sessionUsername?.caseInsensitiveCompare(username) == .orderedSame
        sessionStore.remove(username: username)
        storedAccounts = sessionStore.allSessions()

        guard removingActive else { return }

        api.clearSession()
        if let nextSession = sessionStore.load() {
            api.restoreSession(nextSession)
            isAuthenticated = api.isAuthenticated
            sessionUsername = nextSession.name
            authError = nil
            await validateSessionOnStartup()
            await refreshProfileData()
            await refreshScrobblesData()
            await refreshFriendsData()
            await refreshNeighboursData()
            startFriendsAutoRefresh()
        } else {
            isAuthenticated = false
            sessionUsername = nil
            sessionStatus = AppLocalization.string("Not authenticated")
            capabilitiesStatus = AppLocalization.string("Unknown")
            validationSource = "Live"
            profile = nil
            latestScrobbles = []
            friendsListening = []
            neighbours = []
            weeklyTopArtists = []
            monthlyTopArtists = []
            yearlyTopArtists = []
            overallTopArtists = []
            globalTopArtistNames = []
            lovedTracksCount = nil
            tracksPerDayAverage = nil
            profileStatus = AppLocalization.string("Not loaded")
            scrobblesStatus = AppLocalization.string("Not loaded")
            friendsStatus = AppLocalization.string("Not loaded")
            neighboursStatus = AppLocalization.string("Not loaded")
            isSubscriber = false
        }
    }

    func refreshExplore() async {
        guard let track = currentTrack else {
            exploreStatus = AppLocalization.string("Waiting for track")
            currentTrackDetails = nil
            currentArtistDetails = nil
            currentOpenEntityDetails = nil
            currentOpenEnrichment = nil
            return
        }
        await refreshExploreData(for: track)
    }

    func refreshProfile() async {
        await refreshProfileData()
    }

    func refreshScrobbles() async {
        await refreshScrobblesData()
    }

    func artworkURL(
        for scrobble: CompatibilityRecentScrobble,
        preloadedTrackImageURL: String? = nil,
        preloadedOpenImageURL: String? = nil,
        preloadedTrackDetailsLoaded: Bool = false,
        preloadedOpenDetailsLoaded: Bool = false
    ) async -> String? {
        let cachedResolution = await artworkResolution(
            for: scrobble,
            preloadedTrackImageURL: preloadedTrackImageURL,
            preloadedOpenImageURL: preloadedOpenImageURL,
            preloadedTrackDetailsLoaded: preloadedTrackDetailsLoaded,
            preloadedOpenDetailsLoaded: preloadedOpenDetailsLoaded
        )
        return cachedResolution?.url
    }

    func artworkResolution(
        for scrobble: CompatibilityRecentScrobble,
        preloadedTrackImageURL: String? = nil,
        preloadedOpenImageURL: String? = nil,
        preloadedTrackDetailsLoaded: Bool = false,
        preloadedOpenDetailsLoaded: Bool = false
    ) async -> ArtworkResolution? {
        let key = artworkCacheKey(
            artist: scrobble.artist,
            track: scrobble.track,
            album: scrobble.album
        )
        var candidates: [ArtworkResolutionCandidate] = []
        if let sourceResolution = scrobble.artworkResolution {
            candidates.append(ArtworkResolutionCandidate(
                url: sourceResolution.url,
                level: sourceResolution.level,
                provider: sourceResolution.provider,
                sourceURL: sourceResolution.sourceURL
            ))
        }
        // Credentialed compatibility artwork is intentionally excluded. The
        // parameters remain for source compatibility while all callers migrate
        // to the typed credential-free result.
        _ = preloadedTrackImageURL
        if let imageURL = preloadedOpenImageURL {
            candidates.append(ArtworkResolutionCandidate(
                url: imageURL,
                level: .album,
                provider: .coverArtArchive
            ))
        }
        if let resolution = ArtworkResolutionPolicy.resolve(candidates: candidates, target: .track) {
            cacheArtwork(resolution, key: key, source: scrobble)
            return resolution
        }
        if let cached = listenArtworkCache[key] {
            return cached
        }

        if let inFlight = listenArtworkTasks[key] {
            return await inFlight.task.value
        }

        guard !preloadedTrackDetailsLoaded || !preloadedOpenDetailsLoaded else {
            return nil
        }

        let taskID = UUID()
        let lookupTask = Task<ArtworkResolution?, Never> { @MainActor [weak self] in
            guard let self else { return nil }
            return await self.fetchArtworkResolution(
                for: scrobble,
                preloadedTrackDetailsLoaded: preloadedTrackDetailsLoaded,
                preloadedOpenDetailsLoaded: preloadedOpenDetailsLoaded
            )
        }
        listenArtworkTasks[key] = (taskID, lookupTask)
        let resolution = await lookupTask.value
        if listenArtworkTasks[key]?.id == taskID {
            listenArtworkTasks[key] = nil
        }
        if let resolution {
            cacheArtwork(resolution, key: key, source: scrobble)
        }
        return resolution
    }

    /// The single entry point for UI surfaces that have an entity identity but
    /// not a fully hydrated listen. It shares the history cache and in-flight
    /// tasks, while enforcing level-specific fallback semantics.
    func artworkResolution(
        artist: String,
        track: String? = nil,
        album: String? = nil,
        target: ArtworkLevel,
        sourceResolution: ArtworkResolution? = nil
    ) async -> ArtworkResolution? {
        if target == .track, let track = track?.nilIfBlank {
            return await artworkResolution(for: CompatibilityRecentScrobble(
                id: "artwork|\(artist)|\(track)|\(album ?? "")",
                track: track,
                artist: artist,
                album: album,
                artworkResolution: sourceResolution,
                url: nil,
                loved: false,
                playedAt: nil,
                nowPlaying: false,
                recordingMbid: nil,
                recordingMsid: nil
            ))
        }

        let key = artworkCacheKey(
            artist: artist,
            track: track ?? "",
            album: album,
            target: target
        )
        if let sourceResolution,
           let selected = ArtworkResolutionPolicy.resolve(
               candidates: [ArtworkResolutionCandidate(
                   url: sourceResolution.url,
                   level: sourceResolution.level,
                   provider: sourceResolution.provider,
                   sourceURL: sourceResolution.sourceURL
               )],
               target: target
           ) {
            listenArtworkCache[key] = selected
            return selected
        }
        if let cached = listenArtworkCache[key] {
            return cached
        }
        if let inFlight = listenArtworkTasks[key] {
            return await inFlight.task.value
        }

        let taskID = UUID()
        let lookupTask = Task<ArtworkResolution?, Never> { @MainActor [weak self] in
            guard let self,
                  let details = try? await self.musicBrainz.lookup(
                      track: target == .artist ? nil : track?.nilIfBlank,
                      artist: artist,
                      release: album?.nilIfBlank
                  ) else {
                return nil
            }
            let candidates: [ArtworkResolutionCandidate]
            if target == .artist {
                candidates = [details.effectiveArtistArtworkResolution].compactMap { resolution in
                    resolution.map {
                        ArtworkResolutionCandidate(
                            url: $0.url,
                            level: $0.level,
                            provider: $0.provider,
                            sourceURL: $0.sourceURL
                        )
                    }
                }
            } else {
                candidates = [
                    details.effectiveArtworkResolution,
                    details.effectiveArtistArtworkResolution
                ].compactMap { resolution in
                    resolution.map {
                        ArtworkResolutionCandidate(
                            url: $0.url,
                            level: $0.level,
                            provider: $0.provider,
                            sourceURL: $0.sourceURL
                        )
                    }
                }
            }
            return ArtworkResolutionPolicy.resolve(candidates: candidates, target: target)
        }
        listenArtworkTasks[key] = (taskID, lookupTask)
        let resolution = await lookupTask.value
        if listenArtworkTasks[key]?.id == taskID {
            listenArtworkTasks[key] = nil
        }
        if let resolution {
            listenArtworkCache[key] = resolution
        }
        return resolution
    }

    /// Resolves and persists artwork for every queued submission that refers
    /// to the same listen. Queue rows therefore consume the same typed cache as
    /// history and the dashboard, and a relaunch cannot regress them to a
    /// placeholder after a successful lookup.
    func resolveArtworkForQueuedJob(_ job: ScrobbleSubmissionJob) async -> ArtworkResolution? {
        if let existing = job.track.artworkResolution?.automaticArtworkResolution {
            return existing
        }

        let source = CompatibilityRecentScrobble(
            id: "queue-\(job.id.uuidString)",
            track: job.track.title,
            artist: job.track.artist,
            album: job.track.album,
            artworkResolution: job.track.artworkResolution,
            url: nil,
            loved: false,
            playedAt: job.track.startedAt,
            nowPlaying: false,
            recordingMbid: nil,
            recordingMsid: nil
        )
        guard let resolution = await artworkResolution(for: source)?.automaticArtworkResolution else {
            return nil
        }

        let fingerprint = job.track.fingerprint
        guard queuedSubmissionJobs.contains(where: { $0.id == job.id }) else {
            return resolution
        }
        queuedSubmissionJobs = queuedSubmissionJobs.map { queuedJob in
            guard queuedJob.track.fingerprint == fingerprint else { return queuedJob }
            return queuedJob.replacingTrack(queuedJob.track.replacingArtworkResolution(resolution))
        }
        persistQueue()
        return resolution
    }

    private func fetchArtworkResolution(
        for scrobble: CompatibilityRecentScrobble,
        preloadedTrackDetailsLoaded: Bool,
        preloadedOpenDetailsLoaded: Bool
    ) async -> ArtworkResolution? {
        _ = preloadedTrackDetailsLoaded
        let details = preloadedOpenDetailsLoaded
            ? nil
            : try? await musicBrainz.lookup(
                track: scrobble.track,
                artist: scrobble.artist,
                release: scrobble.album
            )
        if let details {
            let openCandidates = [
                details.artworkResolution.map {
                    ArtworkResolutionCandidate(
                        url: $0.url,
                        level: $0.level,
                        provider: $0.provider,
                        sourceURL: $0.sourceURL
                    )
                },
                details.artistArtworkResolution.map {
                    ArtworkResolutionCandidate(
                        url: $0.url,
                        level: $0.level,
                        provider: $0.provider,
                        sourceURL: $0.sourceURL
                    )
                }
            ].compactMap { $0 }
            return ArtworkResolutionPolicy.resolve(candidates: openCandidates, target: .track)
        }
        return nil
    }

    private func cacheArtwork(
        _ resolution: ArtworkResolution,
        key: String,
        source: CompatibilityRecentScrobble
    ) {
        listenArtworkCache[key] = resolution

        guard currentTrackArtworkResolution == nil,
              let currentTrack,
              normalizedArtworkComponent(currentTrack.artist) == normalizedArtworkComponent(source.artist),
              normalizedArtworkComponent(currentTrack.title) == normalizedArtworkComponent(source.track) else {
            return
        }

        let releaseMatches = normalizedArtworkComponent(currentTrack.album ?? "")
            == normalizedArtworkComponent(source.album ?? "")
        if resolution.level == .track || resolution.level == .artist || releaseMatches {
            currentTrackArtworkResolution = resolution
        }
    }

    private func artworkCacheKey(
        artist: String,
        track: String,
        album: String?,
        target: ArtworkLevel = .track
    ) -> String {
        [target.rawValue, artist, track, album ?? ""]
            .map(normalizedArtworkComponent)
            .joined(separator: "::")
    }

    private func normalizedArtworkComponent(_ value: String) -> String {
        value
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func refreshFriends() async {
        await refreshFriendsData()
    }

    func refreshNeighbours() async {
        await refreshNeighboursData()
    }

    func prepareSocialGraph(for targetUser: String) async {
        let target = targetUser.trimmingCharacters(in: .whitespacesAndNewlines)
        separationTask?.cancel()
        socialGraph = nil
        guard !target.isEmpty else {
            separationStatus = AppLocalization.string("No target user selected")
            socialGraph = nil
            return
        }
        guard isAuthenticated else {
            separationStatus = AppLocalization.string("Sign in to calculate separation")
            socialGraph = nil
            return
        }
        guard let source = api.sessionUsername?.trimmingCharacters(in: .whitespacesAndNewlines), !source.isEmpty else {
            separationStatus = AppLocalization.string("No source user available")
            socialGraph = nil
            return
        }

        let targetLower = target.lowercased()
        let sourceLower = source.lowercased()
        if targetLower == sourceLower {
            separationByUser[targetLower] = 0
            separationStatus = AppLocalization.string("You are 0° away from \(target)")
            socialGraph = SocialGraphSnapshot(
                sourceUser: source,
                nodes: [
                    SocialGraphNode(
                        id: sourceLower,
                        displayName: source,
                        degree: 0,
                        isTarget: true,
                        isSource: true
                    )
                ],
                edges: [],
                generatedAt: Date()
            )
            return
        }

        separationStatus = AppLocalization.string("Calculating path to \(target)...")
        let results = await bfsDegrees(
            from: source,
            targets: [target],
            maxDepth: detailedSeparationDepth,
            includeContext: false
        )
        guard !Task.isCancelled else { return }
        socialGraph = results.graph

        if let degree = results.degrees[targetLower] {
            separationByUser[targetLower] = degree
            separationStatus = AppLocalization.string("Found a \(degree)° path to \(target)")
        } else {
            separationByUser[targetLower] = nil
            separationStatus = AppLocalization.string("No path found within \(detailedSeparationDepth)° for \(target)")
        }
    }

    func separationDegree(for user: String) -> Int? {
        separationByUser[user.lowercased()]
    }

    func inspect(track: String, artist: String) async {
        let item = CompatibilityRecentScrobble(
            id: "\(artist)|\(track)|inspect",
            track: track,
            artist: artist,
            album: nil,
            imageURL: nil,
            url: nil,
            loved: false,
            playedAt: nil,
            nowPlaying: false,
            recordingMbid: nil,
            recordingMsid: nil
        )
        await inspect(scrobble: item)
    }

    func inspect(scrobble: CompatibilityRecentScrobble) async {
        let id = UUID()
        inspectionID = id
        func isCurrent() -> Bool { inspectionID == id }
        inspectStatus = AppLocalization.string("Loading detail...")
        lastAPIError = nil
        lastRecoveryHint = nil
        inspectedTrackDetails = nil
        inspectedArtistDetails = nil
        inspectedOpenEntityDetails = nil
        inspectedOpenEnrichment = nil
        inspectedSimilarTracks = []
        inspectedSimilarAlbums = []

        var loadedAnything = false
        var degraded = false
        let isArtistOnlyInspection = scrobble.id.hasPrefix("deep-artist-")
        let isAlbumInspection = scrobble.id.hasPrefix("deep-album-")

        do {
            let details = try await musicBrainz.lookup(
                track: (!isArtistOnlyInspection && !isAlbumInspection) ? scrobble.track : nil,
                artist: scrobble.artist,
                release: isAlbumInspection ? (scrobble.album ?? scrobble.track) : scrobble.album
            )
            guard isCurrent() else { return }
            inspectedOpenEntityDetails = details
            let enrichment = await loadOpenEnrichment(
                details: details,
                track: (!isArtistOnlyInspection && !isAlbumInspection) ? scrobble.track : nil,
                artist: scrobble.artist,
                release: isAlbumInspection ? (scrobble.album ?? scrobble.track) : scrobble.album
            )
            guard isCurrent() else { return }
            inspectedOpenEnrichment = enrichment
            inspectedArtistDetails = openArtistDetails(
                fallback: openArtistFallback(from: details, enrichment: enrichment),
                originalArtist: scrobble.artist
            )
            loadedAnything = true
        } catch is CancellationError {
            return
        } catch {
            guard isCurrent() else { return }
            degraded = true
            lastAPIError = error.localizedDescription
        }

        guard isAuthenticated else {
            inspectStatus = loadedAnything
                ? (degraded
                    ? AppLocalization.string("Loaded open metadata (limited)")
                    : AppLocalization.string("Loaded open metadata"))
                : AppLocalization.string("MusicBrainz lookup failed")
            return
        }

        if !isArtistOnlyInspection && !isAlbumInspection {
            do {
                let result = try await fetchWithRetry {
                    try await self.api.fetchTrackDetails(artist: scrobble.artist, track: scrobble.track)
                }
                guard isCurrent() else { return }
                inspectedTrackDetails = result
                loadedAnything = true
            } catch is CancellationError {
                return
            } catch {
                guard isCurrent() else { return }
                inspectedTrackDetails = CompatibilityTrackDetails(
                    name: scrobble.track,
                    artist: scrobble.artist,
                    album: scrobble.album,
                    imageURL: scrobble.imageURL,
                    listeners: nil,
                    playcount: nil,
                    userPlaycount: nil,
                    url: scrobble.url,
                    summary: AppLocalization.string("Detailed track metadata is temporarily unavailable."),
                    tags: []
                )
                loadedAnything = true
                degraded = true
                handle(error: error)
            }

            do {
                let result = try await fetchWithRetry {
                    try await self.api.fetchSimilarTracks(artist: scrobble.artist, track: scrobble.track, limit: 8)
                }
                guard isCurrent() else { return }
                inspectedSimilarTracks = result
                loadedAnything = true
            } catch is CancellationError {
                return
            } catch {
                guard isCurrent() else { return }
                inspectedSimilarTracks = []
                degraded = true
                handle(error: error)
            }
        }

        if isAlbumInspection {
            do {
                let result = try await fetchWithRetry {
                    try await self.api.fetchSimilarAlbums(
                        artist: scrobble.artist,
                        album: scrobble.album ?? scrobble.track,
                        limit: 8
                    )
                }
                guard isCurrent() else { return }
                inspectedSimilarAlbums = result
                loadedAnything = true
            } catch is CancellationError {
                return
            } catch {
                guard isCurrent() else { return }
                inspectedSimilarAlbums = []
                degraded = true
                handle(error: error)
            }
        }

        do {
            let compatibilityArtistDetails = try await fetchWithRetry {
                try await self.api.fetchArtistDetails(artist: scrobble.artist)
            }
            guard isCurrent() else { return }
            if let openDetails = inspectedArtistDetails {
                inspectedArtistDetails = mergeArtistDetails(
                    preferredOpenDetails: openDetails,
                    compatibilityDetails: compatibilityArtistDetails
                )
            } else {
                inspectedArtistDetails = compatibilityArtistDetails
            }
            loadedAnything = true
        } catch is CancellationError {
            return
        } catch {
            guard isCurrent() else { return }
            inspectedArtistDetails = inspectedArtistDetails ?? CompatibilityArtistDetails(
                    name: scrobble.artist,
                    imageURL: nil,
                    listeners: nil,
                    playcount: nil,
                    userPlaycount: nil,
                    url: nil,
                    summary: AppLocalization.string("Artist biography and stats are temporarily unavailable."),
                    tags: [],
                    similarArtists: []
                )
            loadedAnything = true
            degraded = true
            handle(error: error)
        }

        if loadedAnything {
            inspectStatus = degraded
                ? AppLocalization.string("Loaded (limited)")
                : AppLocalization.string("Loaded")
        } else {
            inspectStatus = AppLocalization.string("Failed to load detail")
        }
    }

    private func fetchWithRetry<T>(_ work: @escaping () async throws -> T) async throws -> T {
        do {
            return try await work()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            guard shouldRetryInspection(error) else {
                throw error
            }
            await sleepFunction(550_000_000)
            return try await work()
        }
    }

    private func shouldRetryInspection(_ error: Error) -> Bool {
        if let apiError = error as? CompatibilityAPIError {
            switch apiError {
            case .networkUnavailable, .transport, .rateLimited:
                return true
            default:
                return false
            }
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost, .cannotConnectToHost:
                return true
            default:
                return false
            }
        }
        return false
    }

    func clearInspection() {
        inspectionID = UUID()
        inspectedTrackDetails = nil
        inspectedArtistDetails = nil
        inspectedOpenEntityDetails = nil
        inspectedOpenEnrichment = nil
        inspectedSimilarTracks = []
        inspectedSimilarAlbums = []
        inspectStatus = AppLocalization.string("Select a listen to inspect")
    }

    func love(scrobble: CompatibilityRecentScrobble) async {
        do {
            try await api.love(track: scrobble.track, artist: scrobble.artist)
            if let index = latestScrobbles.firstIndex(where: { $0.id == scrobble.id }) {
                let item = latestScrobbles[index]
                latestScrobbles[index] = CompatibilityRecentScrobble(
                    id: item.id,
                    track: item.track,
                    artist: item.artist,
                    album: item.album,
                    imageURL: item.imageURL,
                    url: item.url,
                    loved: true,
                    playedAt: item.playedAt,
                    nowPlaying: item.nowPlaying,
                    recordingMbid: item.recordingMbid,
                    recordingMsid: item.recordingMsid
                )
            }
        } catch {
            handle(error: error)
        }
    }

    func toggleLove(scrobble: CompatibilityRecentScrobble) async {
        if listenBrainzEnabled {
            await toggleListenBrainzLove(
                title: scrobble.track,
                artist: scrobble.artist,
                album: scrobble.album,
                recordingMbid: nil,
                recordingMsid: nil,
                currentlyLoved: scrobble.loved,
                sourceScrobbleID: scrobble.id
            )
            return
        }

        do {
            if scrobble.loved {
                try await api.unlove(track: scrobble.track, artist: scrobble.artist)
                updateLovedState(for: scrobble.id, loved: false)
            } else {
                try await api.love(track: scrobble.track, artist: scrobble.artist)
                updateLovedState(for: scrobble.id, loved: true)
            }
        } catch {
            handle(error: error)
        }
    }

    func toggleListenBrainzLove(
        title: String,
        artist: String,
        album: String?,
        recordingMbid: String?,
        recordingMsid: String?,
        currentlyLoved: Bool,
        sourceScrobbleID: String? = nil
    ) async {
        guard !isUpdatingListenBrainzFeedback else { return }

        refreshListenBrainzState()
        guard listenBrainzEnabled else {
            listenBrainzFeedbackStatus = AppLocalization.string("Connect ListenBrainz to love tracks")
            return
        }

        isUpdatingListenBrainzFeedback = true
        let shouldLove = !currentlyLoved
        let displayTitle = title.nilIfBlank ?? "track"
        listenBrainzFeedbackStatus = shouldLove
            ? AppLocalization.string("Loving \(displayTitle)...")
            : AppLocalization.string("Removing love for \(displayTitle)...")
        defer { isUpdatingListenBrainzFeedback = false }

        do {
            let identity = try await listenBrainzFeedbackIdentity(
                title: title,
                artist: artist,
                album: album,
                recordingMbid: recordingMbid,
                recordingMsid: recordingMsid
            )
            switch identity {
            case let .recordingMBID(mbid):
                if shouldLove {
                    try await listenBrainz.loveRecording(recordingMbid: mbid)
                } else {
                    try await listenBrainz.unloveRecording(recordingMbid: mbid)
                }
            case let .recordingMSID(msid):
                if shouldLove {
                    try await listenBrainz.loveRecording(recordingMsid: msid)
                } else {
                    try await listenBrainz.unloveRecording(recordingMsid: msid)
                }
            }

            rememberLove(title: title, artist: artist, loved: shouldLove)
            if let sourceScrobbleID {
                updateLovedState(for: sourceScrobbleID, loved: shouldLove)
            }
            if let currentTrack, songKey(title: currentTrack.title, artist: currentTrack.artist) == songKey(title: title, artist: artist) {
                listenBrainzCurrentTrackLoved = shouldLove
            }
            listenBrainzFeedbackStatus = shouldLove
                ? AppLocalization.string("Loved \(displayTitle)")
                : AppLocalization.string("Removed love for \(displayTitle)")
        } catch {
            handleListenBrainz(error: error)
            listenBrainzFeedbackStatus = shouldLove
                ? AppLocalization.string("Could not love \(displayTitle)")
                : AppLocalization.string("Could not remove love for \(displayTitle)")
        }
    }

    func isCurrentListenBrainzPin(
        title: String,
        artist: String,
        recordingMbid: String? = nil,
        recordingMsid: String? = nil
    ) -> Bool {
        guard let currentPin = listenBrainzCurrentPin else { return false }
        if let recordingMbid = recordingMbid?.nilIfBlank,
           let currentMbid = currentPin.recordingMbid?.nilIfBlank,
           recordingMbid.caseInsensitiveCompare(currentMbid) == .orderedSame {
            return true
        }
        if let recordingMsid = recordingMsid?.nilIfBlank,
           let currentMsid = currentPin.recordingMsid?.nilIfBlank,
           recordingMsid.caseInsensitiveCompare(currentMsid) == .orderedSame {
            return true
        }
        return listenIdentityMatches(
            track: currentPin.trackName,
            artist: currentPin.artistName,
            title: title,
            requestedArtist: artist
        )
    }

    private func updateLovedState(for id: String, loved: Bool) {
        guard let index = latestScrobbles.firstIndex(where: { $0.id == id }) else { return }
        latestScrobbles[index] = latestScrobbles[index].withLoved(loved)
    }

    private func songKey(title: String, artist: String) -> String {
        "\(normalizedName(artist))|\(normalizedName(title))"
    }

    private func rememberLove(title: String, artist: String, loved: Bool) {
        let key = songKey(title: title, artist: artist)
        if loved {
            lovedSongs.insert(key)
        } else {
            lovedSongs.remove(key)
        }
        latestScrobbles = latestScrobbles.map {
            songKey(title: $0.track, artist: $0.artist) == key ? $0.withLoved(loved) : $0
        }
    }

    func submitQueued() async {
        // Jobs whose backend is switched off, signed out or has a rejected
        // token are held in the queue. On their own they are no reason to run.
        guard scrobblingEnabled, !submittableBackends.isEmpty else {
            cancelRetrySchedule()
            return
        }
        // Connectivity, proxy and manual retries can all fire while a pass is
        // already running. Overlapping passes would submit the same jobs twice;
        // the running pass reschedules itself if anything is left.
        guard !isSubmittingQueue else { return }
        cancelRetrySchedule()
        // The timer may fire a moment early.
        let deadline = retryClock().addingTimeInterval(0.5)
        servicePauses = servicePauses.filter { $0.value.until > deadline }
        let dueJobs = jobsDue(by: deadline)
        guard !dueJobs.isEmpty else {
            scheduleRetryIfNeeded()
            return
        }
        isSubmittingQueue = true
        queueSubmitAttempts += 1
        lastAPIError = nil
        if !isListenBrainzTokenRejected {
            listenBrainzLastError = nil
        }

        if dueJobs.contains(where: { $0.backend == .listenBrainz }), !isListenBrainzAccountIdentified {
            await identifyListenBrainzAccount()
        }

        for dueJob in dueJobs {
            // Checked per job: a failure earlier in this pass can take the
            // backend out of action for the jobs that follow, and the user can
            // remove jobs or switch submissions off while a request is running.
            guard scrobblingEnabled else { break }
            guard let job = queuedSubmissionJobs.first(where: { $0.id == dueJob.id }),
                  canSubmit(to: job.backend), servicePauses[job.backend] == nil else { continue }
            if job.backend == .listenBrainz {
                guard isListenBrainzAccountIdentified, !belongsToAnotherUser(job) else { continue }
            }
            let credentials = listenBrainzCredentials
            do {
                switch job.backend {
                case .compatibility:
                    try await api.scrobble(job.track)
                case .listenBrainz:
                    try await listenBrainz.submitListenReportingFailure(job.track)
                    listenBrainzStatus = AppLocalization.string("Submitted listen")
                }
                handleSubmitted(job)
            } catch {
                // A cancelled request is not an attempt: the next pass sends it.
                guard !isCancellation(error) else { break }
                if (error as? ListenBrainzRequestFailure)?.error == .invalidToken {
                    rejectedListenBrainzCredentials = credentials
                }
                handleSubmissionFailure(of: job, error: error)
            }
        }

        isSubmittingQueue = false
        if submittableBackends.isEmpty {
            resetRetryBackoff()
        } else {
            scheduleRetryIfNeeded()
        }
    }

    /// New listens go first, so one that keeps making the service fail cannot
    /// stand in their way.
    private func jobsDue(by deadline: Date) -> [ScrobbleSubmissionJob] {
        let dueJobs = submittableJobs.filter { nextAttemptDate(for: $0) <= deadline }
        return dueJobs.filter { $0.attempts == 0 } + dueJobs.filter { $0.attempts > 0 }
    }

    // Both edit and save the live queue job by job: tracks that finished
    // playing, or a queue the user cleared, while the request was running must
    // not be undone, and quitting halfway must not send a listen again.

    private func handleSubmitted(_ job: ScrobbleSubmissionJob) {
        recentScrobbles[job.track.fingerprint] = .now
        lastSubmittedAt = .now
        // The service works, so jobs that failed because of it can go now.
        retryHolds = retryHolds.filter { !$0.value.isServiceWide && $0.key != job.id }
        retryDelaySeconds = initialRetryDelaySeconds
        queuedSubmissionJobs.removeAll { $0.id == job.id }
        persistQueue()
    }

    private func handleSubmissionFailure(of job: ScrobbleSubmissionJob, error: Error) {
        queueSubmitFailures += 1
        if let failure = error as? ListenBrainzRequestFailure {
            handleListenBrainz(error: failure.error)
        } else {
            handle(error: error)
        }

        let attempts = job.attempts + 1
        let failure = submissionFailure(for: error)
        switch failure {
        case let .serviceUnavailable(retryAfter):
            holdRetry(of: job.id, attempts: attempts, isServiceWide: true)
            pauseSubmissions(to: job.backend, retryAfter: retryAfter)
        case .listenFailed:
            holdRetry(of: job.id, attempts: attempts, isServiceWide: false)
        case .needsAuthentication:
            // Keep the job until the user signs in again. Signing out
            // holds the remaining jobs for the same backend.
            if job.backend == .compatibility {
                signOut()
            }
        case .rejected:
            break
        }

        guard let index = queuedSubmissionJobs.firstIndex(where: { $0.id == job.id }) else { return }
        queuedSubmissionJobs[index].attempts = attempts
        queuedSubmissionJobs[index].lastError = error.localizedDescription
        if case .rejected = failure {
            queuedSubmissionJobs[index].rejectedAt = .now
        }
        persistQueue()
    }

    private func holdRetry(of jobID: UUID, attempts: Int, isServiceWide: Bool) {
        // 2^13 already exceeds the maximum.
        let delay = min(1 << min(attempts, 13), maximumRetryDelaySeconds)
        retryHolds[jobID] = RetryHold(
            until: retryClock().addingTimeInterval(Double(delay) * retryJitter()),
            isServiceWide: isServiceWide
        )
    }

    private func pauseSubmissions(to backend: ScrobbleBackend, retryAfter: TimeInterval?) {
        let requested = retryAfter.flatMap { $0.isFinite && $0 > 0 ? min($0, 24 * 60 * 60) : nil }
        let delay = max(requested ?? 0, Double(retryDelaySeconds) * retryJitter())
        servicePauses[backend] = ServicePause(
            until: retryClock().addingTimeInterval(delay),
            isRequiredByServer: requested != nil
        )
        retryDelaySeconds = min(retryDelaySeconds * 2, maximumRetryDelaySeconds)
    }

    func queueCurrentTrack() {
        guard let currentTrack, scrobblingEnabled else { return }
        queueIfEligible(currentTrack)
    }

    /// The user asked for everything to be tried again, so this includes the
    /// listens a service refused.
    func retryQueueNow() async {
        guard scrobblingEnabled else { return }
        if queuedSubmissionJobs.contains(where: \.isRejected) {
            for index in queuedSubmissionJobs.indices {
                queuedSubmissionJobs[index].rejectedAt = nil
            }
            persistQueue()
        }
        resetRetryBackoff(includingServerPauses: true)
        await submitQueued()
    }

    func retryJob(id: UUID) async {
        guard scrobblingEnabled, let index = queuedSubmissionJobs.firstIndex(where: { $0.id == id }) else { return }
        queuedSubmissionJobs[index].rejectedAt = nil
        persistQueue()
        retryHolds[id] = nil
        endServicePauses()
        await submitQueued()
    }

    func removeJob(id: UUID) {
        queuedSubmissionJobs.removeAll { $0.id == id }
        retryHolds[id] = nil
        persistQueue()
        if submittableBackends.isEmpty {
            resetRetryBackoff()
        }
    }

    /// Whether a job was queued for the old compatibility service and has no
    /// session to be sent with. Nothing will happen to it without the user.
    func isWaitingForCompatibilityService(_ job: ScrobbleSubmissionJob) -> Bool {
        job.backend == .compatibility && !canSubmit(to: .compatibility)
    }

    /// Redirects a listen queued for the compatibility service. Only on request:
    /// the user may already have it in ListenBrainz from another source.
    func sendJobToListenBrainz(id: UUID) {
        guard let index = queuedSubmissionJobs.firstIndex(where: { $0.id == id }),
              queuedSubmissionJobs[index].backend == .compatibility else { return }
        let job = queuedSubmissionJobs[index]
        let redirected = ScrobbleSubmissionJob(
            backend: .listenBrainz,
            track: job.track,
            createdAt: job.createdAt,
            owner: listenBrainzUsername?.nilIfBlank
        )
        if queuedSubmissionJobs.contains(where: { $0.fingerprint == redirected.fingerprint }) {
            queuedSubmissionJobs.remove(at: index)
        } else {
            queuedSubmissionJobs[index] = redirected
        }
        persistQueue()
        scheduleRetryIfNeeded()
    }

    private func retryAfterInterruption() async {
        guard scrobblingEnabled else { return }
        resetRetryBackoff()
        await submitQueued()
    }

    /// The network path came back or the Mac woke up: retry now rather than
    /// waiting out a backoff that may have grown to two hours while offline.
    private func handleConnectivityRestored() {
        guard !queuedSubmissionJobs.isEmpty else { return }
        guard connectivityRetryTask == nil else { return }
        connectivityRetryTask = Task { [weak self] in
            await self?.retryAfterInterruption()
            self?.connectivityRetryTask = nil
        }
    }

    /// The user edited the proxy. Clients read the session per request, so a
    /// fresh attempt goes through the new proxy.
    private func handleProxySettingsChanged() {
        guard !queuedSubmissionJobs.isEmpty else { return }
        proxyRetryTask?.cancel()
        let delay = proxyRetryDebounceNanoseconds
        proxyRetryTask = Task { [weak self] in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
            }
            guard !Task.isCancelled else { return }
            await self?.retryAfterInterruption()
        }
    }

    func clearQueue() {
        queuedSubmissionJobs.removeAll()
        resetRetryBackoff()
        persistQueue()
    }

    private func handlePlayerEvent(_ event: PlayerEvent) {
        playerEventCount += 1
        if monitorStatus != monitor.statusDescription {
            // A player can turn out to deny Automation access at any event.
            monitorStatus = monitor.statusDescription
        }
        switch event {
        case let .trackStarted(track):
            handleTrackStarted(track, position: nil)
        case let .playing(track, position):
            handleTrackStarted(track, position: position)
        case let .paused(sourceApp):
            guard concernsCurrentTrack(sourceApp) else { return }
            handlePaused()
        case .resumed:
            handleResumed()
        case let .stopped(sourceApp):
            guard concernsCurrentTrack(sourceApp) else { return }
            handleStopped()
        }
    }

    /// Pausing or quitting one player says nothing about a track in another.
    private func concernsCurrentTrack(_ sourceApp: String?) -> Bool {
        guard let sourceApp, let currentApp = currentTrack?.sourceApp else { return true }
        return canonicalPlayerName(sourceApp) == canonicalPlayerName(currentApp)
    }

    private func handleTrackStarted(_ track: Track, position: TimeInterval?) {
        // Players send the same "Playing" notification for a new track, a resume
        // and a replay, so only the playback state here can tell them apart.
        if let currentTrack,
           isSamePlayback(currentTrack, track) || isRenamed(currentTrack, track, position: position),
           !hasPlayedThrough(currentTrack), !isBackAtTheBeginning(position) {
            if playbackState == "Paused" {
                handleResumed()
                return
            }
            if playbackState == "Playing" {
                // Music reports "Playing" right before "Paused" when the user
                // pauses, and both players repeat it, for example after a jump.
                return
            }
        }

        finalizeCurrentTrackIfNeeded()

        if !(currentTrack.map { isSamePlayback($0, track) } ?? false) {
            // Until the new lookup ends, a love must not go to the previous song.
            currentTrackDetails = nil
            currentArtistDetails = nil
            currentOpenEntityDetails = nil
            currentOpenEnrichment = nil
        }
        currentTrack = track
        currentTrackArtworkResolution = track.artworkResolution
        currentTrackStart = playbackClock()
        accumulatedPlayTime = min(
            max(0, Date().timeIntervalSince(track.startedAt)),
            max(0, track.duration)
        )
        wasCurrentTrackDetectedMidway = accumulatedPlayTime > 5
        hasQueuedCurrentTrack = false
        hasSentNowPlayingForCurrentTrack = false
        currentListenBrainzRecordingMSID = nil
        listenBrainzCurrentTrackLoved = lovedSongs.contains(songKey(title: track.title, artist: track.artist))
        listenBrainzFeedbackStatus = listenBrainzEnabled
            ? AppLocalization.string("Ready to love \(track.title)")
            : AppLocalization.string("Connect ListenBrainz to love tracks")
        isUpdatingListenBrainzFeedback = false
        elapsedForCurrentTrack = accumulatedPlayTime
        scrobbleThreshold = threshold(for: track)
        scrobbleProgress = progressValue(elapsed: elapsedForCurrentTrack, threshold: scrobbleThreshold)
        playbackState = "Playing"

        thresholdTask?.cancel()
        nowPlayingTask?.cancel()
        scheduleThresholdCheck()
        scheduleNowPlayingIfNeeded()
        startProgressUpdates()

        exploreTask?.cancel()
        exploreTask = Task { @MainActor in
            await refreshExploreData(for: track)
        }
    }

    private func handlePaused() {
        guard playbackState == "Playing" else { return }
        updateElapsedPlayTime()
        playbackState = "Paused"
        thresholdTask?.cancel()
        nowPlayingTask?.cancel()
        progressTask?.cancel()
    }

    private func handleResumed() {
        guard playbackState == "Paused", currentTrack != nil else { return }
        playbackState = "Playing"
        currentTrackStart = playbackClock()
        scheduleThresholdCheck()
        scheduleNowPlayingIfNeeded()
        startProgressUpdates()
    }

    private func isSamePlayback(_ lhs: Track, _ rhs: Track) -> Bool {
        // AppleScript metadata rounds durations to whole seconds.
        let durationTolerance: TimeInterval = 2
        return lhs.title == rhs.title
            && lhs.artist == rhs.artist
            && (lhs.album ?? "") == (rhs.album ?? "")
            && abs(lhs.duration - rhs.duration) <= durationTolerance
            && canonicalPlayerName(lhs.sourceApp) == canonicalPlayerName(rhs.sourceApp)
    }

    /// Spotify may start a track under one title and go on under another, such as
    /// "Song" and "Song - 2022 Remaster", when it plays a different release of it.
    private func isRenamed(_ current: Track, _ track: Track, position: TimeInterval?) -> Bool {
        guard let position, position > 5 else { return false }
        return current.artist == track.artist
            && abs(current.duration - track.duration) <= 1
            && canonicalPlayerName(current.sourceApp) == canonicalPlayerName(track.sourceApp)
            && (track.title.hasPrefix(current.title) || current.title.hasPrefix(track.title))
    }

    /// Music.app may post both its own and the legacy iTunes notification.
    private func canonicalPlayerName(_ sourceApp: String?) -> String? {
        sourceApp == "iTunes" ? "Apple Music" : sourceApp
    }

    /// A track that already played to its end cannot be resumed: playing it
    /// again is a new listen. Requiring the threshold too means a pause in the
    /// last seconds of a very short track does not discard an unearned listen.
    private func hasPlayedThrough(_ track: Track) -> Bool {
        let endTolerance: TimeInterval = 3
        return playedTime >= max(threshold(for: track), track.duration - endTolerance)
    }

    /// The player says that the track starts, though some of it was heard: it
    /// is played again.
    private func isBackAtTheBeginning(_ position: TimeInterval?) -> Bool {
        guard let position else { return false }
        return position <= 5 && playedTime > 10
    }

    private var playedTime: TimeInterval {
        accumulatedPlayTime + (currentTrackStart.map { max(0, playbackClock() - $0) } ?? 0)
    }

    private func handleStopped() {
        finalizeCurrentTrackIfNeeded()
        nowPlayingTask?.cancel()
        progressTask?.cancel()
        resetPlaybackState()
    }

    private func finalizeCurrentTrackIfNeeded() {
        updateElapsedPlayTime()
        guard let track = currentTrack else { return }

        if elapsedForCurrentTrack >= threshold(for: track) {
            queueIfEligible(track)
        }
    }

    private func updateElapsedPlayTime() {
        guard let start = currentTrackStart else { return }
        accumulatedPlayTime += max(0, playbackClock() - start)
        elapsedForCurrentTrack = accumulatedPlayTime
        scrobbleProgress = progressValue(elapsed: elapsedForCurrentTrack, threshold: scrobbleThreshold)
        currentTrackStart = nil
    }

    private func scheduleThresholdCheck() {
        guard let track = currentTrack else { return }
        let needed = max(0, threshold(for: track) - accumulatedPlayTime)
        guard needed > 0 else {
            queueIfEligible(track)
            return
        }

        thresholdTask?.cancel()
        thresholdTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(needed * 1_000_000_000))
            await MainActor.run {
                // A resume keeps the same track, so the id check below cannot
                // reject a timer that the preceding pause cancelled.
                guard !Task.isCancelled else { return }
                guard self.playbackState == "Playing", self.currentTrack?.id == track.id else { return }
                self.updateElapsedPlayTime()
                // Keep counting past the threshold so a finished track can be
                // told apart from a paused one.
                self.currentTrackStart = self.playbackClock()
                // The timer may have run on while the Mac was asleep.
                guard self.accumulatedPlayTime + 0.1 >= self.threshold(for: track) else {
                    self.scheduleThresholdCheck()
                    return
                }
                self.queueIfEligible(track)
            }
        }
    }

    private func queueIfEligible(_ track: Track) {
        guard scrobblingEnabled else { return }
        guard isTrackScrobblable(track) else { return }
        guard !hasQueuedCurrentTrack else { return }

        pruneRecentScrobbles()
        let fingerprint = track.fingerprint
        guard recentScrobbles[fingerprint] == nil else { return }
        let backends = activeSubmissionBackends
        guard !backends.isEmpty else { return }
        // Restarting the app in the middle of a track, or running it twice,
        // detects the same playback again with a start about a second off,
        // which the services cannot recognize as the same listen.
        // Each listen needs `threshold` of play time, so two of the same track
        // cannot start closer together than that. For a track detected midway,
        // whose start is a guess that shifts with every pause, a new listen is
        // only plausible once the previous one could have ended (crossfades
        // shorten it a little).
        let spacing = wasCurrentTrackDetectedMidway
            ? max(threshold(for: track), track.duration - 15)
            : threshold(for: track)
        guard queueStore.claimListen(track, minimumSpacing: spacing) else {
            hasQueuedCurrentTrack = true
            return
        }
        for backend in backends {
            let job = ScrobbleSubmissionJob(
                backend: backend,
                track: track,
                owner: backend == .listenBrainz ? listenBrainzUsername?.nilIfBlank : nil
            )
            guard !queuedSubmissionJobs.contains(where: { $0.fingerprint == job.fingerprint }) else { continue }
            queuedSubmissionJobs.append(job)
        }
        hasQueuedCurrentTrack = true
        persistQueue()
        scheduleRetryIfNeeded()
    }

    private func isTrackScrobblable(_ track: Track) -> Bool {
        guard !track.artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        guard !track.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        guard track.duration >= 30 else { return false }
        return true
    }

    private func threshold(for track: Track) -> TimeInterval {
        min(240, max(30, track.duration * 0.5))
    }

    /// Call after every change to `queuedSubmissionJobs`.
    private func persistQueue() {
        queuedScrobbles = uniqueQueuedTracks(from: queuedSubmissionJobs)
        queueStore.saveJobs(queuedSubmissionJobs)
        let status = queueStore.storageStatus
        if status != queueStorageStatus {
            queueStorageStatus = status
        }
    }

    private enum SubmissionFailure {
        /// The service, or the way to it, is not working: wait before sending
        /// it anything.
        case serviceUnavailable(retryAfter: TimeInterval?)
        /// Perhaps only this listen: try it again later without delaying others.
        case listenFailed
        /// Pointless to repeat until the user signs in or saves a new token.
        case needsAuthentication
        /// The service refused this listen for good.
        case rejected
    }

    private func submissionFailure(for error: Error) -> SubmissionFailure {
        if let failure = error as? ListenBrainzRequestFailure {
            if failure.isPermanentRejection { return .rejected }
            switch (failure.error, failure.statusCode) {
            case (.missingToken, _), (.invalidToken, _):
                return .needsAuthentication
            case (_, 413), (_, 422):
                return .listenFailed
            default:
                // Without a connection, during an outage, or with a wrong
                // server address or proxy, every listen would fail the same way.
                return .serviceUnavailable(retryAfter: failure.retryAfter)
            }
        }
        guard let apiError = error as? CompatibilityAPIError else {
            return .serviceUnavailable(retryAfter: nil)
        }
        switch apiError {
        case let .rateLimited(retryAfter):
            return .serviceUnavailable(retryAfter: retryAfter.map(TimeInterval.init))
        case .networkUnavailable, .transport, .invalidResponse:
            return .serviceUnavailable(retryAfter: nil)
        case .missingSession, .invalidCredentials, .invalidSession:
            return .needsAuthentication
        case .api:
            return .rejected
        }
    }

    private func scheduleNowPlayingIfNeeded() {
        guard scrobblingEnabled, hasNowPlayingBackend else { return }
        guard playbackState == "Playing" else { return }
        guard let track = currentTrack else { return }
        guard !hasSentNowPlayingForCurrentTrack else { return }

        nowPlayingTask?.cancel()
        let delay = UInt64(nowPlayingDelaySeconds) * 1_000_000_000
        nowPlayingTask = Task {
            await sleepFunction(delay)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard !Task.isCancelled else { return }
                guard self.playbackState == "Playing" else { return }
                guard self.currentTrack?.id == track.id else { return }
                guard !self.hasSentNowPlayingForCurrentTrack else { return }
                guard self.scrobblingEnabled else { return }

                Task {
                    var sent = false
                    do {
                        if self.isAuthenticated {
                            try await self.api.nowPlaying(track)
                            sent = true
                        }
                        if self.listenBrainz.isReadyForNowPlaying {
                            let recordingMSID = try await self.listenBrainz.nowPlaying(track)
                            sent = true
                            await MainActor.run {
                                if self.currentTrack?.id == track.id {
                                    self.currentListenBrainzRecordingMSID = recordingMSID
                                }
                                self.listenBrainzStatus = AppLocalization.string("Submitted now playing")
                            }
                        }
                        await MainActor.run {
                            guard self.currentTrack?.id == track.id else { return }
                            self.hasSentNowPlayingForCurrentTrack = sent
                        }
                    } catch {
                        await MainActor.run {
                            if error is ListenBrainzError {
                                self.handleListenBrainz(error: error)
                            } else {
                                self.handle(error: error)
                            }
                        }
                    }
                }
            }
        }
    }

    private func scheduleRetryIfNeeded() {
        // Held or rejected jobs alone must not schedule anything, or the timer
        // would fire forever without sending a single request.
        guard scrobblingEnabled else { return }
        // The running pass schedules the next one itself when it ends.
        guard !isSubmittingQueue else { return }
        guard let dueDate = submittableJobs.map(nextAttemptDate).min() else { return }

        let now = retryClock()
        let shortestDelay = max(1, Double(initialRetryDelaySeconds) * retryJitter())
        let fireDate = max(now.addingTimeInterval(shortestDelay), dueDate)
        // A new listen must not wait for the retry of an older one.
        if let nextRetryAt, nextRetryAt <= fireDate { return }
        isRetryScheduled = true
        nextRetryAt = fireDate
        let delay = fireDate.timeIntervalSince(now)

        retryTask?.cancel()
        retryTask = Task {
            await sleepFunction(UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard !Task.isCancelled else { return }
                self.isRetryScheduled = false
                self.nextRetryAt = nil
                // Clear task reference before submit; submitQueued() may reset retry state.
                self.retryTask = nil
            }
            guard !Task.isCancelled else { return }
            await submitQueued()
        }
    }

    private func nextAttemptDate(for job: ScrobbleSubmissionJob) -> Date {
        max(
            retryHolds[job.id]?.until ?? .distantPast,
            servicePauses[job.backend]?.until ?? .distantPast
        )
    }

    /// Call after a change to a backend's settings or session. Jobs that were
    /// held until now start with a fresh backoff instead of waiting out one
    /// that grew for another backend; if nothing is left to send, a pending
    /// retry is dropped.
    private func updateRetrySchedule(previouslySubmittable: Set<ScrobbleBackend>) {
        let submittable = submittableBackends
        if submittable.isEmpty || !submittable.isSubset(of: previouslySubmittable) {
            resetRetryBackoff()
        }
        scheduleRetryIfNeeded()
    }

    private func cancelRetrySchedule() {
        retryTask?.cancel()
        retryTask = nil
        isRetryScheduled = false
        nextRetryAt = nil
    }

    private func resetRetryBackoff(includingServerPauses: Bool = false) {
        cancelRetrySchedule()
        retryDelaySeconds = initialRetryDelaySeconds
        retryHolds.removeAll()
        endServicePauses(includingServerPauses: includingServerPauses)
    }

    private func endServicePauses(includingServerPauses: Bool = false) {
        servicePauses = servicePauses.filter { $0.value.isRequiredByServer && !includingServerPauses }
    }

    private func pruneRecentScrobbles() {
        let cutoff = Date().addingTimeInterval(-60 * 60)
        recentScrobbles = recentScrobbles.filter { $0.value >= cutoff }
    }

    private func resetPlaybackState() {
        thresholdTask?.cancel()
        nowPlayingTask?.cancel()
        thresholdTask = nil
        nowPlayingTask = nil
        currentTrack = nil
        currentTrackArtworkResolution = nil
        currentTrackStart = nil
        currentTrackDetails = nil
        currentArtistDetails = nil
        currentOpenEntityDetails = nil
        currentOpenEnrichment = nil
        accumulatedPlayTime = 0
        elapsedForCurrentTrack = 0
        scrobbleThreshold = 0
        scrobbleProgress = 0
        playbackState = "Stopped"
        hasQueuedCurrentTrack = false
        hasSentNowPlayingForCurrentTrack = false
        currentListenBrainzRecordingMSID = nil
        listenBrainzCurrentTrackLoved = false
        listenBrainzFeedbackStatus = listenBrainzEnabled
            ? AppLocalization.string("Pick a track to love")
            : AppLocalization.string("Connect ListenBrainz to love tracks")
        isUpdatingListenBrainzFeedback = false
    }

    private func refreshExploreData(for track: Track) async {
        exploreStatus = apiConfigured
            ? AppLocalization.string("Loading track and artist details...")
            : AppLocalization.string("Loading open track metadata...")
        lastAPIError = nil
        lastRecoveryHint = nil

        // Cancelling the task is not enough: a request that was already
        // answered still delivers its result after the track has changed.
        func isCurrent() -> Bool { currentTrack?.id == track.id }
        var loadedAnything = false
        var degraded = false

        guard apiConfigured else {
            do {
                let details = try await musicBrainz.lookup(
                    track: track.title,
                    artist: track.artist,
                    release: track.album
                )
                guard isCurrent() else { return }
                currentOpenEntityDetails = details
                let enrichment = await loadOpenEnrichment(
                    details: details,
                    track: track.title,
                    artist: track.artist,
                    release: track.album
                )
                guard isCurrent() else { return }
                currentOpenEnrichment = enrichment
                currentArtistDetails = openArtistDetails(
                    fallback: openArtistFallback(from: details, enrichment: enrichment),
                    originalArtist: track.artist
                )
                loadedAnything = true
            } catch is CancellationError {
                return
            } catch {
                guard isCurrent() else { return }
                currentOpenEntityDetails = nil
                currentOpenEnrichment = nil
                degraded = true
                lastAPIError = error.localizedDescription
            }
            currentTrackDetails = nil
            await resolveCurrentTrackArtwork(for: track)
            guard isCurrent() else { return }
            exploreStatus = loadedAnything
                ? (degraded
                    ? AppLocalization.string("Loaded open metadata (limited)")
                    : AppLocalization.string("Loaded open metadata"))
                : AppLocalization.string("Failed to load open metadata")
            return
        }

        do {
            let details = try await api.fetchTrackDetails(artist: track.artist, track: track.title)
            guard isCurrent() else { return }
            currentTrackDetails = details
            loadedAnything = true
        } catch is CancellationError {
            return
        } catch {
            guard isCurrent() else { return }
            currentTrackDetails = nil
            degraded = true
            handle(error: error)
        }

        do {
            let details = try await api.fetchArtistDetails(artist: track.artist)
            guard isCurrent() else { return }
            currentArtistDetails = details
            loadedAnything = true
        } catch is CancellationError {
            return
        } catch {
            guard isCurrent() else { return }
            currentArtistDetails = nil
            degraded = true
            handle(error: error)
        }

        do {
            let details = try await musicBrainz.lookup(
                track: track.title,
                artist: track.artist,
                release: track.album
            )
            guard isCurrent() else { return }
            currentOpenEntityDetails = details
            let enrichment = await loadOpenEnrichment(
                details: details,
                track: track.title,
                artist: track.artist,
                release: track.album
            )
            guard isCurrent() else { return }
            currentOpenEnrichment = enrichment
            let openDetails = openArtistDetails(
                fallback: openArtistFallback(from: details, enrichment: enrichment),
                originalArtist: track.artist
            )
            currentArtistDetails = mergeArtistDetails(
                preferredOpenDetails: openDetails,
                compatibilityDetails: currentArtistDetails
            )
            loadedAnything = true
        } catch is CancellationError {
            return
        } catch {
            guard isCurrent() else { return }
            currentOpenEntityDetails = nil
            currentOpenEnrichment = nil
            degraded = true
            if lastAPIError == nil {
                lastAPIError = error.localizedDescription
            }
        }

        exploreStatus = loadedAnything
            ? (degraded ? AppLocalization.string("Loaded (limited)") : AppLocalization.string("Loaded"))
            : AppLocalization.string("Failed to load details")
        await resolveCurrentTrackArtwork(for: track)
    }

    /// Resolves the artwork for the active player track once, through the same
    /// provider chain used by listening history. Views consume this published
    /// value instead of implementing their own partial fallback logic.
    private func resolveCurrentTrackArtwork(
        for track: Track,
        preloadedOpenDetailsLoaded: Bool = false
    ) async {
        guard currentTrack?.id == track.id else { return }

        let preloadedOpenImage = currentOpenEntityDetails?.imageURL?.nilIfBlank
        var currentCandidates: [ArtworkResolutionCandidate] = []
        if let resolution = track.artworkResolution {
            currentCandidates.append(ArtworkResolutionCandidate(
                url: resolution.url,
                level: resolution.level,
                provider: resolution.provider,
                sourceURL: resolution.sourceURL
            ))
        }
        if let imageURL = preloadedOpenImage {
            currentCandidates.append(ArtworkResolutionCandidate(
                url: imageURL,
                level: .album,
                provider: .coverArtArchive
            ))
        }
        if let resolution = currentOpenEntityDetails?.artworkResolution {
            currentCandidates.append(ArtworkResolutionCandidate(
                url: resolution.url,
                level: resolution.level,
                provider: resolution.provider,
                sourceURL: resolution.sourceURL
            ))
        }
        if let resolution = currentOpenEntityDetails?.artistArtworkResolution {
            currentCandidates.append(ArtworkResolutionCandidate(
                url: resolution.url,
                level: resolution.level,
                provider: resolution.provider,
                sourceURL: resolution.sourceURL
            ))
        }
        if let resolution = ArtworkResolutionPolicy.resolve(candidates: currentCandidates, target: .track) {
            currentTrackArtworkResolution = resolution
            return
        }
        let candidate = CompatibilityRecentScrobble(
            id: "now-playing|\(track.id.uuidString)",
            track: track.title,
            artist: track.artist,
            album: track.album,
            imageURL: track.artworkURL?.nilIfBlank,
            url: nil,
            loved: false,
            playedAt: track.startedAt,
            nowPlaying: true,
            recordingMbid: currentOpenEntityDetails?.recordingMBID,
            recordingMsid: nil
        )
        let resolved = await artworkResolution(
            for: candidate,
            preloadedTrackImageURL: nil,
            preloadedOpenImageURL: preloadedOpenImage,
            preloadedTrackDetailsLoaded: currentTrackDetails != nil,
            preloadedOpenDetailsLoaded: preloadedOpenDetailsLoaded || currentOpenEntityDetails != nil
        )
        guard currentTrack?.id == track.id else { return }
        currentTrackArtworkResolution = resolved
    }

    private func loadOpenEnrichment(
        details: OpenMusicEntityDetails,
        track: String?,
        artist: String,
        release: String?
    ) async -> OpenListeningEnrichment? {
        refreshListenBrainzState()
        guard listenBrainzEnabled else { return nil }

        let activeListenBrainzUsername = listenBrainzUsername?.nilIfBlank
        async let recordingPopularity = firstPopularity(details.recordingMBID) { mbids in
            try await listenBrainz.fetchRecordingPopularity(recordingMBIDs: mbids)
        }
        async let artistPopularity = firstPopularity(details.artistMBID) { mbids in
            try await listenBrainz.fetchArtistPopularity(artistMBIDs: mbids)
        }
        async let releasePopularity = firstPopularity(details.releaseMBID) { mbids in
            try await listenBrainz.fetchReleasePopularity(releaseMBIDs: mbids)
        }
        async let userRecordingCount = optionalUserRecordingListenCount(
            username: activeListenBrainzUsername,
            recordingMBID: details.recordingMBID,
            track: details.trackName ?? track,
            artist: details.artistName
        )
        async let userArtistCount = optionalUserArtistListenCount(
            username: activeListenBrainzUsername,
            artistMBID: details.artistMBID,
            artist: details.artistName.nilIfBlank ?? artist
        )
        async let userReleaseCount = optionalUserReleaseListenCount(
            username: activeListenBrainzUsername,
            releaseMBID: details.releaseMBID,
            release: details.releaseName ?? release,
            artist: details.artistName.nilIfBlank ?? artist
        )
        async let artistProfile = fetchArtistProfile(artistMBID: details.artistMBID)
        async let topRecordings = fetchPopularRecordings(artistMBID: details.artistMBID)
        async let similarArtists = fetchSimilarArtists(artistMBID: details.artistMBID)

        let enrichment = OpenListeningEnrichment(
            userRecordingListenCount: await userRecordingCount,
            userArtistListenCount: await userArtistCount,
            userReleaseListenCount: await userReleaseCount,
            globalRecordingListenCount: await recordingPopularity?.totalListenCount,
            globalRecordingListenerCount: await recordingPopularity?.totalUserCount,
            globalArtistListenCount: await artistPopularity?.totalListenCount,
            globalArtistListenerCount: await artistPopularity?.totalUserCount,
            globalReleaseListenCount: await releasePopularity?.totalListenCount,
            globalReleaseListenerCount: await releasePopularity?.totalUserCount,
            artistProfile: await artistProfile,
            topArtistRecordings: await topRecordings,
            similarArtists: await similarArtists
        )
        return enrichment.hasUsefulData ? enrichment : nil
    }

    private func optionalUserRecordingListenCount(
        username: String?,
        recordingMBID: String?,
        track: String?,
        artist: String
    ) async -> Int? {
        guard let username else { return nil }
        return await userRecordingListenCount(
            username: username,
            recordingMBID: recordingMBID,
            track: track,
            artist: artist
        )
    }

    private func optionalUserArtistListenCount(
        username: String?,
        artistMBID: String?,
        artist: String
    ) async -> Int? {
        guard let username else { return nil }
        return await userArtistListenCount(
            username: username,
            artistMBID: artistMBID,
            artist: artist
        )
    }

    private func optionalUserReleaseListenCount(
        username: String?,
        releaseMBID: String?,
        release: String?,
        artist: String
    ) async -> Int? {
        guard let username else { return nil }
        return await userReleaseListenCount(
            username: username,
            releaseMBID: releaseMBID,
            release: release,
            artist: artist
        )
    }

    private func fetchArtistProfile(artistMBID: String?) async -> ListenBrainzArtistProfile? {
        guard let artistMBID = artistMBID?.nilIfBlank else { return nil }
        return try? await listenBrainz.fetchArtistProfile(artistMBID: artistMBID)
    }

    private func fetchPopularRecordings(artistMBID: String?) async -> [ListenBrainzPopularRecording] {
        guard let artistMBID = artistMBID?.nilIfBlank else { return [] }
        return (try? await listenBrainz.fetchPopularRecordingsForArtist(
            artistMBID: artistMBID,
            count: 8
        )) ?? []
    }

    private func fetchSimilarArtists(artistMBID: String?) async -> [ListenBrainzSimilarArtist] {
        guard let artistMBID = artistMBID?.nilIfBlank else { return [] }
        return (try? await listenBrainz.fetchSimilarArtists(
            seedArtistMBID: artistMBID,
            maxSimilarArtists: 8,
            maxRecordingsPerArtist: 1
        )) ?? []
    }

    private func openArtistFallback(
        from details: OpenMusicEntityDetails,
        enrichment: OpenListeningEnrichment?
    ) -> OpenArtistFallback {
        let fallbackImageURL = details.artistImageURL
        return OpenArtistFallback(
            name: details.artistName,
            imageURL: fallbackImageURL,
            summary: details.artistSummaryForPreferredAppLanguage,
            listeners: enrichment?.globalArtistListenerCount,
            playcount: enrichment?.globalArtistListenCount,
            userPlaycount: enrichment?.userArtistListenCount,
            tags: enrichment?.artistProfile?.tags.map(\.name) ?? details.tags,
            profile: enrichment?.artistProfile,
            similarArtists: enrichment?.similarArtists ?? []
        )
    }

    private func openArtistDetails(
        fallback: OpenArtistFallback,
        originalArtist: String
    ) -> CompatibilityArtistDetails {
        CompatibilityArtistDetails(
            name: fallback.name.nilIfBlank ?? originalArtist,
            imageURL: fallback.imageURL,
            listeners: fallback.listeners,
            playcount: fallback.playcount,
            userPlaycount: fallback.userPlaycount,
            url: nil,
            summary: fallback.summary?.nilIfBlank ?? openArtistSummaryFallback(fallback, originalArtist: originalArtist),
            tags: fallback.tags,
            similarArtists: fallback.similarArtists.map {
                CompatibilitySimilarArtist(
                    id: $0.id,
                    name: $0.name,
                    imageURL: $0.imageURL,
                    url: nil
                )
            }
        )
    }

    private func mergeArtistDetails(
        preferredOpenDetails: CompatibilityArtistDetails,
        compatibilityDetails: CompatibilityArtistDetails?
    ) -> CompatibilityArtistDetails {
        guard let compatibilityDetails else { return preferredOpenDetails }
        return CompatibilityArtistDetails(
            name: preferredOpenDetails.name.nilIfBlank ?? compatibilityDetails.name,
            imageURL: preferredOpenDetails.imageURL?.nilIfBlank ?? compatibilityDetails.imageURL?.nilIfBlank,
            listeners: preferredOpenDetails.listeners ?? compatibilityDetails.listeners,
            playcount: preferredOpenDetails.playcount ?? compatibilityDetails.playcount,
            userPlaycount: preferredOpenDetails.userPlaycount ?? compatibilityDetails.userPlaycount,
            url: preferredOpenDetails.url ?? compatibilityDetails.url,
            summary: preferredOpenDetails.summary?.nilIfBlank ?? compatibilityDetails.summary?.nilIfBlank,
            tags: (preferredOpenDetails.tags + compatibilityDetails.tags).uniquedCaseInsensitive(),
            similarArtists: preferredOpenDetails.similarArtists.isEmpty
                ? compatibilityDetails.similarArtists
                : preferredOpenDetails.similarArtists
        )
    }

    private func openArtistSummaryFallback(_ fallback: OpenArtistFallback, originalArtist: String) -> String {
        var fragments: [String] = []
        let name = fallback.name.nilIfBlank ?? originalArtist
        fragments.append(AppLocalization.localizedStringWithFormat(AppLocalization.string("%@ is indexed in MusicBrainz"), name))
        if let listeners = fallback.listeners {
            fragments.append(AppLocalization.localizedStringWithFormat(
                AppLocalization.string("ListenBrainz shows %@ public listeners"),
                AppLocalization.integer(listeners)
            ))
        }
        if let plays = fallback.playcount {
            fragments.append(AppLocalization.localizedStringWithFormat(
                AppLocalization.string("%@ public plays"),
                AppLocalization.integer(plays)
            ))
        }
        if let beginYear = fallback.profile?.beginYear {
            fragments.append(AppLocalization.localizedStringWithFormat(AppLocalization.string("Active since %lld"), Int64(beginYear)))
        }
        if let area = fallback.profile?.area {
            fragments.append(AppLocalization.localizedStringWithFormat(AppLocalization.string("Area: %@"), area))
        }
        if !fallback.tags.isEmpty {
            fragments.append(AppLocalization.localizedStringWithFormat(
                AppLocalization.string("Tags: %@"),
                fallback.tags.prefix(5).joined(separator: ", ")
            ))
        }
        return fragments.joined(separator: ". ") + "."
    }

    private func hydrateListenBrainzSimilarArtistImages(_ artists: [ListenBrainzSimilarArtist]) async -> [ListenBrainzSimilarArtist] {
        var hydrated: [ListenBrainzSimilarArtist] = []
        hydrated.reserveCapacity(artists.count)
        for (index, artist) in artists.enumerated() {
            guard artist.imageURL == nil, index < 8 else {
                hydrated.append(artist)
                continue
            }
            let imageURL = await musicBrainz.fetchArtistArtwork(
                artistMBID: artist.artistMbid,
                artistName: artist.name
            )
            hydrated.append(
                ListenBrainzSimilarArtist(
                    id: artist.id,
                    artistMbid: artist.artistMbid,
                    name: artist.name,
                    totalListenCount: artist.totalListenCount,
                    isSeedArtist: artist.isSeedArtist,
                    imageURL: imageURL
                )
            )
        }
        return hydrated
    }

    private func firstPopularity(
        _ mbid: String?,
        fetch: ([String]) async throws -> [ListenBrainzPopularityCounts]
    ) async -> ListenBrainzPopularityCounts? {
        guard let mbid = mbid?.nilIfBlank else { return nil }
        return try? await fetch([mbid]).first
    }

    private func userRecordingListenCount(
        username: String,
        recordingMBID: String?,
        track: String?,
        artist: String
    ) async -> Int? {
        guard let recordings = try? await listenBrainz.fetchTopRecordings(
            username: username,
            range: .allTime,
            count: 1000
        ) else { return nil }

        if let recordingMBID = recordingMBID?.nilIfBlank,
           let match = recordings.first(where: { $0.mbid?.caseInsensitiveCompare(recordingMBID) == .orderedSame }) {
            return match.listenCount
        }

        guard let track = track?.nilIfBlank else { return nil }
        let normalizedTrack = normalizedName(track)
        let normalizedArtist = normalizedName(artist)
        return recordings.first {
            normalizedName($0.trackName) == normalizedTrack &&
                normalizedName($0.artistName) == normalizedArtist
        }?.listenCount
    }

    private func userArtistListenCount(username: String, artistMBID: String?, artist: String) async -> Int? {
        guard let artists = try? await listenBrainz.fetchTopArtists(
            username: username,
            range: .allTime,
            count: 1000
        ) else { return nil }

        if let artistMBID = artistMBID?.nilIfBlank,
           let match = artists.first(where: { $0.mbid?.caseInsensitiveCompare(artistMBID) == .orderedSame }) {
            return match.listenCount
        }
        let normalizedArtist = normalizedName(artist)
        return artists.first { normalizedName($0.name) == normalizedArtist }?.listenCount
    }

    private func userReleaseListenCount(
        username: String,
        releaseMBID: String?,
        release: String?,
        artist: String
    ) async -> Int? {
        guard let releases = try? await listenBrainz.fetchTopReleases(
            username: username,
            range: .allTime,
            count: 1000
        ) else { return nil }

        if let releaseMBID = releaseMBID?.nilIfBlank,
           let match = releases.first(where: { $0.mbid?.caseInsensitiveCompare(releaseMBID) == .orderedSame }) {
            return match.listenCount
        }
        guard let release = release?.nilIfBlank else { return nil }
        let normalizedRelease = normalizedName(release)
        let normalizedArtist = normalizedName(artist)
        return releases.first {
            normalizedName($0.name) == normalizedRelease &&
                normalizedName($0.artistName) == normalizedArtist
        }?.listenCount
    }

    private enum ListenBrainzFeedbackIdentity {
        case recordingMBID(String)
        case recordingMSID(String)
    }

    private func listenBrainzFeedbackIdentity(for track: Track) async throws -> ListenBrainzFeedbackIdentity {
        let identity = try await listenBrainzFeedbackIdentity(
            title: track.title,
            artist: track.artist,
            album: track.album,
            recordingMbid: currentOpenEntityDetails?.recordingMBID,
            recordingMsid: currentListenBrainzRecordingMSID
        )
        if case let .recordingMSID(recordingMSID) = identity, currentTrack?.id == track.id {
            currentListenBrainzRecordingMSID = recordingMSID
        }
        return identity
    }

    private func listenBrainzFeedbackIdentity(
        title: String,
        artist: String,
        album: String?,
        recordingMbid: String?,
        recordingMsid: String?
    ) async throws -> ListenBrainzFeedbackIdentity {
        if let recordingMBID = recordingMbid?.nilIfBlank {
            return .recordingMBID(recordingMBID)
        }

        if let recordingMSID = recordingMsid?.nilIfBlank {
            return .recordingMSID(recordingMSID)
        }

        if let recordingMSID = await listenBrainzRecentRecordingMSID(title: title, artist: artist, forceRefresh: true) {
            return .recordingMSID(recordingMSID)
        }

        let details = try await musicBrainz.lookup(track: title, artist: artist, release: album)
        if let recordingMBID = details.recordingMBID?.nilIfBlank {
            return .recordingMBID(recordingMBID)
        }

        throw ListenBrainzError.api(message: AppLocalization.string("No ListenBrainz recording identity found for \(title)."))
    }

    private func listenBrainzRecentRecordingMSID(
        title: String,
        artist: String,
        forceRefresh: Bool = false
    ) async -> String? {
        guard forceRefresh,
              listenBrainzEnabled,
              let username = listenBrainzUsername?.nilIfBlank,
              let listens = try? await listenBrainz.fetchRecentListens(username: username, count: 100) else {
            return nil
        }
        return listens.first { listenIdentityMatches(track: $0.trackName, artist: $0.artistName, title: title, requestedArtist: artist) }?
            .recordingMSID?
            .nilIfBlank
    }

    private func listenIdentityMatches(
        track: String,
        artist listenArtist: String,
        title requestedTitle: String,
        requestedArtist: String
    ) -> Bool {
        guard normalizedName(listenArtist) == normalizedName(requestedArtist) else { return false }
        let listenTitles = normalizedTitleCandidates(track)
        let requestedTitles = normalizedTitleCandidates(requestedTitle)
        return !listenTitles.isDisjoint(with: requestedTitles)
    }

    private func normalizedTitleCandidates(_ value: String) -> Set<String> {
        var candidates = Set<String>()
        func insert(_ candidate: String) {
            let normalized = normalizedName(candidate)
            guard !normalized.isEmpty else { return }
            candidates.insert(normalized)
        }

        insert(value)
        let strippedParentheticals = value.replacingOccurrences(
            of: #"\s*[\(\[\{][^\)\]\}]*[\)\]\}]"#,
            with: "",
            options: .regularExpression
        )
        insert(strippedParentheticals)
        let strippedDashSuffix = value.replacingOccurrences(
            of: #"\s[-–—]\s.*$"#,
            with: "",
            options: .regularExpression
        )
        insert(strippedDashSuffix)
        return candidates
    }

    private func normalizedName(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .lowercased()
    }

    private func refreshProfileData() async {
        guard isAuthenticated else {
            profileStatus = AppLocalization.string("Sign in to load profile")
            profile = nil
            weeklyTopArtists = []
            monthlyTopArtists = []
            yearlyTopArtists = []
            overallTopArtists = []
            globalTopArtistNames = []
            lovedTracksCount = nil
            tracksPerDayAverage = nil
            return
        }
        profileStatus = AppLocalization.string("Loading profile...")
        lastAPIError = nil
        lastRecoveryHint = nil

        profileTask?.cancel()
        profileTask = Task { @MainActor in
            do {
                let profile = try await api.fetchUserProfile()
                async let weekly = api.fetchTopArtists(period: .week, limit: 30)
                async let month = api.fetchTopArtists(period: .month, limit: 40)
                async let year = api.fetchTopArtists(period: .year, limit: 40)
                async let overall = api.fetchTopArtists(period: .overall, limit: 40)
                async let lovedCount = api.fetchLovedTracksCount()
                async let global = api.fetchGlobalTopArtists(limit: 1000)
                self.profile = profile
                let weeklyBase = try await weekly
                let monthlyBase = try await month
                let yearlyBase = try await year
                let overallBase = try await overall
                self.weeklyTopArtists = await self.hydrateTopArtistImages(weeklyBase)
                self.monthlyTopArtists = await self.hydrateTopArtistImages(monthlyBase)
                self.yearlyTopArtists = await self.hydrateTopArtistImages(yearlyBase)
                self.overallTopArtists = await self.hydrateTopArtistImages(overallBase)
                self.lovedTracksCount = try await lovedCount
                self.globalTopArtistNames = (try? await global) ?? []
                self.tracksPerDayAverage = self.computeTracksPerDayAverage(profile)
                self.profileStatus = AppLocalization.string("Loaded")
            } catch {
                // Only signing out or a newer refresh cancels this task.
                guard !self.isCancellation(error) else { return }
                self.handle(error: error)
                self.profileStatus = AppLocalization.string("Failed to load profile")
            }
        }
    }

    private func refreshScrobblesData() async {
        refreshListenBrainzState()
        let previousStatus = scrobblesStatus
        scrobblesStatus = AppLocalization.string("Loading listens...")
        lastAPIError = nil
        lastRecoveryHint = nil

        if listenBrainzEnabled, let username = listenBrainzUsername?.nilIfBlank {
            do {
                let listens = try await listenBrainz.fetchRecentListens(username: username, count: 100)
                guard listenBrainzUsername == username else { return }
                latestScrobbles = listens.map { listen in
                    CompatibilityRecentScrobble(listenBrainzListen: listen)
                        .withLoved(lovedSongs.contains(songKey(title: listen.trackName, artist: listen.artistName)))
                }
                scrobblesStatus = AppLocalization.string("Loaded ListenBrainz listens")
                return
            } catch {
                guard listenBrainzUsername == username else { return }
                guard !isCancellation(error) else {
                    scrobblesStatus = previousStatus
                    return
                }
                handleListenBrainz(error: error)
                if !isAuthenticated {
                    latestScrobbles = []
                    scrobblesStatus = AppLocalization.string("Failed to load ListenBrainz listens")
                    return
                }
            }
        }

        guard isAuthenticated else {
            scrobblesStatus = AppLocalization.string("Connect ListenBrainz to load listens")
            latestScrobbles = []
            return
        }

        do {
            latestScrobbles = try await api.fetchRecentScrobbles(limit: 1000)
            scrobblesStatus = AppLocalization.string("Loaded")
        } catch {
            guard !isCancellation(error) else {
                scrobblesStatus = previousStatus
                return
            }
            handle(error: error)
            scrobblesStatus = AppLocalization.string("Failed to load listens")
        }
    }

    private func refreshFriendsData() async {
        guard isAuthenticated else {
            friendsStatus = AppLocalization.string("Connect an account to load people")
            friendsListening = []
            return
        }
        let previousStatus = friendsStatus
        friendsStatus = AppLocalization.string("Loading people...")
        lastAPIError = nil
        lastRecoveryHint = nil

        do {
            friendsListening = try await api.fetchFriendsListening(limit: 1000).map { friend in
                let inferredNowPlaying = inferredNowPlayingState(for: friend)
                guard inferredNowPlaying != friend.nowPlaying else { return friend }
                return CompatibilityFriendListening(
                    id: friend.id,
                    user: friend.user,
                    realname: friend.realname,
                    country: friend.country,
                    isSubscriber: friend.isSubscriber,
                    accountType: friend.accountType,
                    avatarURL: friend.avatarURL,
                    track: friend.track,
                    artist: friend.artist,
                    imageURL: friend.imageURL,
                    playedAt: friend.playedAt,
                    nowPlaying: inferredNowPlaying
                )
            }.sorted {
                if $0.nowPlaying != $1.nowPlaying {
                    return $0.nowPlaying && !$1.nowPlaying
                }
                let lhs = $0.playedAt ?? .distantPast
                let rhs = $1.playedAt ?? .distantPast
                return lhs > rhs
            }
            let nowCount = friendsListening.filter { inferredNowPlayingState(for: $0) }.count
            friendsStatus = AppLocalization.string("Loaded \(friendsListening.count) people (\(nowCount) listening now)")
            scheduleSeparationRefresh()
        } catch {
            guard !isCancellation(error) else {
                friendsStatus = previousStatus
                return
            }
            handle(error: error)
            friendsStatus = AppLocalization.string("Failed to load people")
        }
    }

    private func refreshNeighboursData() async {
        guard isAuthenticated else {
            neighboursStatus = AppLocalization.string("Connect an account to load related listeners")
            neighbours = []
            return
        }
        let previousStatus = neighboursStatus
        neighboursStatus = AppLocalization.string("Loading related listeners...")
        lastAPIError = nil
        lastRecoveryHint = nil

        do {
            neighbours = try await api.fetchNeighbours(limit: 500)
            neighboursStatus = AppLocalization.string("Loaded \(neighbours.count) related listeners")
            scheduleSeparationRefresh()
        } catch let CompatibilityAPIError.api(code, message)
            where code == 3 && message.localizedCaseInsensitiveContains("invalid method") {
            if friendsListening.isEmpty {
                await refreshFriendsData()
            }
            neighbours = fallbackNeighboursFromFriends(limit: 500)
            neighboursStatus = AppLocalization.string("Related-listener endpoint unavailable; showing \(neighbours.count) people")
            scheduleSeparationRefresh()
        } catch {
            guard !isCancellation(error) else {
                neighboursStatus = previousStatus
                return
            }
            handle(error: error)
            neighboursStatus = AppLocalization.string("Failed to load related listeners")
        }
    }

    private func fallbackNeighboursFromFriends(limit: Int) -> [CompatibilityNeighbour] {
        let capped = min(max(1, limit), 1000)
        var seen: Set<String> = []
        var output: [CompatibilityNeighbour] = []
        output.reserveCapacity(min(capped, friendsListening.count))

        let sorted = friendsListening.sorted {
            if $0.nowPlaying != $1.nowPlaying {
                return $0.nowPlaying && !$1.nowPlaying
            }
            let lhs = $0.playedAt ?? .distantPast
            let rhs = $1.playedAt ?? .distantPast
            if lhs != rhs {
                return lhs > rhs
            }
            return $0.user.localizedCaseInsensitiveCompare($1.user) == .orderedAscending
        }

        for friend in sorted {
            let trimmedUser = friend.user.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedUser.isEmpty else { continue }
            let key = trimmedUser.lowercased()
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            output.append(
                CompatibilityNeighbour(
                    id: "friend-\(key)",
                    user: trimmedUser,
                    realname: friend.realname,
                    country: friend.country,
                    isSubscriber: friend.isSubscriber,
                    accountType: friend.accountType,
                    avatarURL: friend.avatarURL,
                    profileURL: "https://legacy-provider.invalid/user/\(trimmedUser)",
                    matchScore: nil
                )
            )
            if output.count >= capped {
                break
            }
        }
        return output
    }

    private func scheduleSeparationRefresh() {
        separationTask?.cancel()
        separationTask = Task { @MainActor in
            await refreshSeparationDegrees()
        }
    }

    private func refreshSeparationDegrees() async {
        guard isAuthenticated else {
            separationByUser = [:]
            separationStatus = AppLocalization.string("Sign in to calculate separation")
            return
        }
        guard let source = api.sessionUsername?.trimmingCharacters(in: .whitespacesAndNewlines), !source.isEmpty else {
            separationByUser = [:]
            separationStatus = AppLocalization.string("No source user available")
            return
        }

        let targetUsers = visibleTargetUsers(source: source)
        guard !targetUsers.isEmpty else {
            separationByUser = [:]
            separationStatus = AppLocalization.string("No users to compare")
            return
        }

        separationStatus = AppLocalization.string("Calculating separation paths...")
        let results = await bfsDegrees(from: source, targets: targetUsers, maxDepth: quickSeparationDepth, includeContext: true)
        guard !Task.isCancelled else { return }
        separationByUser = results.degrees
        let found = results.degrees.count
        separationStatus = AppLocalization.string("Found paths for \(found)/\(targetUsers.count) users")
    }

    private func visibleTargetUsers(source: String) -> [String] {
        let sourceLower = source.lowercased()
        var seen: Set<String> = []
        var targets: [String] = []

        for user in friendsListening.map(\.user) + neighbours.map(\.user) {
            let trimmed = user.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let lower = trimmed.lowercased()
            guard lower != sourceLower else { continue }
            guard !seen.contains(lower) else { continue }
            seen.insert(lower)
            targets.append(trimmed)
            if targets.count >= 80 { break }
        }
        return targets
    }

    private func bfsDegrees(
        from source: String,
        targets: [String],
        maxDepth: Int,
        includeContext: Bool
    ) async -> (degrees: [String: Int], graph: SocialGraphSnapshot?) {
        var targetMap: [String: String] = [:]
        for item in targets {
            targetMap[item.lowercased()] = item
        }
        var pending = Set(targetMap.keys)
        let sourceLower = source.lowercased()
        var visited: Set<String> = [sourceLower]
        var queue: [(user: String, depth: Int)] = [(source, 0)]
        var found: [String: Int] = [:]
        var parentByUser: [String: String] = [:]
        var depthByUser: [String: Int] = [sourceLower: 0]
        var displayByUser: [String: String] = [sourceLower: source]
        let maxExploredNodes = includeContext ? 1200 : min(10_000, max(2_000, maxDepth * 500))

        while !queue.isEmpty && !pending.isEmpty {
            guard !Task.isCancelled else { break }
            let current = queue.removeFirst()
            if current.depth >= maxDepth { continue }
            if visited.count > maxExploredNodes { break }

            let neighbors = await friendsOf(user: current.user)
            for neighbor in neighbors {
                let lower = neighbor.lowercased()
                guard !visited.contains(lower) else { continue }
                visited.insert(lower)
                let nextDepth = current.depth + 1
                queue.append((neighbor, nextDepth))
                parentByUser[lower] = current.user.lowercased()
                depthByUser[lower] = nextDepth
                displayByUser[lower] = neighbor
                if pending.contains(lower) {
                    if let original = targetMap[lower] {
                        found[original.lowercased()] = nextDepth
                    }
                    pending.remove(lower)
                }
            }
        }
        let graph = makeSocialGraph(
            source: source,
            targetLowerSet: Set(targetMap.keys),
            parentByUser: parentByUser,
            depthByUser: depthByUser,
            displayByUser: displayByUser,
            includeContext: includeContext
        )
        return (found, graph)
    }

    private func friendsOf(user: String) async -> [String] {
        let key = user.lowercased()
        if let cached = friendGraphCache[key] {
            return cached
        }
        do {
            let fetched = try await api.fetchFriendUsernames(user: user, limit: 120)
            friendGraphCache[key] = fetched
            return fetched
        } catch {
            return []
        }
    }

    private func makeSocialGraph(
        source: String,
        targetLowerSet: Set<String>,
        parentByUser: [String: String],
        depthByUser: [String: Int],
        displayByUser: [String: String],
        includeContext: Bool
    ) -> SocialGraphSnapshot? {
        let sourceLower = source.lowercased()
        guard !depthByUser.isEmpty else { return nil }

        var selected: Set<String> = [sourceLower]
        for target in targetLowerSet where depthByUser[target] != nil {
            var cursor: String? = target
            while let current = cursor {
                if selected.contains(current) { break }
                selected.insert(current)
                cursor = parentByUser[current]
            }
        }

        let remainingCapacity = max(0, 220 - selected.count)
        if includeContext, remainingCapacity > 0 {
            let extras = depthByUser
                .sorted { lhs, rhs in
                    if lhs.value != rhs.value { return lhs.value < rhs.value }
                    return lhs.key < rhs.key
                }
                .map(\.key)
                .filter { !selected.contains($0) }
            for key in extras.prefix(remainingCapacity) {
                selected.insert(key)
            }
        }

        let nodes = selected.compactMap { lower -> SocialGraphNode? in
            guard let degree = depthByUser[lower] else { return nil }
            let display = displayByUser[lower] ?? lower
            return SocialGraphNode(
                id: lower,
                displayName: display,
                degree: degree,
                isTarget: targetLowerSet.contains(lower),
                isSource: lower == sourceLower
            )
        }
        .sorted {
            if $0.degree != $1.degree { return $0.degree < $1.degree }
            return $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }

        let edges = selected.compactMap { child -> SocialGraphEdge? in
            guard let parent = parentByUser[child], selected.contains(parent) else { return nil }
            return SocialGraphEdge(id: "\(parent)->\(child)", from: parent, to: child)
        }

        return SocialGraphSnapshot(
            sourceUser: source,
            nodes: nodes,
            edges: edges,
            generatedAt: Date()
        )
    }

    private func isLikelyNowPlaying(playedAt: Date?) -> Bool {
        guard let playedAt else { return false }
        let age = Date().timeIntervalSince(playedAt)
        return age >= 0 && age <= inferredNowPlayingWindow
    }

    private func inferredNowPlayingState(for friend: CompatibilityFriendListening) -> Bool {
        if friend.nowPlaying {
            return true
        }
        return isLikelyNowPlaying(playedAt: friend.playedAt)
    }

    private func startProgressUpdates() {
        progressTask?.cancel()
        progressTask = Task {
            while !Task.isCancelled {
                await MainActor.run {
                    guard self.playbackState == "Playing" else { return }
                    let base = self.accumulatedPlayTime
                    if let start = self.currentTrackStart {
                        self.elapsedForCurrentTrack = base + max(0, self.playbackClock() - start)
                        self.scrobbleProgress = self.progressValue(
                            elapsed: self.elapsedForCurrentTrack,
                            threshold: self.scrobbleThreshold
                        )
                    }
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    private func startFriendsAutoRefresh() {
        friendsRefreshTask?.cancel()
        guard isAuthenticated else { return }
        friendsRefreshTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard self.isAuthenticated else { return }
                    Task { @MainActor in
                        await self.refreshFriendsData()
                    }
                }
            }
        }
    }

    private func progressValue(elapsed: TimeInterval, threshold: TimeInterval) -> Double {
        guard threshold > 0 else { return 0 }
        return min(1.0, max(0, elapsed / threshold))
    }

    private func validateSessionOnStartup() async {
        guard isAuthenticated else { return }
        do {
            let validation = try await api.validateSession()
            if validation.isValid {
                sessionStatus = AppLocalization.string("Session valid")
                capabilitiesStatus = formatCapabilities(validation.capabilities)
                isSubscriber = validation.capabilities.isSubscriber
                validationSource = validation.fromCache ? "Cache" : "Live"
            } else {
                signOut()
                sessionStatus = AppLocalization.string("Session invalid")
            }
        } catch {
            if error is CancellationError {
                return
            }
            handle(error: error)
            if let apiError = error as? CompatibilityAPIError, case .invalidSession = apiError {
                signOut()
                sessionStatus = AppLocalization.string("Session invalid")
                return
            }
            sessionStatus = AppLocalization.string("Validation failed")
        }
    }

    /// Backends that have jobs to be sent and can take them right now.
    private var submittableBackends: Set<ScrobbleBackend> {
        Set(submittableJobs.map(\.backend))
    }

    private var submittableJobs: [ScrobbleSubmissionJob] {
        let backends = Set(queuedSubmissionJobs.map(\.backend)).filter { canSubmit(to: $0) }
        return queuedSubmissionJobs.filter {
            !$0.isRejected && backends.contains($0.backend) && !belongsToAnotherUser($0)
        }
    }

    /// Whether a listen was heard by a ListenBrainz user other than the one who
    /// is connected now. It waits until that user connects again. While nobody
    /// knows whose the current token is, nothing is ruled out.
    func belongsToAnotherUser(_ job: ScrobbleSubmissionJob) -> Bool {
        guard job.backend == .listenBrainz, let owner = job.owner, isListenBrainzAccountIdentified else { return false }
        return owner.caseInsensitiveCompare(listenBrainzUsername ?? "") != .orderedSame
    }

    private var isListenBrainzAccountIdentified: Bool {
        if listenBrainzUsername?.nilIfBlank != nil { return true }
        guard let anonymousListenBrainzCredentials else { return false }
        return anonymousListenBrainzCredentials == listenBrainzCredentials
    }

    /// Finds out whose token this is before the first listen is sent with it.
    private func identifyListenBrainzAccount() async {
        let credentials = listenBrainzCredentials
        do {
            let validation = try await listenBrainz.validate()
            guard credentials == listenBrainzCredentials else {
                forgetListenBrainzUsername()
                return
            }
            handleIdentified(username: validation.username, credentials: credentials)
            refreshListenBrainzState()
        } catch {
            guard !isCancellation(error), credentials == listenBrainzCredentials else { return }
            if error as? ListenBrainzError == .cannotCheckToken {
                // A compatible server that takes listens but not this question.
                handleIdentified(username: nil, credentials: credentials)
                return
            }
            handleListenBrainz(error: error)
            switch error {
            case ListenBrainzError.invalidToken:
                rejectedListenBrainzCredentials = credentials
            case let ListenBrainzError.rateLimited(retryAfter):
                pauseSubmissions(to: .listenBrainz, retryAfter: retryAfter)
            default:
                pauseSubmissions(to: .listenBrainz, retryAfter: nil)
            }
        }
    }

    private func handleIdentified(username: String?, credentials: ListenBrainzCredentials?) {
        listenBrainzUsername = username
        anonymousListenBrainzCredentials = username?.nilIfBlank == nil ? credentials : nil
        adoptOwnerlessJobs()
    }

    /// The token changed while the server was being asked about the old one,
    /// and the client has stored the old answer.
    private func forgetListenBrainzUsername() {
        var settings = listenBrainz.settings
        settings.username = nil
        try? listenBrainz.update(settings: settings, token: nil)
        refreshListenBrainzState()
    }

    private func adoptOwnerlessJobs() {
        guard let username = listenBrainzUsername?.nilIfBlank,
              queuedSubmissionJobs.contains(where: { $0.backend == .listenBrainz && $0.owner == nil }) else { return }
        for index in queuedSubmissionJobs.indices
        where queuedSubmissionJobs[index].backend == .listenBrainz && queuedSubmissionJobs[index].owner == nil {
            queuedSubmissionJobs[index].owner = username
        }
        persistQueue()
    }

    private func canSubmit(to backend: ScrobbleBackend) -> Bool {
        switch backend {
        case .compatibility:
            // Without credentials for the service the app runs a preview client
            // that accepts any sign-in and discards what it is given.
            return isAuthenticated && api.isConfigured
        case .listenBrainz:
            return listenBrainz.isReadyForListenSubmission && !isListenBrainzTokenRejected
        }
    }

    private struct ListenBrainzCredentials: Equatable {
        let token: String
        let baseURL: URL
    }

    private var listenBrainzCredentials: ListenBrainzCredentials? {
        listenBrainz.token.map {
            ListenBrainzCredentials(token: $0, baseURL: listenBrainz.settings.baseURL)
        }
    }

    private var isListenBrainzTokenRejected: Bool {
        guard let rejectedListenBrainzCredentials else { return false }
        return rejectedListenBrainzCredentials == listenBrainzCredentials
    }

    private var activeSubmissionBackends: [ScrobbleBackend] {
        var backends: [ScrobbleBackend] = []
        if canSubmit(to: .compatibility) {
            backends.append(.compatibility)
        }
        if listenBrainz.isReadyForListenSubmission {
            backends.append(.listenBrainz)
        }
        return backends
    }

    private var hasNowPlayingBackend: Bool {
        isAuthenticated || listenBrainz.isReadyForNowPlaying
    }

    private func uniqueQueuedTracks(from jobs: [ScrobbleSubmissionJob]) -> [Track] {
        var seen: Set<String> = []
        return jobs.compactMap { job in
            guard !seen.contains(job.track.fingerprint) else { return nil }
            seen.insert(job.track.fingerprint)
            return job.track
        }
    }

    private func refreshListenBrainzState() {
        let settings = listenBrainz.settings
        listenBrainzEnabled = settings.isEnabled
        listenBrainzBaseURL = settings.baseURL
        listenBrainzSubmitNowPlaying = settings.submitNowPlaying
        listenBrainzSubmitListens = settings.submitListens
        listenBrainzUsername = settings.username
        let hasToken = listenBrainz.hasStoredToken

        if !settings.isEnabled {
            listenBrainzAuthenticated = false
            listenBrainzStatus = hasToken
                ? AppLocalization.string("Configured but disabled")
                : AppLocalization.string("Not configured")
        } else if isListenBrainzTokenRejected {
            let message = ListenBrainzError.invalidToken.localizedDescription
            listenBrainzAuthenticated = false
            listenBrainzStatus = AppLocalization.string("Failed: \(message)")
        } else if let username = settings.username {
            listenBrainzAuthenticated = hasToken
            listenBrainzStatus = hasToken
                ? AppLocalization.string("Session valid for \(username)")
                : AppLocalization.string("Token missing")
        } else {
            listenBrainzAuthenticated = false
            listenBrainzStatus = hasToken
                ? AppLocalization.string("Token stored, validation pending")
                : AppLocalization.string("Token missing")
        }
    }

    private func refreshBackendName() {
        if listenBrainzEnabled {
            backendName = api.isConfigured
                ? "ListenBrainz + compatibility adapter"
                : "ListenBrainz"
        } else {
            backendName = api.isConfigured ? "Compatibility adapter" : "Local preview"
        }
    }

    /// Whether the request was stopped by the app itself, for example because
    /// the user left the page, which is not a failure to report.
    /// False when the account changed while a request was on its way: its
    /// answer belongs to somebody else.
    private func isCurrentListenBrainzUser(_ username: String) -> Bool {
        listenBrainzEnabled && listenBrainzUsername?.caseInsensitiveCompare(username) == .orderedSame
    }

    private func isCancellation(_ error: Error) -> Bool {
        Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    private func handleListenBrainz(error: Error) {
        guard !isCancellation(error) else { return }
        let message: String
        if let listenBrainzError = error as? ListenBrainzError {
            message = listenBrainzError.localizedDescription
            if listenBrainzError == .invalidToken || listenBrainzError == .missingToken {
                listenBrainzAuthenticated = false
            }
        } else {
            message = error.localizedDescription
        }
        listenBrainzLastError = message
        listenBrainzStatus = AppLocalization.string("Failed: \(message)")
    }

    private func handle(error: Error) {
        guard !isCancellation(error) else { return }
        if let apiError = error as? CompatibilityAPIError {
            lastAPIError = apiError.localizedDescription.replacingOccurrences(of: "legacy provider", with: "the compatibility service")
            lastRecoveryHint = apiError.recoverySuggestion?.replacingOccurrences(of: "legacy provider", with: "the compatibility service")
        } else {
            lastAPIError = error.localizedDescription
            lastRecoveryHint = AppLocalization.string("Retry later. If this persists, verify API credentials and connectivity.")
        }
    }

    private func formatCapabilities(_ capabilities: CompatibilityCapabilities) -> String {
        let tier = capabilities.isSubscriber ? AppLocalization.string("Supporter") : AppLocalization.string("Standard")
        let radio = capabilities.canUseRadio ? AppLocalization.string("Radio on") : AppLocalization.string("Radio off")
        if let accountType = capabilities.accountType, !accountType.isEmpty {
            return "\(tier), \(radio), \(accountType)"
        }
        return "\(tier), \(radio)"
    }

    private func computeTracksPerDayAverage(_ profile: CompatibilityUserProfile) -> Int? {
        guard let playcount = profile.playcount,
              let registeredAt = profile.registeredAt else { return nil }
        let days = max(1, Int(Date().timeIntervalSince(registeredAt) / 86_400))
        return playcount / days
    }

    private func hydrateTopArtistImages(_ artists: [CompatibilityTopArtist]) async -> [CompatibilityTopArtist] {
        var hydrated: [CompatibilityTopArtist] = []
        hydrated.reserveCapacity(artists.count)
        for (index, artist) in artists.enumerated() {
            if artist.imageURL != nil || index >= 12 {
                hydrated.append(artist)
                continue
            }
            do {
                let detail = try await api.fetchArtistDetails(artist: artist.name)
                hydrated.append(
                    CompatibilityTopArtist(
                        id: artist.id,
                        name: artist.name,
                        playcount: artist.playcount,
                        imageURL: detail.imageURL,
                        url: artist.url
                    )
                )
            } catch {
                hydrated.append(artist)
            }
        }
        return hydrated
    }
}

private extension CompatibilityRecentScrobble {
    func withLoved(_ loved: Bool) -> CompatibilityRecentScrobble {
        CompatibilityRecentScrobble(
            id: id,
            track: track,
            artist: artist,
            album: album,
            artworkResolution: artworkResolution,
            url: url,
            loved: loved,
            playedAt: playedAt,
            nowPlaying: nowPlaying,
            recordingMbid: recordingMbid,
            recordingMsid: recordingMsid
        )
    }

    init(listenBrainzListen listen: ListenBrainzListen) {
        self.init(
            id: "listenbrainz-\(listen.id)",
            track: listen.trackName,
            artist: listen.artistName,
            album: listen.releaseName,
            imageURL: listen.imageURL,
            artworkResolution: listen.artworkResolution,
            url: listen.recordingMBID.map { "https://listenbrainz.org/player/?recording_mbids=\($0)" },
            loved: false,
            playedAt: listen.listenedAt,
            nowPlaying: false,
            recordingMbid: listen.recordingMBID,
            recordingMsid: listen.recordingMSID
        )
    }
}

private extension ListenBrainzStatsSnapshot {
    func removingRecentListen(where shouldRemove: (ListenBrainzListen) -> Bool) -> ListenBrainzStatsSnapshot {
        ListenBrainzStatsSnapshot(
            username: username,
            range: range,
            totalListenCount: totalListenCount,
            listeningActivity: listeningActivity,
            topArtists: topArtists,
            topReleases: topReleases,
            topRecordings: topRecordings,
            recentListens: recentListens.filter { !shouldRemove($0) },
            fetchedAt: fetchedAt
        )
    }
}
