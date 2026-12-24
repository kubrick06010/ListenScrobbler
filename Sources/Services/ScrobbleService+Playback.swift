import Foundation

// Following the player and deciding when a track counts as a listen.
@MainActor
extension ScrobbleService {
    func toggleScrobbling() {
        scrobblingEnabled.toggle()
        defaults.set(scrobblingEnabled, forKey: Self.scrobblingEnabledKey)
        if scrobblingEnabled {
            scheduleRetryIfNeeded()
        } else {
            cancelRetrySchedule()
        }
    }

    func handlePlayerEvent(_ event: PlayerEvent) {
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

    func queueIfEligible(_ track: Track) {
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

    func threshold(for track: Track) -> TimeInterval {
        min(240, max(30, track.duration * 0.5))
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

    private func progressValue(elapsed: TimeInterval, threshold: TimeInterval) -> Double {
        guard threshold > 0 else { return 0 }
        return min(1.0, max(0, elapsed / threshold))
    }

    var playedTime: TimeInterval {
        accumulatedPlayTime + (currentTrackStart.map { max(0, playbackClock() - $0) } ?? 0)
    }

    var hasNowPlayingBackend: Bool {
        isAuthenticated || listenBrainz.isReadyForNowPlaying
    }
}
