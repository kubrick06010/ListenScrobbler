import Foundation

// Open metadata for the current track and the detail panel.
@MainActor
extension ScrobbleService {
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
        inspectedArtistDetails = nil
        inspectedOpenEntityDetails = nil
        inspectedOpenEnrichment = nil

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

        inspectStatus = loadedAnything
            ? (degraded
                ? AppLocalization.string("Loaded open metadata (limited)")
                : AppLocalization.string("Loaded open metadata"))
            : AppLocalization.string("MusicBrainz lookup failed")
    }

    func clearInspection() {
        inspectionID = UUID()
        inspectedArtistDetails = nil
        inspectedOpenEntityDetails = nil
        inspectedOpenEnrichment = nil
        inspectStatus = AppLocalization.string("Select a listen to inspect")
    }

    func refreshExploreData(for track: Track) async {
        exploreStatus = AppLocalization.string("Loading open track metadata...")
        lastAPIError = nil
        lastRecoveryHint = nil

        // Cancelling the task is not enough: a request that was already
        // answered still delivers its result after the track has changed.
        func isCurrent() -> Bool { currentTrack?.id == track.id }
        var loadedAnything = false
        var degraded = false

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
        await resolveCurrentTrackArtwork(for: track)
        guard isCurrent() else { return }
        exploreStatus = loadedAnything
            ? (degraded
                ? AppLocalization.string("Loaded open metadata (limited)")
                : AppLocalization.string("Loaded open metadata"))
            : AppLocalization.string("Failed to load open metadata")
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

    func fetchArtistProfile(artistMBID: String?) async -> ListenBrainzArtistProfile? {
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

    func fetchSimilarArtists(artistMBID: String?) async -> [ListenBrainzSimilarArtist] {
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

    func userRecordingListenCount(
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

    func userArtistListenCount(username: String, artistMBID: String?, artist: String) async -> Int? {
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

    func userReleaseListenCount(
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
