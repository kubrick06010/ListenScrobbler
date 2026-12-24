import XCTest
@testable import ListenScrobbler

final class MobileLibraryScrobbleDifferTests: XCTestCase {
    func testNewerPlayCreatesACandidateWithItsStartTime() throws {
        let previous = ["1": snapshot(playCount: 5, lastPlayedAt: at(100))]
        let current = [
            "1": snapshot(
                playCount: 6,
                lastPlayedAt: at(5_000),
                title: "Sketch for Summer",
                artist: "The Durutti Column",
                album: "The Return of the Durutti Column",
                duration: 900
            )
        ]

        let changes = changes(previous, current)

        let delta = try XCTUnwrap(changes.deltas.first)
        XCTAssertEqual(delta.id, "1")
        XCTAssertEqual(delta.candidate.title, "Sketch for Summer")
        XCTAssertEqual(delta.candidate.artist, "The Durutti Column")
        XCTAssertEqual(delta.candidate.album, "The Return of the Durutti Column")
        XCTAssertEqual(delta.candidate.duration, 900)
        XCTAssertEqual(delta.candidate.listenedAt, at(5_000))
        XCTAssertEqual(delta.candidate.startedAt, at(4_100), "ListenBrainz wants the start, even of a long track.")
        XCTAssertEqual(delta.candidate.source, "Music Library")
        XCTAssertEqual(changes.undatedPlays, 0)
        XCTAssertEqual(changes.snapshots, current)
    }

    func testSeveralPlaysYieldTheOneWithADateAndCountTheRest() {
        // Given a song played three more times between two scans.
        let previous = ["1": snapshot(playCount: 1, lastPlayedAt: at(100))]
        let current = ["1": snapshot(playCount: 4, lastPlayedAt: at(5_000))]

        let changes = changes(previous, current)

        // Then only the play iOS has a date for is submitted.
        XCTAssertEqual(changes.deltas.map(\.candidate.listenedAt), [at(5_000)])
        XCTAssertEqual(changes.undatedPlays, 2)
        XCTAssertTrue(self.changes(changes.snapshots, current).deltas.isEmpty)
        XCTAssertEqual(self.changes(changes.snapshots, current).undatedPlays, 0)
    }

    func testSongAddedSinceTheLastScanYieldsAPlayFromAfterThatScan() {
        let current = ["new": snapshot(playCount: 3, lastPlayedAt: at(5_000))]

        let changes = changes(["1": snapshot(playCount: 0, lastPlayedAt: nil)], current)

        XCTAssertEqual(changes.deltas.map(\.candidate.listenedAt), [at(5_000)])
        XCTAssertEqual(changes.undatedPlays, 0, "Its earlier plays may be older than the first scan.")
        XCTAssertEqual(changes.snapshots["new"], current["new"])
    }

    func testSongAddedWithOldPlaysOnlyJoinsTheBaseline() {
        // Given a song synced to the phone with plays from before the last scan.
        let current = ["new": snapshot(playCount: 12, lastPlayedAt: at(1_500))]

        let changes = changes([:], current)

        XCTAssertTrue(changes.deltas.isEmpty)
        XCTAssertEqual(changes.snapshots, current)
    }

    func testPlaysFromBeforeTrackingBeganAreNeverSubmitted() {
        // Given a count another device synced late, dated before the first scan.
        let previous = ["1": snapshot(playCount: 5, lastPlayedAt: at(100))]
        let current = ["1": snapshot(playCount: 8, lastPlayedAt: at(900))]

        let changes = changes(previous, current)

        XCTAssertTrue(changes.deltas.isEmpty)
        XCTAssertEqual(changes.undatedPlays, 0)
        XCTAssertEqual(changes.snapshots, current)
    }

    func testLateSyncedPlayFromBetweenTheScansIsSubmitted() {
        let previous = ["1": snapshot(playCount: 5, lastPlayedAt: at(100))]
        let current = ["1": snapshot(playCount: 6, lastPlayedAt: at(1_500))]

        XCTAssertEqual(changes(previous, current).deltas.count, 1)
    }

    func testCountWithoutANewerDateWaitsForTheDate() {
        let previous = ["1": snapshot(playCount: 5, lastPlayedAt: at(100))]
        let undated = ["1": snapshot(playCount: 6, lastPlayedAt: at(100))]

        let first = changes(previous, undated)
        XCTAssertTrue(first.deltas.isEmpty)
        XCTAssertEqual(first.snapshots, previous)

        let second = changes(first.snapshots, ["1": snapshot(playCount: 6, lastPlayedAt: at(5_000))])
        XCTAssertEqual(second.deltas.count, 1)
    }

    func testLowerCountBecomesTheNewBaseline() {
        // Given a library whose counts were reset.
        let previous = ["1": snapshot(playCount: 50, lastPlayedAt: at(100))]
        let reset = ["1": snapshot(playCount: 0, lastPlayedAt: nil)]

        let first = changes(previous, reset)
        XCTAssertTrue(first.deltas.isEmpty)

        // Then the next play counts without having to pass 50 again.
        let second = changes(first.snapshots, ["1": snapshot(playCount: 1, lastPlayedAt: at(5_000))])
        XCTAssertEqual(second.deltas.count, 1)
    }

    func testMissingTitleOrArtistDoesNotCreateCandidate() {
        let previous = [
            "1": snapshot(playCount: 5, lastPlayedAt: at(100)),
            "2": snapshot(playCount: 5, lastPlayedAt: at(100))
        ]
        let current = [
            "1": snapshot(playCount: 6, lastPlayedAt: at(5_000), title: "", artist: "Artist"),
            "2": snapshot(playCount: 6, lastPlayedAt: at(5_000), title: "Track", artist: " ")
        ]

        XCTAssertTrue(changes(previous, current).deltas.isEmpty)
    }

    func testUnchangedPlayCountDoesNotCreateCandidate() {
        let previous = ["1": snapshot(playCount: 5, lastPlayedAt: at(100))]
        let current = ["1": snapshot(playCount: 5, lastPlayedAt: at(5_000))]

        XCTAssertTrue(changes(previous, current).deltas.isEmpty)
    }

    /// Scanning began at 1000 and the last scan was at 2000.
    private func changes(
        _ previous: [String: MobileLibraryItemSnapshot],
        _ current: [String: MobileLibraryItemSnapshot]
    ) -> MobileLibraryChanges {
        MobileLibraryScrobbleDiffer.changes(
            since: MobileLibraryScanState(
                accountName: "alice",
                trackingSince: at(1_000),
                lastScanAt: at(2_000),
                snapshots: previous
            ),
            current: current
        )
    }

    private func at(_ seconds: TimeInterval) -> Date {
        Date(timeIntervalSince1970: seconds)
    }

    private func snapshot(
        playCount: Int,
        lastPlayedAt: Date?,
        title: String? = "Track",
        artist: String? = "Artist",
        album: String? = "Album",
        duration: TimeInterval = 120
    ) -> MobileLibraryItemSnapshot {
        MobileLibraryItemSnapshot(
            playCount: playCount,
            lastPlayedAt: lastPlayedAt,
            title: title,
            artist: artist,
            album: album,
            duration: duration
        )
    }
}
