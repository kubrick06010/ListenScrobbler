import Foundation

// The listens shown in the app: loading, deleting and loving them.
@MainActor
extension ScrobbleService {
    private enum ListenBrainzFeedbackIdentity {
        case recordingMBID(String)
        case recordingMSID(String)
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

    func refreshScrobbles() async {
        await refreshScrobblesData()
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

    private func updateLovedState(for id: String, loved: Bool) {
        guard let index = latestScrobbles.firstIndex(where: { $0.id == id }) else { return }
        latestScrobbles[index] = latestScrobbles[index].withLoved(loved)
    }

    func songKey(title: String, artist: String) -> String {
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

    func listenBrainzRecentRecordingMSID(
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

    func listenIdentityMatches(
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

    func normalizedName(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .lowercased()
    }

    func refreshScrobblesData() async {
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
                latestScrobbles = []
                scrobblesStatus = AppLocalization.string("Failed to load ListenBrainz listens")
                return
            }
        }

        scrobblesStatus = AppLocalization.string("Connect ListenBrainz to load listens")
        latestScrobbles = []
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
