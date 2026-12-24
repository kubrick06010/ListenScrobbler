import Foundation

// People, recommendations, pins and playlists.
@MainActor
extension ScrobbleService {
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
}
