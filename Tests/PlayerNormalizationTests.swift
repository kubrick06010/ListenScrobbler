import XCTest
@testable import ListenScrobbler

final class PlayerNormalizationTests: XCTestCase {
    @MainActor
    func testPlayingSomethingWithoutAnArtistEndsTheTrackBefore() {
        let info: [AnyHashable: Any] = ["Player State": "Playing", "Name": "Episode 12", "Total Time": 1_800_000]
        guard case .stopped("Apple Music")? = PlayerNotificationNormalizer.event(from: info, sourceApp: "Apple Music", fallback: nil) else {
            return XCTFail("The previous track is no longer playing")
        }
        XCTAssertNil(PlayerNotificationNormalizer.event(from: ["Name": "Episode 12"], sourceApp: "Apple Music", fallback: nil))
    }

    func testThePositionComesFromTheNotificationOrTheLookup() {
        var info: [AnyHashable: Any] = ["Player State": "Playing", "Name": "One", "Artist": "A", "Playback Position": 12.5]
        let lookup = PlayerMetadata(title: "One", artist: "A", album: nil, duration: 200, playbackPosition: 30)
        func position(_ fallback: PlayerMetadata?) -> TimeInterval? {
            guard case let .playing(_, position)? = PlayerNotificationNormalizer.event(from: info, sourceApp: "Spotify", fallback: fallback) else { return nil }
            return position
        }
        XCTAssertEqual(position(lookup), 12.5)
        info["Playback Position"] = nil
        XCTAssertEqual(position(lookup), 30)
        XCTAssertNil(position(nil))
        XCTAssertNil(position(PlayerMetadata(title: "Two", artist: "A", album: nil, duration: 200, playbackPosition: 30)))
    }

    func testMonitorDetectsAlreadyPlayingTrackAtStartup() async throws {
        let provider = StaticMetadataProvider(
            metadata: PlayerMetadata(
                title: "Startup Track",
                artist: "Startup Artist",
                album: "Startup Album",
                duration: 240,
                playbackPosition: 75
            )
        )
        let monitor = DistributedPlayerMonitor(
            notificationName: "org.listenscrobbler.tests.startup.\(UUID().uuidString)",
            sourceApp: "Spotify",
            metadataProvider: provider,
            isSourceRunning: { _ in true }
        )
        var detectedTrack: Track?
        monitor.onEvent = { event in
            if let track = event.startedTrack {
                detectedTrack = track
            }
        }

        monitor.start()
        try await waitUntil { detectedTrack != nil }
        monitor.stop()

        XCTAssertEqual(detectedTrack?.title, "Startup Track")
        XCTAssertEqual(detectedTrack?.sourceApp, "Spotify")
        XCTAssertEqual(
            detectedTrack.map { Date().timeIntervalSince($0.startedAt) } ?? 0,
            75,
            accuracy: 1
        )
    }

    @MainActor
    func testMonitorDoesNotQueryAPlayerThatIsNotRunning() async throws {
        let provider = CountingMetadataProvider()
        let monitor = DistributedPlayerMonitor(
            notificationName: "org.listenscrobbler.tests.stopped.\(UUID().uuidString)",
            sourceApp: "Spotify",
            metadataProvider: provider,
            isSourceRunning: { _ in false }
        )

        monitor.start()
        try await Task.sleep(nanoseconds: 50_000_000)
        monitor.stop()

        XCTAssertEqual(provider.fetchCount, 0)
    }

    func testPausedPayloadMapsToPausedEvent() {
        let payload: [AnyHashable: Any] = ["Player State": "Paused"]
        let event = PlayerNotificationNormalizer.event(
            from: payload,
            sourceApp: "Spotify",
            metadataProvider: nil
        )

        guard case let .paused(sourceApp)? = event else {
            return XCTFail("Expected paused event")
        }
        XCTAssertEqual(sourceApp, "Spotify")
    }

    func testPlayingPayloadWithMetadataCreatesTrackEvent() {
        let payload: [AnyHashable: Any] = [
            "Player State": "Playing",
            "Name": "Everlong",
            "Artist": "Foo Fighters",
            "Album": "The Colour and the Shape",
            "Duration": 250_000
        ]
        let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)

        let event = PlayerNotificationNormalizer.event(
            from: payload,
            sourceApp: "Spotify",
            metadataProvider: nil,
            now: { fixedDate }
        )

        guard let track = event?.startedTrack else {
            return XCTFail("Expected trackStarted event")
        }
        XCTAssertEqual(track.title, "Everlong")
        XCTAssertEqual(track.artist, "Foo Fighters")
        XCTAssertEqual(track.album, "The Colour and the Shape")
        XCTAssertEqual(Int(track.duration), 250)
        XCTAssertEqual(track.startedAt, fixedDate)
        XCTAssertEqual(track.sourceApp, "Spotify")
    }

    func testMissingFieldsUseFallbackMetadata() {
        let payload: [AnyHashable: Any] = ["Player State": "Playing"]
        let fallback = StaticMetadataProvider(
            metadata: PlayerMetadata(
                title: "Fallback Track",
                artist: "Fallback Artist",
                album: "Fallback Album",
                duration: 180
            )
        )

        let event = PlayerNotificationNormalizer.event(
            from: payload,
            sourceApp: "Apple Music",
            metadataProvider: fallback
        )

        guard let track = event?.startedTrack else {
            return XCTFail("Expected fallback trackStarted event")
        }
        XCTAssertEqual(track.title, "Fallback Track")
        XCTAssertEqual(track.artist, "Fallback Artist")
        XCTAssertEqual(Int(track.duration), 180)
    }

    func testNotificationDurationsAreAlwaysMilliseconds() {
        XCTAssertEqual(track(["Total Time": 1_080_000], sourceApp: "Apple Music")?.duration, 1080)
        XCTAssertEqual(track(["Duration": 1_080_000], sourceApp: "Spotify")?.duration, 1080)
        // Under a second is still milliseconds, not a 15 minute track.
        XCTAssertEqual(track(["Total Time": 900], sourceApp: "Apple Music")?.duration, 0.9)
        XCTAssertEqual(track(["Duration": "250000"], sourceApp: "Spotify")?.duration, 250)
    }

    func testStreamWithoutDurationHasZeroDuration() {
        XCTAssertEqual(track([:], sourceApp: "Apple Music")?.duration, 0)
        XCTAssertEqual(track(["Total Time": 0], sourceApp: "Apple Music")?.duration, 0)
    }

    func testCompleteAppleMusicPayloadDoesNotNeedALookup() {
        let provider = CountingMetadataProvider()
        let event = PlayerNotificationNormalizer.event(
            from: [
                "Player State": "Playing", "Name": "Track", "Artist": "Artist",
                "Album": "Album", "Total Time": 200_000
            ],
            sourceApp: "Apple Music",
            metadataProvider: provider
        )

        XCTAssertNotNil(event)
        XCTAssertEqual(provider.fetchCount, 0)
    }

    func testMetadataLookupIsOnlyNeededForMissingValuesThePlayerCanSupply() {
        let complete: [AnyHashable: Any] = [
            "Player State": "Playing", "Name": "Track", "Artist": "Artist",
            "Album": "Album", "Total Time": 200_000
        ]
        func needsLookup(_ info: [AnyHashable: Any], _ sourceApp: String) -> Bool {
            PlayerNotificationNormalizer.needsMetadataLookup(for: info, sourceApp: sourceApp)
        }

        XCTAssertFalse(needsLookup(complete, "Apple Music"))
        XCTAssertTrue(needsLookup(complete, "Spotify"))
        XCTAssertFalse(needsLookup(complete.merging(["Artwork URL": "https://x.test/a"]) { $1 }, "Spotify"))
        for key in ["Name", "Artist", "Album", "Total Time"] {
            XCTAssertTrue(needsLookup(complete.filter { $0.key != AnyHashable(key) }, "Apple Music"), key)
        }
        XCTAssertFalse(needsLookup(["Player State": "Paused"], "Spotify"))
        XCTAssertFalse(needsLookup(["Player State": "Stopped"], "Spotify"))
    }

    func testFallbackForAnotherTrackIsIgnored() {
        let event = PlayerNotificationNormalizer.event(
            from: ["Player State": "Playing", "Name": "First", "Artist": "Artist", "Duration": 200_000],
            sourceApp: "Spotify",
            fallback: PlayerMetadata(
                title: "Second", artist: "Artist", album: "Other", duration: 100, artworkURL: "https://x.test/second"
            )
        )

        guard let track = event?.startedTrack else {
            return XCTFail("Expected trackStarted event")
        }
        XCTAssertEqual(track.title, "First")
        XCTAssertNil(track.album)
        XCTAssertNil(track.artworkURL)
        XCTAssertEqual(track.duration, 200)
    }

    private func track(_ values: [AnyHashable: Any], sourceApp: String) -> Track? {
        let info = values.merging(["Player State": "Playing", "Name": "Track", "Artist": "Artist"]) { $1 }
        guard case let .trackStarted(track)? = PlayerNotificationNormalizer.event(
            from: info,
            sourceApp: sourceApp,
            metadataProvider: nil
        ) else { return nil }
        return track
    }

    @MainActor
    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    func testStoppedPayloadMapsToStoppedEvent() {
        let payload: [AnyHashable: Any] = ["Player State": "Stopped"]
        let event = PlayerNotificationNormalizer.event(
            from: payload,
            sourceApp: "iTunes",
            metadataProvider: nil
        )

        guard case let .stopped(sourceApp)? = event else {
            return XCTFail("Expected stopped event")
        }
        XCTAssertEqual(sourceApp, "iTunes")
    }
}

private final class CountingMetadataProvider: PlayerMetadataProviding {
    private(set) var fetchCount = 0

    func fetchMetadata(for sourceApp: String) -> PlayerMetadata? {
        _ = sourceApp
        fetchCount += 1
        return nil
    }
}

private struct StaticMetadataProvider: PlayerMetadataProviding {
    let metadata: PlayerMetadata

    func fetchMetadata(for sourceApp: String) -> PlayerMetadata? {
        _ = sourceApp
        return metadata
    }
}

extension PlayerEvent {
    var startedTrack: Track? {
        switch self {
        case let .trackStarted(track), let .playing(track, _): return track
        default: return nil
        }
    }
}
