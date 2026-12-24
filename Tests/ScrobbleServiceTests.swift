import XCTest
@testable import ListenScrobbler

final class ScrobbleServiceTests: XCTestCase {
    @MainActor
    func testAlreadyPlayingTrackContinuesFromDetectedPosition() async {
        let monitor = TestMonitor()
        let service = ScrobbleService(
            api: MockAPI(),
            listenBrainz: isolatedListenBrainzService(),
            monitor: monitor,
            sessionStore: InMemorySessionStore(),
            queueStore: InMemoryQueueStore(),
            defaults: InMemoryUserDefaults.make()
        )
        let track = Track(
            title: "Already Playing",
            artist: "Artist",
            album: "Album",
            duration: 300,
            startedAt: Date().addingTimeInterval(-80),
            sourceApp: "Spotify"
        )

        monitor.emit(.trackStarted(track))
        await Task.yield()

        XCTAssertGreaterThanOrEqual(service.elapsedForCurrentTrack, 79)
        XCTAssertGreaterThan(service.scrobbleProgress, 0)
        withExtendedLifetime(service) {}
    }

    @MainActor
    func testManualQueueAvoidsDuplicates() async {
        let api = MockAPI()
        let monitor = TestMonitor()
        let service = ScrobbleService(
            api: api,
            listenBrainz: isolatedListenBrainzService(),
            monitor: monitor,
            sessionStore: InMemorySessionStore(),
            queueStore: InMemoryQueueStore(),
            defaults: InMemoryUserDefaults.make()
        )

        monitor.emit(.trackStarted(makeTrack(duration: 180)))
        await Task.yield()
        service.queueCurrentTrack()
        service.queueCurrentTrack()

        XCTAssertEqual(service.queuedScrobbles.count, 1)
    }

    @MainActor
    func testShortTrackIsRejectedByRules() async {
        let api = MockAPI()
        let monitor = TestMonitor()
        let service = ScrobbleService(
            api: api,
            listenBrainz: isolatedListenBrainzService(),
            monitor: monitor,
            sessionStore: InMemorySessionStore(),
            queueStore: InMemoryQueueStore(),
            defaults: InMemoryUserDefaults.make()
        )

        monitor.emit(.trackStarted(makeTrack(duration: 10)))
        await Task.yield()
        service.queueCurrentTrack()

        XCTAssertTrue(service.queuedScrobbles.isEmpty)
    }

    @MainActor
    func testSubmitQueuedRemovesOnSuccess() async {
        let api = MockAPI()
        let monitor = TestMonitor()
        let service = ScrobbleService(
            api: api,
            listenBrainz: isolatedListenBrainzService(),
            monitor: monitor,
            sessionStore: InMemorySessionStore(),
            queueStore: InMemoryQueueStore(),
            defaults: InMemoryUserDefaults.make()
        )

        monitor.emit(.trackStarted(makeTrack(duration: 180)))
        await Task.yield()
        service.queueCurrentTrack()
        await service.submitQueued()

        XCTAssertTrue(service.queuedScrobbles.isEmpty)
        XCTAssertEqual(api.scrobbledTracks.count, 1)
    }

    @MainActor
    func testNowPlayingWaitsForResumeAfterPause() async {
        let api = MockAPI()
        let monitor = TestMonitor()
        let sleepLatch = SleepLatch()
        let service = ScrobbleService(
            api: api,
            listenBrainz: isolatedListenBrainzService(),
            monitor: monitor,
            sessionStore: InMemorySessionStore(),
            queueStore: InMemoryQueueStore(),
            defaults: InMemoryUserDefaults.make(),
            retryJitter: { 1.0 },
            sleepFunction: { _ in await sleepLatch.wait() }
        )

        monitor.emit(.trackStarted(makeTrack(duration: 180)))
        await Task.yield()
        monitor.emit(.paused())
        await Task.yield()

        await sleepLatch.release(1)
        try? await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertEqual(api.nowPlayingTracks.count, 0)

        monitor.emit(.resumed)
        await Task.yield()
        await sleepLatch.release(1)
        try? await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertEqual(api.nowPlayingTracks.count, 1)
        withExtendedLifetime(service) {}
    }

    @MainActor
    func testThePositionTellsAReplayFromAResumeAndAJump() async {
        // Given a 60s track (threshold 30s) that has played for 18s.
        func service(paused: Bool, position: TimeInterval, playedFor: TimeInterval = 18) async -> (kept: Bool, elapsed: TimeInterval) {
            let monitor = TestMonitor()
            let service = makePlaybackService(monitor: monitor)
            let original = makePlayback(playedFor: playedFor)
            monitor.emit(.trackStarted(original))
            if paused { monitor.emit(.paused()) }
            await settlePlayerEvents()
            monitor.emit(.playing(makePlayback(playedFor: 0), position: position))
            await settlePlayerEvents()
            return (service.currentTrack?.id == original.id, service.elapsedForCurrentTrack)
        }

        let replayed = await service(paused: true, position: 0.2)
        XCTAssertFalse(replayed.kept, "Played again from the start.")
        XCTAssertLessThan(replayed.elapsed, 5)
        let restarted = await service(paused: false, position: 0.2)
        XCTAssertFalse(restarted.kept)
        let resumed = await service(paused: true, position: 18)
        XCTAssertTrue(resumed.kept)
        XCTAssertGreaterThanOrEqual(resumed.elapsed, 18)
        let jumped = await service(paused: false, position: 40)
        XCTAssertTrue(jumped.kept)
        let early = await service(paused: true, position: 3, playedFor: 3)
        XCTAssertTrue(early.kept)
    }

    @MainActor
    func testPlayingNotificationAfterPauseContinuesTheSameListen() async throws {
        // Given a 60s track (threshold 30s) that has played for 18s and is paused.
        let monitor = TestMonitor()
        let service = makePlaybackService(monitor: monitor)
        let original = makePlayback(playedFor: 18)
        monitor.emit(.trackStarted(original))
        monitor.emit(.paused())
        await settlePlayerEvents()

        // When the player resumes, which it reports as a plain "Playing" notification.
        monitor.emit(try playingNotification(sourceApp: "Apple Music"))
        await settlePlayerEvents()

        // Then the earlier play time and the original start are kept.
        XCTAssertEqual(service.playbackState, "Playing")
        XCTAssertEqual(service.currentTrack?.id, original.id, "A resume must not replace the current track.")
        XCTAssertEqual(service.currentTrack?.startedAt, original.startedAt)
        XCTAssertGreaterThanOrEqual(service.elapsedForCurrentTrack, 18)
        XCTAssertTrue(service.queuedScrobbles.isEmpty, "18s is still below the 30s threshold.")
    }

    @MainActor
    func testPausingAndResumingInstantlyDoesNotCountTheTrackEarly() async throws {
        // Given a 60s track that has played for 18s, with its threshold timer running.
        let monitor = TestMonitor()
        let service = makePlaybackService(monitor: monitor)
        monitor.emit(.trackStarted(makePlayback(playedFor: 18)))
        await settlePlayerEvents()

        // When a pause and a resume are delivered back to back.
        monitor.emit(.paused())
        monitor.emit(try playingNotification(sourceApp: "Apple Music"))
        await settlePlayerEvents()

        // Then the timer cancelled by the pause does not queue the track.
        XCTAssertEqual(service.playbackState, "Playing")
        XCTAssertTrue(service.queuedScrobbles.isEmpty, "18s is still below the 30s threshold.")
    }

    /// What Music posts, recorded on macOS: "Playing" and "Paused" for a pause,
    /// "Paused" and "Playing" for a resume, 50 ms apart.
    @MainActor
    func testTheNotificationsOfAPauseInMusicDoNotRestartTheTrack() async throws {
        let monitor = TestMonitor()
        var uptime: TimeInterval = 1_000
        let service = makePlaybackService(monitor: monitor, playbackClock: { uptime })
        let original = makePlayback(duration: 590, playedFor: 146)
        monitor.emit(.trackStarted(original))
        await settlePlayerEvents()

        for _ in 0..<2 {
            uptime += 50
            monitor.emit(.trackStarted(makePlayback(duration: 590, playedFor: 0)))
            monitor.emit(.paused())
            await settlePlayerEvents()
            XCTAssertEqual(service.currentTrack?.id, original.id)
            XCTAssertEqual(service.playbackState, "Paused")
            uptime += 6
            monitor.emit(.paused())
            monitor.emit(.playing(makePlayback(duration: 590, playedFor: 0), position: 196))
            await settlePlayerEvents()
            XCTAssertEqual(service.currentTrack?.id, original.id)
            XCTAssertEqual(service.playbackState, "Playing")
        }
        XCTAssertGreaterThanOrEqual(service.elapsedForCurrentTrack, 246)
        XCTAssertEqual(service.queuedScrobbles.map(\.id), [original.id])
    }

    /// Recorded from Spotify: the title changes between the start and the pause.
    @MainActor
    func testATrackThatSpotifyRenamesWhilePlayingIsNotCountedTwice() async throws {
        let monitor = TestMonitor()
        let service = makePlaybackService(monitor: monitor)
        func spotify(_ title: String, duration: TimeInterval, playedFor seconds: TimeInterval = 0) -> Track {
            Track(title: title, artist: "Artist", album: nil, duration: duration,
                  startedAt: Date().addingTimeInterval(-seconds), sourceApp: "Spotify")
        }
        let original = spotify("Song", duration: 213.573, playedFor: 120)
        monitor.emit(.trackStarted(original))
        monitor.emit(.paused(sourceApp: "Spotify"))
        await settlePlayerEvents()

        monitor.emit(.playing(spotify("Song - 2022 Remaster", duration: 213.56), position: 121))
        await settlePlayerEvents()
        XCTAssertEqual(service.currentTrack?.id, original.id)
        XCTAssertGreaterThanOrEqual(service.elapsedForCurrentTrack, 120)
        XCTAssertEqual(service.queuedScrobbles.map(\.id), [original.id])

        // Another version that starts from the beginning is a track of its own.
        let other = spotify("Song - Live", duration: 213.56)
        monitor.emit(.playing(other, position: 0))
        await settlePlayerEvents()
        XCTAssertEqual(service.currentTrack?.id, other.id)
        XCTAssertLessThan(service.elapsedForCurrentTrack, 5)
    }

    @MainActor
    func testResumingAnAlreadyCountedLongTrackDoesNotQueueItTwice() async throws {
        // Given a 10 minute track that passed its 4 minute threshold before being paused.
        let monitor = TestMonitor()
        let service = makePlaybackService(monitor: monitor)
        let original = makePlayback(duration: 600, playedFor: 300)
        monitor.emit(.trackStarted(original))
        monitor.emit(.paused())
        await settlePlayerEvents()

        // When it resumes, plays long enough to pass the threshold again, and stops.
        monitor.emit(try playingNotification(duration: 600, playedFor: 250, sourceApp: "Apple Music"))
        monitor.emit(.stopped())
        await settlePlayerEvents()

        // Then there is one listen, dated when playback first started.
        XCTAssertEqual(service.queuedScrobbles.map(\.startedAt), [original.startedAt])
    }

    @MainActor
    func testAppleMusicAndITunesNotificationsForOneResumeKeepOneListen() async throws {
        // Given a counted track paused before its end.
        let monitor = TestMonitor()
        let service = makePlaybackService(monitor: monitor)
        let original = makePlayback(playedFor: 40)
        monitor.emit(.trackStarted(original))
        monitor.emit(.paused())
        monitor.emit(.paused())
        await settlePlayerEvents()

        // When Music.app posts both of its notifications for a single resume.
        monitor.emit(try playingNotification(sourceApp: "Apple Music"))
        monitor.emit(try playingNotification(sourceApp: "iTunes"))
        await settlePlayerEvents()

        // Then the second one is not mistaken for a replay.
        XCTAssertEqual(service.currentTrack?.id, original.id)
        XCTAssertEqual(service.queuedScrobbles.map(\.id), [original.id])
    }

    @MainActor
    func testAppleMusicAndITunesNotificationsForOneStartKeepTheFirstTrack() async throws {
        // Given nothing is playing.
        let monitor = TestMonitor()
        let service = makePlaybackService(monitor: monitor)

        // When Music.app posts both of its notifications for a new track.
        monitor.emit(try playingNotification(sourceApp: "Apple Music"))
        await settlePlayerEvents()
        let firstID = service.currentTrack?.id
        monitor.emit(try playingNotification(sourceApp: "iTunes"))
        await settlePlayerEvents()

        // Then the duplicate does not restart the track.
        XCTAssertNotNil(firstID)
        XCTAssertEqual(service.currentTrack?.id, firstID)
        XCTAssertEqual(service.currentTrack?.sourceApp, "Apple Music")
    }

    @MainActor
    func testRepeatOneCountsTheReplayAsANewListen() async throws {
        // Given a track that has just played through to its end.
        let monitor = TestMonitor()
        let service = makePlaybackService(monitor: monitor)
        let original = makePlayback(playedFor: 60)
        monitor.emit(.trackStarted(original))
        await settlePlayerEvents()

        // When repeat-one starts it again without any pause.
        monitor.emit(try playingNotification(sourceApp: "Apple Music"))
        await settlePlayerEvents()

        // Then the finished listen stays queued and a new one starts from zero.
        XCTAssertEqual(service.queuedScrobbles.map(\.id), [original.id])
        XCTAssertNotEqual(service.currentTrack?.id, original.id)
        XCTAssertLessThan(service.elapsedForCurrentTrack, 5)
    }

    @MainActor
    func testReplayingAFinishedTrackFromPausedStartsANewListen() async throws {
        // Given a track that played through, after which the player reported a pause.
        let monitor = TestMonitor()
        let service = makePlaybackService(monitor: monitor)
        let original = makePlayback(playedFor: 60)
        monitor.emit(.trackStarted(original))
        monitor.emit(.paused())
        await settlePlayerEvents()

        // When the user plays it again.
        monitor.emit(try playingNotification(sourceApp: "Apple Music"))
        await settlePlayerEvents()

        // Then it is a replay, not a resume.
        XCTAssertNotEqual(service.currentTrack?.id, original.id)
        XCTAssertLessThan(service.elapsedForCurrentTrack, 5)
    }

    @MainActor
    func testChangingTrackWhilePausedStartsTheNewTrackFromZero() async throws {
        // Given a paused track below its threshold.
        let monitor = TestMonitor()
        let service = makePlaybackService(monitor: monitor)
        monitor.emit(.trackStarted(makePlayback(playedFor: 20)))
        monitor.emit(.paused())
        await settlePlayerEvents()

        // When a different track starts.
        monitor.emit(try playingNotification(title: "Another Track", sourceApp: "Apple Music"))
        await settlePlayerEvents()

        // Then no play time carries over and the skipped track is not counted.
        XCTAssertEqual(service.currentTrack?.title, "Another Track")
        XCTAssertLessThan(service.elapsedForCurrentTrack, 5)
        XCTAssertTrue(service.queuedScrobbles.isEmpty)
    }

    @MainActor
    func testSameTrackStartedInAnotherPlayerIsNotAResume() async throws {
        // Given a track paused in Apple Music.
        let monitor = TestMonitor()
        let service = makePlaybackService(monitor: monitor)
        let original = makePlayback(playedFor: 20)
        monitor.emit(.trackStarted(original))
        monitor.emit(.paused())
        await settlePlayerEvents()

        // When Spotify starts the same track.
        monitor.emit(try playingNotification(sourceApp: "Spotify"))
        await settlePlayerEvents()

        // Then it is a separate listen.
        XCTAssertNotEqual(service.currentTrack?.id, original.id)
        XCTAssertEqual(service.currentTrack?.sourceApp, "Spotify")
    }

    @MainActor
    func testFailedSubmitSchedulesRetryAndBackoff() async {
        let api = MockAPI(scrobbleFailuresRemaining: 1)
        let monitor = TestMonitor()
        let sleepLatch = SleepLatch()
        let queueStore = InMemoryQueueStore(
            initialTracks: [makeTrack(duration: 180)]
        )

        let service = ScrobbleService(
            api: api,
            listenBrainz: isolatedListenBrainzService(),
            monitor: monitor,
            sessionStore: InMemorySessionStore(),
            queueStore: queueStore,
            defaults: InMemoryUserDefaults.make(),
            retryJitter: { 1.0 },
            sleepFunction: { _ in await sleepLatch.wait() }
        )

        XCTAssertTrue(service.isRetryScheduled)
        XCTAssertEqual(service.retryDelaySeconds, 2, "Scheduling a first attempt is not a failure.")

        await service.submitQueued()

        XCTAssertEqual(api.scrobbleAttempts, 1)
        XCTAssertEqual(service.queuedScrobbles.count, 1)
        XCTAssertTrue(service.isRetryScheduled)
        XCTAssertEqual(service.retryDelaySeconds, 4)
        XCTAssertNotNil(service.lastAPIError)
        XCTAssertNotNil(service.lastRecoveryHint)
    }

    @MainActor
    func testRetryableCompatibilityFailureDoesNotBlockListenBrainzSubmission() async throws {
        let api = MockAPI(scrobbleFailuresRemaining: 1)
        let monitor = TestMonitor()
        let urlSession = makeMockedSession { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            return (response, Data(#"{"status":"ok"}"#.utf8))
        }
        let listenBrainz = configuredListenBrainzService(urlSession: urlSession)
        let service = ScrobbleService(
            api: api,
            listenBrainz: listenBrainz,
            monitor: monitor,
            sessionStore: InMemorySessionStore(),
            queueStore: InMemoryQueueStore(),
            defaults: InMemoryUserDefaults.make()
        )

        monitor.emit(.trackStarted(makeTrack(duration: 180)))
        await Task.yield()
        service.queueCurrentTrack()
        await service.submitQueued()

        XCTAssertEqual(api.scrobbleAttempts, 1)
        XCTAssertEqual(MockURLProtocol.requests.filter { $0.url?.path == "/1/submit-listens" }.count, 1)
        XCTAssertEqual(service.queuedSubmissionJobs.count, 1)
        XCTAssertEqual(service.queuedSubmissionJobs.first?.backend, .compatibility)
        XCTAssertEqual(service.listenBrainzStatus, AppLocalization.string("Submitted listen"))
        XCTAssertTrue(service.isRetryScheduled)
    }

    @MainActor
    func testConnectivityRestoredSubmitsQueueWithoutWaitingForBackoff() async {
        let api = MockAPI(scrobbleFailuresRemaining: 1)
        let reachability = TestReachabilityMonitor()
        let sleepLatch = SleepLatch()
        let service = ScrobbleService(
            api: api,
            listenBrainz: isolatedListenBrainzService(),
            monitor: TestMonitor(),
            sessionStore: InMemorySessionStore(),
            queueStore: InMemoryQueueStore(initialTracks: [makeTrack(duration: 180)]),
            defaults: InMemoryUserDefaults.make(),
            retryJitter: { 1.0 },
            sleepFunction: { _ in await sleepLatch.wait() },
            reachabilityMonitor: reachability
        )

        // Offline: the first attempt fails and backoff keeps growing.
        await service.submitQueued()
        XCTAssertEqual(service.queuedScrobbles.count, 1)
        XCTAssertGreaterThan(service.retryDelaySeconds, 2)
        XCTAssertTrue(reachability.isStarted)

        // The latch is never released, so only the connectivity signal can
        // trigger the next attempt.
        reachability.simulateConnectivityRestored()
        await waitUntil { api.scrobbledTracks.count == 1 }

        XCTAssertEqual(api.scrobbleAttempts, 2)
        XCTAssertTrue(service.queuedScrobbles.isEmpty)
        XCTAssertEqual(service.retryDelaySeconds, 2)
        XCTAssertFalse(service.isRetryScheduled)
    }

    @MainActor
    func testConnectivityRestoredWithEmptyQueueDoesNothing() async {
        let api = MockAPI()
        let reachability = TestReachabilityMonitor()
        let service = ScrobbleService(
            api: api,
            listenBrainz: isolatedListenBrainzService(),
            monitor: TestMonitor(),
            sessionStore: InMemorySessionStore(),
            queueStore: InMemoryQueueStore(),
            defaults: InMemoryUserDefaults.make(),
            reachabilityMonitor: reachability
        )

        reachability.simulateConnectivityRestored()
        try? await Task.sleep(nanoseconds: 20_000_000)

        XCTAssertEqual(api.scrobbleAttempts, 0)
        XCTAssertNil(service.lastSubmittedAt)
    }

    @MainActor
    func testRepeatedConnectivitySignalsSubmitOnce() async {
        let api = MockAPI()
        let reachability = TestReachabilityMonitor()
        let sleepLatch = SleepLatch()
        let service = ScrobbleService(
            api: api,
            listenBrainz: isolatedListenBrainzService(),
            monitor: TestMonitor(),
            sessionStore: InMemorySessionStore(),
            queueStore: InMemoryQueueStore(initialTracks: [makeTrack(duration: 180)]),
            defaults: InMemoryUserDefaults.make(),
            retryJitter: { 1.0 },
            sleepFunction: { _ in await sleepLatch.wait() },
            reachabilityMonitor: reachability
        )

        // A flapping Wi-Fi link reports several restorations in a row.
        reachability.simulateConnectivityRestored()
        reachability.simulateConnectivityRestored()
        reachability.simulateConnectivityRestored()
        await waitUntil { service.queuedScrobbles.isEmpty }
        try? await Task.sleep(nanoseconds: 20_000_000)

        XCTAssertEqual(api.scrobbleAttempts, 1)
        XCTAssertEqual(api.scrobbledTracks.count, 1)
    }

    @MainActor
    func testProxySettingsChangeSubmitsQueue() async {
        let api = MockAPI()
        let notificationCenter = NotificationCenter()
        let sleepLatch = SleepLatch()
        let service = ScrobbleService(
            api: api,
            listenBrainz: isolatedListenBrainzService(),
            monitor: TestMonitor(),
            sessionStore: InMemorySessionStore(),
            queueStore: InMemoryQueueStore(initialTracks: [makeTrack(duration: 180)]),
            defaults: InMemoryUserDefaults.make(),
            retryJitter: { 1.0 },
            sleepFunction: { _ in await sleepLatch.wait() },
            reachabilityMonitor: TestReachabilityMonitor(),
            notificationCenter: notificationCenter,
            proxyRetryDebounceNanoseconds: 0
        )

        notificationCenter.post(name: .proxySettingsDidChange, object: nil)
        await waitUntil { service.queuedScrobbles.isEmpty }

        XCTAssertEqual(api.scrobbledTracks.count, 1)
    }

    @MainActor
    func testOverlappingSubmitPassDoesNotResubmitJobs() async {
        let api = MockAPI()
        let gate = SleepLatch()
        api.scrobbleGate = gate
        let sleepLatch = SleepLatch()
        let service = ScrobbleService(
            api: api,
            listenBrainz: isolatedListenBrainzService(),
            monitor: TestMonitor(),
            sessionStore: InMemorySessionStore(),
            queueStore: InMemoryQueueStore(initialTracks: [makeTrack(duration: 180)]),
            defaults: InMemoryUserDefaults.make(),
            retryJitter: { 1.0 },
            sleepFunction: { _ in await sleepLatch.wait() },
            reachabilityMonitor: TestReachabilityMonitor()
        )

        let firstPass = Task { await service.submitQueued() }
        await waitUntil { api.scrobbleAttempts == 1 }

        await service.retryQueueNow()
        XCTAssertEqual(api.scrobbleAttempts, 1)

        await gate.release(1)
        await firstPass.value

        XCTAssertEqual(api.scrobbleAttempts, 1)
        XCTAssertEqual(api.scrobbledTracks.count, 1)
        XCTAssertTrue(service.queuedScrobbles.isEmpty)
    }

    @MainActor
    func testTrackQueuedDuringSubmissionIsKept() async {
        let api = MockAPI()
        let gate = SleepLatch()
        api.scrobbleGate = gate
        let monitor = TestMonitor()
        let sleepLatch = SleepLatch()
        let queueStore = InMemoryQueueStore(initialTracks: [makeTrack(title: "First", duration: 180)])
        let service = ScrobbleService(
            api: api,
            listenBrainz: isolatedListenBrainzService(),
            monitor: monitor,
            sessionStore: InMemorySessionStore(),
            queueStore: queueStore,
            defaults: InMemoryUserDefaults.make(),
            retryJitter: { 1.0 },
            sleepFunction: { _ in await sleepLatch.wait() },
            reachabilityMonitor: TestReachabilityMonitor()
        )

        let submission = Task { await service.submitQueued() }
        await waitUntil { api.scrobbleAttempts == 1 }

        // A second track finishes while the first submission is in flight.
        monitor.emit(.trackStarted(makeTrack(title: "Second", duration: 180)))
        await Task.yield()
        service.queueCurrentTrack()
        XCTAssertEqual(service.queuedScrobbles.count, 2)

        await gate.release(1)
        await submission.value

        XCTAssertEqual(api.scrobbledTracks.map(\.title), ["First"])
        XCTAssertEqual(service.queuedScrobbles.map(\.title), ["Second"])
        XCTAssertEqual(queueStore.loadJobs().map(\.track.title), ["Second"])
        XCTAssertTrue(service.isRetryScheduled)
    }

    @MainActor
    func testListenBrainzJobsAreHeldWhileDisabledAndSubmittedOnceEnabledAgain() async {
        // Given one job per backend, with ListenBrainz switched off.
        let api = MockAPI()
        let listenBrainz = configuredListenBrainzService(urlSession: makeListenBrainzSession(statusCode: 200))
        setListenBrainzEnabled(false, on: listenBrainz)
        let track = makeTrack(duration: 180)
        let queueStore = InMemoryQueueStore()
        queueStore.saveJobs([
            ScrobbleSubmissionJob(backend: .listenBrainz, track: track),
            ScrobbleSubmissionJob(backend: .compatibility, track: track)
        ])
        let sleepLatch = SleepLatch()
        let service = makeQueueService(
            api: api, listenBrainz: listenBrainz, queueStore: queueStore, sleepLatch: sleepLatch
        )

        // When the queue is submitted.
        await service.submitQueued()

        // Then the ready backend is served and the other job waits quietly.
        XCTAssertEqual(api.scrobbledTracks.count, 1)
        XCTAssertEqual(queueStore.loadJobs().map(\.backend), [.listenBrainz], "A disabled backend must not lose its listens.")
        XCTAssertNotNil(service.lastSubmittedAt)
        XCTAssertFalse(service.isRetryScheduled, "A held job alone must not keep the retry timer running.")
        XCTAssertEqual(service.retryDelaySeconds, 2)
        XCTAssertEqual(listenBrainzSubmissionCount, 0)

        // When ListenBrainz is enabled again.
        await configureListenBrainz(service, token: nil)
        await sleepLatch.release(1)
        await waitUntil { service.queuedSubmissionJobs.isEmpty }

        // Then the held listen goes out, once and only to ListenBrainz.
        XCTAssertEqual(listenBrainzSubmissionCount, 1)
        XCTAssertEqual(api.scrobbledTracks.count, 1)
    }

    @MainActor
    func testCompatibilityJobsAreHeldWhileSignedOutAndSubmittedAfterSignIn() async {
        // Given a queue file from an older build, whose tracks load as
        // compatibility jobs, and a user who only has ListenBrainz.
        let api = MockAPI()
        api.isAuthenticated = false
        let queueStore = InMemoryQueueStore(initialTracks: [makeTrack(title: "Legacy", duration: 180)])
        let sleepLatch = SleepLatch()
        let service = makeQueueService(
            api: api,
            listenBrainz: configuredListenBrainzService(urlSession: makeListenBrainzSession(statusCode: 200)),
            queueStore: queueStore,
            sleepLatch: sleepLatch
        )
        XCTAssertFalse(service.isRetryScheduled)

        // When something asks for the queue to be retried.
        await service.retryQueueNow()

        // Then the listen is neither lost nor sent to another service.
        XCTAssertEqual(queueStore.loadJobs().map(\.track.title), ["Legacy"])
        XCTAssertEqual(listenBrainzSubmissionCount, 0)
        XCTAssertEqual(service.queueSubmitAttempts, 0)
        XCTAssertNil(service.lastSubmittedAt)
        XCTAssertFalse(service.isRetryScheduled)

        // When the user signs in to the compatibility service.
        await service.signIn(username: "tester", password: "password")
        await service.submitQueued()

        XCTAssertEqual(api.scrobbledTracks.map(\.title), ["Legacy"])
        XCTAssertTrue(service.queuedSubmissionJobs.isEmpty)
    }

    @MainActor
    func testRejectedListenBrainzTokenKeepsQueueAndResumesWithNewToken() async {
        // Given several queued listens and a token ListenBrainz rejects.
        let queueStore = InMemoryQueueStore()
        queueStore.saveJobs(["One", "Two", "Three"].map {
            ScrobbleSubmissionJob(backend: .listenBrainz, track: makeTrack(title: $0, duration: 180))
        })
        let api = MockAPI()
        api.isAuthenticated = false
        let sleepLatch = SleepLatch()
        let service = makeQueueService(
            api: api,
            listenBrainz: configuredListenBrainzService(urlSession: makeListenBrainzSession(acceptedToken: "new-token")),
            queueStore: queueStore,
            sleepLatch: sleepLatch
        )

        // When the queue is submitted, and retried by hand.
        await service.submitQueued()
        await service.retryQueueNow()

        // Then nothing is lost and the bad token is sent only once.
        XCTAssertEqual(queueStore.loadJobs().map(\.track.title), ["One", "Two", "Three"])
        XCTAssertEqual(listenBrainzSubmissionCount, 1, "One 401 is enough to stop using the token.")
        XCTAssertFalse(service.isRetryScheduled)
        XCTAssertEqual(service.retryDelaySeconds, 2)
        XCTAssertFalse(service.listenBrainzAuthenticated)
        XCTAssertEqual(service.listenBrainzLastError, ListenBrainzError.invalidToken.localizedDescription)

        // When a setting changes but the token does not.
        await configureListenBrainz(service, token: "")
        XCTAssertFalse(service.isRetryScheduled)
        XCTAssertFalse(service.listenBrainzAuthenticated)

        // When the user saves a new token.
        await configureListenBrainz(service, token: "new-token")
        XCTAssertTrue(service.isRetryScheduled)
        await sleepLatch.release(1)
        await waitUntil { service.queuedSubmissionJobs.isEmpty }

        XCTAssertEqual(listenBrainzSubmissionCount, 4)
        XCTAssertTrue(service.listenBrainzAuthenticated)
    }

    @MainActor
    func testSuccessfulValidationResumesQueuePausedByRejectedToken() async {
        // Given a service that answers one submission with 401 by mistake.
        var submissions = 0
        let session = makeMockedSession { request in
            var statusCode = 200
            var body = #"{"status":"ok"}"#
            if request.url?.path == "/1/submit-listens" {
                submissions += 1
                if submissions == 1 {
                    statusCode = 401
                    body = #"{"code":401,"error":"Invalid authorization token."}"#
                }
            } else if request.url?.path == "/1/validate-token" {
                body = #"{"code":200,"message":"Token valid.","valid":true,"user_name":"tester"}"#
            }
            let response = HTTPURLResponse(url: request.url!, statusCode: statusCode, httpVersion: nil, headerFields: nil)!
            return (response, Data(body.utf8))
        }
        let queueStore = InMemoryQueueStore()
        queueStore.saveJobs([ScrobbleSubmissionJob(backend: .listenBrainz, track: makeTrack(duration: 180))])
        let api = MockAPI()
        api.isAuthenticated = false
        let service = makeQueueService(
            api: api,
            listenBrainz: configuredListenBrainzService(urlSession: session),
            queueStore: queueStore,
            sleepLatch: SleepLatch()
        )
        await service.submitQueued()
        XCTAssertFalse(service.isRetryScheduled)

        // When the same token validates.
        await service.validateListenBrainz()

        // Then submission resumes.
        XCTAssertTrue(service.isRetryScheduled)
        await service.submitQueued()
        XCTAssertTrue(service.queuedSubmissionJobs.isEmpty)
        XCTAssertEqual(submissions, 2)
    }

    @MainActor
    func testListenBrainzServerErrorIsStillRetriedWithBackoff() async {
        let queueStore = InMemoryQueueStore()
        queueStore.saveJobs([ScrobbleSubmissionJob(backend: .listenBrainz, track: makeTrack(duration: 180))])
        let api = MockAPI()
        api.isAuthenticated = false
        let service = makeQueueService(
            api: api,
            listenBrainz: configuredListenBrainzService(
                urlSession: makeListenBrainzSession(statusCode: 503, body: #"{"code":503,"error":"Unavailable"}"#)
            ),
            queueStore: queueStore,
            sleepLatch: SleepLatch()
        )
        await service.submitQueued()

        XCTAssertEqual(service.queuedSubmissionJobs.first?.attempts, 1)
        XCTAssertFalse(service.queuedSubmissionJobs.first?.isRejected ?? true)
        XCTAssertTrue(service.isRetryScheduled)
        XCTAssertEqual(service.retryDelaySeconds, 4)
        XCTAssertTrue(service.listenBrainzAuthenticated, "An outage says nothing about the token.")
    }

    @MainActor
    func testInvalidCompatibilitySessionKeepsItsJobsAndStillSubmitsToListenBrainz() async {
        let api = MockAPI()
        api.scrobbleError = CompatibilityAPIError.invalidSession
        let track = makeTrack(duration: 180)
        let queueStore = InMemoryQueueStore()
        queueStore.saveJobs([
            ScrobbleSubmissionJob(backend: .compatibility, track: track),
            ScrobbleSubmissionJob(backend: .compatibility, track: makeTrack(title: "Other", duration: 180)),
            ScrobbleSubmissionJob(backend: .listenBrainz, track: track)
        ])
        let service = makeQueueService(
            api: api,
            listenBrainz: configuredListenBrainzService(urlSession: makeListenBrainzSession(statusCode: 200)),
            queueStore: queueStore,
            sleepLatch: SleepLatch()
        )

        await service.submitQueued()

        XCTAssertFalse(service.isAuthenticated)
        XCTAssertEqual(api.scrobbleAttempts, 1)
        XCTAssertEqual(listenBrainzSubmissionCount, 1)
        XCTAssertEqual(queueStore.loadJobs().map(\.backend), [.compatibility, .compatibility])
        XCTAssertFalse(service.isRetryScheduled)
    }

    // MARK: - Submissions switch

    @MainActor
    func testSubmissionsSwitchSurvivesARelaunch() async {
        // Given someone who never touched the switch, with a listen waiting.
        let defaults = InMemoryUserDefaults.make()
        let queueStore = InMemoryQueueStore(initialTracks: [makeTrack(duration: 180)])
        let api = MockAPI()
        let launch = {
            self.makeQueueService(
                api: api, listenBrainz: self.isolatedListenBrainzService(), queueStore: queueStore,
                sleepLatch: SleepLatch(), defaults: defaults
            )
        }
        let first = launch()
        XCTAssertTrue(first.scrobblingEnabled)
        XCTAssertTrue(first.isRetryScheduled)

        // When they switch submissions off and relaunch.
        first.toggleScrobbling()
        let second = launch()
        await second.submitQueued()

        // Then nothing is sent until they switch it on again.
        XCTAssertFalse(second.scrobblingEnabled)
        XCTAssertFalse(second.isRetryScheduled)
        XCTAssertEqual(api.scrobbleAttempts, 0)
        second.toggleScrobbling()
        XCTAssertTrue(launch().scrobblingEnabled)
    }

    @MainActor
    func testSwitchingSubmissionsOffStopsARunningPass() async {
        let api = MockAPI()
        let gate = SleepLatch()
        api.scrobbleGate = gate
        let queueStore = InMemoryQueueStore(initialTracks: ["One", "Two", "Three"].map { makeTrack(title: $0, duration: 180) })
        let service = makeQueueService(
            api: api, listenBrainz: isolatedListenBrainzService(), queueStore: queueStore, sleepLatch: SleepLatch()
        )
        let pass = Task { await service.submitQueued() }
        await waitUntil { api.scrobbleAttempts == 1 }

        service.toggleScrobbling()
        await gate.release(3)
        await pass.value

        XCTAssertEqual(api.scrobbledTracks.map(\.title), ["One"])
        XCTAssertEqual(queueStore.loadJobs().map(\.track.title), ["Two", "Three"])
    }

    @MainActor
    func testListenRemovedDuringAPassIsNotSubmitted() async throws {
        let api = MockAPI()
        let gate = SleepLatch()
        api.scrobbleGate = gate
        let queueStore = InMemoryQueueStore(initialTracks: ["One", "Two", "Three"].map { makeTrack(title: $0, duration: 180) })
        let service = makeQueueService(
            api: api, listenBrainz: isolatedListenBrainzService(), queueStore: queueStore, sleepLatch: SleepLatch()
        )
        let removedID = try XCTUnwrap(service.queuedSubmissionJobs.first { $0.track.title == "Two" }?.id)
        let pass = Task { await service.submitQueued() }
        await waitUntil { api.scrobbleAttempts == 1 }

        service.removeJob(id: removedID)
        await gate.release(3)
        await pass.value

        XCTAssertEqual(api.scrobbledTracks.map(\.title), ["One", "Three"])
        XCTAssertTrue(service.queuedSubmissionJobs.isEmpty)
    }

    // MARK: - Retry schedule

    @MainActor
    func testFailureOfOneListenDoesNotDelayNewOnes() async {
        // Given a listen that failed many times for a reason of its own.
        var now = Date()
        let rejects = "Broken"
        let session = makeMockedSession { request in
            let fails = Self.bodyText(of: request).contains(rejects)
            let response = HTTPURLResponse(
                url: request.url!, statusCode: fails ? 413 : 200, httpVersion: nil, headerFields: nil
            )!
            return (response, Data((fails ? #"{"code":413,"error":"Payload too large"}"# : #"{"status":"ok"}"#).utf8))
        }
        let queueStore = InMemoryQueueStore()
        queueStore.saveJobs([
            ScrobbleSubmissionJob(backend: .listenBrainz, track: makeTrack(title: rejects, duration: 180), attempts: 20)
        ])
        let api = MockAPI()
        api.isAuthenticated = false
        let monitor = TestMonitor()
        let service = makeQueueService(
            api: api, listenBrainz: configuredListenBrainzService(urlSession: session), queueStore: queueStore,
            sleepLatch: SleepLatch(), monitor: monitor, retryClock: { now }
        )
        await service.submitQueued()
        XCTAssertEqual(service.nextRetryAt, now.addingTimeInterval(7200))
        XCTAssertEqual(service.retryDelaySeconds, 2)

        // When another track is counted.
        monitor.emit(.trackStarted(makeTrack(title: "New", duration: 180)))
        await settlePlayerEvents()
        service.queueCurrentTrack()

        // Then it goes out within seconds, and the old one keeps its own schedule.
        XCTAssertEqual(service.nextRetryAt, now.addingTimeInterval(2))
        now.addTimeInterval(2)
        await service.submitQueued()
        XCTAssertEqual(service.queuedSubmissionJobs.map(\.track.title), [rejects])
        XCTAssertEqual(service.queuedSubmissionJobs.first?.attempts, 21, "The old listen must not be sent along.")
        XCTAssertEqual(service.nextRetryAt, now.addingTimeInterval(7198))
    }

    @MainActor
    func testListenThatBreaksTheServerDoesNotHoldUpNewOnes() async {
        // Given a listen that makes the server fail every time, as in an outage.
        var now = Date()
        let session = makeMockedSession { request in
            let fails = Self.bodyText(of: request).contains("Broken")
            let response = HTTPURLResponse(
                url: request.url!, statusCode: fails ? 500 : 200, httpVersion: nil, headerFields: nil
            )!
            return (response, Data(#"{"status":"ok"}"#.utf8))
        }
        let queueStore = InMemoryQueueStore()
        queueStore.saveJobs([
            ScrobbleSubmissionJob(backend: .listenBrainz, track: makeTrack(title: "Broken", duration: 180), attempts: 20)
        ])
        let monitor = TestMonitor()
        let service = makeQueueService(
            api: signedOutAPI(),
            listenBrainz: configuredListenBrainzService(sessionProvider: { session }, sleep: { _ in }),
            queueStore: queueStore, sleepLatch: SleepLatch(), monitor: monitor, retryClock: { now }
        )

        for title in ["First", "Second", "Third"] {
            // When it failed just now and another track is counted.
            await service.submitQueued()
            monitor.emit(.trackStarted(makeTrack(title: title, duration: 180)))
            await settlePlayerEvents()
            service.queueCurrentTrack()

            // Then the new one goes first, seconds later.
            XCTAssertLessThanOrEqual(service.nextRetryAt ?? .distantFuture, now.addingTimeInterval(4))
            now.addTimeInterval(4)
            await service.submitQueued()
            XCTAssertEqual(service.queuedSubmissionJobs.map(\.track.title), ["Broken"])
        }
    }

    @MainActor
    func testOutagePausesTheWholeQueueAndRecoversAtOnce() async {
        var now = Date()
        var statusCode = 503
        let session = makeMockedSession { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: statusCode, httpVersion: nil, headerFields: nil)!
            return (response, Data(statusCode == 200 ? #"{"status":"ok"}"#.utf8 : "".utf8))
        }
        let queueStore = InMemoryQueueStore()
        queueStore.saveJobs(["One", "Two", "Three"].map {
            ScrobbleSubmissionJob(backend: .listenBrainz, track: makeTrack(title: $0, duration: 180))
        })
        let api = MockAPI()
        api.isAuthenticated = false
        let service = makeQueueService(
            api: api, listenBrainz: configuredListenBrainzService(urlSession: session), queueStore: queueStore,
            sleepLatch: SleepLatch(), retryClock: { now }
        )

        // When ListenBrainz is down.
        await service.submitQueued()

        // Then one listen is enough to find out.
        XCTAssertEqual(service.queuedSubmissionJobs.map(\.attempts), [1, 0, 0])
        XCTAssertEqual(service.nextRetryAt, now.addingTimeInterval(2))
        await service.submitQueued()
        XCTAssertEqual(service.queuedSubmissionJobs.map(\.attempts), [1, 0, 0], "A pause must be respected.")

        // When it works again.
        statusCode = 200
        now.addTimeInterval(2)
        await service.submitQueued()
        now.addTimeInterval(2)
        await service.submitQueued()
        XCTAssertTrue(service.queuedSubmissionJobs.isEmpty)
        XCTAssertEqual(service.retryDelaySeconds, 2)
    }

    @MainActor
    func testRetryAfterIsHonouredEvenWhenTheConnectionReturns() async {
        var now = Date()
        var limited = true
        let session = makeMockedSession { request in
            let response = HTTPURLResponse(
                url: request.url!, statusCode: limited ? 429 : 200, httpVersion: nil,
                headerFields: limited ? ["Retry-After": "600"] : nil
            )!
            return (response, Data(#"{"status":"ok"}"#.utf8))
        }
        let queueStore = InMemoryQueueStore()
        queueStore.saveJobs([ScrobbleSubmissionJob(backend: .listenBrainz, track: makeTrack(duration: 180))])
        let api = MockAPI()
        api.isAuthenticated = false
        let reachability = TestReachabilityMonitor()
        let service = makeQueueService(
            api: api,
            listenBrainz: configuredListenBrainzService(sessionProvider: { session }, sleep: { _ in }),
            queueStore: queueStore, sleepLatch: SleepLatch(), retryClock: { now }, reachabilityMonitor: reachability
        )
        await service.submitQueued()
        XCTAssertEqual(service.nextRetryAt, now.addingTimeInterval(600))
        let requests = listenBrainzSubmissionCount

        reachability.simulateConnectivityRestored()
        await settlePlayerEvents()
        XCTAssertEqual(listenBrainzSubmissionCount, requests)
        XCTAssertEqual(service.nextRetryAt, now.addingTimeInterval(600))

        limited = false
        now.addTimeInterval(600)
        await service.submitQueued()
        XCTAssertTrue(service.queuedSubmissionJobs.isEmpty)
    }

    @MainActor
    func testRejectedListenStaysVisibleAndIsOnlyRetriedByHand() async throws {
        // Given a listen ListenBrainz refuses for good, ahead of a valid one.
        var refuses = true
        let session = makeMockedSession { request in
            let fails = refuses && Self.bodyText(of: request).contains("Refused")
            let response = HTTPURLResponse(
                url: request.url!, statusCode: fails ? 400 : 200, httpVersion: nil, headerFields: nil
            )!
            return (response, Data((fails ? #"{"code":400,"error":"Bad listen"}"# : #"{"status":"ok"}"#).utf8))
        }
        let queueStore = InMemoryQueueStore()
        queueStore.saveJobs(["Refused", "Valid"].map {
            ScrobbleSubmissionJob(backend: .listenBrainz, track: makeTrack(title: $0, duration: 180))
        })
        let api = MockAPI()
        api.isAuthenticated = false
        let reachability = TestReachabilityMonitor()
        let listenBrainz = configuredListenBrainzService(urlSession: session)
        let service = makeQueueService(
            api: api, listenBrainz: listenBrainz, queueStore: queueStore,
            sleepLatch: SleepLatch(), reachabilityMonitor: reachability
        )

        // When the queue is submitted.
        await service.submitQueued()

        // Then the valid one is sent and the other is kept with the reason.
        let rejected = try XCTUnwrap(service.queuedSubmissionJobs.first)
        XCTAssertEqual(service.queuedSubmissionJobs.map(\.track.title), ["Refused"])
        XCTAssertTrue(rejected.isRejected)
        XCTAssertEqual(rejected.lastError, "Bad listen")
        XCTAssertEqual(queueStore.loadJobs(), [rejected])
        XCTAssertFalse(service.isRetryScheduled)

        // When automatic retries happen, or the app is relaunched.
        reachability.simulateConnectivityRestored()
        await settlePlayerEvents()
        let relaunched = makeQueueService(
            api: api, listenBrainz: listenBrainz, queueStore: queueStore, sleepLatch: SleepLatch()
        )
        await relaunched.submitQueued()
        XCTAssertFalse(relaunched.isRetryScheduled)
        XCTAssertEqual(listenBrainzSubmissionCount, 2)

        // When the user retries it.
        refuses = false
        await service.retryJob(id: rejected.id)
        XCTAssertTrue(service.queuedSubmissionJobs.isEmpty)
        XCTAssertEqual(listenBrainzSubmissionCount, 3)
    }

    @MainActor
    func testRejectedCompatibilityListenIsNotDropped() async {
        let api = MockAPI()
        api.scrobbleError = CompatibilityAPIError.api(code: 6, message: "Invalid parameters")
        let queueStore = InMemoryQueueStore(initialTracks: [makeTrack(duration: 180)])
        let service = makeQueueService(
            api: api, listenBrainz: isolatedListenBrainzService(), queueStore: queueStore, sleepLatch: SleepLatch()
        )

        await service.submitQueued()

        XCTAssertEqual(queueStore.loadJobs().map(\.isRejected), [true])
        XCTAssertFalse(service.isRetryScheduled)
    }

    // MARK: - Compatibility jobs

    @MainActor
    func testPreviewClientNeitherCreatesNorSwallowsCompatibilityJobs() async {
        // Given an app without compatibility credentials, where any sign-in
        // "succeeds", and an old listen waiting.
        let queueStore = InMemoryQueueStore(initialTracks: [makeTrack(title: "Old", duration: 180)])
        let sessionStore = InMemorySessionStore()
        sessionStore.save(CompatibilitySession(name: "tester", key: "stub-session"))
        let monitor = TestMonitor()
        let sleepLatch = SleepLatch()
        let service = ScrobbleService(
            api: CompatibilityAPIStub(),
            listenBrainz: configuredListenBrainzService(urlSession: makeListenBrainzSession(statusCode: 200)),
            musicBrainz: MusicBrainzService(urlSession: makeListenBrainzSession(statusCode: 500), anonymousArtworkEnabled: false),
            monitor: monitor,
            sessionStore: sessionStore,
            queueStore: queueStore,
            defaults: InMemoryUserDefaults.make(),
            sleepFunction: { _ in await sleepLatch.wait() },
            reachabilityMonitor: TestReachabilityMonitor()
        )
        XCTAssertTrue(service.isAuthenticated)

        await service.submitQueued()
        monitor.emit(.trackStarted(makeTrack(title: "New", duration: 180)))
        await settlePlayerEvents()
        service.queueCurrentTrack()

        XCTAssertEqual(service.queuedSubmissionJobs.map(\.track.title), ["Old", "New"])
        XCTAssertEqual(service.queuedSubmissionJobs.map(\.backend), [.compatibility, .listenBrainz])
        XCTAssertNil(service.lastSubmittedAt)
    }

    @MainActor
    func testWaitingCompatibilityListenCanBeSentToListenBrainzOnRequest() async throws {
        let api = MockAPI()
        api.isAuthenticated = false
        let queueStore = InMemoryQueueStore(initialTracks: [makeTrack(title: "Old", duration: 180)])
        let service = makeQueueService(
            api: api,
            listenBrainz: configuredListenBrainzService(urlSession: makeListenBrainzSession(statusCode: 200)),
            queueStore: queueStore,
            sleepLatch: SleepLatch()
        )
        let job = try XCTUnwrap(service.queuedSubmissionJobs.first)
        XCTAssertTrue(service.isWaitingForCompatibilityService(job))

        service.sendJobToListenBrainz(id: job.id)
        XCTAssertEqual(queueStore.loadJobs().map(\.backend), [.listenBrainz])
        XCTAssertEqual(queueStore.loadJobs().map(\.track), [job.track])
        XCTAssertTrue(service.isRetryScheduled)
        await service.submitQueued()

        XCTAssertEqual(listenBrainzSubmissionCount, 1)
        XCTAssertTrue(service.queuedSubmissionJobs.isEmpty)
    }

    // MARK: - Duplicates

    @MainActor
    func testRestartingTheAppDuringATrackDoesNotCountItAgain() async throws {
        // Given a track counted by one launch and a restart while it plays. The
        // player reports whole seconds, so the detected start is a bit off.
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ListenScrobblerRestart-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func launchAndDetect(playedFor seconds: TimeInterval) async -> [ScrobbleSubmissionJob] {
            let monitor = TestMonitor()
            let api = MockAPI()
            api.isAuthenticated = false
            let service = makeQueueService(
                api: api,
                listenBrainz: configuredListenBrainzService(urlSession: makeListenBrainzSession(statusCode: 200)),
                queueStore: ScrobbleQueueStore(appSupportRoot: root),
                sleepLatch: SleepLatch(),
                monitor: monitor
            )
            // The start is estimated from the position in the track.
            monitor.emit(.trackStarted(makePlayback(duration: 300, playedFor: seconds)))
            await settlePlayerEvents()
            let jobs = service.queuedSubmissionJobs
            await service.submitQueued()
            return jobs
        }
        let first = await launchAndDetect(playedFor: 440)
        XCTAssertEqual(first.count, 1)

        for position in [441.0, 280, 200] {
            let again = await launchAndDetect(playedFor: position)
            XCTAssertTrue(again.isEmpty, "The same playback, also after a pause, must not be counted twice.")
        }

        // Then a second round of the same track is a listen of its own.
        let replay = await launchAndDetect(playedFor: 151)
        XCTAssertEqual(replay.count, 1)
    }

    @MainActor
    func testNotificationsOneSecondApartCountOnce() async throws {
        let monitor = TestMonitor()
        let service = makePlaybackService(monitor: monitor)
        monitor.emit(try playingNotification(sourceApp: "Apple Music"))
        await settlePlayerEvents()
        let original = service.currentTrack
        try await Task.sleep(nanoseconds: 1_100_000_000)

        monitor.emit(try playingNotification(sourceApp: "iTunes"))
        await settlePlayerEvents()
        service.queueCurrentTrack()

        XCTAssertEqual(service.currentTrack, original)
        XCTAssertEqual(service.queuedScrobbles.count, 1)
    }

    // MARK: - Play time

    @MainActor
    func testTimeAsleepDoesNotCountAsListening() async {
        // Given a track 0.3 seconds away from being counted when the Mac goes
        // to sleep: time passes, but the playback clock stands still.
        var uptime: TimeInterval = 1_000
        let monitor = TestMonitor()
        let service = makeQueueService(
            api: MockAPI(), listenBrainz: isolatedListenBrainzService(), queueStore: InMemoryQueueStore(),
            sleepLatch: SleepLatch(), monitor: monitor, playbackClock: { uptime }
        )
        monitor.emit(.trackStarted(makePlayback(duration: 180, playedFor: 89.7)))
        try? await Task.sleep(nanoseconds: 700_000_000)
        XCTAssertTrue(service.queuedSubmissionJobs.isEmpty)

        // When it plays on after waking up.
        uptime += 1
        await waitUntil { !service.queuedSubmissionJobs.isEmpty }

        XCTAssertEqual(service.elapsedForCurrentTrack, 90.7, accuracy: 0.2)
    }

    @MainActor
    func testNowPlayingIsSentForTheNextTrackWhileThePreviousRequestIsRunning() async {
        let session = makeMockedSession { request in
            Thread.sleep(forTimeInterval: 0.3)
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"status":"ok"}"#.utf8))
        }
        let monitor = TestMonitor()
        let sleepLatch = SleepLatch()
        let service = makeQueueService(
            api: signedOutAPI(), listenBrainz: configuredListenBrainzService(urlSession: session),
            queueStore: InMemoryQueueStore(), sleepLatch: sleepLatch, monitor: monitor
        )
        monitor.emit(.trackStarted(makeTrack(title: "One", duration: 180)))
        await settlePlayerEvents()
        await sleepLatch.release(1)
        await waitUntil { self.listenBrainzSubmissionCount == 1 }

        monitor.emit(.trackStarted(makeTrack(title: "Two", duration: 180)))
        try? await Task.sleep(nanoseconds: 500_000_000)
        await sleepLatch.release(1)

        await waitUntil { self.listenBrainzSubmissionCount == 2 }
        withExtendedLifetime(service) {}
    }

    @MainActor
    func testPauseOrStopOfAnotherPlayerDoesNotAffectTheCurrentTrack() async {
        let monitor = TestMonitor()
        let service = makePlaybackService(monitor: monitor)
        monitor.emit(.trackStarted(makePlayback(playedFor: 5)))
        await settlePlayerEvents()

        monitor.emit(.paused(sourceApp: "Spotify"))
        monitor.emit(.stopped(sourceApp: "Spotify"))
        await settlePlayerEvents()
        XCTAssertEqual(service.playbackState, "Playing")
        XCTAssertNotNil(service.currentTrack)

        // Music.app may also report under its former name.
        monitor.emit(.paused(sourceApp: "iTunes"))
        await settlePlayerEvents()
        XCTAssertEqual(service.playbackState, "Paused")
        monitor.emit(.stopped(sourceApp: "Apple Music"))
        await settlePlayerEvents()
        XCTAssertNil(service.currentTrack)
    }

    @MainActor
    func testMonitorStatusFollowsTheMonitor() async {
        let monitor = TestMonitor()
        let service = makePlaybackService(monitor: monitor)

        monitor.statusDescription = "Automation denied"
        monitor.emit(.stopped(sourceApp: "Spotify"))
        await settlePlayerEvents()

        XCTAssertEqual(service.monitorStatus, "Automation denied")
    }

    // MARK: - Details of the current track and the inspector

    @MainActor
    func testLoveRightAfterATrackChangeIsNotSentForThePreviousSong() async {
        // Given song One with its details loaded, and a slow lookup for Two.
        let session = makeMetadataSession(slow: ["Two": 1])
        let monitor = TestMonitor()
        let service = makeQueueService(
            api: signedOutAPI(), listenBrainz: configuredListenBrainzService(urlSession: session),
            queueStore: InMemoryQueueStore(), sleepLatch: SleepLatch(), monitor: monitor, musicBrainzSession: session
        )
        monitor.emit(.trackStarted(makeTrack(title: "One", duration: 200)))
        await waitUntil(timeoutNanoseconds: 9_000_000_000) { service.currentArtistDetails != nil }
        XCTAssertEqual(service.currentOpenEntityDetails?.recordingMBID, "rec-One")

        // When the same playback resumes, the details stay.
        monitor.emit(.paused())
        monitor.emit(.trackStarted(makeTrack(title: "One", duration: 200)))
        await settlePlayerEvents()
        XCTAssertEqual(service.currentOpenEntityDetails?.recordingMBID, "rec-One")

        // When the next song starts and is loved at once.
        monitor.emit(.trackStarted(makeTrack(title: "Two", duration: 200)))
        await settlePlayerEvents()
        XCTAssertNil(service.currentOpenEntityDetails)
        XCTAssertNil(service.currentArtistDetails)
        await service.toggleCurrentTrackLove()

        let feedback = MockURLProtocol.requests.filter { $0.url?.path == "/1/feedback/recording-feedback" }.map(Self.bodyText)
        XCTAssertFalse(feedback.contains { $0.contains("rec-One") }, "Feedback sent: \(feedback)")
        XCTAssertEqual(feedback.count, 1)
        XCTAssertTrue(service.listenBrainzCurrentTrackLoved)
    }

    @MainActor
    func testLoveThatEndsAfterATrackChangeDoesNotMarkTheNewSong() async {
        let session = makeMetadataSession(slow: ["/1/feedback/recording-feedback": 0.5])
        let monitor = TestMonitor()
        let service = makeQueueService(
            api: signedOutAPI(), listenBrainz: configuredListenBrainzService(urlSession: session),
            queueStore: InMemoryQueueStore(), sleepLatch: SleepLatch(), monitor: monitor, musicBrainzSession: session
        )
        monitor.emit(.trackStarted(makeTrack(title: "One", duration: 200)))
        await waitUntil(timeoutNanoseconds: 9_000_000_000) { service.currentOpenEntityDetails != nil }
        let love = Task { await service.toggleCurrentTrackLove() }
        try? await Task.sleep(nanoseconds: 150_000_000)

        monitor.emit(.trackStarted(makeTrack(title: "Two", duration: 200)))
        await love.value

        XCTAssertEqual(service.currentTrack?.title, "Two")
        XCTAssertFalse(service.listenBrainzCurrentTrackLoved)
        XCTAssertFalse(service.isUpdatingListenBrainzFeedback)
        XCTAssertFalse(service.listenBrainzFeedbackStatus.contains("One"))
    }

    @MainActor
    func testSlowInspectionDoesNotReplaceTheNextOne() async {
        let session = makeMetadataSession(slow: ["One": 0.6])
        let service = makeQueueService(
            api: signedOutAPI(), listenBrainz: configuredListenBrainzService(urlSession: session),
            queueStore: InMemoryQueueStore(), sleepLatch: SleepLatch(), musicBrainzSession: session
        )
        let first = Task { await service.inspect(track: "One", artist: "Artist") }
        try? await Task.sleep(nanoseconds: 100_000_000)
        service.clearInspection()
        await service.inspect(track: "Two", artist: "Artist")
        await first.value

        XCTAssertEqual(service.inspectedOpenEntityDetails?.recordingMBID, "rec-Two")
        XCTAssertEqual(service.inspectStatus, AppLocalization.string("Loaded open metadata"))
        XCTAssertNotNil(service.inspectedOpenEnrichment)

        service.clearInspection()
        XCTAssertNil(service.inspectedOpenEnrichment)
        XCTAssertNil(service.inspectedOpenEntityDetails)
    }

    // MARK: - Accounts

    @MainActor
    func testListensAreOnlySentToTheAccountThatHeardThem() async {
        // Given a listen of "tester", queued before owners were recorded.
        let session = makeAccountSession(users: ["test-token": "tester", "other-token": "other"])
        let queueStore = InMemoryQueueStore()
        queueStore.saveJobs([ScrobbleSubmissionJob(backend: .listenBrainz, track: makeTrack(title: "Tester's", duration: 180))])
        let monitor = TestMonitor()
        let service = makeQueueService(
            api: signedOutAPI(), listenBrainz: configuredListenBrainzService(urlSession: session),
            queueStore: queueStore, sleepLatch: SleepLatch(), monitor: monitor
        )
        XCTAssertEqual(queueStore.loadJobs().map(\.owner), ["tester"])
        service.disconnectListenBrainz()

        // When someone else connects, without validating the token, and listens.
        await configureListenBrainz(service, token: "other-token")
        XCTAssertNil(service.listenBrainzUsername)
        monitor.emit(.trackStarted(makeTrack(title: "Other's", duration: 180)))
        await settlePlayerEvents()
        service.queueCurrentTrack()
        await service.submitQueued()

        // Then only their listen is sent, and the other one waits, visibly.
        XCTAssertEqual(submittedListens(), ["Token other-token Other's"])
        XCTAssertEqual(service.listenBrainzUsername, "other")
        XCTAssertEqual(service.queuedSubmissionJobs.map(\.track.title), ["Tester's"])
        XCTAssertTrue(service.queuedSubmissionJobs.allSatisfy(service.belongsToAnotherUser))
        XCTAssertFalse(service.isRetryScheduled)

        // When the first account returns.
        await configureListenBrainz(service, token: "test-token")
        await service.submitQueued()
        XCTAssertEqual(submittedListens(), ["Token other-token Other's", "Token test-token Tester's"])
        XCTAssertTrue(service.queuedSubmissionJobs.isEmpty)
    }

    @MainActor
    func testServersThatCannotCheckTokensStillGetTheListens() async {
        for (status, body, isSent) in [
            (404, #"{"error":"Not Found"}"#, true), (405, "", true), (501, #"{"message":"No"}"#, true),
            (200, "OK", true), (500, "", false)
        ] {
            let session = makeMockedSession { request in
                let isCheck = request.url?.path == "/1/validate-token"
                let response = HTTPURLResponse(url: request.url!, statusCode: isCheck ? status : 200, httpVersion: nil, headerFields: nil)!
                return (response, Data((isCheck ? body : #"{"status":"ok"}"#).utf8))
            }
            let listenBrainz = configuredListenBrainzService(urlSession: session)
            var settings = listenBrainz.settings
            settings.baseURL = URL(string: "https://listens.example.test")!
            settings.username = nil
            try? listenBrainz.update(settings: settings, token: nil)
            let queueStore = InMemoryQueueStore()
            queueStore.saveJobs([ScrobbleSubmissionJob(backend: .listenBrainz, track: makeTrack(duration: 180))])
            let service = makeQueueService(
                api: signedOutAPI(), listenBrainz: listenBrainz, queueStore: queueStore, sleepLatch: SleepLatch()
            )
            await service.submitQueued()
            XCTAssertEqual(queueStore.loadJobs().isEmpty, isSent, "\(status) \(body)")
        }
    }

    @MainActor
    func testNothingIsSentWhileTheOwnerOfANewTokenIsUnknown() async {
        // Given a server that cannot be asked whose the token is.
        let session = makeMockedSession { request in
            if request.url?.path == "/1/validate-token" { throw URLError(.timedOut) }
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"status":"ok"}"#.utf8))
        }
        let queueStore = InMemoryQueueStore()
        queueStore.saveJobs([ScrobbleSubmissionJob(backend: .listenBrainz, track: makeTrack(duration: 180))])
        let service = makeQueueService(
            api: signedOutAPI(), listenBrainz: configuredListenBrainzService(urlSession: session),
            queueStore: queueStore, sleepLatch: SleepLatch()
        )

        await configureListenBrainz(service, token: "other-token")
        await service.submitQueued()

        XCTAssertEqual(listenBrainzSubmissionCount, 0)
        XCTAssertEqual(queueStore.loadJobs().map(\.attempts), [0])
        XCTAssertTrue(service.isRetryScheduled)
    }

    @MainActor
    func testListensStillReachACompatibleServerWithoutTokenValidation() async {
        let session = makeMockedSession { request in
            let isKnown = request.url?.path == "/1/submit-listens"
            let response = HTTPURLResponse(url: request.url!, statusCode: isKnown ? 200 : 404, httpVersion: nil, headerFields: nil)!
            return (response, Data((isKnown ? #"{"status":"ok"}"# : "").utf8))
        }
        let monitor = TestMonitor()
        let service = makeQueueService(
            api: signedOutAPI(), listenBrainz: configuredListenBrainzService(urlSession: session),
            queueStore: InMemoryQueueStore(), sleepLatch: SleepLatch(), monitor: monitor
        )
        await configureListenBrainz(service, token: "local-token")
        monitor.emit(.trackStarted(makeTrack(duration: 180)))
        await settlePlayerEvents()
        service.queueCurrentTrack()
        await service.submitQueued()

        XCTAssertEqual(listenBrainzSubmissionCount, 1)
        XCTAssertTrue(service.queuedSubmissionJobs.isEmpty)
    }

    @MainActor
    func testANewTokenOrADisconnectRemovesTheDataOfTheOldAccount() async {
        let service = makeQueueService(
            api: signedOutAPI(), listenBrainz: configuredListenBrainzService(urlSession: makeMetadataSession()),
            queueStore: InMemoryQueueStore(), sleepLatch: SleepLatch()
        )
        func assertLoaded(_ isLoaded: Bool, line: UInt = #line) {
            XCTAssertEqual(service.listenBrainzUsername != nil, isLoaded, line: line)
            XCTAssertEqual(service.listenBrainzStats != nil, isLoaded, line: line)
            XCTAssertEqual(!service.latestScrobbles.isEmpty, isLoaded, line: line)
            XCTAssertEqual(service.listenBrainzAuthenticated, isLoaded, line: line)
        }
        await service.refreshScrobbles()
        await service.refreshListenBrainzStats()
        assertLoaded(true)

        await configureListenBrainz(service, token: "test-token")
        assertLoaded(true)
        await configureListenBrainz(service, token: "other-token")
        assertLoaded(false)

        await service.validateListenBrainz()
        await service.refreshScrobbles()
        assertLoaded(true)
        service.disconnectListenBrainz()
        assertLoaded(false)
    }

    // MARK: - Charts

    @MainActor
    func testLastChosenRangeWinsAndSurvivesValidation() async {
        // Given the charts page loading a slow week.
        let service = makeQueueService(
            api: signedOutAPI(),
            listenBrainz: configuredListenBrainzService(urlSession: makeMetadataSession(slow: ["range=week": 0.5])),
            queueStore: InMemoryQueueStore(), sleepLatch: SleepLatch()
        )
        let week = Task {
            await service.refreshListenBrainzStats(range: .week)
            await service.refreshListenBrainzArtistMap(range: .week)
            await service.refreshListenBrainzArtistAffinity(range: .week)
        }
        try? await Task.sleep(nanoseconds: 100_000_000)

        // When the user picks the month.
        await service.refreshListenBrainzStats(range: .month)
        await service.refreshListenBrainzArtistMap(range: .month)
        await week.value

        XCTAssertEqual(service.listenBrainzStats?.range, .month)
        XCTAssertFalse(artistMapRanges().contains("week"))

        // When the token is validated, which reloads the charts.
        await service.validateListenBrainz()
        XCTAssertEqual(service.listenBrainzStats?.range, .month)
        XCTAssertEqual(Set(artistMapRanges()), ["month"])
    }

    @MainActor
    func testRepliesForThePreviousAccountAreIgnoredAfterDisconnecting() async {
        let service = makeQueueService(
            api: signedOutAPI(),
            listenBrainz: configuredListenBrainzService(
                urlSession: makeMetadataSession(slow: ["/followers": 0.3, "/pins": 0.3, "/playlists": 0.3, "/recommendation": 0.3])
            ),
            queueStore: InMemoryQueueStore(), sleepLatch: SleepLatch()
        )
        let pages = [
            Task { await service.refreshListenBrainzSocial() },
            Task { await service.refreshListenBrainzPins() },
            Task { await service.refreshListenBrainzPlaylists() },
            Task { await service.refreshListenBrainzRecommendations() }
        ]
        try? await Task.sleep(nanoseconds: 100_000_000)

        service.disconnectListenBrainz()
        func statuses() -> [String] {
            [service.listenBrainzSocialStatus, service.listenBrainzPinsStatus,
             service.listenBrainzPlaylistsStatus, service.listenBrainzRecommendationsStatus]
        }
        let afterDisconnecting = statuses()
        for page in pages { await page.value }

        XCTAssertEqual(statuses(), afterDisconnecting)
        XCTAssertTrue(service.listenBrainzFollowers.isEmpty)
        XCTAssertTrue(service.listenBrainzPinnedHistory.isEmpty)
    }

    @MainActor
    func testLeavingAPageIsNotReportedAsAFailure() async {
        let service = makeQueueService(
            api: signedOutAPI(),
            listenBrainz: configuredListenBrainzService(urlSession: makeMetadataSession(slow: ["/1/stats": 0.3, "/listens": 0.3])),
            queueStore: InMemoryQueueStore(), sleepLatch: SleepLatch()
        )
        let status = service.listenBrainzStatsStatus
        let page = Task { await service.refreshListenBrainzStats() }
        try? await Task.sleep(nanoseconds: 100_000_000)
        page.cancel()
        await page.value
        let listensStatus = service.scrobblesStatus
        let listens = Task { await service.refreshScrobbles() }
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertNotEqual(service.scrobblesStatus, listensStatus)
        listens.cancel()
        await listens.value

        XCTAssertNil(service.listenBrainzLastError)
        XCTAssertEqual(service.listenBrainzStatsStatus, status)
        XCTAssertEqual(service.scrobblesStatus, listensStatus)
    }

    @MainActor
    func testCancelledSubmissionStaysQueuedWithoutCountingAsAnAttempt() async {
        let api = MockAPI()
        api.scrobbleError = CancellationError()
        let queueStore = InMemoryQueueStore(initialTracks: [makeTrack(duration: 180)])
        let service = makeQueueService(
            api: api, listenBrainz: isolatedListenBrainzService(), queueStore: queueStore, sleepLatch: SleepLatch()
        )

        await service.submitQueued()

        XCTAssertEqual(service.queuedSubmissionJobs.map(\.attempts), [0])
        XCTAssertNil(service.queuedSubmissionJobs.first?.lastError)
        XCTAssertNil(service.lastAPIError)
        XCTAssertEqual(service.queueSubmitFailures, 0)
        XCTAssertTrue(service.isRetryScheduled)
    }

    @MainActor
    func testDeletedListenAlsoLeavesTheCharts() async throws {
        let service = makeQueueService(
            api: signedOutAPI(), listenBrainz: configuredListenBrainzService(urlSession: makeMetadataSession()),
            queueStore: InMemoryQueueStore(), sleepLatch: SleepLatch()
        )
        await service.refreshScrobbles()
        await service.refreshListenBrainzStats()
        XCTAssertEqual(service.listenBrainzStats?.recentListens.count, 1)

        let deleted = await service.deleteListenBrainzListen(try XCTUnwrap(service.latestScrobbles.first))

        XCTAssertTrue(deleted)
        XCTAssertTrue(service.latestScrobbles.isEmpty)
        XCTAssertEqual(service.listenBrainzStats?.recentListens.count, 0)
        XCTAssertEqual(service.listenBrainzStats?.totalListenCount, 45_000)
    }

    @MainActor
    func testLoveSurvivesARefreshAndIsKnownWhenTheSongPlays() async throws {
        let monitor = TestMonitor()
        let service = makeQueueService(
            api: signedOutAPI(), listenBrainz: configuredListenBrainzService(urlSession: makeMetadataSession()),
            queueStore: InMemoryQueueStore(), sleepLatch: SleepLatch(), monitor: monitor
        )
        await service.refreshScrobbles()
        await service.toggleLove(scrobble: try XCTUnwrap(service.latestScrobbles.first))
        await service.refreshScrobbles()
        XCTAssertEqual(service.latestScrobbles.map(\.loved), [true])

        monitor.emit(.trackStarted(makeTrack(title: "Three", duration: 200)))
        await settlePlayerEvents()
        XCTAssertTrue(service.listenBrainzCurrentTrackLoved)

        // When it is removed from the player, and the list is loaded again.
        await service.toggleCurrentTrackLove()
        await service.refreshScrobbles()
        XCTAssertFalse(service.listenBrainzCurrentTrackLoved)
        XCTAssertEqual(service.latestScrobbles.map(\.loved), [false])
    }

    private func signedOutAPI() -> MockAPI {
        let api = MockAPI()
        api.isAuthenticated = false
        api.isConfigured = false
        return api
    }

    /// Titles of the submitted listens with the token they were sent with.
    private func submittedListens() -> [String] {
        MockURLProtocol.requests.filter { $0.url?.path == "/1/submit-listens" }.compactMap { request in
            let body = Self.bodyText(of: request)
            guard body.contains(#""listen_type":"single""#) else { return nil }
            let title = ["Tester's", "Other's"].first(where: body.contains) ?? "?"
            return "\(request.value(forHTTPHeaderField: "Authorization") ?? "") \(title)"
        }
    }

    private func artistMapRanges() -> [String] {
        MockURLProtocol.requests.compactMap { request in
            guard let url = request.url, url.path.hasSuffix("/artist-map") else { return nil }
            return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "range" }?.value
        }
    }

    private func makeAccountSession(users: [String: String]) -> URLSession {
        makeMockedSession { request in
            let token = request.value(forHTTPHeaderField: "Authorization")?.replacingOccurrences(of: "Token ", with: "")
            let user = users[token ?? ""] ?? ""
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"status":"ok","code":200,"valid":true,"user_name":"\#(user)"}"#.utf8))
        }
    }

    /// Answers MusicBrainz and ListenBrainz with one artist and the songs One
    /// and Two, taking longer for URLs that contain a key of `slow`.
    private func makeMetadataSession(slow: [String: TimeInterval] = [:]) -> URLSession {
        makeMockedSession { request in
            let url = request.url!.absoluteString.removingPercentEncoding ?? ""
            for (part, delay) in slow where url.contains(part) {
                Thread.sleep(forTimeInterval: delay)
            }
            let title = url.contains("Two") ? "Two" : "One"
            let path = request.url!.path
            let body: String
            if path == "/ws/2/recording" {
                body = #"{"recordings":[{"id":"rec-\#(title)","title":"\#(title)","artist-credit":[{"artist":{"id":"art","name":"Artist"}}],"releases":[]}]}"#
            } else if path == "/ws/2/artist" {
                body = #"{"artists":[{"id":"art","name":"Artist"}]}"#
            } else if path == "/ws/2/artist/art" {
                body = #"{"id":"art","name":"Artist","relations":[]}"#
            } else if path == "/ws/2/release" {
                body = #"{"releases":[]}"#
            } else if path == "/1/popularity/artist" {
                body = #"[{"artist_mbid":"art","total_listen_count":5,"total_user_count":2}]"#
            } else if path.hasSuffix("/listens") {
                body = #"{"payload":{"listens":[{"listened_at":1700000000,"track_metadata":{"artist_name":"Artist","track_name":"Three","additional_info":{"recording_msid":"msid-3"}}}]}}"#
            } else if path.hasSuffix("/listen-count") {
                body = #"{"payload":{"count":45000}}"#
            } else if path.hasSuffix("/listening-activity") {
                body = #"{"payload":{"listening_activity":[{"from_ts":1587945600,"to_ts":1588031999,"time_range":"Monday 27 April 2020","listen_count":26}]}}"#
            } else if path.contains("/stats/user/") {
                body = #"{"payload":{"artists":[],"releases":[],"recordings":[],"artist_map":[]}}"#
            } else if path.hasSuffix("/validate-token") {
                body = #"{"code":200,"valid":true,"user_name":"tester"}"#
            } else {
                body = "{}"
            }
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(body.utf8))
        }
    }

    /// URLSession hands the body to a URLProtocol as a stream.
    private static func bodyText(of request: URLRequest) -> String {
        guard let stream = request.httpBodyStream else {
            return String(decoding: request.httpBody ?? Data(), as: UTF8.self)
        }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 {
            data.append(buffer, count: count)
        }
        return String(decoding: data, as: UTF8.self)
    }

    @MainActor
    private func makeQueueService(
        api: MockAPI,
        listenBrainz: ListenBrainzService,
        queueStore: ScrobbleQueueStoring,
        sleepLatch: SleepLatch,
        monitor: PlayerMonitor = TestMonitor(),
        defaults: UserDefaults = InMemoryUserDefaults.make(),
        retryClock: @escaping () -> Date = { Date() },
        playbackClock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        musicBrainzSession: URLSession? = nil,
        reachabilityMonitor: NetworkReachabilityMonitoring = TestReachabilityMonitor()
    ) -> ScrobbleService {
        // Signing in loads artwork. Without a registered handler every such
        // request fails locally instead of reaching the real service.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        let musicBrainzSession = musicBrainzSession ?? URLSession(configuration: configuration)
        return ScrobbleService(
            api: api,
            listenBrainz: listenBrainz,
            musicBrainz: MusicBrainzService(urlSession: musicBrainzSession, anonymousArtworkEnabled: false),
            monitor: monitor,
            sessionStore: InMemorySessionStore(),
            queueStore: queueStore,
            defaults: defaults,
            retryJitter: { 1.0 },
            retryClock: retryClock,
            playbackClock: playbackClock,
            sleepFunction: { _ in await sleepLatch.wait() },
            reachabilityMonitor: reachabilityMonitor
        )
    }

    private func setListenBrainzEnabled(_ isEnabled: Bool, on listenBrainz: ListenBrainzService) {
        var settings = listenBrainz.settings
        settings.isEnabled = isEnabled
        try? listenBrainz.update(settings: settings, token: nil)
    }

    @MainActor
    private func configureListenBrainz(_ service: ScrobbleService, token: String?) async {
        await service.configureListenBrainz(
            token: token,
            baseURL: URL(string: "https://api.listenbrainz.org")!,
            isEnabled: true,
            submitNowPlaying: true,
            submitListens: true
        )
    }

    private var listenBrainzSubmissionCount: Int {
        MockURLProtocol.requests.filter { $0.url?.path == "/1/submit-listens" }.count
    }

    private func makeListenBrainzSession(statusCode: Int, body: String = #"{"status":"ok"}"#) -> URLSession {
        makeMockedSession { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: statusCode, httpVersion: nil, headerFields: nil)!
            return (response, Data(body.utf8))
        }
    }

    /// Answers any other token the way ListenBrainz really does: 401 with a JSON body.
    private func makeListenBrainzSession(acceptedToken: String) -> URLSession {
        makeMockedSession { request in
            let isAccepted = request.value(forHTTPHeaderField: "Authorization") == "Token \(acceptedToken)"
            let response = HTTPURLResponse(
                url: request.url!, statusCode: isAccepted ? 200 : 401, httpVersion: nil, headerFields: nil
            )!
            let body = isAccepted
                ? #"{"status":"ok","code":200,"valid":true,"user_name":"tester"}"#
                : #"{"code":401,"error":"Invalid authorization token."}"#
            return (response, Data(body.utf8))
        }
    }

    func testListenBrainzServiceResolvesSessionPerRequest() async throws {
        let session = makeMockedSession { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            return (response, Data(#"{"status":"ok"}"#.utf8))
        }
        let counter = ProviderCallCounter()
        let listenBrainz = configuredListenBrainzService(sessionProvider: {
            counter.increment()
            return session
        })

        XCTAssertEqual(counter.value, 0)
        try await listenBrainz.submitListen(makeTrack(duration: 180))
        let afterFirst = counter.value
        XCTAssertGreaterThan(afterFirst, 0)
        try await listenBrainz.submitListen(makeTrack(title: "Other", duration: 180))
        XCTAssertGreaterThan(counter.value, afterFirst)
    }

    func testProxyAwareSessionCacheReusesSessionUntilSettingsChange() {
        var settings = ProxySettings(mode: .http, host: "proxy.test", port: 8080)
        let cache = ProxyAwareURLSessionCache(loadSettings: { settings })

        let first = cache.currentSession()
        XCTAssertTrue(first === cache.currentSession())
        XCTAssertFalse(first === URLSession.shared)

        settings.port = 3128
        let second = cache.currentSession()
        XCTAssertFalse(first === second)
        XCTAssertTrue(second === cache.currentSession())

        settings = ProxySettings(mode: .system)
        XCTAssertTrue(cache.currentSession() === URLSession.shared)
        // Switching away from `.shared` must not invalidate it.
        settings = ProxySettings(mode: .socks5, host: "proxy.test", port: 1080)
        XCTAssertFalse(cache.currentSession() === URLSession.shared)
        XCTAssertNotNil(URLSession.shared.dataTask(with: URL(string: "https://example.test")!))
    }

    @MainActor
    func testCurrentTrackDetailsExcludeCredentialedCompatibilityArtworkWhenSignedOut() async {
        let api = MockAPI()
        api.isAuthenticated = false
        api.trackImageURL = "https://example.test/track-artwork.jpg"
        let monitor = TestMonitor()
        let musicBrainz = MusicBrainzService(urlSession: makeMockedSession { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!

            switch request.url!.path {
            case "/ws/2/recording":
                return (response, Data(#"{"recordings":[]}"#.utf8))
            case "/ws/2/artist":
                return (response, Data(#"{"artists":[]}"#.utf8))
            case "/ws/2/release":
                return (response, Data(#"{"releases":[]}"#.utf8))
            default:
                return (response, Data(#"{"images":[]}"#.utf8))
            }
        })
        let service = ScrobbleService(
            api: api,
            listenBrainz: isolatedListenBrainzService(),
            musicBrainz: musicBrainz,
            monitor: monitor,
            sessionStore: InMemorySessionStore(),
            queueStore: InMemoryQueueStore(),
            defaults: InMemoryUserDefaults.make()
        )

        monitor.emit(.trackStarted(makeTrack(duration: 180)))
        for _ in 0..<100 {
            if service.currentTrackDetails != nil,
               service.currentArtistDetails != nil,
               service.currentOpenEntityDetails != nil {
                break
            }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }

        XCTAssertFalse(service.isAuthenticated)
        XCTAssertEqual(service.currentTrackDetails?.name, "Track")
        XCTAssertEqual(service.currentArtistDetails?.name, "Artist")
        XCTAssertEqual(service.currentOpenEntityDetails?.artistName, "Artist")
        XCTAssertNil(service.currentTrackArtworkURL)
        XCTAssertNil(service.currentTrackArtworkResolution)
        XCTAssertEqual(api.trackDetailRequests.count, 1)
        XCTAssertEqual(api.artistDetailRequests.count, 1)
        withExtendedLifetime(service) {}
    }

    @MainActor
    func testConcurrentArtworkRequestsShareOneCredentialFreeProviderLookup() async {
        let api = MockAPI()
        api.trackImageURL = "https://example.test/shared-track-artwork.jpg"
        api.trackDetailDelayNanoseconds = 50_000_000
        let coverURL = "https://cover.example/shared-album.jpg"
        let musicBrainz = MusicBrainzService(
            urlSession: makeMockedSession { request in
                let response = HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )!
                switch request.url?.path {
                case "/ws/2/recording":
                    return (response, Data(#"{"recordings":[{"id":"recording-id","title":"Track","artist-credit":[{"artist":{"id":"artist-id","name":"Artist"}}],"releases":[{"id":"release-id","title":"Album","status":"Official"}]}]}"#.utf8))
                case "/ws/2/artist":
                    return (response, Data(#"{"artists":[{"id":"artist-id","name":"Artist"}]}"#.utf8))
                case "/ws/2/artist/artist-id":
                    return (response, Data(#"{"id":"artist-id","name":"Artist","relations":[]}"#.utf8))
                case "/ws/2/release":
                    return (response, Data(#"{"releases":[]}"#.utf8))
                case "/release/release-id":
                    return (response, Data(#"{"images":[{"front":true,"thumbnails":{"500":"https://cover.example/shared-album.jpg"}}]}"#.utf8))
                default:
                    return (response, Data(#"{}"#.utf8))
                }
            },
            anonymousArtworkEnabled: false
        )
        let service = ScrobbleService(
            api: api,
            listenBrainz: isolatedListenBrainzService(),
            musicBrainz: musicBrainz,
            monitor: TestMonitor(),
            sessionStore: InMemorySessionStore(),
            queueStore: InMemoryQueueStore(),
            defaults: InMemoryUserDefaults.make()
        )
        let scrobble = CompatibilityRecentScrobble(
            id: "shared-artwork",
            track: "Track",
            artist: "Artist",
            album: "Album",
            imageURL: nil,
            url: nil,
            loved: false,
            playedAt: .now,
            nowPlaying: false,
            recordingMbid: nil,
            recordingMsid: nil
        )

        async let first = service.artworkURL(for: scrobble)
        async let second = service.artworkURL(for: scrobble)
        let results = await [first, second]

        XCTAssertEqual(results, [coverURL, coverURL])
        XCTAssertEqual(MockURLProtocol.requests.filter { $0.url?.path == "/ws/2/recording" }.count, 1)
        XCTAssertEqual(api.trackDetailRequests.count, 0)
        withExtendedLifetime(service) {}
    }

    @MainActor
    func testResolvedListenArtworkPropagatesToMatchingCurrentTrack() async {
        let api = MockAPI()
        api.isConfigured = false
        let monitor = TestMonitor()
        let service = ScrobbleService(
            api: api,
            listenBrainz: isolatedListenBrainzService(),
            monitor: monitor,
            sessionStore: InMemorySessionStore(),
            queueStore: InMemoryQueueStore(),
            defaults: InMemoryUserDefaults.make()
        )
        let track = makeTrack(duration: 180)
        monitor.emit(.trackStarted(track))
        await Task.yield()
        let scrobble = CompatibilityRecentScrobble(
            id: "matching-current-track",
            track: track.title,
            artist: track.artist,
            album: track.album,
            artworkResolution: ArtworkResolution(
                url: "https://example.test/history-artwork.jpg",
                level: .album,
                provider: .listenBrainz
            ),
            url: nil,
            loved: false,
            playedAt: .now,
            nowPlaying: false,
            recordingMbid: nil,
            recordingMsid: nil
        )

        let resolved = await service.artworkURL(for: scrobble)

        XCTAssertEqual(resolved, scrobble.imageURL)
        XCTAssertEqual(service.currentTrackArtworkURL, scrobble.imageURL)
        XCTAssertEqual(service.currentTrackArtworkResolution?.provider, .listenBrainz)
        withExtendedLifetime(service) {}
    }

    @MainActor
    func testQueuedArtworkResolutionUpdatesEveryBackendAndPersists() async {
        let api = MockAPI()
        api.isAuthenticated = true
        let monitor = TestMonitor()
        let queueStore = InMemoryQueueStore()
        let coverURL = "https://cover.example/queued-album.jpg"
        let session = makeMockedSession { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            switch request.url?.path {
            case "/ws/2/recording":
                return (response, Data(#"{"recordings":[{"id":"queued-recording","title":"Track","artist-credit":[{"artist":{"id":"queued-artist","name":"Artist"}}],"releases":[{"id":"queued-release","title":"Album","status":"Official"}]}]}"#.utf8))
            case "/ws/2/artist":
                return (response, Data(#"{"artists":[{"id":"queued-artist","name":"Artist"}]}"#.utf8))
            case "/ws/2/artist/queued-artist":
                return (response, Data(#"{"id":"queued-artist","name":"Artist","relations":[]}"#.utf8))
            case "/ws/2/release":
                return (response, Data(#"{"releases":[]}"#.utf8))
            case "/release/queued-release":
                return (response, Data(#"{"images":[{"front":true,"thumbnails":{"500":"https://cover.example/queued-album.jpg"}}]}"#.utf8))
            default:
                return (response, Data(#"{}"#.utf8))
            }
        }
        let service = ScrobbleService(
            api: api,
            listenBrainz: configuredListenBrainzService(urlSession: session),
            musicBrainz: MusicBrainzService(urlSession: session, anonymousArtworkEnabled: false),
            monitor: monitor,
            sessionStore: InMemorySessionStore(),
            queueStore: queueStore,
            defaults: InMemoryUserDefaults.make()
        )
        monitor.emit(.trackStarted(makeTrack(duration: 180)))
        await Task.yield()
        service.queueCurrentTrack()
        let originalJob = try! XCTUnwrap(service.queuedSubmissionJobs.first)

        let resolution = await service.resolveArtworkForQueuedJob(originalJob)

        XCTAssertEqual(resolution?.url, coverURL)
        XCTAssertEqual(service.queuedSubmissionJobs.count, 2)
        XCTAssertTrue(service.queuedSubmissionJobs.allSatisfy {
            $0.track.artworkResolution?.url == coverURL &&
                $0.track.artworkResolution?.provider == .coverArtArchive
        })
        XCTAssertTrue(queueStore.loadJobs().allSatisfy {
            $0.track.artworkResolution?.url == coverURL
        })
        withExtendedLifetime(service) {}
    }

    @MainActor
    func testRecentListensLoadFromListenBrainzWhenCompatibilitySignedOut() async throws {
        let api = MockAPI()
        api.isAuthenticated = false
        let monitor = TestMonitor()
        let listenBrainz = configuredListenBrainzService(urlSession: makeMockedSession { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!

            XCTAssertEqual(request.url?.path, "/1/user/tester/listens")
            return (response, Data(#"{"payload":{"listens":[{"listened_at":1700000100,"track_metadata":{"artist_name":"Soda Stereo","track_name":"Zoom","release_name":"Sueño Stereo","additional_info":{"recording_mbid":"recording-1","recording_msid":"msid-1","artist_mbids":["artist-1"],"release_mbid":"release-1"}}}]}}"#.utf8))
        })
        let service = ScrobbleService(
            api: api,
            listenBrainz: listenBrainz,
            monitor: monitor,
            sessionStore: InMemorySessionStore(),
            queueStore: InMemoryQueueStore(),
            defaults: InMemoryUserDefaults.make()
        )

        await service.refreshScrobbles()

        XCTAssertFalse(service.isAuthenticated)
        XCTAssertEqual(service.scrobblesStatus, AppLocalization.string("Loaded ListenBrainz listens"))
        XCTAssertEqual(service.latestScrobbles.count, 1)
        XCTAssertEqual(service.latestScrobbles.first?.track, "Zoom")
        XCTAssertEqual(service.latestScrobbles.first?.artist, "Soda Stereo")
        XCTAssertEqual(service.latestScrobbles.first?.album, "Sueño Stereo")
        XCTAssertEqual(service.latestScrobbles.first?.url, "https://listenbrainz.org/player/?recording_mbids=recording-1")
        XCTAssertEqual(service.latestScrobbles.first?.recordingMbid, "recording-1")
        XCTAssertEqual(service.latestScrobbles.first?.recordingMsid, "msid-1")
        withExtendedLifetime(service) {}
    }

    @MainActor
    func testDeleteListenBrainzListenPostsDeleteAndRemovesLocalRow() async throws {
        let api = MockAPI()
        api.isAuthenticated = false
        let monitor = TestMonitor()
        var deleteBodies: [[String: Any]] = []
        let listenBrainz = configuredListenBrainzService(urlSession: makeMockedSession { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!

            switch (request.httpMethod, request.url?.path) {
            case ("GET", "/1/user/tester/listens"):
                return (response, Data(#"{"payload":{"listens":[{"listened_at":1781635646,"track_metadata":{"artist_name":"Croatian Amor & Varg²™","track_name":"Come Home","additional_info":{"recording_mbid":"recording-1","recording_msid":"msid-come-home"}}}]}}"#.utf8))
            case ("POST", "/1/delete-listen"):
                let body = try XCTUnwrap(request.httpBodyData)
                let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
                deleteBodies.append(json)
                return (response, Data(#"{"status":"ok"}"#.utf8))
            default:
                XCTFail("Unexpected ListenBrainz request \(request.httpMethod ?? "") \(request.url?.path ?? "")")
                return (response, Data(#"{}"#.utf8))
            }
        })
        let service = ScrobbleService(
            api: api,
            listenBrainz: listenBrainz,
            monitor: monitor,
            sessionStore: InMemorySessionStore(),
            queueStore: InMemoryQueueStore(),
            defaults: InMemoryUserDefaults.make()
        )

        await service.refreshScrobbles()
        let scrobble = try XCTUnwrap(service.latestScrobbles.first)
        let didDelete = await service.deleteListenBrainzListen(scrobble)

        XCTAssertTrue(didDelete)
        XCTAssertTrue(service.latestScrobbles.isEmpty)
        XCTAssertEqual(deleteBodies.first?["listened_at"] as? Int, 1_781_635_646)
        XCTAssertEqual(deleteBodies.first?["recording_msid"] as? String, "msid-come-home")
        XCTAssertEqual(service.scrobblesStatus, AppLocalization.string("Queued deletion for \("Come Home")"))
        withExtendedLifetime(service) {}
    }

    @MainActor
    func testPinningANewListenBrainzTrackUnpinsThePreviousCurrentPinFirst() async {
        // Given ListenBrainz already has Julia Holter as the current pin.
        let api = MockAPI()
        let monitor = TestMonitor()
        var currentPinFetchCount = 0
        let listenBrainz = configuredListenBrainzService(urlSession: makeMockedSession { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!

            switch (request.httpMethod, request.url?.path) {
            case ("GET", "/1/tester/pins/current"):
                currentPinFetchCount += 1
                if currentPinFetchCount == 1 {
                    return (response, Data(#"{"pinned_recording":{"row_id":10,"recording_mbid":"julia-mbid","track_metadata":{"artist_name":"Julia Holter","track_name":"Underneath the Moon"}}}"#.utf8))
                }
                return (response, Data(#"{"pinned_recording":{"row_id":11,"recording_mbid":"bochum-mbid","track_metadata":{"artist_name":"Bochum Welt","track_name":"New Pin"}}}"#.utf8))
            case ("GET", "/1/user/tester/listens"):
                return (response, Data(#"{"payload":{"listens":[]}}"#.utf8))
            case ("GET", "/1/tester/pins"), ("GET", "/1/tester/pins/following"):
                return (response, Data(#"{"pinned_recordings":[]}"#.utf8))
            case ("POST", "/1/pin/unpin"):
                return (response, Data(#"{"status":"ok"}"#.utf8))
            case ("POST", "/1/pin"):
                return (response, Data(#"{"status":"ok"}"#.utf8))
            default:
                XCTFail("Unexpected ListenBrainz request \(request.httpMethod ?? "") \(request.url?.path ?? "")")
                return (response, Data(#"{}"#.utf8))
            }
        })
        let service = ScrobbleService(
            api: api,
            listenBrainz: listenBrainz,
            monitor: monitor,
            sessionStore: InMemorySessionStore(),
            queueStore: InMemoryQueueStore(),
            defaults: InMemoryUserDefaults.make()
        )

        // When the user pins a different recording from ListenScrobbler.
        await service.refreshListenBrainzPins()
        let didPin = await service.pinListenBrainzRecording(recordingMbid: "bochum-mbid", title: "New Pin")

        // Then ListenScrobbler must remove the old remote pin before creating the new one.
        XCTAssertTrue(didPin, "The pin action should report success after replacing the old ListenBrainz pin.")
        let paths = MockURLProtocol.requests.map { "\($0.httpMethod ?? "") \($0.url?.path ?? "")" }
        XCTAssertLessThan(
            paths.firstIndex(of: "POST /1/pin/unpin") ?? Int.max,
            paths.firstIndex(of: "POST /1/pin") ?? Int.max,
            "ListenBrainz only allows one active pin, so unpin must happen before the new pin is posted."
        )
        XCTAssertEqual(service.listenBrainzCurrentPin?.recordingMbid, "bochum-mbid", "The UI should now reflect the new remote pin.")
    }

    @MainActor
    func testRefreshPinsKeepsHistoryWhenFollowingPinsFail() async {
        let api = MockAPI()
        let monitor = TestMonitor()
        let listenBrainz = configuredListenBrainzService(urlSession: makeMockedSession { request in
            let ok = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let serverError = HTTPURLResponse(
                url: request.url!,
                statusCode: 500,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!

            switch (request.httpMethod, request.url?.path) {
            case ("GET", "/1/user/tester/listens"):
                return (ok, Data(#"{"payload":{"listens":[]}}"#.utf8))
            case ("GET", "/1/tester/pins/current"):
                return (ok, Data(#"{"pinned_recording":{"row_id":6859,"recording_mbid":"come-home","track_metadata":{"artist_name":"Croatian Amor & Varg²™","track_name":"Come Home"}}}"#.utf8))
            case ("GET", "/1/tester/pins"):
                return (ok, Data(#"{"pinned_recordings":[{"row_id":6859,"recording_mbid":"come-home","track_metadata":{"artist_name":"Croatian Amor & Varg²™","track_name":"Come Home"}},{"row_id":6855,"recording_mbid":"surfacing","track_metadata":{"artist_name":"Pye Corner Audio","track_name":"Surfacing"}}]}"#.utf8))
            case ("GET", "/1/tester/pins/following"):
                return (serverError, Data(#"{"error":"temporary failure"}"#.utf8))
            default:
                XCTFail("Unexpected ListenBrainz request \(request.httpMethod ?? "") \(request.url?.path ?? "")")
                return (ok, Data(#"{}"#.utf8))
            }
        })
        let service = ScrobbleService(
            api: api,
            listenBrainz: listenBrainz,
            monitor: monitor,
            sessionStore: InMemorySessionStore(),
            queueStore: InMemoryQueueStore(),
            defaults: InMemoryUserDefaults.make()
        )

        await service.refreshListenBrainzPins()

        XCTAssertEqual(service.listenBrainzCurrentPin?.trackName, "Come Home")
        XCTAssertEqual(service.listenBrainzPinnedHistory.map(\.trackName), ["Come Home", "Surfacing"])
        XCTAssertTrue(service.listenBrainzFollowingPins.isEmpty)
        let followingPins = AppLocalization.string("following pins")
        XCTAssertEqual(service.listenBrainzPinsStatus, AppLocalization.string("Loaded \(2) pins; failed: \(followingPins)"))
    }

    @MainActor
    func testPinningATrackWithoutMusicBrainzIDUsesRecentListenBrainzMSID() async {
        // Given MusicBrainz cannot resolve the track, but ListenBrainz recently heard it and has an MSID.
        let api = MockAPI()
        let monitor = TestMonitor()
        var pinPostCount = 0
        let urlSession = makeMockedSession { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!

            switch (request.httpMethod, request.url?.path) {
            case ("GET", "/ws/2/recording"):
                return (response, Data(#"{"recordings":[]}"#.utf8))
            case ("GET", "/ws/2/artist"):
                return (response, Data(#"{"artists":[]}"#.utf8))
            case ("GET", "/ws/2/release"):
                return (response, Data(#"{"releases":[]}"#.utf8))
            case ("GET", "/1/user/tester/listens"):
                return (response, Data(#"{"payload":{"listens":[{"listened_at":1781040000,"track_metadata":{"artist_name":"The Durutti Column","track_name":"If You Were Me (XFM Session 2006)","additional_info":{"recording_msid":"durutti-msid"}}}]}}"#.utf8))
            case ("GET", "/1/tester/pins/current"):
                if pinPostCount > 0 {
                    return (response, Data(#"{"pinned_recording":{"row_id":12,"recording_msid":"durutti-msid","track_metadata":{"artist_name":"The Durutti Column","track_name":"If You Were Me (XFM Session 2006)"}}}"#.utf8))
                }
                return (response, Data(#"{"pinned_recording":null}"#.utf8))
            case ("GET", "/1/tester/pins"), ("GET", "/1/tester/pins/following"):
                return (response, Data(#"{"pinned_recordings":[]}"#.utf8))
            case ("POST", "/1/pin"):
                pinPostCount += 1
                return (response, Data(#"{"status":"ok"}"#.utf8))
            default:
                XCTFail("Unexpected request \(request.httpMethod ?? "") \(request.url?.path ?? "")")
                return (response, Data(#"{}"#.utf8))
            }
        }
        let listenBrainz = configuredListenBrainzService(urlSession: urlSession)
        let musicBrainz = MusicBrainzService(urlSession: urlSession)
        let service = ScrobbleService(
            api: api,
            listenBrainz: listenBrainz,
            musicBrainz: musicBrainz,
            monitor: monitor,
            sessionStore: InMemorySessionStore(),
            queueStore: InMemoryQueueStore(),
            defaults: InMemoryUserDefaults.make()
        )

        // When the user presses Pin on that track.
        let didPin = await service.pinListenBrainzTrack(
            title: "If You Were Me (XFM Session 2006)",
            artist: "The Durutti Column",
            album: nil,
            recordingMbid: nil
        )

        // Then the pin still succeeds by posting the ListenBrainz recording MSID.
        XCTAssertTrue(didPin, "Tracks missing a MusicBrainz recording ID should still be pinnable when ListenBrainz provides an MSID.")
        XCTAssertEqual(service.listenBrainzCurrentPin?.recordingMsid, "durutti-msid", "The refreshed current pin should be matched by MSID.")
        XCTAssertEqual(pinPostCount, 1, "Only one remote pin request should be sent.")
    }

    @MainActor
    func testLoveToggleUsesRecentListenBrainzMSID() async {
        let api = MockAPI()
        let monitor = TestMonitor()
        var feedbackScores: [Int] = []
        let urlSession = makeMockedSession { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!

            switch (request.httpMethod, request.url?.path) {
            case ("GET", "/ws/2/recording"):
                return (response, Data(#"{"recordings":[]}"#.utf8))
            case ("GET", "/ws/2/artist"):
                return (response, Data(#"{"artists":[]}"#.utf8))
            case ("GET", "/ws/2/release"):
                return (response, Data(#"{"releases":[]}"#.utf8))
            case ("GET", "/1/user/tester/listens"):
                return (response, Data(#"{"payload":{"listens":[{"listened_at":1781040000,"track_metadata":{"artist_name":"The Durutti Column","track_name":"Sketch for Summer","additional_info":{"recording_msid":"summer-msid"}}}]}}"#.utf8))
            case ("GET", "/1/stats/user/tester/artists"):
                return (response, Data(#"{"payload":{"artists":[]}}"#.utf8))
            case ("GET", "/1/stats/user/tester/recordings"):
                return (response, Data(#"{"payload":{"recordings":[]}}"#.utf8))
            case ("GET", "/1/stats/user/tester/releases"):
                return (response, Data(#"{"payload":{"releases":[]}}"#.utf8))
            case ("POST", "/1/feedback/recording-feedback"):
                let body = try XCTUnwrap(request.httpBodyData)
                let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
                XCTAssertEqual(json["recording_msid"] as? String, "summer-msid")
                feedbackScores.append(try XCTUnwrap(json["score"] as? Int))
                return (response, Data(#"{"status":"ok"}"#.utf8))
            default:
                XCTFail("Unexpected request \(request.httpMethod ?? "") \(request.url?.path ?? "")")
                return (response, Data(#"{}"#.utf8))
            }
        }
        let listenBrainz = configuredListenBrainzService(urlSession: urlSession)
        let musicBrainz = MusicBrainzService(urlSession: urlSession)
        let service = ScrobbleService(
            api: api,
            listenBrainz: listenBrainz,
            musicBrainz: musicBrainz,
            monitor: monitor,
            sessionStore: InMemorySessionStore(),
            queueStore: InMemoryQueueStore(),
            defaults: InMemoryUserDefaults.make()
        )

        monitor.emit(.trackStarted(makeTrack(title: "Sketch for Summer", artist: "The Durutti Column", duration: 180)))
        await Task.yield()
        await service.toggleCurrentTrackLove()
        await service.toggleCurrentTrackLove()

        XCTAssertEqual(feedbackScores, [1, 0])
        XCTAssertFalse(service.listenBrainzCurrentTrackLoved)
        XCTAssertEqual(service.listenBrainzFeedbackStatus, AppLocalization.string("Removed love for \("Sketch for Summer")"))
    }

    @MainActor
    func testAccountFooterPrefersListenBrainzIdentity() async {
        let api = MockAPI()
        api.isAuthenticated = false
        let service = ScrobbleService(
            api: api,
            listenBrainz: configuredListenBrainzService(urlSession: .shared),
            monitor: TestMonitor(),
            sessionStore: InMemorySessionStore(),
            queueStore: InMemoryQueueStore(),
            defaults: InMemoryUserDefaults.make()
        )

        XCTAssertEqual(service.accountFooterText, "tester (ListenBrainz)")
        withExtendedLifetime(service) {}
    }

    @MainActor
    func testStartupValidationInvalidatesStoredSession() async {
        let api = MockAPI()
        api.isAuthenticated = true
        api.sessionValidationResult = .success(
            CompatibilitySessionValidation(
                isValid: false,
                checkedAt: .now,
                fromCache: false,
                capabilities: .unknown
            )
        )
        let monitor = TestMonitor()
        let sessionStore = InMemorySessionStore()
        sessionStore.save(CompatibilitySession(name: "tester", key: "session"))
        let service = ScrobbleService(
            api: api,
            listenBrainz: isolatedListenBrainzService(),
            monitor: monitor,
            sessionStore: sessionStore,
            queueStore: InMemoryQueueStore(),
            defaults: InMemoryUserDefaults.make()
        )

        await Task.yield()
        try? await Task.sleep(nanoseconds: 20_000_000)

        XCTAssertFalse(service.isAuthenticated)
        XCTAssertEqual(service.sessionStatus, AppLocalization.string("Session invalid"))
        XCTAssertEqual(sessionStore.load(), nil)
        XCTAssertGreaterThanOrEqual(api.validateSessionCalls, 1)
        withExtendedLifetime(service) {}
    }

    private func makeTrack(title: String = "Track", artist: String = "Artist", duration: TimeInterval) -> Track {
        Track(
            title: title,
            artist: artist,
            album: "Album",
            duration: duration,
            startedAt: .now,
            sourceApp: "Test"
        )
    }

    /// A playback session whose retries never fire, so queued listens stay visible.
    @MainActor
    private func makePlaybackService(
        monitor: TestMonitor,
        playbackClock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) -> ScrobbleService {
        let sleepLatch = SleepLatch()
        return ScrobbleService(
            api: MockAPI(),
            listenBrainz: isolatedListenBrainzService(),
            monitor: monitor,
            sessionStore: InMemorySessionStore(),
            queueStore: InMemoryQueueStore(),
            defaults: InMemoryUserDefaults.make(),
            playbackClock: playbackClock,
            sleepFunction: { _ in await sleepLatch.wait() }
        )
    }

    /// Matches `playingNotification`; a start in the past stands in for time already played.
    private func makePlayback(duration: TimeInterval = 60, playedFor seconds: TimeInterval) -> Track {
        Track(
            title: "Track",
            artist: "Artist",
            album: "Album",
            duration: duration,
            startedAt: Date().addingTimeInterval(-seconds),
            sourceApp: "Apple Music"
        )
    }

    private func playingNotification(
        title: String = "Track",
        duration: TimeInterval = 60,
        playedFor seconds: TimeInterval = 0,
        sourceApp: String
    ) throws -> PlayerEvent {
        try XCTUnwrap(
            PlayerNotificationNormalizer.event(
                from: [
                    "Player State": "Playing",
                    "Name": title,
                    "Artist": "Artist",
                    "Album": "Album",
                    "Total Time": Int(duration * 1000)
                ],
                sourceApp: sourceApp,
                metadataProvider: nil,
                now: { Date().addingTimeInterval(-seconds) }
            )
        )
    }

    /// Player events are handled in main-actor tasks queued by the service.
    @MainActor
    private func settlePlayerEvents() async {
        try? await Task.sleep(nanoseconds: 20_000_000)
    }

    private func isolatedListenBrainzService() -> ListenBrainzService {
        let defaults = InMemoryUserDefaults.make()
        let settingsStore = ListenBrainzSettingsStore(
            defaults: defaults,
            tokenStore: InMemoryListenBrainzTokenStore()
        )
        return ListenBrainzService(settingsStore: settingsStore)
    }

    @MainActor
    private func waitUntil(
        timeoutNanoseconds: UInt64 = 2_000_000_000,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ condition: () -> Bool
    ) async {
        let step: UInt64 = 5_000_000
        var waited: UInt64 = 0
        while !condition() {
            if waited >= timeoutNanoseconds {
                XCTFail("Timed out waiting for condition", file: file, line: line)
                return
            }
            try? await Task.sleep(nanoseconds: step)
            waited += step
        }
    }

    private func configuredListenBrainzService(urlSession: URLSession) -> ListenBrainzService {
        configuredListenBrainzService(sessionProvider: { urlSession })
    }

    private func configuredListenBrainzService(
        sessionProvider: @escaping @Sendable () -> URLSession,
        sleep: @escaping @Sendable (UInt64) async -> Void = { try? await Task.sleep(nanoseconds: $0) }
    ) -> ListenBrainzService {
        let defaults = InMemoryUserDefaults.make()
        let tokenStore = InMemoryListenBrainzTokenStore()
        let settingsStore = ListenBrainzSettingsStore(defaults: defaults, tokenStore: tokenStore)
        settingsStore.save(
            ListenBrainzSettings(
                isEnabled: true,
                submitNowPlaying: true,
                submitListens: true,
                baseURL: URL(string: "https://api.listenbrainz.org")!,
                username: "tester"
            )
        )
        try? settingsStore.saveToken("test-token")
        return ListenBrainzService(settingsStore: settingsStore, sessionProvider: sessionProvider, sleep: sleep)
    }

    private func makeMockedSession(
        handler: @escaping (URLRequest) throws -> (HTTPURLResponse, Data)
    ) -> URLSession {
        let sessionID = MockURLProtocol.register(handler: handler)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        configuration.httpAdditionalHeaders = [MockURLProtocol.sessionHeader: sessionID]
        return URLSession(configuration: configuration)
    }
}

private final class InMemoryListenBrainzTokenStore: ListenBrainzTokenStoring {
    private var storedToken: String?

    init(token: String? = nil) {
        storedToken = token
    }

    func readToken() throws -> String? {
        storedToken
    }

    func saveToken(_ token: String) throws {
        storedToken = token
    }

    func deleteToken() throws {
        storedToken = nil
    }
}

private final class MockURLProtocol: URLProtocol {
    typealias Handler = (URLRequest) throws -> (HTTPURLResponse, Data)

    static let sessionHeader = "X-ListenScrobbler-Test-Session"

    private static let lock = NSLock()
    private static var handlers: [String: Handler] = [:]
    private static var requestsBySession: [String: [URLRequest]] = [:]
    private static var activeSessionID: String?

    /// Keeps each ephemeral URLSession bound to the handler that created it.
    /// ScrobbleService deliberately starts background enrichment tasks; a
    /// process-wide mutable handler lets a task from the previous test consume
    /// the next test's fixture and makes otherwise valid tests order-dependent.
    static func register(handler: @escaping Handler) -> String {
        let sessionID = UUID().uuidString
        lock.lock()
        handlers[sessionID] = handler
        requestsBySession[sessionID] = []
        activeSessionID = sessionID
        lock.unlock()
        return sessionID
    }

    static var requests: [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        guard let activeSessionID else { return [] }
        return requestsBySession[activeSessionID] ?? []
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        do {
            guard let sessionID = request.value(forHTTPHeaderField: Self.sessionHeader) else {
                throw URLError(.badURL)
            }
            let handler: Handler?
            Self.lock.lock()
            Self.requestsBySession[sessionID, default: []].append(request)
            handler = Self.handlers[sessionID]
            Self.lock.unlock()
            guard let handler else {
                throw URLError(.badServerResponse)
            }
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private final class MockAPI: CompatibilityAPI {
    var nowPlayingTracks: [Track] = []
    var isConfigured: Bool = true
    var isAuthenticated: Bool = true
    var trackImageURL: String?
    var trackDetailDelayNanoseconds: UInt64 = 0
    var sessionUsername: String?
    var scrobbledTracks: [Track] = []
    var trackDetailRequests: [(artist: String, track: String)] = []
    var artistDetailRequests: [String] = []
    var scrobbleFailuresRemaining: Int
    var scrobbleAttempts = 0
    /// When set, each scrobble suspends until the gate releases a permit.
    var scrobbleGate: SleepLatch?
    /// When set, every scrobble fails with this error.
    var scrobbleError: Error?
    var validateSessionCalls = 0
    var sessionValidationResult: Result<CompatibilitySessionValidation, Error> = .success(
        CompatibilitySessionValidation(
            isValid: true,
            checkedAt: .now,
            fromCache: false,
            capabilities: .unknown
        )
    )

    init(scrobbleFailuresRemaining: Int = 0) {
        self.scrobbleFailuresRemaining = scrobbleFailuresRemaining
    }

    func authenticate(username: String, password: String) async throws -> CompatibilitySession {
        _ = password
        sessionUsername = username
        isAuthenticated = true
        return CompatibilitySession(name: "tester", key: "session")
    }

    func restoreSession(_ session: CompatibilitySession) {
        sessionUsername = session.name
        isAuthenticated = true
    }

    func clearSession() {
        isAuthenticated = false
        sessionUsername = nil
    }

    func validateSession() async throws -> CompatibilitySessionValidation {
        validateSessionCalls += 1
        return try sessionValidationResult.get()
    }

    func nowPlaying(_ track: Track) async throws {
        nowPlayingTracks.append(track)
    }

    func scrobble(_ track: Track) async throws {
        scrobbleAttempts += 1
        if scrobbleFailuresRemaining > 0 {
            scrobbleFailuresRemaining -= 1
            throw URLError(.notConnectedToInternet)
        }
        if let scrobbleError {
            throw scrobbleError
        }
        if let scrobbleGate {
            await scrobbleGate.wait()
        }
        scrobbledTracks.append(track)
    }

    func love(track: String, artist: String) async throws {
        _ = track
        _ = artist
    }

    func unlove(track: String, artist: String) async throws {
        _ = track
        _ = artist
    }

    func fetchTrackDetails(artist: String, track: String) async throws -> CompatibilityTrackDetails {
        trackDetailRequests.append((artist: artist, track: track))
        if trackDetailDelayNanoseconds > 0 {
            try await Task.sleep(nanoseconds: trackDetailDelayNanoseconds)
        }
        return CompatibilityTrackDetails(
            name: track,
            artist: artist,
            album: "Album",
            imageURL: trackImageURL,
            listeners: 1,
            playcount: 1,
            userPlaycount: 1,
            url: nil,
            summary: nil,
            tags: []
        )
    }

    func fetchArtistDetails(artist: String) async throws -> CompatibilityArtistDetails {
        artistDetailRequests.append(artist)
        return CompatibilityArtistDetails(
            name: artist,
            imageURL: nil,
            listeners: 1,
            playcount: 1,
            userPlaycount: 1,
            url: nil,
            summary: nil,
            tags: [],
            similarArtists: []
        )
    }

    func fetchSimilarTracks(artist: String, track: String, limit: Int) async throws -> [CompatibilitySimilarTrack] {
        _ = limit
        return [CompatibilitySimilarTrack(id: "similar-track", name: track, artist: artist, imageURL: nil, url: nil)]
    }

    func fetchSimilarAlbums(artist: String, album: String, limit: Int) async throws -> [CompatibilitySimilarAlbum] {
        _ = limit
        return [CompatibilitySimilarAlbum(id: "similar-album", name: album, artist: artist, imageURL: nil, url: nil)]
    }

    func fetchUserProfile() async throws -> CompatibilityUserProfile {
        CompatibilityUserProfile(
            name: "tester",
            realname: nil,
            playcount: 1,
            artistCount: 1,
            trackCount: 1,
            albumCount: 1,
            country: nil,
            url: nil,
            imageURL: nil,
            registeredAt: nil,
            accountType: nil
        )
    }

    func fetchRecentScrobbles(limit: Int) async throws -> [CompatibilityRecentScrobble] {
        [CompatibilityRecentScrobble(
            id: "test",
            track: "Track",
            artist: "Artist",
            album: "Album",
            imageURL: nil,
            url: nil,
            loved: false,
            playedAt: .now,
            nowPlaying: false,
            recordingMbid: nil,
            recordingMsid: nil
        )]
    }

    func fetchFriendsListening(limit: Int) async throws -> [CompatibilityFriendListening] {
        [CompatibilityFriendListening(
            id: "friend",
            user: "friend",
            realname: nil,
            country: nil,
            isSubscriber: false,
            accountType: nil,
            avatarURL: nil,
            track: "Track",
            artist: "Artist",
            imageURL: nil,
            playedAt: .now,
            nowPlaying: true
        )]
    }

    func fetchNeighbours(limit: Int) async throws -> [CompatibilityNeighbour] {
        _ = limit
        return [CompatibilityNeighbour(
            id: "neighbour",
            user: "neighbour",
            realname: nil,
            country: nil,
            isSubscriber: false,
            accountType: nil,
            avatarURL: nil,
            profileURL: nil,
            matchScore: nil
        )]
    }

    func fetchFriendUsernames(user: String, limit: Int) async throws -> [String] {
        _ = user
        _ = limit
        return ["friend"]
    }

    func fetchTopArtists(period: CompatibilityTopArtistPeriod, limit: Int) async throws -> [CompatibilityTopArtist] {
        _ = period
        _ = limit
        return [CompatibilityTopArtist(id: "artist", name: "Artist", playcount: 10, imageURL: nil, url: nil)]
    }

    func fetchGlobalTopArtists(limit: Int) async throws -> [String] {
        _ = limit
        return ["Artist", "Another Artist"]
    }

    func fetchLovedTracksCount() async throws -> Int? {
        0
    }
}

private final class TestMonitor: PlayerMonitor {
    var onEvent: ((PlayerEvent) -> Void)?
    var statusDescription: String = "Test monitor"

    func start() {}
    func stop() {}

    func emit(_ event: PlayerEvent) {
        onEvent?(event)
    }
}

private final class TestReachabilityMonitor: NetworkReachabilityMonitoring {
    var onConnectivityRestored: (() -> Void)?
    private(set) var isStarted = false

    func start() {
        isStarted = true
    }

    func stop() {
        isStarted = false
    }

    func simulateConnectivityRestored() {
        onConnectivityRestored?()
    }
}

private final class ProviderCallCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    func increment() {
        lock.lock()
        count += 1
        lock.unlock()
    }
}

private final class InMemorySessionStore: CompatibilityAccountsStoring {
    private var session: CompatibilitySession?
    private var sessions: [CompatibilitySession] = []
    private var activeUsername: String?

    func save(_ session: CompatibilitySession) {
        self.session = session
        sessions.removeAll { $0.name.caseInsensitiveCompare(session.name) == .orderedSame }
        sessions.append(session)
        activeUsername = session.name
    }

    func load() -> CompatibilitySession? {
        if let activeUsername {
            return sessions.first { $0.name.caseInsensitiveCompare(activeUsername) == .orderedSame }
        }
        return session
    }

    func clear() {
        session = nil
        activeUsername = nil
    }

    func allSessions() -> [CompatibilitySession] {
        sessions
    }

    func setActive(username: String?) {
        activeUsername = username
        session = load()
    }

    func remove(username: String) {
        sessions.removeAll { $0.name.caseInsensitiveCompare(username) == .orderedSame }
        if activeUsername?.caseInsensitiveCompare(username) == .orderedSame {
            activeUsername = sessions.first?.name
            session = load()
        }
    }
}

private final class InMemoryQueueStore: ScrobbleQueueStoring {
    let queueFileURL = URL(fileURLWithPath: "/tmp/listenscrobbler-test-queue.json")
    private let tracks: [Track]
    private var jobs: [ScrobbleSubmissionJob]?

    init(initialTracks: [Track] = []) {
        tracks = initialTracks
    }

    func loadJobs() -> [ScrobbleSubmissionJob] {
        jobs ?? tracks.map { ScrobbleSubmissionJob(backend: .compatibility, track: $0) }
    }

    func saveJobs(_ jobs: [ScrobbleSubmissionJob]) {
        self.jobs = jobs
    }
}

private actor SleepLatch {
    private var permits = 0

    func wait() async {
        while true {
            if Task.isCancelled {
                return
            }
            if permits > 0 {
                permits -= 1
                return
            }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
    }

    func release(_ count: Int) {
        permits += count
    }
}
