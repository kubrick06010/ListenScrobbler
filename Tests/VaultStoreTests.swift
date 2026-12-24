import XCTest
@testable import ListenScrobbler

@MainActor
final class VaultStoreTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ListenScrobblerVaultTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
    }

    func testSharedBundleExportImportMarksRecordsAsImported() throws {
        let files = VaultFileStore(appSupportRoot: tempRoot)
        let sender = SharedMusicVaultStore(username: "sender", files: files)
        let receiver = SharedMusicVaultStore(username: "receiver", files: files)

        let entry = sender.makeEntry(
            kind: .track,
            direction: .sent,
            artist: "Cocteau Twins",
            track: "Cherry-coloured Funk",
            album: nil,
            recipients: ["receiver"],
            sender: nil,
            message: "A pendrive memory.",
            isPublic: false
        )
        sender.add(entry)

        let exportURL = tempRoot.appendingPathComponent("shared.json")
        try sender.export(to: exportURL)
        try receiver.importBundle(from: exportURL)

        XCTAssertEqual(receiver.entries.count, 1)
        XCTAssertEqual(receiver.entries[0].direction, .imported)
        XCTAssertEqual(receiver.entries[0].source, .fileImport)
        XCTAssertEqual(receiver.entries[0].sender, "sender")
        XCTAssertEqual(receiver.entries[0].track, "Cherry-coloured Funk")
    }

    func testObsessionBundleExportImportMarksRecordsAsManualImport() throws {
        let files = VaultFileStore(appSupportRoot: tempRoot)
        let source = ObsessionVaultStore(username: "source", files: files)
        let target = ObsessionVaultStore(username: "target", files: files)

        let entry = source.makeEntry(
            artist: "Portishead",
            track: "The Rip",
            album: "Third",
            note: "The note survives the export.",
            recordingMBID: "recording-mbid-1"
        )
        source.add(entry)

        let exportURL = tempRoot.appendingPathComponent("obsessions.json")
        try source.export(to: exportURL)
        try target.importBundle(from: exportURL)

        XCTAssertEqual(target.entries.count, 1)
        XCTAssertEqual(target.entries[0].source, .manualImport)
        XCTAssertEqual(target.entries[0].artist, "Portishead")
        XCTAssertEqual(target.entries[0].track, "The Rip")
        XCTAssertEqual(target.entries[0].note, "The note survives the export.")
        XCTAssertEqual(target.entries[0].musicBrainzRecordingID, "recording-mbid-1")
    }

    func testSharedVaultExportsAndImportsJSPFWithMusicBrainzMetadata() throws {
        let files = VaultFileStore(appSupportRoot: tempRoot)
        let source = SharedMusicVaultStore(username: "source", files: files)
        let target = SharedMusicVaultStore(username: "target", files: files)

        let entry = source.makeEntry(
            kind: .track,
            direction: .sent,
            artist: "Broadcast",
            track: "Tears in the Typing Pool",
            album: "Tender Buttons",
            recipients: ["target"],
            sender: nil,
            message: "For your twilight playlists.",
            isPublic: true,
            sourceURL: "https://musicbrainz.org/recording/mbid-1",
            imageURL: nil,
            artistMBID: "artist-mbid-1",
            recordingMBID: "mbid-1",
            releaseMBID: "release-mbid-1"
        )
        source.add(entry)

        let exportURL = tempRoot.appendingPathComponent("shared.jspf")
        try source.exportJSPF(to: exportURL, title: "Open Archive Mix")
        try target.importJSPF(from: exportURL)

        XCTAssertEqual(target.entries.count, 1)
        XCTAssertEqual(target.entries[0].track, "Tears in the Typing Pool")
        XCTAssertEqual(target.entries[0].musicBrainzRecordingID, "mbid-1")
        XCTAssertEqual(target.entries[0].musicBrainzArtistID, "artist-mbid-1")
        XCTAssertEqual(target.entries[0].musicBrainzReleaseID, "release-mbid-1")
        XCTAssertEqual(target.entries[0].sourceURL, "https://musicbrainz.org/recording/mbid-1")
        XCTAssertEqual(target.entries[0].apiStatus, "Imported from JSPF")
    }

    func testVaultRoundTripPreservesCentralArtworkResult() throws {
        let files = VaultFileStore(appSupportRoot: tempRoot)
        let source = SharedMusicVaultStore(username: "source", files: files)
        let target = SharedMusicVaultStore(username: "target", files: files)
        let artwork = ArtworkResolution(
            url: "https://coverartarchive.org/release/release-1/front-500",
            level: .album,
            provider: .coverArtArchive
        )

        let entry = source.makeEntry(
            kind: .album,
            direction: .sent,
            artist: "Broadcast",
            track: nil,
            album: "Tender Buttons",
            recipients: ["target"],
            sender: nil,
            message: "Artwork provenance survives this archive.",
            isPublic: false,
            artworkResolution: artwork
        )
        source.add(entry)

        let exportURL = tempRoot.appendingPathComponent("artwork-shared.json")
        try source.export(to: exportURL)
        try target.importBundle(from: exportURL)

        XCTAssertEqual(target.entries.first?.artworkResolution, artwork)
        XCTAssertEqual(target.entries.first?.imageURL, artwork.url)
    }

    func testObsessionRoundTripPreservesTypedArtworkProvenance() throws {
        let files = VaultFileStore(appSupportRoot: tempRoot)
        let source = ObsessionVaultStore(username: "source", files: files)
        let target = ObsessionVaultStore(username: "target", files: files)
        let artwork = ArtworkResolution(
            url: "https://commons.wikimedia.org/wiki/Special:FilePath/Artist.jpg",
            level: .artist,
            provider: .wikipediaWikidata,
            sourceURL: "https://en.wikipedia.org/wiki/Artist"
        )

        let entry = source.makeEntry(
            artist: "Artist",
            track: "Track",
            album: "Album",
            note: "Typed provenance survives.",
            artworkResolution: artwork
        )
        source.add(entry)

        let exportURL = tempRoot.appendingPathComponent("artwork-obsession.json")
        try source.export(to: exportURL)
        try target.importBundle(from: exportURL)

        XCTAssertEqual(target.entries.first?.artworkResolution, artwork)
        XCTAssertEqual(target.entries.first?.artworkResolution?.level, .artist)
        XCTAssertEqual(target.entries.first?.artworkResolution?.provider, .wikipediaWikidata)
        XCTAssertEqual(target.entries.first?.artworkResolution?.sourceURL, artwork.sourceURL)
    }

    func testVaultDoesNotPersistCredentialedArtworkAsAutomaticResult() throws {
        let files = VaultFileStore(appSupportRoot: tempRoot)
        let store = SharedMusicVaultStore(username: "source", files: files)
        let artwork = ArtworkResolution(
            url: "https://api.example.test/private-cover.jpg",
            level: .track,
            provider: .appleMusic
        )

        let entry = store.makeEntry(
            kind: .track,
            direction: .sent,
            artist: "Artist",
            track: "Track",
            album: "Album",
            recipients: ["friend"],
            sender: nil,
            message: "Do not persist credentialed provider data.",
            isPublic: false,
            artworkResolution: artwork
        )
        store.add(entry)

        XCTAssertNil(store.entries.first?.artworkResolution)
        let persistedURL = files.accountDirectory(username: "source").appendingPathComponent("shared-music.json")
        let persistedData = try Data(contentsOf: persistedURL)
        XCTAssertFalse(String(decoding: persistedData, as: UTF8.self).contains("private-cover.jpg"))
    }

    // MARK: - Unreadable archives

    func testDamagedArchiveIsKeptBeforeItIsReplaced() throws {
        let files = VaultFileStore(appSupportRoot: tempRoot)
        let directory = files.accountDirectory(username: "ana")
        let damaged = Data("[{\"artist\": \"Portishead\", \"tra".utf8)
        try write(damaged, to: directory, name: "obsessions.json")

        for _ in 0..<3 {
            _ = ObsessionVaultStore(username: "ana", files: files)
        }
        XCTAssertEqual(try unreadableCopies(in: directory).count, 1)

        let store = ObsessionVaultStore(username: "ana", files: files)
        let copyName = try XCTUnwrap(unreadableCopies(in: directory).first)
        XCTAssertTrue(store.status.contains(copyName), store.status)

        store.add(store.makeEntry(artist: "Broadcast", track: "Corporeal", album: nil, note: nil))

        XCTAssertEqual(try unreadableCopies(in: directory), [copyName])
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent(copyName)), damaged)
        XCTAssertTrue(store.status.contains(copyName), "The next action must not hide the warning: \(store.status)")
        let reloaded = ObsessionVaultStore(username: "ana", files: files)
        XCTAssertEqual(reloaded.entries.map(\.track), ["Corporeal"])
        XCTAssertFalse(reloaded.status.contains(copyName))
    }

    func testReadableEntriesSurviveOneThatCannotBeRead() throws {
        let files = VaultFileStore(appSupportRoot: tempRoot)
        let directory = files.accountDirectory(username: "ana")
        let original = SharedMusicVaultStore(username: "ana", files: files)
        for track in ["One", "Two", "Three"] {
            original.add(sharedTrack(track, in: original))
        }
        let url = directory.appendingPathComponent("shared-music.json")
        var records = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]])
        let index = try XCTUnwrap(records.firstIndex { $0["track"] as? String == "Two" })
        records[index]["direction"] = "a value from a newer version"
        let fromNewerVersion = try JSONSerialization.data(withJSONObject: records)
        try fromNewerVersion.write(to: url)

        let store = SharedMusicVaultStore(username: "ana", files: files)

        XCTAssertEqual(Set(store.entries.compactMap(\.track)), ["One", "Three"])
        let copyName = try XCTUnwrap(unreadableCopies(in: directory).first)
        XCTAssertTrue(store.status.contains(copyName), store.status)
        store.add(sharedTrack("Four", in: store))
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent(copyName)), fromNewerVersion)
    }

    func testArchiveThatCannotBeOpenedIsNotOverwritten() throws {
        let files = VaultFileStore(appSupportRoot: tempRoot)
        let original = ObsessionVaultStore(username: "ana", files: files)
        original.add(original.makeEntry(artist: "Portishead", track: "The Rip", album: nil, note: nil))
        let url = files.accountDirectory(username: "ana").appendingPathComponent("obsessions.json")
        try setPermissions(0o000, at: url)
        defer { try? setPermissions(0o600, at: url) }

        let store = ObsessionVaultStore(username: "ana", files: files)
        store.add(store.makeEntry(artist: "Broadcast", track: "Corporeal", album: nil, note: nil))

        XCTAssertEqual(store.entries.map(\.track), ["Corporeal"])
        XCTAssertNotEqual(store.status, AppLocalization.string("Captured obsession."))
        try setPermissions(0o600, at: url)
        XCTAssertEqual(ObsessionVaultStore(username: "ana", files: files).entries.map(\.track), ["The Rip"])

        // Once the file can be opened again, both sides are kept.
        store.add(store.makeEntry(artist: "Low", track: "Lullaby", album: nil, note: nil))
        XCTAssertEqual(Set(store.entries.map(\.track)), ["The Rip", "Corporeal", "Lullaby"])
        XCTAssertEqual(store.status, AppLocalization.string("Captured obsession."))
        XCTAssertEqual(ObsessionVaultStore(username: "ana", files: files).entries.count, 3)
    }

    func testDamagedArchiveIsNotOverwrittenWhenItCannotBeCopied() throws {
        let files = VaultFileStore(appSupportRoot: tempRoot)
        let directory = files.accountDirectory(username: "ana")
        let damaged = Data("not json".utf8)
        try write(damaged, to: directory, name: "obsessions.json")
        try setPermissions(0o500, at: directory)
        defer { try? setPermissions(0o700, at: directory) }

        let store = ObsessionVaultStore(username: "ana", files: files)
        store.add(store.makeEntry(artist: "Broadcast", track: "Corporeal", album: nil, note: nil))

        XCTAssertNotEqual(store.status, AppLocalization.string("Captured obsession."))
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("obsessions.json")), damaged)
    }

    func testFailedSaveIsReportedAndTheEntryIsSavedWithTheNextOne() throws {
        let files = VaultFileStore(appSupportRoot: tempRoot)
        let directory = files.accountDirectory(username: "ana")
        let store = SharedMusicVaultStore(username: "ana", files: files)
        store.add(sharedTrack("One", in: store))
        try setPermissions(0o500, at: directory)
        defer { try? setPermissions(0o700, at: directory) }

        store.add(sharedTrack("Two", in: store))
        XCTAssertTrue(store.status.hasPrefix(AppLocalization.string("Not saved: \("")")), store.status)

        try setPermissions(0o700, at: directory)
        store.add(sharedTrack("Three", in: store))
        XCTAssertEqual(store.status, AppLocalization.string("Archived share."))
        XCTAssertEqual(SharedMusicVaultStore(username: "ana", files: files).entries.count, 3)
    }

    // MARK: - Imported links and artwork

    func testImportedJSPFKeepsOnlyWebLinks() throws {
        let identifiers = [
            "file:///Applications/Calculator.app",
            "x-custom://run",
            "javascript:alert(1)",
            "https:///no-host",
            "https://listenbrainz.org@example.test/",
            "https://example.test/track"
        ]
        let tracks = identifiers.enumerated().map { index, identifier in
            ["title": "Track \(index)", "creator": "Artist", "identifier": identifier]
        }
        let store = SharedMusicVaultStore(username: "ana", files: VaultFileStore(appSupportRoot: tempRoot))

        try store.importJSPF(from: playlistFile(tracks: tracks))

        XCTAssertEqual(store.entries.count, identifiers.count)
        XCTAssertEqual(store.entries.compactMap(\.compatibilityURL), ["https://example.test/track"])
    }

    func testUnsafeLinkAlreadyInTheArchiveIsNeitherShownNorExported() throws {
        let files = VaultFileStore(appSupportRoot: tempRoot)
        let store = SharedMusicVaultStore(username: "ana", files: files)
        store.add(store.makeEntry(
            kind: .track, direction: .sent, artist: "Artist", track: "Track", album: nil,
            recipients: ["friend"], sender: nil, message: nil, isPublic: false,
            sourceURL: "file:///Users/ana/Music/track.mp3",
            artworkResolution: ArtworkResolution(url: "file:///Users/ana/cover.png", level: .track, provider: .player)
        ))
        XCTAssertNil(store.entries.first?.sourceURL)

        let bundleURL = tempRoot.appendingPathComponent("out.json")
        let playlistURL = tempRoot.appendingPathComponent("out.jspf")
        try store.export(to: bundleURL)
        try store.exportJSPF(to: playlistURL)
        for url in [bundleURL, playlistURL] {
            let text = String(decoding: try Data(contentsOf: url), as: UTF8.self).replacingOccurrences(of: "\\/", with: "/")
            XCTAssertFalse(text.contains("/Users/ana"), url.lastPathComponent)
        }

        let obsession = ObsessionVaultStore(username: "ana", files: files)
            .makeEntry(artist: "Artist", track: "Track", album: nil, note: nil, sourceURL: "file:///etc/hosts")
        XCTAssertNil(obsession.sourceURL)
    }

    func testImportedArtworkIsLoadedOnlyFromKnownHosts() throws {
        let files = VaultFileStore(appSupportRoot: tempRoot)
        let sender = ObsessionVaultStore(username: "sender", files: files)
        let covers = [
            "Tracker": "https://tracker.example.test/pixel.png",
            "Lookalike": "https://coverartarchive.org.example.test/front.png",
            "Local": "file:///Users/ana/cover.png",
            "Archive": "https://coverartarchive.org/release/1/front-500",
            "Spotify": "https://i.scdn.co/image/abc"
        ]
        for (track, url) in covers {
            sender.add(sender.makeEntry(
                artist: "Artist", track: track, album: nil, note: nil,
                artworkResolution: ArtworkResolution(url: url, level: .track, provider: .player)
            ))
        }
        // Covers of the user's own entries are not restricted.
        XCTAssertTrue(sender.entries.allSatisfy { $0.displayArtworkURL != nil })

        let url = tempRoot.appendingPathComponent("obsessions.json")
        try sender.export(to: url)
        let receiver = ObsessionVaultStore(username: "receiver", files: files)
        try receiver.importBundle(from: url)

        XCTAssertEqual(receiver.entries.count, covers.count)
        XCTAssertEqual(Set(receiver.entries.filter { $0.displayArtworkURL != nil }.map(\.track)), ["Archive", "Spotify"])
        XCTAssertEqual(Set(receiver.entries.filter { $0.imageURL != nil }.map(\.track)), ["Archive", "Spotify"])

        // Entries imported by earlier versions are already in the archive.
        var older = try XCTUnwrap(sender.entries.first { $0.track == "Tracker" })
        older.source = .manualImport
        XCTAssertNil(older.displayArtworkURL)
    }

    // MARK: - Import robustness

    func testPlaylistWithListIdentifiersAndMissingFieldsIsImported() throws {
        let mbid = "e8f9b188-f819-4e43-ab0f-4bd26ce9ff56"
        let playlist: [String: Any] = ["playlist": [
            "title": "From another app",
            "date": "2026-03-01T10:20:30.123456+00:00",
            "extension": ["https://example.test/ext": ["unexpected"]],
            "track": [
                ["title": "Gold Dust Woman", "creator": "Fleetwood Mac", "identifier": ["https://musicbrainz.org/recording/\(mbid)"]],
                ["title": "No extras", "duration": 1.5]
            ]
        ] as [String: Any]]
        let url = tempRoot.appendingPathComponent("other.jspf")
        try JSONSerialization.data(withJSONObject: playlist).write(to: url)
        let store = SharedMusicVaultStore(username: "ana", files: VaultFileStore(appSupportRoot: tempRoot))

        try store.importJSPF(from: url)

        XCTAssertEqual(store.entries.count, 2)
        let entry = try XCTUnwrap(store.entries.first { $0.track == "Gold Dust Woman" })
        XCTAssertEqual(entry.musicBrainzRecordingID, mbid)
        XCTAssertEqual(entry.createdAt.timeIntervalSince1970, 1_772_360_430, accuracy: 1)
    }

    func testOversizedImportsAreRejectedWithoutChangingTheVault() throws {
        let files = VaultFileStore(appSupportRoot: tempRoot)
        let store = SharedMusicVaultStore(username: "ana", files: files)
        store.add(sharedTrack("Mine", in: store))

        let manyURL = try playlistFile(tracks: Array(repeating: [:], count: VaultImportLimits.maximumRecordCount + 1))
        XCTAssertThrowsError(try store.importJSPF(from: manyURL)) {
            XCTAssertEqual($0 as? VaultStoreError, .importTooLarge)
        }

        let hugeURL = tempRoot.appendingPathComponent("huge.json")
        FileManager.default.createFile(atPath: hugeURL.path, contents: nil)
        let handle = try FileHandle(forWritingTo: hugeURL)
        try handle.truncate(atOffset: UInt64(VaultImportLimits.maximumFileSize) + 1)
        try handle.close()
        XCTAssertThrowsError(try store.importBundle(from: hugeURL)) {
            XCTAssertEqual($0 as? VaultStoreError, .importTooLarge)
        }

        XCTAssertEqual(store.entries.map(\.track), ["Mine"])
    }

    func testVeryLongImportedTextIsCut() throws {
        let store = SharedMusicVaultStore(username: "ana", files: VaultFileStore(appSupportRoot: tempRoot))
        let long = String(repeating: "a", count: VaultImportLimits.maximumTextLength + 10)

        try store.importJSPF(from: playlistFile(tracks: [["title": long, "creator": long, "annotation": long]]))

        let entry = try XCTUnwrap(store.entries.first)
        XCTAssertEqual(entry.track?.count, VaultImportLimits.maximumNameLength)
        XCTAssertEqual(entry.artist.count, VaultImportLimits.maximumNameLength)
        XCTAssertEqual(entry.message?.count, VaultImportLimits.maximumTextLength)
    }

    func testImportNeverReplacesExistingEntriesAndCountsOnlyNewOnes() throws {
        let files = VaultFileStore(appSupportRoot: tempRoot)
        let store = ObsessionVaultStore(username: "ana", files: files)
        let mine = store.makeEntry(artist: "Low", track: "Lullaby", album: nil, note: "Mine")
        store.add(mine)
        let url = tempRoot.appendingPathComponent("obsessions.json")
        try store.export(to: url)

        try store.importBundle(from: url)
        XCTAssertEqual(store.entries, [mine])
        XCTAssertEqual(store.status, AppLocalization.string("Imported \(0) entries; \(1) were already in the vault."))

        // A friend's note about the same track on the same day, with a reused id.
        var theirs = mine
        theirs.note = "Theirs"
        try files.writeBundle(ObsessionVaultBundle(ownerUsername: "friend", records: [theirs, theirs]), to: url)
        try store.importBundle(from: url)
        XCTAssertEqual(store.entries.filter { $0.note == "Mine" }.map(\.id), [mine.id])
        XCTAssertEqual(Set(store.entries.map(\.id)).count, 3)
    }

    // MARK: - Localised status

    func testStoredShareStatusKeepsItsNeutralValue() throws {
        let store = SharedMusicVaultStore(username: "ana", files: VaultFileStore(appSupportRoot: tempRoot))
        var entry = sharedTrack("One", in: store)
        XCTAssertEqual(entry.apiStatus, "Archived locally")
        XCTAssertEqual(entry.apiStatusDisplayName, AppLocalization.string("Archived locally"))
        entry.apiStatus = "Something from another version"
        XCTAssertEqual(entry.apiStatusDisplayName, "Something from another version")
        entry.apiStatus = nil
        XCTAssertEqual(entry.apiStatusDisplayName, entry.source.displayName)
    }

    // MARK: - Composer

    func testTypedTrackMatchesOnlyItsOwnMetadata() {
        XCTAssertTrue(isSameVaultTrack(artist: " low ", track: "Lullaby", otherArtist: "Low", otherTrack: "lullaby "))
        XCTAssertFalse(isSameVaultTrack(artist: "Low", track: "Sunflower", otherArtist: "Low", otherTrack: "Lullaby"))
        XCTAssertFalse(isSameVaultTrack(artist: "Low", track: "Lullaby", otherArtist: nil, otherTrack: nil))
    }

    // MARK: - Helpers

    private func sharedTrack(_ track: String, in store: SharedMusicVaultStore) -> SharedMusicEntry {
        store.makeEntry(
            kind: .track, direction: .sent, artist: "Artist", track: track, album: nil,
            recipients: ["friend"], sender: nil, message: nil, isPublic: false
        )
    }

    private func write(_ data: Data, to directory: URL, name: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: directory.appendingPathComponent(name))
    }

    private func unreadableCopies(in directory: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.contains("unreadable") }
    }

    private func setPermissions(_ permissions: Int, at url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
    }

    private func playlistFile(tracks: [[String: String]]) throws -> URL {
        let url = tempRoot.appendingPathComponent("\(UUID().uuidString).jspf")
        let playlist: [String: Any] = [
            "title": "Playlist", "creator": "friend", "date": "2026-03-01T10:20:30Z", "track": tracks
        ]
        try JSONSerialization.data(withJSONObject: ["playlist": playlist]).write(to: url)
        return url
    }
}
