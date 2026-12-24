import AppKit
import XCTest
@testable import ListenScrobbler

final class PlayerMonitorTests: XCTestCase {
    // MARK: AppleScript results

    func testAppleMusicScriptDurationIsInSeconds() throws {
        // Longer than 16 min 40 s, which used to be taken for milliseconds.
        let metadata = try XCTUnwrap(metadata("{\"Long\", \"Artist\", \"Album\", 1080.5, 12.25}", "Apple Music"))
        XCTAssertEqual(metadata.duration, 1080.5)
        XCTAssertEqual(metadata.playbackPosition, 12.25)
        XCTAssertNil(metadata.artworkURL)
    }

    func testSpotifyScriptDurationIsInMilliseconds() throws {
        let long = try XCTUnwrap(
            metadata("{\"Long\", \"Artist\", \"Album\", 1080000, 12.5, \"https://x.test/a\"}", "Spotify")
        )
        XCTAssertEqual(long.duration, 1080)
        XCTAssertEqual(long.playbackPosition, 12.5)
        XCTAssertEqual(long.artworkURL, "https://x.test/a")

        let short = try XCTUnwrap(metadata("{\"Short\", \"Artist\", \"\", 900, 0, missing value}", "Spotify"))
        XCTAssertEqual(short.duration, 0.9)
        XCTAssertNil(short.album)
        XCTAssertNil(short.artworkURL)
    }

    func testScriptTextMayContainTheFormerSeparator() throws {
        let metadata = try XCTUnwrap(metadata("{\"A || B\", \"C||D\", \"||\", 200, 1}", "Apple Music"))
        XCTAssertEqual(metadata.title, "A || B")
        XCTAssertEqual(metadata.artist, "C||D")
        XCTAssertEqual(metadata.album, "||")
        XCTAssertEqual(metadata.duration, 200)
    }

    func testStreamWithoutDurationAndIdlePlayer() throws {
        let stream = try XCTUnwrap(
            metadata("{\"Radio\", missing value, missing value, missing value, 30}", "Apple Music")
        )
        XCTAssertEqual(stream.title, "Radio")
        XCTAssertEqual(stream.artist, "")
        XCTAssertNil(stream.album)
        XCTAssertEqual(stream.duration, 0)

        XCTAssertNil(try metadata("missing value", "Apple Music"))
    }

    // MARK: Notifications

    @MainActor
    func testLookupRunsOffTheMainThreadAndKeepsEventOrder() async throws {
        let provider = ScriptedMetadataProvider(delay: 0.1)
        let recorder = EventRecorder()
        let sequencer = PlayerEventSequencer()
        let spotify = makeMonitor("Spotify", provider, sequencer, recorder)
        let music = makeMonitor("Apple Music", provider, sequencer, recorder)

        spotify.handle(playing("One", key: "Duration"))
        spotify.handle(["Player State": "Paused"])
        music.handle(playing("Two", key: "Total Time"))
        XCTAssertEqual(recorder.events, [])

        try await waitUntil { recorder.events.count == 3 }
        XCTAssertEqual(recorder.events, ["Spotify One https://x.test/One", "paused", "Apple Music Two -"])
        XCTAssertEqual(provider.requests, ["Spotify"])
        XCTAssertFalse(provider.ranOnMainThread)
        spotify.stop()
        music.stop()
    }

    @MainActor
    func testMusicIsAskedForThePositionOnlyWhenATitleRepeats() async throws {
        let provider = ScriptedMetadataProvider()
        let recorder = EventRecorder()
        let music = makeMonitor("Apple Music", provider, PlayerEventSequencer(), recorder)
        music.handle(playing("One", key: "Total Time"))
        music.handle(playing("Two", key: "Total Time"))
        try await waitUntil { recorder.events.count == 2 }
        XCTAssertEqual(provider.requests, [])
        music.handle(["Player State": "Paused"])
        music.handle(playing("Two", key: "Total Time"))
        try await waitUntil { recorder.events.count == 4 }
        XCTAssertEqual(provider.requests, ["Apple Music"])
        music.stop()
    }

    @MainActor
    func testAPauseInAnotherPlayerDoesNotDiscardTheInitialTrack() async throws {
        let provider = ScriptedMetadataProvider(delay: 0.2)
        let recorder = EventRecorder()
        let sequencer = PlayerEventSequencer()
        let music = makeMonitor("Apple Music", provider, sequencer, recorder, isRunning: true)
        let spotify = makeMonitor("Spotify", provider, sequencer, recorder)
        spotify.handle(["Player State": "Paused"])
        try await waitUntil { recorder.events.count == 2 }
        XCTAssertEqual(recorder.events.first, "paused")
        XCTAssertEqual(recorder.tracks.map(\.sourceApp), ["Apple Music"])
        music.stop()
        spotify.stop()
    }

    @MainActor
    func testHungLookupDoesNotHoldBackEvents() async throws {
        let provider = ScriptedMetadataProvider(delay: 0.5)
        let recorder = EventRecorder()
        let monitor = makeMonitor("Spotify", provider, PlayerEventSequencer(lookupTimeout: 0.05), recorder)
        let start = Date()

        monitor.handle(playing("One", key: "Duration"))
        monitor.handle(["Player State": "Paused"])
        try await waitUntil { recorder.events.count == 2 }

        XCTAssertLessThan(Date().timeIntervalSince(start), 0.4)
        XCTAssertEqual(recorder.events, ["Spotify One -", "paused"])
        // The late answer must not produce a second event.
        try await Task.sleep(nanoseconds: 600_000_000)
        XCTAssertEqual(recorder.events.count, 2)
        monitor.stop()
    }

    @MainActor
    func testStartTimeIsWhenTheNotificationArrived() async throws {
        let recorder = EventRecorder()
        let monitor = makeMonitor("Spotify", ScriptedMetadataProvider(delay: 0.3), PlayerEventSequencer(), recorder)
        let received = Date()

        monitor.handle(playing("One", key: "Duration"))
        try await waitUntil { !recorder.tracks.isEmpty }

        let startedAt = try XCTUnwrap(recorder.tracks.first?.startedAt)
        XCTAssertEqual(startedAt.timeIntervalSince(received), 0, accuracy: 0.1)
        monitor.stop()
    }

    @MainActor
    func testStartupTrackIsDroppedWhenThePlayerReportedSomethingNewer() async throws {
        let provider = ScriptedMetadataProvider(delay: 0.1)
        let recorder = EventRecorder()
        let monitor = makeMonitor("Apple Music", provider, PlayerEventSequencer(), recorder, isRunning: true)

        monitor.handle(playing("New", key: "Total Time"))
        try await waitUntil { provider.requests.count == 1 }
        try await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertEqual(recorder.events, ["Apple Music New -"])
        monitor.stop()
    }

    @MainActor
    func testStoppedMonitorDeliversNothingPending() async throws {
        let recorder = EventRecorder()
        let monitor = makeMonitor("Spotify", ScriptedMetadataProvider(delay: 0.05), PlayerEventSequencer(), recorder)

        monitor.handle(playing("One", key: "Duration"))
        monitor.stop()
        monitor.start()
        monitor.stop()
        monitor.handle(["Player State": "Paused"])
        try await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertEqual(recorder.events, [])
    }

    @MainActor
    func testStartingTwiceDetectsPlaybackOnce() async throws {
        let provider = ScriptedMetadataProvider()
        let recorder = EventRecorder()
        let monitor = makeMonitor("Apple Music", provider, PlayerEventSequencer(), recorder, isRunning: true)

        monitor.start()
        try await waitUntil { !recorder.events.isEmpty }
        try await Task.sleep(nanoseconds: 50_000_000)

        XCTAssertEqual(provider.requests, ["Apple Music"])
        XCTAssertEqual(recorder.events.count, 1)
        monitor.stop()
    }

    @MainActor
    func testLegacyITunesCopyIsIgnoredUnlessITunesIsOpen() async throws {
        let recorder = EventRecorder()
        let alias = makeMonitor("iTunes", ScriptedMetadataProvider(), PlayerEventSequencer(), recorder)
        alias.handle(playing("One", key: "Total Time"))
        XCTAssertEqual(recorder.events, [])
        alias.stop()

        let monitor = DistributedPlayerMonitor(
            notificationName: "org.listenscrobbler.tests.\(UUID().uuidString)",
            sourceApp: "iTunes",
            metadataProvider: nil,
            isSourceRunning: { _ in true }
        )
        monitor.onEvent = recorder.record
        monitor.start()
        monitor.handle(playing("One", key: "Total Time"))
        XCTAssertEqual(recorder.events, ["iTunes One -"])
        monitor.stop()
    }

    @MainActor
    func testDeniedAutomationIsReportedInTheStatus() async throws {
        let provider = ScriptedMetadataProvider(isDenied: true)
        let recorder = EventRecorder()
        let monitor = makeMonitor("Spotify", provider, PlayerEventSequencer(), recorder)
        let initialStatus = monitor.statusDescription

        monitor.handle(playing("One", key: "Duration"))
        try await waitUntil { !recorder.events.isEmpty }

        XCTAssertEqual(recorder.events, ["Spotify One -"])
        XCTAssertNotEqual(monitor.statusDescription, initialStatus)
        monitor.stop()
    }

    // MARK: Helpers

    /// Runs a script that only builds a value, so no other app is contacted.
    private func metadata(_ value: String, _ sourceApp: String) throws -> PlayerMetadata? {
        let script = try XCTUnwrap(NSAppleScript(source: "return \(value)"))
        return AppleScriptMetadataProvider.metadata(from: script.executeAndReturnError(nil), sourceApp: sourceApp)
    }

    private func playing(_ title: String, key: String) -> [AnyHashable: Any] {
        ["Player State": "Playing", "Name": title, "Artist": "Artist", "Album": "Album", key: 200_000]
    }

    @MainActor
    private func makeMonitor(
        _ sourceApp: String,
        _ provider: PlayerMetadataProviding,
        _ sequencer: PlayerEventSequencer,
        _ recorder: EventRecorder,
        isRunning: Bool = false
    ) -> DistributedPlayerMonitor {
        let monitor = DistributedPlayerMonitor(
            notificationName: "org.listenscrobbler.tests.\(UUID().uuidString)",
            sourceApp: sourceApp,
            metadataProvider: provider,
            isSourceRunning: { _ in isRunning },
            sequencer: sequencer
        )
        monitor.onEvent = recorder.record
        monitor.start()
        return monitor
    }

    @MainActor
    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }
}

private final class EventRecorder {
    private(set) var events: [String] = []
    private(set) var tracks: [Track] = []

    func record(_ event: PlayerEvent) {
        switch event {
        case let .trackStarted(track), let .playing(track, _):
            tracks.append(track)
            events.append("\(track.sourceApp ?? "?") \(track.title) \(track.artworkURL ?? "-")")
        case .paused: events.append("paused")
        case .resumed: events.append("resumed")
        case .stopped: events.append("stopped")
        }
    }
}

private final class ScriptedMetadataProvider: PlayerMetadataProviding {
    private let delay: TimeInterval
    private let isDenied: Bool
    private let lock = NSLock()
    private var recordedRequests: [String] = []
    private var usedMainThread = false

    var requests: [String] { lock.withLock { recordedRequests } }
    var ranOnMainThread: Bool { lock.withLock { usedMainThread } }

    init(delay: TimeInterval = 0, isDenied: Bool = false) {
        self.delay = delay
        self.isDenied = isDenied
    }

    func isAutomationDenied(for sourceApp: String) -> Bool { isDenied }

    func fetchMetadata(for sourceApp: String) -> PlayerMetadata? {
        lock.withLock {
            recordedRequests.append(sourceApp)
            if Thread.isMainThread { usedMainThread = true }
        }
        Thread.sleep(forTimeInterval: delay)
        guard !isDenied else { return nil }
        return PlayerMetadata(
            title: "One", artist: "Artist", album: "Album", duration: 200,
            artworkURL: sourceApp == "Spotify" ? "https://x.test/One" : nil
        )
    }
}
