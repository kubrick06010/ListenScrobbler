import XCTest
@testable import ListenScrobbler

final class ScrobbleQueueStoreTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ListenScrobblerQueueTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
    }

    func testStoreUsesListenScrobblerPath() {
        let store = ScrobbleQueueStore(fileManager: .default, appSupportRoot: tempRoot)

        XCTAssertTrue(store.queueFileURL.path.contains("/ListenScrobbler/"))
        XCTAssertFalse(store.queueFileURL.path.contains("/LegacyListenScrobbler/"))
    }

    func testMigratesLegacyTrackQueueIntoNewPath() throws {
        let legacyURL = try makeLegacyQueueURL("LegacyOpenScrobbler")
        let track = makeTrack()
        let data = try JSONEncoder().encode([track])
        try data.write(to: legacyURL, options: .atomic)

        let store = ScrobbleQueueStore(fileManager: .default, appSupportRoot: tempRoot)

        XCTAssertEqual(store.loadJobs().count, 1)
        XCTAssertEqual(store.loadJobs().first?.backend, .compatibility)
        XCTAssertEqual(store.loadJobs().first?.track, track)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.queueFileURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyURL.path))
    }

    func testMigratesLegacyJobQueueIntoNewPath() throws {
        let legacyURL = try makeLegacyQueueURL("OpenScrobbler")
        let job = ScrobbleSubmissionJob(backend: .listenBrainz, track: makeTrack())
        let data = try JSONEncoder().encode([job])
        try data.write(to: legacyURL, options: .atomic)

        let store = ScrobbleQueueStore(fileManager: .default, appSupportRoot: tempRoot)

        XCTAssertEqual(store.loadJobs(), [job])
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyURL.path))
    }

    func testQueueRoundTripPreservesTypedCredentialFreeArtwork() throws {
        let artwork = ArtworkResolution(
            url: "https://cdn.example.test/cover.jpg",
            level: .album,
            provider: .discogs,
            sourceURL: "https://www.discogs.com/release/release-1"
        )
        let track = makeTrack().replacingArtworkResolution(artwork)
        let job = ScrobbleSubmissionJob(backend: .listenBrainz, track: track)
        let store = ScrobbleQueueStore(fileManager: .default, appSupportRoot: tempRoot)

        store.saveJobs([job])

        XCTAssertEqual(store.loadJobs().first?.track.artworkResolution, artwork)
        XCTAssertEqual(store.loadJobs().first?.track.artworkResolution?.level, .album)
        XCTAssertEqual(store.loadJobs().first?.track.artworkResolution?.provider, .discogs)
        XCTAssertEqual(store.loadJobs().first?.track.artworkResolution?.sourceURL, artwork.sourceURL)
    }

    func testQueueDropsCredentialedArtworkWhenPersisting() throws {
        let artwork = ArtworkResolution(
            url: "https://api.example.test/private-cover.jpg",
            level: .track,
            provider: .spotify
        )
        let job = ScrobbleSubmissionJob(
            backend: .compatibility,
            track: makeTrack().replacingArtworkResolution(artwork)
        )
        let store = ScrobbleQueueStore(fileManager: .default, appSupportRoot: tempRoot)

        store.saveJobs([job])

        XCTAssertNil(store.loadJobs().first?.track.artworkResolution)
        let persistedData = try Data(contentsOf: store.queueFileURL)
        XCTAssertFalse(String(decoding: persistedData, as: UTF8.self).contains("private-cover.jpg"))
    }

    func testMigrationSkipsDamagedQueueAndRecoversNextValidQueue() throws {
        let damagedURL = try makeLegacyQueueURL("OpenScrobbler")
        let damagedData = Data("[{\"backend\":\"listenBrainz\"".utf8)
        try damagedData.write(to: damagedURL)
        let validURL = try makeLegacyQueueURL("LegacyOpenScrobbler")
        let job = ScrobbleSubmissionJob(backend: .listenBrainz, track: makeTrack(), attempts: 3, lastError: "Offline")
        try JSONEncoder().encode([job]).write(to: validURL)

        let store = ScrobbleQueueStore(appSupportRoot: tempRoot)

        XCTAssertEqual(store.loadJobs(), [job], "Recover the valid queue including retry state.")
        XCTAssertEqual(try Data(contentsOf: damagedURL), damagedData, "Keep damaged data available for recovery.")
        XCTAssertFalse(FileManager.default.fileExists(atPath: validURL.path))
    }

    func testMigrationLeavesUnrecognizedJSONUntouched() throws {
        let legacyURL = try makeLegacyQueueURL("OpenScrobbler")
        let data = Data("{\"unexpected\":[]}".utf8)
        try data.write(to: legacyURL)

        let store = ScrobbleQueueStore(appSupportRoot: tempRoot)

        XCTAssertTrue(store.loadJobs().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.queueFileURL.path))
        XCTAssertEqual(try Data(contentsOf: legacyURL), data)
    }

    func testMigrationNeverOverwritesAnExistingQueue() throws {
        let store = ScrobbleQueueStore(appSupportRoot: tempRoot)
        let currentJob = ScrobbleSubmissionJob(backend: .listenBrainz, track: makeTrack())
        store.saveJobs([currentJob])
        let legacyURL = try makeLegacyQueueURL("OpenScrobbler")
        let legacyData = try JSONEncoder().encode([makeTrack()])
        try legacyData.write(to: legacyURL)

        let reopenedStore = ScrobbleQueueStore(appSupportRoot: tempRoot)

        XCTAssertEqual(reopenedStore.loadJobs(), [currentJob])
        XCTAssertEqual(try Data(contentsOf: legacyURL), legacyData)
    }

    // MARK: - Unreadable content

    func testUnknownEntriesDoNotHideTheRestAndAreKept() throws {
        // Given a queue with an unknown service, a bare legacy track, a null and a damaged entry.
        let store = ScrobbleQueueStore(appSupportRoot: tempRoot)
        let job = ScrobbleSubmissionJob(backend: .listenBrainz, track: makeTrack(), attempts: 2, lastError: "Offline")
        let known = try jsonText(job)
        let unknown = known.replacingOccurrences(of: "\"listenBrainz\"", with: "\"futureService\"")
        let legacy = try jsonText(makeTrack())
        let original = Data("[\(unknown),\(known),null,\(legacy),{\"track\":7}]".utf8)
        try original.write(to: store.queueFileURL)

        // When it is loaded.
        let jobs = store.loadJobs()

        // Then what is understood is there, and the original is kept aside.
        XCTAssertEqual(jobs.map(\.backend), [.listenBrainz, .compatibility])
        XCTAssertEqual(jobs.first, job)
        let kept = try XCTUnwrap(store.storageStatus.unreadableQueueFiles.first)
        XCTAssertEqual(try Data(contentsOf: kept), original)
        XCTAssertEqual(try permissions(of: kept), 0o600)
        XCTAssertEqual(try Data(contentsOf: store.queueFileURL), original, "Loading must not change the queue.")

        // When the app is launched again and the queue is saved.
        let relaunched = ScrobbleQueueStore(appSupportRoot: tempRoot)
        XCTAssertEqual(relaunched.loadJobs().count, 2)
        relaunched.saveJobs(jobs)

        // Then there is still one copy, and it is still reported.
        XCTAssertEqual(relaunched.loadJobs(), jobs)
        XCTAssertEqual(relaunched.storageStatus.unreadableQueueFiles.map(\.lastPathComponent), [kept.lastPathComponent])
        XCTAssertEqual(try Data(contentsOf: kept), original)
        XCTAssertFalse(relaunched.storageStatus.isSavingBlocked)
    }

    func testDamagedFileIsKeptBeforeTheNextSaveReplacesIt() throws {
        let store = ScrobbleQueueStore(appSupportRoot: tempRoot)
        let original = Data(#"[{"backend":"listenBrainz","tra"#.utf8)
        try original.write(to: store.queueFileURL)

        XCTAssertTrue(store.loadJobs().isEmpty)
        store.saveJobs([ScrobbleSubmissionJob(backend: .listenBrainz, track: makeTrack())])

        let kept = try XCTUnwrap(store.storageStatus.unreadableQueueFiles.first)
        XCTAssertEqual(try Data(contentsOf: kept), original)
        XCTAssertEqual(store.loadJobs().count, 1)
    }

    func testFileThatCannotBeReadIsMovedAsideInsteadOfOverwritten() throws {
        // Given a valid queue the app has no permission to read.
        let writer = ScrobbleQueueStore(appSupportRoot: tempRoot)
        writer.saveJobs([ScrobbleSubmissionJob(backend: .listenBrainz, track: makeTrack())])
        let original = try Data(contentsOf: writer.queueFileURL)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: writer.queueFileURL.path)
        let store = ScrobbleQueueStore(appSupportRoot: tempRoot)

        // When it is loaded, it stays where it is, in case the problem goes away.
        XCTAssertTrue(store.loadJobs().isEmpty)
        XCTAssertEqual(store.storageStatus.unreadableQueueFiles, [store.queueFileURL])

        // When a new listen has to be saved.
        let newJob = ScrobbleSubmissionJob(backend: .listenBrainz, track: makeTrack())
        store.saveJobs([newJob])

        XCTAssertEqual(store.loadJobs(), [newJob])
        let kept = try XCTUnwrap(store.storageStatus.unreadableQueueFiles.first)
        XCTAssertNotEqual(kept, store.queueFileURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: kept.path)
        XCTAssertEqual(try Data(contentsOf: kept), original)
    }

    func testNothingIsOverwrittenWhenTheOriginalCannotBeKept() throws {
        // Given a damaged queue in a folder that does not accept new files.
        let store = ScrobbleQueueStore(appSupportRoot: tempRoot)
        let original = Data("damaged".utf8)
        try original.write(to: store.queueFileURL)
        let folder = store.queueFileURL.deletingLastPathComponent().path
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder) }

        XCTAssertTrue(store.loadJobs().isEmpty)
        let job = ScrobbleSubmissionJob(backend: .listenBrainz, track: makeTrack())
        store.saveJobs([job])

        XCTAssertTrue(store.storageStatus.isSavingBlocked)
        XCTAssertEqual(try Data(contentsOf: store.queueFileURL), original)

        // When the folder accepts files again, saving resumes.
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder)
        store.saveJobs([job])
        XCTAssertFalse(store.storageStatus.isSavingBlocked)
        XCTAssertEqual(store.loadJobs(), [job])
    }

    func testQueueWrittenByAnOlderVersionStillLoads() throws {
        // `rejectedAt` did not exist, and unset optionals are not written.
        let store = ScrobbleQueueStore(appSupportRoot: tempRoot)
        let job = ScrobbleSubmissionJob(backend: .listenBrainz, track: makeTrack())
        XCTAssertFalse(try jsonText(job).contains("rejectedAt"))
        var rejected = job
        rejected.rejectedAt = Date(timeIntervalSince1970: 1_700_000_100)

        store.saveJobs([job, rejected])

        XCTAssertEqual(store.loadJobs(), [job, rejected])
        XCTAssertEqual(store.loadJobs().map(\.isRejected), [false, true])
    }

    // MARK: - Permissions

    func testQueueAndAccountsAreOnlyReadableByTheirOwner() throws {
        // Given files written by an older version, readable by everyone.
        let folder = tempRoot.appendingPathComponent("ListenScrobbler", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let queueURL = folder.appendingPathComponent("scrobble-queue.json")
        let accountsURL = folder.appendingPathComponent("accounts.json")
        for url in [queueURL, accountsURL] {
            try Data("[]".utf8).write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        }

        // When the stores open them, and when they write them.
        let queueStore = ScrobbleQueueStore(appSupportRoot: tempRoot)
        let accountsStore = CompatibilitySessionStore(appSupportRoot: tempRoot)
        XCTAssertEqual(try permissions(of: queueURL), 0o600)
        XCTAssertEqual(try permissions(of: accountsURL), 0o600)
        try FileManager.default.removeItem(at: queueURL)
        try FileManager.default.removeItem(at: accountsURL)
        queueStore.saveJobs([])
        accountsStore.save(CompatibilitySession(name: "tester", key: "secret"))

        XCTAssertEqual(try permissions(of: queueURL), 0o600)
        XCTAssertEqual(try permissions(of: accountsURL), 0o600)
        XCTAssertEqual(accountsStore.load()?.key, "secret")
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(),
            ["accounts.json", "counted-listens.json.lock", "scrobble-queue.json"],
            "No temporary files may stay behind."
        )
    }

    // MARK: - Counted listens

    func testTwoCopiesOfTheAppCountAPlaybackOnce() {
        // Given two copies that hear the same notification a second apart.
        let stores = (0..<2).map { _ in ScrobbleQueueStore(appSupportRoot: tempRoot) }
        let claimed = NSLock()
        var claims = 0

        DispatchQueue.concurrentPerform(iterations: 2) { index in
            let track = makeTrack(startedAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(index)))
            if stores[index].claimListen(track, minimumSpacing: 90) {
                claimed.withLock { claims += 1 }
            }
        }

        XCTAssertEqual(claims, 1)
    }

    func testCopiesOfTheAppKeepEachOthersListens() {
        func job(_ title: String) -> ScrobbleSubmissionJob {
            ScrobbleSubmissionJob(backend: .listenBrainz, track: makeTrack(title: title, startedAt: Date(timeIntervalSince1970: 1_700_000_000)))
        }
        func titles() -> [String] { ScrobbleQueueStore(appSupportRoot: tempRoot).loadJobs().map(\.track.title).sorted() }
        let first = ScrobbleQueueStore(appSupportRoot: tempRoot)
        first.saveJobs([job("Shared")])
        let second = ScrobbleQueueStore(appSupportRoot: tempRoot)
        XCTAssertEqual(second.loadJobs().count, 1)

        first.saveJobs([job("Shared"), job("One")])
        second.saveJobs([job("Shared"), job("Two")])
        XCTAssertEqual(titles(), ["One", "Shared", "Two"])

        // Sent by the second copy: it must not come back from the file.
        second.saveJobs([])
        XCTAssertEqual(titles(), ["One"])
        first.saveJobs([])
        XCTAssertEqual(titles(), [])
    }

    func testReplaysOtherTracksAndOtherPlayersAreSeparateListens() {
        let store = ScrobbleQueueStore(appSupportRoot: tempRoot)
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertTrue(store.claimListen(makeTrack(startedAt: start, sourceApp: "Apple Music"), minimumSpacing: 90))

        XCTAssertFalse(store.claimListen(makeTrack(startedAt: start, sourceApp: "iTunes"), minimumSpacing: 90))
        XCTAssertTrue(store.claimListen(makeTrack(startedAt: start, sourceApp: "Spotify"), minimumSpacing: 90))
        XCTAssertTrue(store.claimListen(makeTrack(title: "Other", startedAt: start, sourceApp: "Apple Music"), minimumSpacing: 90))
        XCTAssertTrue(
            store.claimListen(makeTrack(startedAt: start.addingTimeInterval(180), sourceApp: "Apple Music"), minimumSpacing: 90)
        )
    }

    private func jsonText<T: Encodable>(_ value: T) throws -> String {
        String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
    }

    private func permissions(of url: URL) throws -> Int? {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes[.posixPermissions] as? NSNumber)?.intValue
    }

    private func makeLegacyQueueURL(_ directoryName: String) throws -> URL {
        let legacyDir = tempRoot.appendingPathComponent(directoryName, isDirectory: true)
        try FileManager.default.createDirectory(at: legacyDir, withIntermediateDirectories: true)
        return legacyDir.appendingPathComponent("scrobble-queue.json")
    }

    private func makeTrack(
        title: String = "Track",
        startedAt: Date = Date(timeIntervalSince1970: 1_700_000_000),
        sourceApp: String = "Test"
    ) -> Track {
        Track(
            title: title,
            artist: "Artist",
            album: "Album",
            duration: 180,
            startedAt: startedAt,
            sourceApp: sourceApp
        )
    }
}
