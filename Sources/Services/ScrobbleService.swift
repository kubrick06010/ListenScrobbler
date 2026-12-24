import Foundation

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

@MainActor
final class ScrobbleService: ObservableObject {
    // ScrobbleService intentionally owns the app's high-level listening state.
    // UI views should read these published snapshots and call focused methods
    // below; provider-specific networking belongs in the service clients.
    @Published var currentTrack: Track?
    @Published var currentTrackArtworkResolution: ArtworkResolution?
    var currentTrackArtworkURL: String? { currentTrackArtworkResolution?.url }
    @Published var queuedScrobbles: [Track] = []
    @Published var queuedSubmissionJobs: [ScrobbleSubmissionJob] = []
    @Published var scrobblingEnabled = true
    @Published var isAuthenticated = false
    @Published var backendName = "Stub"
    @Published var lastAPIError: String?
    @Published var monitorStatus = ""
    @Published var playbackState = "Stopped"
    @Published var lastSubmittedAt: Date?
    @Published private(set) var queueFilePath = ""
    @Published var queueStorageStatus = ScrobbleQueueStorageStatus()
    @Published var sessionStatus = AppLocalization.string("Not authenticated")
    @Published var sessionUsername: String?
    @Published var listenBrainzEnabled = false
    @Published var listenBrainzAuthenticated = false
    @Published var listenBrainzUsername: String?
    @Published var listenBrainzBaseURL = URL(string: "https://api.listenbrainz.org")!
    @Published var listenBrainzSubmitNowPlaying = true
    @Published var listenBrainzSubmitListens = true
    @Published var listenBrainzStatus = AppLocalization.string("Not configured")
    @Published var listenBrainzLastError: String?
    @Published var listenBrainzStatsStatus = AppLocalization.string("Not loaded")
    @Published var listenBrainzStats: ListenBrainzStatsSnapshot?
    @Published var listenBrainzArtistMap: [ListenBrainzArtistMapEntry] = []
    @Published var listenBrainzArtistMapStatus = AppLocalization.string("Not loaded")
    @Published var listenBrainzArtistAffinityGraph: ArtistAffinityGraphSnapshot?
    @Published var listenBrainzArtistAffinityStatus = AppLocalization.string("Not loaded")
    @Published var listenBrainzFollowers: [String] = []
    @Published var listenBrainzFollowing: [String] = []
    @Published var listenBrainzSimilarUsers: [ListenBrainzSimilarUser] = []
    @Published var listenBrainzSocialListens: [ListenBrainzSocialListen] = []
    @Published var listenBrainzCompatibility: ListenBrainzUserCompatibility?
    @Published var listenBrainzCompatibilityTarget: String?
    @Published var listenBrainzCompatibilityStatus = AppLocalization.string("Not loaded")
    @Published var listenBrainzSocialStatus = AppLocalization.string("Not loaded")
    @Published var listenBrainzRecommendations: [ListenBrainzRecommendedRecording] = []
    @Published var listenBrainzRecommendationsStatus = AppLocalization.string("Not loaded")
    @Published var listenBrainzRecommendationShareStatus = AppLocalization.string("Pick a recommendation to share")
    @Published var listenBrainzCurrentPin: ListenBrainzPinnedRecording?
    @Published var listenBrainzPinnedHistory: [ListenBrainzPinnedRecording] = []
    @Published var listenBrainzFollowingPins: [ListenBrainzPinnedRecording] = []
    @Published var listenBrainzPinsStatus = AppLocalization.string("Not loaded")
    @Published var listenBrainzPlaylists: [ListenBrainzPlaylistSummary] = []
    @Published var listenBrainzRecommendationPlaylists: [ListenBrainzPlaylistSummary] = []
    @Published var listenBrainzPlaylistsStatus = AppLocalization.string("Not loaded")
    @Published var listenBrainzCurrentTrackLoved = false
    @Published var listenBrainzFeedbackStatus = AppLocalization.string("Pick a track to love")
    @Published var isUpdatingListenBrainzFeedback = false
    @Published var capabilitiesStatus = AppLocalization.string("Unknown")
    @Published var validationSource = "Live"
    @Published var lastRecoveryHint: String?
    @Published var elapsedForCurrentTrack: TimeInterval = 0
    @Published var scrobbleThreshold: TimeInterval = 0
    @Published var scrobbleProgress: Double = 0
    @Published var retryDelaySeconds = 2
    @Published var isRetryScheduled = false
    @Published var nextRetryAt: Date?
    @Published private(set) var nowPlayingDelaySeconds = 10
    @Published var queueSubmitAttempts = 0
    @Published var queueSubmitFailures = 0
    @Published var playerEventCount = 0
    @Published var currentArtistDetails: CompatibilityArtistDetails?
    @Published var currentOpenEntityDetails: OpenMusicEntityDetails?
    @Published var currentOpenEnrichment: OpenListeningEnrichment?
    @Published var inspectedArtistDetails: CompatibilityArtistDetails?
    @Published var inspectedOpenEntityDetails: OpenMusicEntityDetails?
    @Published var inspectedOpenEnrichment: OpenListeningEnrichment?
    @Published var inspectStatus = AppLocalization.string("Select a listen to inspect")
    @Published var latestScrobbles: [CompatibilityRecentScrobble] = []
    var listenArtworkCache: [String: ArtworkResolution] = [:]
    var listenArtworkTasks: [String: (id: UUID, task: Task<ArtworkResolution?, Never>)] = [:]
    @Published var exploreStatus = AppLocalization.string("Waiting for track")
    @Published var scrobblesStatus = AppLocalization.string("Not loaded")

    var api: CompatibilityAPI
    let listenBrainz: ListenBrainzService
    let musicBrainz: MusicBrainzService
    let monitor: PlayerMonitor
    let sessionStore: CompatibilityAccountsStoring
    let queueStore: ScrobbleQueueStoring
    let defaults: UserDefaults
    static let scrobblingEnabledKey = "scrobbling.enabled"

    // Play time is measured with `playbackClock`, which stands still while the
    // Mac sleeps and ignores clock corrections. `Date` is only for `startedAt`.
    var currentTrackStart: TimeInterval?
    /// The track was already playing when it was detected.
    var wasCurrentTrackDetectedMidway = false
    var accumulatedPlayTime: TimeInterval = 0
    var thresholdTask: Task<Void, Never>?
    var nowPlayingTask: Task<Void, Never>?
    var retryTask: Task<Void, Never>?
    var connectivityRetryTask: Task<Void, Never>?
    var proxyRetryTask: Task<Void, Never>?
    private var proxySettingsObserver: NSObjectProtocol?
    var isSubmittingQueue = false
    struct RetryHold {
        let until: Date
        /// The service or the connection failed, not this listen in particular.
        let isServiceWide: Bool
    }
    struct ServicePause {
        let until: Date
        /// The service asked for the wait, so a new connection does not end it.
        let isRequiredByServer: Bool
    }
    /// Not persisted: after a relaunch every job gets a prompt first attempt,
    /// and `attempts` puts one that keeps failing back on its long delay.
    var retryHolds: [UUID: RetryHold] = [:]
    var servicePauses: [ScrobbleBackend: ServicePause] = [:]
    let initialRetryDelaySeconds = 2
    let maximumRetryDelaySeconds = 7200
    /// The credentials ListenBrainz last answered with 401. Submissions stay
    /// paused while these are the ones in use, so a queue does not keep sending
    /// a token that is known to be bad.
    var rejectedListenBrainzCredentials: ListenBrainzCredentials?
    /// Credentials the server accepted, or could not check, without saying whose
    /// they are. Some compatible servers have no accounts.
    var anonymousListenBrainzCredentials: ListenBrainzCredentials?
    var progressTask: Task<Void, Never>?
    var exploreTask: Task<Void, Never>?
    /// Identifies the detail panel being loaded. Results for another one are
    /// discarded.
    var inspectionID = UUID()
    /// The range last chosen for the charts, and the request that is allowed to
    /// fill each of them. Answers to earlier requests are discarded.
    var selectedStatsRange = ListenBrainzStatsRange.week
    var statsRequestID = UUID()
    var artistMapRequestID = UUID()
    var artistAffinityRequestID = UUID()
    var hasQueuedCurrentTrack = false
    var hasSentNowPlayingForCurrentTrack = false
    var currentListenBrainzRecordingMSID: String?
    /// Songs loved in this session. ListenBrainz does not include feedback in
    /// the listens it returns.
    var lovedSongs: Set<String> = []
    var recentScrobbles: [String: Date] = [:]
    let retryJitter: () -> Double
    let retryClock: () -> Date
    let playbackClock: () -> TimeInterval
    let sleepFunction: @Sendable (UInt64) async -> Void
    private let reachabilityMonitor: NetworkReachabilityMonitoring
    private let notificationCenter: NotificationCenter
    let proxyRetryDebounceNanoseconds: UInt64

    var accountFooterText: String {
        if listenBrainzEnabled, let username = listenBrainzUsername?.nilIfBlank {
            return "\(username) (ListenBrainz)"
        }
        let connectionState = isAuthenticated
            ? AppLocalization.string("Online")
            : AppLocalization.string("Offline")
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
        api: CompatibilityAPI = CompatibilityAPIStub(),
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
        self.api = api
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
        self.monitorStatus = monitor.statusDescription
        self.queueFilePath = queueStore.queueFileURL.path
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
                await refreshScrobblesData()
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
        monitor.stop()
    }

    struct ListenBrainzCredentials: Equatable {
        let token: String
        let baseURL: URL
    }
}
