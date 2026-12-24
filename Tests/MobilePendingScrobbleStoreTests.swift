import XCTest
@testable import ListenScrobbler

final class MobilePendingScrobbleStoreTests: XCTestCase {
    private var directory: URL!
    private var defaults: UserDefaults!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MobilePendingTests-\(UUID().uuidString)", isDirectory: true)
        defaults = InMemoryUserDefaults.make()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    func testStorePersistsPendingScrobbles() throws {
        let pending = item("library-1", account: "alice")

        try makeStore().save([pending])

        XCTAssertEqual(try makeStore().load(), [pending])
    }

    func testMissingFileIsAnEmptyQueue() throws {
        XCTAssertEqual(try makeStore().load(), [])
    }

    func testLegacyQueueMovesToTheFileForTheConfiguredAccount() throws {
        // Given the queue an earlier version left in UserDefaults, without accounts.
        try defaults.set(legacyData(["One", "Two"]), forKey: MobilePendingScrobbleStore.legacyKey)

        try makeStore().migrateLegacyData(accountName: "alice")

        let migrated = try makeStore().load()
        XCTAssertEqual(migrated.map(\.candidate.title), ["One", "Two"])
        XCTAssertEqual(migrated.map(\.accountName), ["alice", "alice"])
        XCTAssertEqual(migrated.map(\.attempts), [4, 4])
        XCTAssertNil(defaults.data(forKey: MobilePendingScrobbleStore.legacyKey))
    }

    func testInterruptedMigrationDoesNotDuplicateTheQueue() throws {
        // Given a run that wrote the file but died before removing the old key.
        try defaults.set(legacyData(["One"]), forKey: MobilePendingScrobbleStore.legacyKey)
        try makeStore().migrateLegacyData(accountName: "alice")
        try defaults.set(legacyData(["One"]), forKey: MobilePendingScrobbleStore.legacyKey)

        try makeStore().migrateLegacyData(accountName: "alice")

        XCTAssertEqual(try makeStore().load().count, 1)
    }

    func testLegacyQueueWithoutAConfiguredAccountIsKeptButBelongsToNobody() throws {
        try defaults.set(legacyData(["One"]), forKey: MobilePendingScrobbleStore.legacyKey)

        try makeStore().migrateLegacyData(accountName: nil)

        let migrated = try makeStore().load()
        XCTAssertEqual(migrated.count, 1)
        XCTAssertFalse(migrated[0].belongs(to: "alice"))
        XCTAssertFalse(migrated[0].belongs(to: ""))
    }

    func testUnreadableQueueIsCopiedBeforeItCanBeOverwritten() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let damaged = Data("not json".utf8)
        try damaged.write(to: queueURL)

        XCTAssertEqual(try makeStore().load(), [])
        try makeStore().save([item("library-1", account: "alice")])

        XCTAssertEqual(try preservedCopies(), [damaged], "The damaged queue may still hold the user's listens.")
    }

    func testOneDamagedItemDoesNotDiscardTheOthers() throws {
        let good = item("library-1", account: "alice")
        var entries = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode([good])) as? [[String: Any]]
        )
        entries.append(["id": "broken"])
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: entries).write(to: queueURL)

        XCTAssertEqual(try makeStore().load(), [good])
        XCTAssertEqual(try makeStore().load(), [good])
        XCTAssertEqual(try preservedCopies().count, 1, "Repairing once must not leave a copy on every read.")
    }

    func testAFileThatCannotBeOpenedIsAnErrorAndNotAnEmptyQueue() throws {
        // A directory in its place fails like a file locked by data protection.
        try FileManager.default.createDirectory(at: queueURL, withIntermediateDirectories: true)

        XCTAssertThrowsError(try makeStore().load())
    }

    func testRecordingAFailureCountsTheAttempt() {
        var pending = item("library-1", account: "alice")
        let later = Date(timeIntervalSince1970: 200)

        pending.recordFailure("Network unavailable", at: later)
        pending.recordFailure("Still offline", at: later)

        XCTAssertEqual(pending.attempts, 2)
        XCTAssertEqual(pending.lastError, "Still offline")
        XCTAssertEqual(pending.updatedAt, later)
    }

    func testAccountNamesMatchWithoutCase() {
        XCTAssertTrue(item("1", account: "Alice").belongs(to: "alice"))
        XCTAssertFalse(item("1", account: "alice").belongs(to: "bob"))
    }

    private var queueURL: URL {
        directory.appendingPathComponent("pending-listens.json")
    }

    private func makeStore() -> MobilePendingScrobbleStore {
        MobilePendingScrobbleStore(directory: directory, defaults: defaults)
    }

    private func preservedCopies() throws -> [Data] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.contains("unreadable") }
            .map { try Data(contentsOf: $0) }
    }

    private func item(_ libraryItemID: String, account: String?, title: String = "Sketch for Summer") -> MobilePendingScrobble {
        MobilePendingScrobble(
            libraryItemID: libraryItemID,
            candidate: MobileScrobbleCandidate(
                title: title,
                artist: "The Durutti Column",
                album: "The Return of the Durutti Column",
                duration: 180,
                listenedAt: Date(timeIntervalSince1970: 200),
                source: "Music Library"
            ),
            accountName: account,
            createdAt: Date(timeIntervalSince1970: 100),
            updatedAt: Date(timeIntervalSince1970: 100)
        )
    }

    /// The exact shape earlier versions wrote: no account and no start date.
    private func legacyData(_ titles: [String]) throws -> Data {
        try JSONSerialization.data(withJSONObject: titles.map { title in
            [
                "id": MobilePendingScrobble.makeID(
                    libraryItemID: "library-\(title)",
                    candidate: MobileScrobbleCandidate(
                        title: title,
                        artist: "Artist",
                        album: nil,
                        duration: 180,
                        listenedAt: Date(timeIntervalSinceReferenceDate: 200),
                        source: "Music Library"
                    )
                ),
                "libraryItemID": "library-\(title)",
                "candidate": [
                    "title": title,
                    "artist": "Artist",
                    "duration": 180,
                    "listenedAt": 200,
                    "source": "Music Library"
                ] as [String: Any],
                "attempts": 4,
                "lastError": "offline",
                "createdAt": 100,
                "updatedAt": 100
            ] as [String: Any]
        })
    }
}
