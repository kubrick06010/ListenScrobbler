import XCTest
@testable import ListenScrobbler

final class MobileLibraryScanEngineTests: XCTestCase {
    private var stateStore: FakeScanStateStore!
    private var pendingStore: FakePendingStore!
    private var listenBrainz: FakeListenBrainz!

    override func setUp() {
        stateStore = FakeScanStateStore()
        pendingStore = FakePendingStore()
        listenBrainz = FakeListenBrainz()
    }

    func testFirstScanCreatesBaselineWithoutSubmittingHistory() async throws {
        let current = ["1": snapshot(playCount: 12, lastPlayedAt: at(200))]

        let result = try await engine().scan(current: current, readAt: at(1_000))

        XCTAssertTrue(result.summary.baselineCreated)
        XCTAssertEqual(stateStore.state?.snapshots, current)
        XCTAssertEqual(stateStore.state?.accountName, "alice")
        XCTAssertEqual(stateStore.state?.trackingSince, at(1_000))
        XCTAssertTrue(listenBrainz.submitted.isEmpty)
        XCTAssertFalse(result.shouldRefreshListens)
    }

    func testBaselineOfAnEmptyLibraryLetsTheFirstSongCount() async throws {
        _ = try await engine().scan(current: [:], readAt: at(1_000))

        let result = try await engine().scan(
            current: ["1": snapshot(playCount: 1, lastPlayedAt: at(5_000))],
            readAt: at(6_000)
        )

        XCTAssertEqual(result.summary.submitted, 1)
    }

    func testNewPlaySubmitsAndAdvancesSnapshot() async throws {
        givenBaseline()
        let current = ["1": snapshot(playCount: 4, lastPlayedAt: at(5_000))]

        let result = try await engine().scan(current: current, readAt: at(6_000))

        XCTAssertEqual(result.summary.detected, 1)
        XCTAssertEqual(result.summary.submitted, 1)
        XCTAssertEqual(result.summary.undatedPlays, 1)
        XCTAssertEqual(stateStore.state?.snapshots, current)
        XCTAssertEqual(stateStore.state?.lastScanAt, at(6_000))
        XCTAssertEqual(stateStore.state?.trackingSince, at(1_000))
        XCTAssertTrue(pendingStore.items.isEmpty)
        XCTAssertEqual(listenBrainz.submitted.map(\.listenedAt), [at(5_000)])
        XCTAssertTrue(result.shouldRefreshListens)
    }

    func testFailedPlayStaysPendingAndIsSubmittedOnceByTheNextScan() async throws {
        givenBaseline()
        let current = ["1": snapshot(playCount: 3, lastPlayedAt: at(5_000))]
        listenBrainz.submitError = { _ in TestSubmitError.offline }

        let failed = try await engine().scan(current: current, readAt: at(6_000))

        XCTAssertEqual(failed.summary.failed, 1)
        XCTAssertEqual(failed.summary.pending, 1)
        XCTAssertEqual(failed.lastError, TestSubmitError.offline.localizedDescription)
        XCTAssertEqual(pendingStore.items.map(\.attempts), [1])
        XCTAssertEqual(pendingStore.items.map(\.accountName), ["alice"])

        listenBrainz.submitError = nil
        let second = try await engine().scan(current: current, readAt: at(7_000))

        XCTAssertEqual(second.summary.detected, 0)
        XCTAssertEqual(second.summary.retried, 1)
        XCTAssertEqual(second.summary.retrySubmitted, 1)
        XCTAssertTrue(pendingStore.items.isEmpty)
        XCTAssertEqual(listenBrainz.submitted.count, 1)
    }

    func testRetryFailureKeepsTheItemAndExplainsItself() async throws {
        givenBaseline()
        pendingStore.items = [pending("Track", listenedAt: 5_000, attempts: 1)]
        listenBrainz.submitError = { _ in TestSubmitError.offline }

        let result = try await engine().retryPending()

        XCTAssertEqual(result.summary.retryFailed, 1)
        XCTAssertEqual(pendingStore.items.map(\.attempts), [2])
        XCTAssertEqual(
            result.summary.message,
            AppLocalization.localizedStringWithFormat(AppLocalization.string("Submitted %d pending plays. %d still pending retry."), 0, 1)
        )
    }

    // MARK: Interruptions

    func testPlayIsQueuedAndTheBaselineMovedBeforeAnythingIsSent() async throws {
        givenBaseline()
        let current = ["1": snapshot(playCount: 3, lastPlayedAt: at(5_000))]
        var queuedAtSubmission = 0
        var baselineAtSubmission: [String: MobileLibraryItemSnapshot]?
        listenBrainz.onSubmit = {
            queuedAtSubmission = self.pendingStore.items.count
            baselineAtSubmission = self.stateStore.state?.snapshots
        }

        _ = try await engine().scan(current: current, readAt: at(6_000))

        XCTAssertEqual(queuedAtSubmission, 1, "A crash while sending must not lose the play.")
        XCTAssertEqual(baselineAtSubmission, current, "A crash while sending must not detect it twice.")
    }

    func testRelaunchAfterACrashBetweenQueueAndBaselineSendsOnce() async throws {
        // Given a run that queued the play and died before saving the baseline.
        givenBaseline()
        let baseline = stateStore.state
        let current = ["1": snapshot(playCount: 3, lastPlayedAt: at(5_000))]
        listenBrainz.submitError = { _ in TestSubmitError.offline }
        _ = try await engine().scan(current: current, readAt: at(6_000))
        stateStore.state = baseline
        listenBrainz.submitError = nil

        _ = try await engine().scan(current: current, readAt: at(7_000))

        XCTAssertEqual(listenBrainz.submitted.count, 1)
        XCTAssertTrue(pendingStore.items.isEmpty)
    }

    func testRelaunchAfterACrashBetweenSendingAndDequeuingDoesNotSendAgain() async throws {
        // Given a play ListenBrainz has, still queued because the app died.
        givenBaseline()
        pendingStore.items = [pending("Track", listenedAt: 5_000)]
        listenBrainz.history = [listen("Track", at: 4_820)]

        let result = try await engine().retryPending()

        XCTAssertTrue(listenBrainz.submitted.isEmpty)
        XCTAssertTrue(pendingStore.items.isEmpty)
        XCTAssertEqual(result.summary.alreadySubmitted, 1)
        XCTAssertEqual(result.summary.pending, 0)
    }

    func testNothingIsSentWhenTheBaselineCannotBeSaved() async throws {
        givenBaseline()
        stateStore.saveError = TestSubmitError.offline

        do {
            _ = try await engine().scan(
                current: ["1": snapshot(playCount: 3, lastPlayedAt: at(5_000))],
                readAt: at(6_000)
            )
            XCTFail("Expected the scan to report the failure")
        } catch {
            XCTAssertTrue(listenBrainz.submitted.isEmpty)
            XCTAssertTrue(pendingStore.items.isEmpty, "The next scan finds the play again.")
        }
    }

    func testUnreadableQueueStopsTheScan() async {
        givenBaseline()
        let baseline = stateStore.state
        pendingStore.loadError = TestSubmitError.offline

        do {
            _ = try await engine().scan(
                current: ["1": snapshot(playCount: 3, lastPlayedAt: at(5_000))],
                readAt: at(6_000)
            )
            XCTFail("Expected the scan to report the failure")
        } catch {
            XCTAssertEqual(stateStore.state, baseline)
            XCTAssertTrue(listenBrainz.submitted.isEmpty)
        }
    }

    // MARK: Accounts

    func testPendingListensOfAnotherAccountAreNeitherSentNorDeleted() async throws {
        givenBaseline()
        let other = pending("Theirs", listenedAt: 5_000, account: "alice")
        let unknown = pending("Unknown", listenedAt: 5_000, account: nil)
        pendingStore.items = [other, unknown, pending("Mine", listenedAt: 5_000, account: "bob")]

        let result = try await engine(account: "bob").retryPending()

        XCTAssertEqual(listenBrainz.submitted.map(\.title), ["Mine"])
        XCTAssertEqual(pendingStore.items, [other, unknown])
        XCTAssertEqual(result.summary.pending, 0)
    }

    func testAnotherAccountStartsWithItsOwnBaseline() async throws {
        givenBaseline()
        let current = ["1": snapshot(playCount: 9, lastPlayedAt: at(5_000))]

        let result = try await engine(account: "bob").scan(current: current, readAt: at(6_000))

        XCTAssertTrue(result.summary.baselineCreated)
        XCTAssertTrue(listenBrainz.submitted.isEmpty, "Those plays were made while alice was connected.")
        XCTAssertEqual(stateStore.state?.accountName, "bob")
    }

    // MARK: Failures

    func testARefusedListenDoesNotBlockTheOthers() async throws {
        givenBaseline()
        pendingStore.items = [pending("Refused", listenedAt: 3_000), pending("Good", listenedAt: 5_000)]
        listenBrainz.submitError = { $0.title == "Refused" ? ListenBrainzError.api(message: "Invalid listen") : nil }

        _ = try await engine().retryPending()

        XCTAssertEqual(listenBrainz.submitted.map(\.title), ["Good"])
        XCTAssertEqual(pendingStore.items.map(\.candidate.title), ["Refused"])
    }

    func testAListenRefusedForGoodIsKeptButNotSentAgain() async throws {
        givenBaseline()
        pendingStore.items = [pending("Refused", listenedAt: 3_000)]
        listenBrainz.submitError = { _ in MobileListeningError.listenRefused("Invalid listen") }

        _ = try await engine().retryPending()
        _ = try await engine().retryPending()

        XCTAssertEqual(listenBrainz.attempted, ["Refused"])
        XCTAssertEqual(pendingStore.items.map(\.lastError), ["Invalid listen"])
    }

    func testAConnectionFailureEndsThePassAndTheFailedItemWaitsBehindTheOthers() async throws {
        // Given two listens and a server that drops the connection on the first.
        givenBaseline()
        pendingStore.items = [pending("First", listenedAt: 3_000), pending("Second", listenedAt: 5_000)]
        listenBrainz.submitError = { _ in ListenBrainzError.transport(message: "timed out") }

        _ = try await engine().retryPending()
        XCTAssertEqual(listenBrainz.attempted, ["First"], "The others would only time out as well.")

        // Then one that fails every time cannot hold up the queue.
        _ = try await engine().retryPending()
        XCTAssertEqual(listenBrainz.attempted, ["First", "Second"])
    }

    // MARK: Duplicates

    func testPlayAlreadySentByTheMacAppIsSkipped() async throws {
        givenBaseline()
        // The Mac reports the start of the play, the library its end.
        listenBrainz.history = [listen("TRACK ", at: 4_815)]

        let result = try await engine().scan(
            current: ["1": snapshot(playCount: 3, lastPlayedAt: at(5_000))],
            readAt: at(6_000)
        )

        XCTAssertTrue(listenBrainz.submitted.isEmpty)
        XCTAssertEqual(result.summary.alreadySubmitted, 1)
        XCTAssertEqual(result.summary.failed, 0)
    }

    func testAnEarlierPlayOfTheSameSongIsNotADuplicate() async throws {
        givenBaseline()
        // Given the same 180 second song played twice in a row.
        listenBrainz.history = [listen("Track", at: 4_640)]

        _ = try await engine().scan(
            current: ["1": snapshot(playCount: 3, lastPlayedAt: at(5_000))],
            readAt: at(6_000)
        )

        XCTAssertEqual(listenBrainz.submitted.count, 1)
    }

    func testAFailedDuplicateCheckKeepsEverythingPending() async throws {
        givenBaseline()
        listenBrainz.historyError = TestSubmitError.offline

        let result = try await engine().scan(
            current: ["1": snapshot(playCount: 3, lastPlayedAt: at(5_000))],
            readAt: at(6_000)
        )

        XCTAssertTrue(listenBrainz.submitted.isEmpty)
        XCTAssertEqual(pendingStore.items.count, 1)
        XCTAssertEqual(result.summary.failed, 1)
        XCTAssertEqual(result.lastError, TestSubmitError.offline.localizedDescription)
    }

    func testAPlayOlderThanTheReturnedHistoryIsLookedUpByItsTime() async throws {
        givenBaseline()
        pendingStore.items = [pending("Sent", listenedAt: 2_000), pending("Old", listenedAt: 3_000), pending("Recent", listenedAt: 5_000)]
        listenBrainz.completeSince = at(4_000)
        listenBrainz.olderHistory = [listen("Sent", at: 2_000)]

        let result = try await engine().retryPending()

        XCTAssertEqual(Set(listenBrainz.submitted.map(\.title)), ["Old", "Recent"])
        XCTAssertEqual(listenBrainz.periods.count, 2)
        XCTAssertEqual(result.summary.alreadySubmitted, 1)
        XCTAssertTrue(pendingStore.items.isEmpty)
    }

    func testAPlayThatCannotBeLookedUpStaysPending() async throws {
        givenBaseline()
        pendingStore.items = [pending("Old", listenedAt: 3_000), pending("Recent", listenedAt: 5_000)]
        listenBrainz.completeSince = at(4_000)
        listenBrainz.periodError = MobileListeningError.historyUnavailable

        _ = try await engine().retryPending()

        XCTAssertEqual(listenBrainz.submitted.map(\.title), ["Recent"])
        XCTAssertEqual(pendingStore.items.map(\.candidate.title), ["Old"])
    }

    // MARK: State file

    func testStateStoreMovesTheLegacyBaselineOutOfUserDefaults() throws {
        try withStateStore { store, defaults, _ in
            let snapshots = ["1": snapshot(playCount: 2, lastPlayedAt: at(100))]
            defaults.set(try JSONEncoder().encode(snapshots), forKey: MobileLibraryScanStateStore.legacySnapshotsKey)
            defaults.set(at(900) as Any?, forKey: MobileLibraryScanStateStore.legacyLastScanAtKey)

            try store.migrateLegacyData(accountName: "alice")

            XCTAssertEqual(
                try store.load(),
                MobileLibraryScanState(
                    accountName: "alice",
                    trackingSince: at(900),
                    lastScanAt: at(900),
                    snapshots: snapshots
                )
            )
            XCTAssertNil(defaults.data(forKey: MobileLibraryScanStateStore.legacySnapshotsKey))
        }
    }

    func testLegacyBaselineNeverReplacesANewerFile() throws {
        try withStateStore { store, defaults, _ in
            let state = MobileLibraryScanState(accountName: "alice", trackingSince: at(1), lastScanAt: at(2), snapshots: [:])
            try store.save(state)
            defaults.set(try JSONEncoder().encode(["1": snapshot(playCount: 2, lastPlayedAt: nil)]), forKey: MobileLibraryScanStateStore.legacySnapshotsKey)

            try store.migrateLegacyData(accountName: "bob")

            XCTAssertEqual(try store.load(), state)
        }
    }

    func testUnreadableStateIsKeptAsideAndStartsANewBaseline() throws {
        try withStateStore { store, _, directory in
            try store.save(MobileLibraryScanState(accountName: "alice", trackingSince: at(1), lastScanAt: at(2), snapshots: [:]))
            let file = directory.appendingPathComponent("music-library-scan.json")
            try Data("damaged".utf8).write(to: file)

            XCTAssertNil(try store.load())

            let copies = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            XCTAssertEqual(copies.filter { $0.contains("unreadable") }.count, 1)
        }
    }

    // MARK: Helpers

    /// Song "1", played twice, as seen by the scan at 2000; tracking since 1000.
    private func givenBaseline() {
        stateStore.state = MobileLibraryScanState(
            accountName: "alice",
            trackingSince: at(1_000),
            lastScanAt: at(2_000),
            snapshots: ["1": snapshot(playCount: 2, lastPlayedAt: at(100))]
        )
    }

    private func engine(account: String = "alice") -> MobileLibraryScanEngine {
        MobileLibraryScanEngine(
            accountName: account,
            stateStore: stateStore,
            pendingStore: pendingStore,
            history: { [listenBrainz] _ in try listenBrainz!.fetchHistory() },
            historyDuring: { [listenBrainz] in try listenBrainz!.fetchHistory(during: $0) },
            submit: { [listenBrainz] in try listenBrainz!.submit($0) }
        )
    }

    private func withStateStore(
        _ body: (MobileLibraryScanStateStore, UserDefaults, URL) throws -> Void
    ) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MobileScanStateTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let defaults = InMemoryUserDefaults.make()
        try body(MobileLibraryScanStateStore(directory: directory, defaults: defaults), defaults, directory)
    }

    private func at(_ seconds: TimeInterval) -> Date {
        Date(timeIntervalSince1970: seconds)
    }

    private func pending(
        _ title: String,
        listenedAt: TimeInterval,
        account: String? = "alice",
        attempts: Int = 0
    ) -> MobilePendingScrobble {
        MobilePendingScrobble(
            libraryItemID: title,
            candidate: MobileScrobbleCandidate(
                title: title,
                artist: "Artist",
                album: "Album",
                duration: 180,
                listenedAt: at(listenedAt),
                source: "Music Library"
            ),
            accountName: account,
            attempts: attempts,
            createdAt: at(listenedAt),
            updatedAt: at(listenedAt)
        )
    }

    private func listen(_ title: String, at seconds: TimeInterval) -> MobileListenSummary {
        MobileListenSummary(
            id: title,
            trackName: title,
            artistName: "Artist",
            releaseName: nil,
            listenedAt: at(seconds),
            recordingMBID: nil,
            recordingMSID: nil,
            artistMBID: nil,
            releaseMBID: nil
        )
    }

    private func snapshot(playCount: Int, lastPlayedAt: Date?) -> MobileLibraryItemSnapshot {
        MobileLibraryItemSnapshot(
            playCount: playCount,
            lastPlayedAt: lastPlayedAt,
            title: "Track",
            artist: "Artist",
            album: "Album",
            duration: 180
        )
    }
}

private final class FakeListenBrainz {
    var history: [MobileListenSummary] = []
    var completeSince = Date.distantPast
    var historyError: Error?
    var olderHistory: [MobileListenSummary] = []
    var periodError: Error?
    private(set) var periods: [ClosedRange<Date>] = []
    var submitError: ((MobileScrobbleCandidate) -> Error?)?
    var onSubmit: (() -> Void)?
    private(set) var attempted: [String] = []
    private(set) var submitted: [MobileScrobbleCandidate] = []

    func fetchHistory() throws -> MobileSubmittedHistory {
        if let historyError { throw historyError }
        return MobileSubmittedHistory(listens: history, completeSince: completeSince)
    }

    func fetchHistory(during period: ClosedRange<Date>) throws -> MobileSubmittedHistory {
        periods.append(period)
        if let periodError { throw periodError }
        return MobileSubmittedHistory(
            listens: olderHistory.filter { $0.listenedAt.map(period.contains) ?? false },
            completeSince: period.lowerBound
        )
    }

    func submit(_ candidate: MobileScrobbleCandidate) throws {
        onSubmit?()
        attempted.append(candidate.title)
        if let error = submitError?(candidate) { throw error }
        submitted.append(candidate)
    }
}

private final class FakeScanStateStore: MobileLibraryScanStateStoring {
    var state: MobileLibraryScanState?
    var saveError: Error?

    func load() throws -> MobileLibraryScanState? { state }

    func save(_ state: MobileLibraryScanState) throws {
        if let saveError { throw saveError }
        self.state = state
    }

    func remove() throws { state = nil }
}

final class FakePendingStore: MobilePendingScrobbleStoring {
    var items: [MobilePendingScrobble] = []
    var loadError: Error?

    func load() throws -> [MobilePendingScrobble] {
        if let loadError { throw loadError }
        return items
    }

    func save(_ pending: [MobilePendingScrobble]) throws { items = pending }
}

private enum TestSubmitError: LocalizedError {
    case offline

    var errorDescription: String? {
        "Network offline"
    }
}
