import Foundation

// Covers for the current track, the queue and lists.
@MainActor
extension ScrobbleService {
    func artworkURL(
        for scrobble: CompatibilityRecentScrobble,
        preloadedOpenImageURL: String? = nil,
        preloadedOpenDetailsLoaded: Bool = false
    ) async -> String? {
        let cachedResolution = await artworkResolution(
            for: scrobble,
            preloadedOpenImageURL: preloadedOpenImageURL,
            preloadedOpenDetailsLoaded: preloadedOpenDetailsLoaded
        )
        return cachedResolution?.url
    }

    func artworkResolution(
        for scrobble: CompatibilityRecentScrobble,
        preloadedOpenImageURL: String? = nil,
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

        let taskID = UUID()
        let lookupTask = Task<ArtworkResolution?, Never> { @MainActor [weak self] in
            guard let self else { return nil }
            return await self.fetchArtworkResolution(
                for: scrobble,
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
        preloadedOpenDetailsLoaded: Bool
    ) async -> ArtworkResolution? {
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

    /// Resolves the artwork for the active player track once, through the same
    /// provider chain used by listening history. Views consume this published
    /// value instead of implementing their own partial fallback logic.
    func resolveCurrentTrackArtwork(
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
            preloadedOpenImageURL: preloadedOpenImage,
            preloadedOpenDetailsLoaded: preloadedOpenDetailsLoaded || currentOpenEntityDetails != nil
        )
        guard currentTrack?.id == track.id else { return }
        currentTrackArtworkResolution = resolved
    }
}
