import Foundation

// Connecting to ListenBrainz and the session kept by old versions.
@MainActor
extension ScrobbleService {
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

    func signOut() {
        api.clearSession()
        sessionStore.clear()
        isAuthenticated = false
        sessionUsername = nil
        sessionStatus = AppLocalization.string("Not authenticated")
        capabilitiesStatus = AppLocalization.string("Unknown")
        validationSource = "Live"
        inspectedArtistDetails = nil
        inspectedOpenEntityDetails = nil
        inspectStatus = AppLocalization.string("Select a listen to inspect")
        latestScrobbles = []
        scrobblesStatus = AppLocalization.string("Not loaded")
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
        cancelRetrySchedule()
        scheduleRetryIfNeeded()
    }

    func validateSessionOnStartup() async {
        guard isAuthenticated else { return }
        do {
            let validation = try await api.validateSession()
            if validation.isValid {
                sessionStatus = AppLocalization.string("Session valid")
                capabilitiesStatus = formatCapabilities(validation.capabilities)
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

    /// Finds out whose token this is before the first listen is sent with it.
    func identifyListenBrainzAccount() async {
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

    func refreshListenBrainzState() {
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

    func refreshBackendName() {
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
    func isCurrentListenBrainzUser(_ username: String) -> Bool {
        listenBrainzEnabled && listenBrainzUsername?.caseInsensitiveCompare(username) == .orderedSame
    }

    func isCancellation(_ error: Error) -> Bool {
        Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    func handleListenBrainz(error: Error) {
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

    func handle(error: Error) {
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

    var isListenBrainzAccountIdentified: Bool {
        if listenBrainzUsername?.nilIfBlank != nil { return true }
        guard let anonymousListenBrainzCredentials else { return false }
        return anonymousListenBrainzCredentials == listenBrainzCredentials
    }

    var listenBrainzCredentials: ListenBrainzCredentials? {
        listenBrainz.token.map {
            ListenBrainzCredentials(token: $0, baseURL: listenBrainz.settings.baseURL)
        }
    }

    var isListenBrainzTokenRejected: Bool {
        guard let rejectedListenBrainzCredentials else { return false }
        return rejectedListenBrainzCredentials == listenBrainzCredentials
    }
}
