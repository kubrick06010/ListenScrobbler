import XCTest
@testable import ListenScrobbler

/// Situations in which the daemon used to count listens that did not happen,
/// count them twice or miss them.
final class DesktopPlaybackTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    // MARK: - Lines

    func testNumbersThatAreNotFiniteAreIgnored() throws {
        let snapshot = try XCTUnwrap(PlayerSnapshot(line: "Playing\tvlc\tArtist\tTitle\tAlbum\tinf\tinf"))
        XCTAssertEqual(snapshot.duration, 0)
        XCTAssertNil(snapshot.position)
        // Computing the fingerprint of a date before the big bang traps.
        XCTAssertEqual(listens(["Playing\tvlc\tArtist\tTitle\tAlbum\tnan\tinf"], from: 0).count, 0)
    }

    func testTabInsideTheTitleKeepsTheLength() throws {
        let snapshot = try XCTUnwrap(PlayerSnapshot(line: "Playing\tvlc\tArtist\tOne\tTwo\tAlbum\t200000000\t0"))
        XCTAssertEqual(snapshot.title, "One Two")
        XCTAssertEqual(snapshot.album, "Album")
        XCTAssertEqual(snapshot.duration, 200)
    }

    func testLineBreakInsideTheTitleIsJoined() throws {
        var normalizer = PlayerSnapshotNormalizer()
        XCTAssertNil(normalizer.snapshot(forLine: "Playing\tvlc\tArtist\tOne"))
        let snapshot = try XCTUnwrap(normalizer.snapshot(forLine: "Two\tAlbum\t200000000\t0"))
        XCTAssertEqual(snapshot.title, "One Two")
        XCTAssertEqual(snapshot.duration, 200)

        XCTAssertNil(normalizer.snapshot(forLine: "Playing\tvlc\tArt"))
        XCTAssertEqual(normalizer.snapshot(forLine: line(title: "Next"))?.title, "Next")
    }

    // MARK: - Listens that did not happen

    /// `playerctl --follow` prints an empty line when the last player closes.
    func testClosingThePlayerStopsTheTrack() {
        XCTAssertEqual(listens([line(), "\n"], from: 0, until: 500).count, 0)
        // The Windows helper prints a stop without a player.
        XCTAssertEqual(listens([line(), "Stopped\t\t\t\t\t\t"], from: 0, until: 500).count, 0)
    }

    func testClosingThePlayerNextToAPausedOneStopsTheTrack() {
        let lines = [line(), line(status: "Paused", player: "firefox", title: "Video")]
        XCTAssertEqual(listens(lines, from: 0, until: 500, isStillPlaying: { _ in false }).count, 0)
        XCTAssertEqual(listens(lines, from: 0, until: 500, isStillPlaying: { $0 == "spotify" }).count, 1)
    }

    func testSkippingWhilePausedStopsTheFirstTrack() {
        XCTAssertEqual(listens([line(), line(status: "Paused", title: "Next")], from: 0, until: 500).count, 0)
    }

    func testAdvertisementWithoutArtistStopsTheTrack() {
        XCTAssertEqual(listens([line(), "Playing\tspotify\t\tAdvertisement\t\t30000000\t0"], from: 0, until: 500).count, 0)
    }

    /// Many players report the old position right after a track change.
    func testStalePositionAfterATrackChangeIsNotListeningTime() {
        let lines = [line(position: 0), line(title: "Next", position: 190)]
        XCTAssertEqual(listens(lines, from: 0, until: 90).count, 0)
        XCTAssertEqual(listens(lines, from: 0, until: 110).map(\.startedAt), [t0.addingTimeInterval(1)])
    }

    func testTimeAsleepIsNotListeningTime() {
        var session = DesktopScrobbleSession()
        _ = session.handle(.trackStarted(track()), at: t0)
        session.skipTime(8 * 3600)
        XCTAssertEqual(session.tick(at: t0.addingTimeInterval(8 * 3600 + 90)), [])
        XCTAssertEqual(session.tick(at: t0.addingTimeInterval(8 * 3600 + 100)).count, 1)
    }

    // MARK: - Repeated listens

    func testSameTrackAfterAShortStopIsNotCountedAgain() {
        let lines = [line(position: 120), "", line(position: 122)]
        XCTAssertEqual(listens(lines, from: 0, until: 60).count, 1)
    }

    func testRestartedDaemonDoesNotCountTheSamePlayAgain() {
        XCTAssertEqual(listens([line(position: 120)], from: 0, until: 60, lastListened: [track()]).count, 0)
        XCTAssertEqual(listens([line(position: 0)], from: 0, until: 120, lastListened: [track()]).count, 1)
    }

    // MARK: - Missed listens

    func testLengthThatArrivesLateIsUsed() {
        let first = "Playing\tspotify\tArtist\tSong\t\t\t"
        let listened = listens([first, line(position: 1)], from: 0, until: 110)
        XCTAssertEqual(listened.map(\.duration), [200])
        XCTAssertEqual(listened.map(\.startedAt), [t0])
    }

    func testRepeatedTrackIsANewListen() {
        var lines = (0...199).map { line(position: Double($0)) }
        lines += (0...120).map { line(position: Double($0)) }
        XCTAssertEqual(listens(lines, from: 0).map(\.startedAt), [t0, t0.addingTimeInterval(200)])
    }

    func testOtherPlayerWithoutATrackDoesNotFreezeTheActiveOne() {
        let lines = [line(), line(status: "Paused"), "Playing\tfirefox\t\tCall\t\t\t", line()]
        XCTAssertEqual(listens(lines, from: 0, until: 120).count, 1)
    }

    func testHelperExitPausesUntilTheNextReport() {
        var normalizer = PlayerSnapshotNormalizer()
        _ = normalizer.events(for: PlayerSnapshot(line: line())!, now: t0)
        XCTAssertEqual(normalizer.helperExited().map(name), ["paused"])
        XCTAssertEqual(normalizer.helperExited().count, 0)
        XCTAssertEqual(normalizer.events(for: PlayerSnapshot(line: line())!, now: t0).map(name), ["resumed"])
    }

    // MARK: - Processes

#if !os(Windows)
    /// Metadata reaches the daemon as data; nothing in it is run.
    func testMonitorSurvivesOddMetadataAndRestartsTheHelper() async throws {
        let marker = FileManager.default.temporaryDirectory.appendingPathComponent("ports-\(UUID().uuidString)")
        let title = "$(touch \(marker.path)) `touch \(marker.path)`; é"
        let source = PlayerLineSource(
            name: "test",
            executableURL: URL(fileURLWithPath: "/usr/bin/printf"),
            arguments: ["%s\\n%b\\n", line(title: title), "Playing\\tspotify\\tBad\\0377\\tBytes\\t\\t200000000\\t0"],
            displayName: { $0 }
        )
        let monitor = LineProcessPlayerMonitor(source: source, restartDelay: 0.05)
        let seen = Recorder()
        monitor.onEvent = { seen.add($0) }
        monitor.start()
        for _ in 0..<200 where seen.titles.count < 4 { try await Task.sleep(nanoseconds: 20_000_000) }
        monitor.stop()

        XCTAssertEqual(Array(seen.titles.prefix(4)), [title, "Bytes", title, "Bytes"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
    }
#endif

    // MARK: - Helpers

    func testATrackPausedWhileAnotherPlayerIsCountedStaysCounted() {
        var session = DesktopScrobbleSession()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func play(_ title: String, in app: String, at offset: TimeInterval, position: TimeInterval) -> Track {
            Track(title: title, artist: "Artist", album: nil, duration: 300,
                  startedAt: start.addingTimeInterval(offset - position), sourceApp: app)
        }
        func listens(_ actions: [DesktopScrobbleSession.Action]) -> Int {
            actions.filter { if case .scrobble = $0 { return true } else { return false } }.count
        }
        _ = session.handle(.trackStarted(play("Song", in: "Spotify", at: 0, position: 0)), at: start)
        XCTAssertEqual(listens(session.tick(at: start.addingTimeInterval(180))), 1)
        _ = session.handle(.trackStarted(play("Video", in: "Firefox", at: 180, position: 0)), at: start.addingTimeInterval(180))
        XCTAssertEqual(listens(session.tick(at: start.addingTimeInterval(400))), 1)
        let resumed = session.handle(.trackStarted(play("Song", in: "Spotify", at: 400, position: 180)), at: start.addingTimeInterval(400))
        XCTAssertEqual(listens(resumed + session.tick(at: start.addingTimeInterval(500))), 0)

        // A month later it is another play, even if first seen halfway.
        let month: TimeInterval = 30 * 24 * 60 * 60
        let later = session.handle(.trackStarted(play("Song", in: "Spotify", at: month, position: 180)), at: start.addingTimeInterval(month))
        XCTAssertEqual(listens(later), 1)
    }

    func testAPlayerClosedWithoutNoticeEndsItsTrack() {
        var normalizer = PlayerSnapshotNormalizer()
        _ = normalizer.events(for: PlayerSnapshot(status: .playing, player: "spotify", artist: "A", title: "Song", duration: 200))
        XCTAssertTrue(normalizer.checkActivePlayer(isStillPlaying: { _ in false }).isEmpty)
        _ = normalizer.events(for: PlayerSnapshot(status: .paused, player: "vlc", artist: "B", title: "Film", duration: 200))
        XCTAssertTrue(normalizer.checkActivePlayer(isStillPlaying: { _ in true }).isEmpty)
        XCTAssertEqual(normalizer.checkActivePlayer(isStillPlaying: { _ in false }).count, 1)
        XCTAssertTrue(normalizer.checkActivePlayer(isStillPlaying: { _ in false }).isEmpty)
    }

    private func line(status: String = "Playing", player: String = "spotify", title: String = "Song", position: Double = 0) -> String {
        "\(status)\t\(player)\tArtist\t\(title)\t\t200000000\t\(Int(position * 1_000_000))"
    }

    private func track() -> Track {
        Track(title: "Song", artist: "Artist", album: nil, duration: 200, startedAt: t0, sourceApp: "spotify")
    }

    /// Feeds one line per second and then ticks, like the daemon.
    private func listens(
        _ lines: [String],
        from start: Int,
        until end: Int = 0,
        lastListened: [Track] = [],
        isStillPlaying: @escaping (String) -> Bool = { _ in true }
    ) -> [Track] {
        var normalizer = PlayerSnapshotNormalizer()
        var session = DesktopScrobbleSession(lastListened: lastListened)
        var listened: [Track] = []
        for second in start..<max(end, start + lines.count) {
            let now = t0.addingTimeInterval(Double(second))
            var actions: [DesktopScrobbleSession.Action] = []
            if second - start < lines.count, let snapshot = normalizer.snapshot(forLine: lines[second - start]) {
                for event in normalizer.events(for: snapshot, now: now, isStillPlaying: isStillPlaying) {
                    actions += session.handle(event, at: now)
                }
            }
            actions += session.tick(at: now)
            for case let .scrobble(track) in actions {
                _ = track.fingerprint
                listened.append(track)
            }
        }
        return listened
    }

    private func name(_ event: PlayerEvent) -> String {
        switch event {
        case .trackStarted: return "trackStarted"
        case .paused: return "paused"
        case .resumed: return "resumed"
        case .stopped: return "stopped"
        }
    }
}

private final class Recorder {
    private let lock = NSLock()
    private var storage: [String] = []
    var titles: [String] { lock.lock(); defer { lock.unlock() }; return storage }
    func add(_ event: PlayerEvent) {
        guard case let .trackStarted(track) = event else { return }
        lock.lock(); defer { lock.unlock() }
        storage.append(track.title)
    }
}
