import XCTest
@testable import ListenScrobbler

final class PlayerSnapshotTests: XCTestCase {
    func testParsesPlayerctlLine() throws {
        let snapshot = try XCTUnwrap(PlayerSnapshot(line: "Playing\tspotify\tDaft Punk\tInstant Crush\tRandom Access Memories\t337000000\t12000000\n"))
        XCTAssertEqual(snapshot.status, .playing)
        XCTAssertEqual(snapshot.player, "spotify")
        XCTAssertEqual(snapshot.artist, "Daft Punk")
        XCTAssertEqual(snapshot.title, "Instant Crush")
        XCTAssertEqual(snapshot.album, "Random Access Memories")
        XCTAssertEqual(snapshot.duration, 337, accuracy: 0.001)
        XCTAssertEqual(snapshot.position ?? -1, 12, accuracy: 0.001)
    }

    func testToleratesMissingOptionalFieldsAndWindowsLineEndings() throws {
        let snapshot = try XCTUnwrap(PlayerSnapshot(line: "paused\tvlc\tArtist\tTitle\t\t\t\r\n"))
        XCTAssertEqual(snapshot.status, .paused)
        XCTAssertNil(snapshot.album)
        XCTAssertEqual(snapshot.duration, 0)
        XCTAssertNil(snapshot.position)
    }

    func testRejectsGarbage() {
        XCTAssertNil(PlayerSnapshot(line: "Playing"))
        XCTAssertNil(PlayerSnapshot(line: "No players found"))
        XCTAssertNil(PlayerSnapshot(line: "Buffering\tx\ta\tb"))
    }
}

final class PlayerSnapshotNormalizerTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    private func snapshot(_ status: PlayerSnapshot.Status, player: String = "spotify", title: String = "Song", position: TimeInterval? = nil) -> PlayerSnapshot {
        PlayerSnapshot(status: status, player: player, artist: "Artist", title: title, duration: 200, position: position)
    }

    func testTrackStartBackdatesByPositionAndUsesDisplayName() throws {
        var normalizer = PlayerSnapshotNormalizer(displayName: { $0 == "spotify" ? "Spotify" : $0 })
        let events = normalizer.events(for: snapshot(.playing, position: 50), now: now)
        guard case let .trackStarted(track)? = events.first else { return XCTFail("expected trackStarted") }
        XCTAssertEqual(track.startedAt, now.addingTimeInterval(-50))
        XCTAssertEqual(track.sourceApp, "Spotify")
        XCTAssertEqual(track.sourceMetadata?.mediaPlayer, "Spotify")
    }

    func testRepeatedSnapshotsDoNotRestartTheTrack() {
        var normalizer = PlayerSnapshotNormalizer()
        XCTAssertEqual(normalizer.events(for: snapshot(.playing), now: now).count, 1)
        XCTAssertTrue(normalizer.events(for: snapshot(.playing, position: 5), now: now).isEmpty)
    }

    func testPauseResumeAndStop() {
        var normalizer = PlayerSnapshotNormalizer()
        _ = normalizer.events(for: snapshot(.playing), now: now)
        XCTAssertEqual(describe(normalizer.events(for: snapshot(.paused), now: now)), ["paused"])
        XCTAssertEqual(describe(normalizer.events(for: snapshot(.playing), now: now)), ["resumed"])
        XCTAssertEqual(describe(normalizer.events(for: snapshot(.stopped), now: now)), ["stopped"])
        XCTAssertTrue(normalizer.events(for: snapshot(.stopped), now: now).isEmpty)
    }

    func testOtherPlayerPausingDoesNotInterruptActivePlayer() {
        var normalizer = PlayerSnapshotNormalizer()
        _ = normalizer.events(for: snapshot(.playing, player: "spotify"), now: now)
        XCTAssertTrue(normalizer.events(for: snapshot(.paused, player: "firefox", title: "Video"), now: now).isEmpty)
        XCTAssertTrue(normalizer.events(for: snapshot(.stopped, player: "firefox", title: "Video"), now: now).isEmpty)
        XCTAssertEqual(describe(normalizer.events(for: snapshot(.playing, player: "vlc", title: "Other"), now: now)), ["trackStarted"])
    }

    private func describe(_ events: [PlayerEvent]) -> [String] {
        events.map {
            switch $0 {
            case .trackStarted: return "trackStarted"
            case .paused: return "paused"
            case .resumed: return "resumed"
            case .stopped: return "stopped"
            }
        }
    }
}

final class DesktopScrobbleSessionTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    private func track(duration: TimeInterval = 200, startedAt: Date? = nil) -> Track {
        Track(title: "Song", artist: "Artist", album: nil, duration: duration, startedAt: startedAt ?? t0)
    }

    private func scrobbles(_ actions: [DesktopScrobbleSession.Action]) -> Int {
        actions.filter { if case .scrobble = $0 { return true } else { return false } }.count
    }

    func testThresholdMatchesMacPolicy() {
        XCTAssertEqual(DesktopScrobbleSession.threshold(for: track(duration: 200)), 100)
        XCTAssertEqual(DesktopScrobbleSession.threshold(for: track(duration: 40)), 30)
        XCTAssertEqual(DesktopScrobbleSession.threshold(for: track(duration: 900)), 240)
    }

    func testScrobblesOnceAfterThreshold() {
        var session = DesktopScrobbleSession()
        let song = track()
        XCTAssertEqual(session.handle(.trackStarted(song), at: t0), [.nowPlaying(song)])
        XCTAssertEqual(scrobbles(session.tick(at: t0.addingTimeInterval(99))), 0)
        XCTAssertEqual(scrobbles(session.tick(at: t0.addingTimeInterval(100))), 1)
        XCTAssertEqual(scrobbles(session.tick(at: t0.addingTimeInterval(150))), 0)
    }

    func testPausedTimeDoesNotCount() {
        var session = DesktopScrobbleSession()
        _ = session.handle(.trackStarted(track()), at: t0)
        _ = session.handle(.paused, at: t0.addingTimeInterval(60))
        XCTAssertEqual(scrobbles(session.tick(at: t0.addingTimeInterval(500))), 0)
        _ = session.handle(.resumed, at: t0.addingTimeInterval(500))
        XCTAssertEqual(scrobbles(session.tick(at: t0.addingTimeInterval(539))), 0)
        XCTAssertEqual(scrobbles(session.tick(at: t0.addingTimeInterval(540))), 1)
    }

    func testTrackAlreadyPlayingAtStartupKeepsProgress() {
        var session = DesktopScrobbleSession()
        let actions = session.handle(.trackStarted(track(startedAt: t0.addingTimeInterval(-120))), at: t0)
        XCTAssertEqual(scrobbles(actions), 1)
    }

    func testSkippingEarlyDoesNotScrobble() {
        var session = DesktopScrobbleSession()
        _ = session.handle(.trackStarted(track()), at: t0)
        let next = Track(title: "Next", artist: "Artist", album: nil, duration: 200, startedAt: t0.addingTimeInterval(20))
        XCTAssertEqual(scrobbles(session.handle(.trackStarted(next), at: t0.addingTimeInterval(20))), 0)
        XCTAssertEqual(scrobbles(session.handle(.stopped, at: t0.addingTimeInterval(40))), 0)
    }

    func testShortTracksAreNeverScrobbled() {
        var session = DesktopScrobbleSession()
        _ = session.handle(.trackStarted(track(duration: 20)), at: t0)
        XCTAssertEqual(scrobbles(session.tick(at: t0.addingTimeInterval(1000))), 0)
    }
}

final class LinuxMPRISSourceTests: XCTestCase {
    func testDisplayNamesStripMPRISInstanceSuffix() {
        XCTAssertEqual(LinuxMPRISSource.displayName(forPlayer: "spotify"), "Spotify")
        XCTAssertEqual(LinuxMPRISSource.displayName(forPlayer: "firefox.instance_2_45"), "Firefox")
        XCTAssertEqual(LinuxMPRISSource.displayName(forPlayer: "somethingnew"), "Somethingnew")
    }

#if !os(Windows)
    func testAsksPlayerctlWhetherThePlayerStillPlays() throws {
        let playerctl = FileManager.default.temporaryDirectory.appendingPathComponent("playerctl-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: playerctl) }
        let script = """
        #!/bin/sh
        [ "$1 $3" = "--all-players status" ] || exit 2
        case "$2" in
          --player=spotify) echo Paused; echo Playing ;;
          --player=vlc) echo Paused ;;
          *) echo "No players found" >&2; exit 1 ;;
        esac
        """
        try Data(script.utf8).write(to: playerctl)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: playerctl.path)
        let source = try XCTUnwrap(LinuxMPRISSource.make(playerctl: playerctl))

        XCTAssertTrue(source.isStillPlaying("spotify"))
        XCTAssertFalse(source.isStillPlaying("vlc"))
        XCTAssertFalse(source.isStillPlaying("closed; echo Playing"))
    }
#endif

    func testFormatEmitsSharedSnapshotFields() {
        XCTAssertEqual(LinuxMPRISSource.format.split(separator: "\t").count, 7)
    }
}
