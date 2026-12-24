import XCTest
@testable import ListenScrobbler

@MainActor
final class MobileListeningStoreTests: XCTestCase {
    func testConnectStoresResolvedUsernameAndRefreshesListens() async {
        let settingsStore = makeSettingsStore()
        let client = FakeMobileListenBrainzClient(settingsStore: settingsStore)
        client.validation = ListenBrainzValidation(isValid: true, username: "open-user", message: "ok")
        client.recentListens = [
            ListenBrainzListen(
                id: "listen-1",
                trackName: "Sketch for Summer",
                artistName: "The Durutti Column",
                releaseName: "The Return of the Durutti Column",
                listenedAt: Date(timeIntervalSince1970: 1_700_000_000),
                recordingMBID: nil,
                recordingMSID: "msid-1",
                artistMBID: nil,
                releaseMBID: nil,
                imageURL: nil
            )
        ]
        client.currentPin = ListenBrainzPinnedRecording(
            id: 42,
            recordingMbid: nil,
            recordingMsid: "pin-msid",
            trackName: "Otis",
            artistName: "Durutti",
            blurb: "Pinned from ListenBrainz",
            createdAt: nil,
            pinnedUntil: nil,
            userName: "open-user"
        )
        let store = makeStore(settingsStore, client)

        await store.connect(token: " token ", baseURL: URL(string: "https://lb.example")!)

        XCTAssertEqual(store.connectionState, .connected(username: "open-user"))
        XCTAssertEqual(settingsStore.load().username, "open-user")
        XCTAssertTrue(store.hasStoredToken)
        XCTAssertEqual(store.recentListens.map(\.trackName), ["Sketch for Summer"])
        XCTAssertEqual(store.recentListens.first?.recordingMSID, "msid-1")
        XCTAssertEqual(store.currentPin?.trackName, "Otis")
        XCTAssertEqual(client.updatedTokens, ["token"])
        XCTAssertEqual(client.recentListenRefreshUsernames, ["open-user"])
        XCTAssertEqual(client.pinRefreshUsernames, ["open-user"])
    }

    func testDeleteListenPostsToListenBrainzAndRemovesRecentListen() async {
        let settingsStore = makeSettingsStore(username: "open-user", token: "token")
        let client = FakeMobileListenBrainzClient(settingsStore: settingsStore)
        let listenedAt = Date(timeIntervalSince1970: 1_781_635_646)
        client.recentListens = [
            ListenBrainzListen(
                id: "listen-1",
                trackName: "Come Home",
                artistName: "Croatian Amor & Varg²™",
                releaseName: nil,
                listenedAt: listenedAt,
                recordingMBID: "recording-1",
                recordingMSID: "msid-come-home",
                artistMBID: nil,
                releaseMBID: nil,
                imageURL: nil
            )
        ]
        let store = makeStore(settingsStore, client)

        await store.refresh()
        let listen = try! XCTUnwrap(store.recentListens.first)
        let didDelete = await store.deleteListen(listen)

        XCTAssertTrue(didDelete)
        XCTAssertTrue(store.recentListens.isEmpty)
        XCTAssertEqual(client.deletedListens.first?.listenedAt, listenedAt)
        XCTAssertEqual(client.deletedListens.first?.recordingMsid, "msid-come-home")
    }

    func testRefreshHydratesRepeatedListenArtworkOnceAndPropagatesItToEveryRow() async {
        let settingsStore = makeSettingsStore(username: "open-user", token: "token")
        let client = FakeMobileListenBrainzClient(settingsStore: settingsStore)
        client.recentListens = [
            ListenBrainzListen(
                id: "listen-1",
                trackName: "Vega",
                artistName: "Penguin Cafe Orchestra",
                releaseName: "Union Cafe",
                listenedAt: .now,
                recordingMBID: nil,
                recordingMSID: nil,
                artistMBID: nil,
                releaseMBID: nil
            ),
            ListenBrainzListen(
                id: "listen-2",
                trackName: "Vega",
                artistName: "Penguin Cafe Orchestra",
                releaseName: "Union Cafe",
                listenedAt: .now.addingTimeInterval(-60),
                recordingMBID: nil,
                recordingMSID: nil,
                artistMBID: nil,
                releaseMBID: nil
            )
        ]
        let metadata = FakeMobileOpenMetadataClient()
        metadata.lookupDetails = metadata.lookupDetails.replacingArtwork(
            ArtworkResolution(
                url: "https://cover.example/union-cafe.jpg",
                level: .album,
                provider: .coverArtArchive
            )
        )
        let store = makeStore(settingsStore, client, openMetadata: metadata, automaticallyHydratesArtwork: true)

        await store.refresh()
        await store.waitForArtworkHydration()

        XCTAssertEqual(metadata.lookups.count, 1)
        XCTAssertEqual(
            store.recentListens.compactMap(\.imageURL),
            ["https://cover.example/union-cafe.jpg", "https://cover.example/union-cafe.jpg"]
        )
        XCTAssertTrue(store.recentListens.allSatisfy {
            $0.artworkResolution?.provider == .coverArtArchive
        })
    }

    func testRefreshStatsPublishesMobileStatsSummary() async {
        let settingsStore = makeSettingsStore(username: "open-user", token: "token")
        let client = FakeMobileListenBrainzClient(settingsStore: settingsStore)
        client.statsSnapshot = ListenBrainzStatsSnapshot(
            username: "open-user",
            range: .month,
            totalListenCount: 1234,
            listeningActivity: [],
            topArtists: [
                ListenBrainzArtistStat(id: "artist-1", name: "Stereolab", listenCount: 42, mbid: nil)
            ],
            topReleases: [
                ListenBrainzReleaseStat(id: "release-1", name: "Dots and Loops", artistName: "Stereolab", listenCount: 21, mbid: nil)
            ],
            topRecordings: [
                ListenBrainzRecordingStat(
                    id: "recording-1",
                    trackName: "French Disko",
                    artistName: "Stereolab",
                    releaseName: "Jenny Ondioline",
                    listenCount: 9,
                    mbid: nil
                )
            ],
            recentListens: [],
            fetchedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let store = makeStore(settingsStore, client)

        await store.refreshStats(range: .month)

        XCTAssertEqual(store.statsSnapshot?.username, "open-user")
        XCTAssertEqual(store.statsSnapshot?.range, .month)
        XCTAssertEqual(store.statsSnapshot?.totalListenCount, 1234)
        XCTAssertEqual(store.statsSnapshot?.topArtists.map(\.name), ["Stereolab"])
        XCTAssertEqual(store.statsSnapshot?.topReleases.map(\.name), ["Dots and Loops"])
        XCTAssertEqual(store.statsSnapshot?.topRecordings.map(\.trackName), ["French Disko"])
        XCTAssertEqual(
            store.statsStatus,
            AppLocalization.localizedStringWithFormat(AppLocalization.string("Loaded %@ stats"), MobileStatsRange.month.title.lowercased())
        )
        XCTAssertEqual(client.statsRefreshes.map(\.username), ["open-user"])
        XCTAssertEqual(client.statsRefreshes.map(\.range), [.month])
    }

    func testRefreshRecommendationsPublishesMobileRecommendations() async {
        let settingsStore = makeSettingsStore(username: "open-user", token: "token")
        let client = FakeMobileListenBrainzClient(settingsStore: settingsStore)
        client.recommendations = [
            ListenBrainzRecommendedRecording(
                id: "rec-1",
                recordingMbid: "mbid-1",
                title: "Pack Yr Romantic Mind",
                artistName: "Stereolab",
                releaseName: "Transient Random-Noise Bursts",
                score: 0.98
            )
        ]
        let store = makeStore(settingsStore, client)

        await store.refreshRecommendations()

        XCTAssertEqual(store.recommendedRecordings.map(\.title), ["Pack Yr Romantic Mind"])
        XCTAssertEqual(store.recommendedRecordings.map(\.recordingMBID), ["mbid-1"])
        XCTAssertEqual(
            store.recommendationsStatus,
            AppLocalization.localizedStringWithFormat(AppLocalization.string("%d recommendations loaded"), 1)
        )
        XCTAssertEqual(client.recommendationRefreshes.map(\.username), ["open-user"])
        XCTAssertEqual(client.recommendationRefreshes.map(\.count), [12])
        XCTAssertEqual(client.recommendationRefreshes.map(\.offset), [0])
    }

    func testLoveAndUnloveUseRecordingIdentity() async {
        let settingsStore = makeSettingsStore(username: "open-user", token: "token")
        let client = FakeMobileListenBrainzClient(settingsStore: settingsStore)
        let store = makeStore(settingsStore, client)
        let seed = MobileMusicDetailSeed(
            kind: .track,
            trackName: "French Disko",
            artistName: "Stereolab",
            recordingMBID: "recording-mbid"
        )

        let didLove = await store.love(seed)
        let didUnlove = await store.unlove(seed)

        XCTAssertTrue(didLove)
        XCTAssertTrue(didUnlove)
        XCTAssertEqual(client.lovedRecordingMBIDs, ["recording-mbid"])
        XCTAssertEqual(client.unlovedRecordingMBIDs, ["recording-mbid"])
    }

    func testPinLeavesReplacingTheCurrentPinToListenBrainz() async {
        let settingsStore = makeSettingsStore(username: "open-user", token: "token")
        let client = FakeMobileListenBrainzClient(settingsStore: settingsStore)
        client.currentPin = ListenBrainzPinnedRecording(
            id: 10,
            recordingMbid: "old-mbid",
            recordingMsid: nil,
            trackName: "Old Pin",
            artistName: "Old Artist",
            blurb: nil,
            createdAt: nil,
            pinnedUntil: nil,
            userName: "open-user"
        )
        let store = makeStore(settingsStore, client)
        await store.refresh()

        let didPin = await store.pin(
            MobileMusicDetailSeed(
                kind: .track,
                trackName: "New Pin",
                artistName: "Bochum Welt",
                recordingMBID: "new-mbid"
            )
        )

        XCTAssertTrue(didPin)
        XCTAssertEqual(client.unpinCurrentCount, 0, "Unpinning first would lose the old pin if pinning failed.")
        XCTAssertEqual(client.pinnedRecordingMBIDs, ["new-mbid"])
    }

    func testSearchDiscoveryPublishesOpenMusicResults() async {
        let settingsStore = makeSettingsStore(username: "open-user", token: "token")
        let client = FakeMobileListenBrainzClient(settingsStore: settingsStore)
        let metadata = FakeMobileOpenMetadataClient()
        metadata.searchResults = [
            OpenMusicSearchResult(
                id: "recording-1",
                kind: .recording,
                title: "Pack Yr Romantic Mind",
                subtitle: "Stereolab",
                detail: "Transient Random-Noise Bursts",
                recordingMBID: "mbid-1",
                artistMBID: "artist-1",
                releaseMBID: "release-1",
                imageURL: nil
            )
        ]
        let store = makeStore(settingsStore, client, openMetadata: metadata)

        await store.searchDiscovery(query: "stereolab", scope: .tracks)

        XCTAssertEqual(store.searchResults.map(\.title), ["Pack Yr Romantic Mind"])
        XCTAssertEqual(store.searchResults.first?.seed.recordingMBID, "mbid-1")
        XCTAssertEqual(metadata.searches.first?.query, "stereolab")
        XCTAssertEqual(metadata.searches.first?.kind, .recording)
    }

    func testRefreshRadioBuildsRecommendationQueueAndRelatedArtists() async {
        let settingsStore = makeSettingsStore(username: "open-user", token: "token")
        let client = FakeMobileListenBrainzClient(settingsStore: settingsStore)
        client.recommendations = [
            ListenBrainzRecommendedRecording(
                id: "rec-1",
                recordingMbid: "mbid-1",
                title: "Outdoor Miner",
                artistName: "Wire",
                releaseName: "Chairs Missing",
                score: 0.91
            )
        ]
        client.similarArtists = [
            ListenBrainzSimilarArtist(
                id: "artist-2",
                artistMbid: "artist-2",
                name: "Magazine",
                totalListenCount: 1200,
                isSeedArtist: false,
                imageURL: nil
            )
        ]
        let store = makeStore(settingsStore, client)

        await store.refreshRadio(seed: MobileRadioSeed(id: "artist-1", artistName: "Wire", artistMBID: "artist-1"))

        XCTAssertEqual(store.radioQueue.map(\.title), ["Outdoor Miner"])
        XCTAssertEqual(store.radioQueue.first?.seed.recordingMBID, "mbid-1")
        XCTAssertEqual(store.radioArtists.map(\.name), ["Magazine"])
        XCTAssertEqual(client.similarArtistRefreshes.first?.seedArtistMBID, "artist-1")
        XCTAssertEqual(client.recommendationRefreshes.first?.count, 18)
    }

    func testWidgetSnapshotCapturesConnectionListenPinAndRecommendation() async {
        let settingsStore = makeSettingsStore(username: "open-user", token: "token")
        let client = FakeMobileListenBrainzClient(settingsStore: settingsStore)
        client.recentListens = [
            ListenBrainzListen(
                id: "listen-1",
                trackName: "Sketch for Summer",
                artistName: "The Durutti Column",
                releaseName: "The Return of the Durutti Column",
                listenedAt: Date(timeIntervalSince1970: 1_700_000_000),
                recordingMBID: nil,
                recordingMSID: nil,
                artistMBID: nil,
                releaseMBID: nil,
                imageURL: nil
            )
        ]
        client.currentPin = ListenBrainzPinnedRecording(
            id: 42,
            recordingMbid: nil,
            recordingMsid: nil,
            trackName: "Otis",
            artistName: "Durutti",
            blurb: "Pinned from ListenBrainz",
            createdAt: nil,
            pinnedUntil: nil,
            userName: "open-user"
        )
        client.recommendations = [
            ListenBrainzRecommendedRecording(
                id: "rec-1",
                recordingMbid: "mbid-1",
                title: "Pack Yr Romantic Mind",
                artistName: "Stereolab",
                releaseName: "Transient Random-Noise Bursts",
                score: 0.98
            )
        ]
        let snapshotDefaults = InMemoryUserDefaults.make()
        let snapshotStore = MobileWidgetSnapshotStore(defaults: snapshotDefaults)
        let store = makeStore(settingsStore, client, widgetSnapshotStore: snapshotStore)

        await store.refresh()
        await store.refreshRecommendations()

        let snapshot = store.widgetSnapshot(updatedAt: Date(timeIntervalSince1970: 1_700_000_111))
        XCTAssertEqual(snapshot.username, "open-user")
        XCTAssertEqual(
            snapshot.connectionStatus,
            AppLocalization.localizedStringWithFormat(AppLocalization.string("%@ on ListenBrainz"), "open-user")
        )
        XCTAssertEqual(snapshot.connectionState, .connected)
        XCTAssertEqual(snapshot.recentListen?.trackName, "Sketch for Summer")
        XCTAssertEqual(snapshot.currentPin?.trackName, "Otis")
        XCTAssertEqual(snapshot.recommendation?.title, "Pack Yr Romantic Mind")

        let savedSnapshot = snapshotStore.load()
        XCTAssertEqual(savedSnapshot.recentListen?.trackName, "Sketch for Summer")
        XCTAssertEqual(savedSnapshot.currentPin?.artistName, "Durutti")
        XCTAssertEqual(savedSnapshot.recommendation?.artistName, "Stereolab")
    }

    func testRefreshSocialPublishesMobileSocialSnapshot() async {
        let settingsStore = makeSettingsStore(username: "open-user", token: "token")
        let client = FakeMobileListenBrainzClient(settingsStore: settingsStore)
        client.followers = ["zephyr", "alice"]
        client.following = ["bob", "alice"]
        client.similarUsers = [
            ListenBrainzSimilarUser(id: "carol", userName: "carol", similarityScore: 0.72)
        ]
        client.socialListens = [
            ListenBrainzSocialListen(
                id: "bob|listen-1",
                userName: "bob",
                listen: ListenBrainzListen(
                    id: "listen-1",
                    trackName: "Outdoor Miner",
                    artistName: "Wire",
                    releaseName: "Chairs Missing",
                    listenedAt: Date(timeIntervalSince1970: 1_700_000_100),
                    recordingMBID: nil,
                    recordingMSID: nil,
                    artistMBID: nil,
                    releaseMBID: nil,
                    imageURL: nil
                )
            )
        ]
        let store = makeStore(settingsStore, client)

        await store.refreshSocial()

        XCTAssertEqual(store.socialSnapshot?.followers, ["alice", "zephyr"])
        XCTAssertEqual(store.socialSnapshot?.following, ["alice", "bob"])
        XCTAssertEqual(store.socialSnapshot?.similarUsers.map(\.userName), ["carol"])
        XCTAssertEqual(store.socialSnapshot?.neighborListens.map(\.trackName), ["Outdoor Miner"])
        XCTAssertEqual(
            store.socialStatus,
            AppLocalization.localizedStringWithFormat(
                AppLocalization.string("%d followers, %d following, and %d neighbor listens loaded"),
                2,
                2,
                1
            )
        )
        XCTAssertEqual(client.followerRefreshes, ["open-user"])
        XCTAssertEqual(client.followingRefreshes, ["open-user"])
        XCTAssertEqual(client.similarUserRefreshes.map(\.username), ["open-user"])
        XCTAssertEqual(client.similarUserRefreshes.map(\.count), [8])
        XCTAssertEqual(client.socialListenRefreshes.first?.usernames, ["alice", "bob", "zephyr", "carol"])
        XCTAssertEqual(client.socialListenRefreshes.first?.countPerUser, 2)
    }

    func testConnectWithInvalidTokenShowsValidationMessage() async {
        let settingsStore = makeSettingsStore()
        let client = FakeMobileListenBrainzClient(settingsStore: settingsStore)
        client.validation = ListenBrainzValidation(isValid: false, username: nil, message: "Invalid token")
        let store = makeStore(settingsStore, client)

        await store.connect(token: "bad-token", baseURL: URL(string: "https://lb.example")!)

        XCTAssertEqual(store.connectionState, .failed("Invalid token"))
        XCTAssertTrue(store.recentListens.isEmpty)
        XCTAssertNil(store.currentPin)
    }

    func testSubmitScrobbleBuildsListenBrainzTrackFromCandidate() async throws {
        let settingsStore = makeSettingsStore(username: "open-user", token: "token")
        let client = FakeMobileListenBrainzClient(settingsStore: settingsStore)
        let store = makeStore(settingsStore, client)
        let listenedAt = Date(timeIntervalSince1970: 1_700_000_000)

        try await store.submitScrobble(
            MobileScrobbleCandidate(
                title: "Future Days",
                artist: "Can",
                album: "Future Days",
                duration: 360,
                listenedAt: listenedAt,
                source: "ListenScrobbler iOS Manual"
            )
        )

        let submitted = try XCTUnwrap(client.submittedTracks.first)
        XCTAssertEqual(submitted.title, "Future Days")
        XCTAssertEqual(submitted.artist, "Can")
        XCTAssertEqual(submitted.album, "Future Days")
        XCTAssertEqual(submitted.duration, 360)
        XCTAssertEqual(submitted.sourceApp, "ListenScrobbler iOS Manual")
        XCTAssertEqual(submitted.startedAt, listenedAt.addingTimeInterval(-240))
    }

    func testSubmitScrobblePreservesSourceMetadata() async throws {
        let settingsStore = makeSettingsStore(username: "open-user", token: "token")
        let client = FakeMobileListenBrainzClient(settingsStore: settingsStore)
        let store = makeStore(settingsStore, client)

        try await store.submitScrobble(
            MobileScrobbleCandidate(
                title: "Inssegh Inssegh",
                artist: "Les Filles de Illighadad",
                album: "Eghass Malan",
                duration: 320,
                listenedAt: Date(timeIntervalSince1970: 1_700_000_000),
                source: "Spotify Import",
                sourceMetadata: MobileScrobbleSourceMetadata(
                    mediaPlayer: "Spotify",
                    musicService: "spotify.com",
                    musicServiceName: "Spotify",
                    originURL: "https://open.spotify.com/track/5fEjp2F0Sqr9fMuLSaDqz0",
                    spotifyID: "https://open.spotify.com/track/5fEjp2F0Sqr9fMuLSaDqz0",
                    durationPlayed: 300,
                    originalSubmissionClient: "Spotify Recently Played"
                )
            )
        )

        let metadata = try XCTUnwrap(client.submittedTracks.first?.sourceMetadata)
        XCTAssertEqual(metadata.mediaPlayer, "Spotify")
        XCTAssertEqual(metadata.musicService, "spotify.com")
        XCTAssertEqual(metadata.musicServiceName, "Spotify")
        XCTAssertEqual(metadata.originURL, "https://open.spotify.com/track/5fEjp2F0Sqr9fMuLSaDqz0")
        XCTAssertEqual(metadata.spotifyID, "https://open.spotify.com/track/5fEjp2F0Sqr9fMuLSaDqz0")
        XCTAssertEqual(metadata.durationPlayed, 300)
        XCTAssertEqual(metadata.originalSubmissionClient, "Spotify Recently Played")
    }

    func testSubmitScrobblePreservesAppleMusicSourceMetadata() async throws {
        let settingsStore = makeSettingsStore(username: "open-user", token: "token")
        let client = FakeMobileListenBrainzClient(settingsStore: settingsStore)
        let store = makeStore(settingsStore, client)

        try await store.submitScrobble(
            MobileScrobbleCandidate(
                title: "Future Days",
                artist: "Can",
                album: "Future Days",
                duration: 360,
                listenedAt: Date(timeIntervalSince1970: 1_700_000_000),
                source: "Apple Music Import",
                sourceMetadata: MobileScrobbleSourceMetadata(
                    mediaPlayer: "Apple Music",
                    musicService: "music.apple.com",
                    musicServiceName: "Apple Music",
                    originURL: "https://music.apple.com/us/album/future-days/1440844939?i=1440844944",
                    durationPlayed: 240,
                    originalSubmissionClient: "MusicKit Import"
                )
            )
        )

        let metadata = try XCTUnwrap(client.submittedTracks.first?.sourceMetadata)
        XCTAssertEqual(metadata.mediaPlayer, "Apple Music")
        XCTAssertEqual(metadata.musicService, "music.apple.com")
        XCTAssertEqual(metadata.musicServiceName, "Apple Music")
        XCTAssertEqual(metadata.originURL, "https://music.apple.com/us/album/future-days/1440844939?i=1440844944")
        XCTAssertNil(metadata.spotifyID)
        XCTAssertEqual(metadata.durationPlayed, 240)
        XCTAssertEqual(metadata.originalSubmissionClient, "MusicKit Import")
    }

    func testSubmitScrobblePreservesYouTubeMusicSourceMetadata() async throws {
        let settingsStore = makeSettingsStore(username: "open-user", token: "token")
        let client = FakeMobileListenBrainzClient(settingsStore: settingsStore)
        let store = makeStore(settingsStore, client)

        try await store.submitScrobble(
            MobileScrobbleCandidate(
                title: "Sweet",
                artist: "Little Dragon",
                album: "Season High",
                duration: 226,
                listenedAt: Date(timeIntervalSince1970: 1_700_000_000),
                source: "YouTube Music Import",
                sourceMetadata: MobileScrobbleSourceMetadata(
                    mediaPlayer: "YouTube Music",
                    musicService: "music.youtube.com",
                    musicServiceName: "YouTube Music",
                    originURL: "https://music.youtube.com/watch?v=qQ0zxuWFxrY",
                    durationPlayed: 210,
                    originalSubmissionClient: "YouTube Music Export Import"
                )
            )
        )

        let metadata = try XCTUnwrap(client.submittedTracks.first?.sourceMetadata)
        XCTAssertEqual(metadata.mediaPlayer, "YouTube Music")
        XCTAssertEqual(metadata.musicService, "music.youtube.com")
        XCTAssertEqual(metadata.musicServiceName, "YouTube Music")
        XCTAssertEqual(metadata.originURL, "https://music.youtube.com/watch?v=qQ0zxuWFxrY")
        XCTAssertNil(metadata.spotifyID)
        XCTAssertEqual(metadata.durationPlayed, 210)
        XCTAssertEqual(metadata.originalSubmissionClient, "YouTube Music Export Import")
    }

    func testSubmitScrobbleRejectsDisconnectedStore() async {
        let settingsStore = makeSettingsStore()
        let client = FakeMobileListenBrainzClient(settingsStore: settingsStore)
        let store = makeStore(settingsStore, client)

        do {
            try await store.submitScrobble(
                MobileScrobbleCandidate(
                    title: "Track",
                    artist: "Artist",
                    album: nil,
                    duration: 180,
                    listenedAt: Date(timeIntervalSince1970: 1_700_000_000),
                    source: "Test"
                )
            )
            XCTFail("Expected disconnected submit to throw")
        } catch {
            XCTAssertEqual(error as? MobileListeningError, .listenBrainzDisconnected)
        }
        XCTAssertTrue(client.submittedTracks.isEmpty)
    }

    // MARK: Connection

    func testAFailedRefreshKeepsTheAccountConnected() async throws {
        let settingsStore = makeSettingsStore(username: "open-user", token: "token")
        let client = FakeMobileListenBrainzClient(settingsStore: settingsStore)
        let store = makeStore(settingsStore, client)
        client.recentListensError = ListenBrainzError.transport(message: "offline")

        await store.refresh()

        // Then the problem is shown, but nothing needs a new connection.
        XCTAssertEqual(store.connectionState, .connected(username: "open-user"))
        XCTAssertEqual(store.connectionIssue, "offline")
        try await store.submitScrobble(candidate())
        XCTAssertEqual(client.submittedTracks.count, 1)

        client.recentListensError = nil
        await store.refresh()
        XCTAssertNil(store.connectionIssue)
        XCTAssertEqual(client.recentListenRefreshUsernames.count, 2)
    }

    func testACancelledRefreshIsNotAnIssue() async {
        let settingsStore = makeSettingsStore(username: "open-user", token: "token")
        let client = FakeMobileListenBrainzClient(settingsStore: settingsStore)
        let store = makeStore(settingsStore, client)
        client.recentListensError = CancellationError()

        await store.refresh()

        XCTAssertNil(store.connectionIssue)
        XCTAssertEqual(store.connectionState, .connected(username: "open-user"))
    }

    func testARejectedTokenAsksForReconnectionUntilListenBrainzAcceptsItAgain() async {
        let settingsStore = makeSettingsStore(username: "open-user", token: "token")
        let client = FakeMobileListenBrainzClient(settingsStore: settingsStore)
        let store = makeStore(settingsStore, client)
        client.submitError = ListenBrainzError.invalidToken
        client.validationError = ListenBrainzError.invalidToken

        try? await store.submitScrobble(candidate())
        await store.refresh()
        guard case .failed = store.connectionState else {
            return XCTFail("Expected to be asked to reconnect")
        }
        XCTAssertTrue(store.hasStoredToken)

        // When the account works again, a refresh is enough.
        client.validationError = nil
        client.validation = ListenBrainzValidation(isValid: true, username: "open-user", message: "ok")
        await store.refresh()
        XCTAssertEqual(store.connectionState, .connected(username: "open-user"))
    }

    func testAFailedReconnectionKeepsTheWorkingTokenAndAccount() async {
        let settingsStore = makeSettingsStore(username: "open-user", token: "good")
        let client = FakeMobileListenBrainzClient(settingsStore: settingsStore)
        let store = makeStore(settingsStore, client)
        client.validationError = ListenBrainzError.transport(message: "offline")

        let connected = await store.connect(token: "typo", baseURL: URL(string: "https://lb.example")!)

        XCTAssertFalse(connected)
        XCTAssertEqual(settingsStore.token(), "good")
        XCTAssertEqual(settingsStore.load().username, "open-user")
        XCTAssertEqual(store.connectionState, .connected(username: "open-user"))
        XCTAssertEqual(store.connectionIssue, "offline")
    }

    func testNothingIsSavedUntilTheNewTokenIsValidated() async {
        let settingsStore = makeSettingsStore(username: "open-user", token: "good")
        let client = FakeMobileListenBrainzClient(settingsStore: settingsStore)
        let store = makeStore(settingsStore, client)
        var whileValidating: [String?] = []
        client.onValidate = { whileValidating = [settingsStore.token(), settingsStore.load().username] }
        client.validation = ListenBrainzValidation(isValid: true, username: "other", message: "ok")

        await store.connect(token: "other-token", baseURL: URL(string: "https://lb.example")!)

        XCTAssertEqual(whileValidating, ["good", "open-user"])
        XCTAssertEqual(settingsStore.token(), "other-token")
        XCTAssertEqual(settingsStore.load().username, "other")
    }

    func testARefusedListenIsReportedApartFromTemporaryFailures() async throws {
        let settingsStore = makeSettingsStore(username: "open-user", token: "good")
        let client = FakeMobileListenBrainzClient(settingsStore: settingsStore)
        let store = makeStore(settingsStore, client)
        let candidate = MobileScrobbleCandidate(
            title: "T", artist: "A", album: nil, duration: 200,
            listenedAt: Date(timeIntervalSince1970: 1_000), source: "Music Library"
        )
        func submissionError(_ failure: ListenBrainzRequestFailure) async -> Error? {
            client.submitError = failure
            do { try await store.submitScrobble(candidate); return nil } catch { return error }
        }

        let refused = await submissionError(
            ListenBrainzRequestFailure(error: .api(message: "bad"), statusCode: 400, isPermanentRejection: true)
        )
        XCTAssertEqual(refused as? MobileListeningError, .listenRefused("bad"))
        let temporary = await submissionError(ListenBrainzRequestFailure(error: .api(message: "down"), statusCode: 503))
        XCTAssertEqual(temporary as? ListenBrainzError, .api(message: "down"))
        XCTAssertEqual(store.connectionState, .connected(username: "open-user"))
    }

    func testAFailedFirstConnectionLeavesNoToken() async {
        let settingsStore = makeSettingsStore()
        let client = FakeMobileListenBrainzClient(settingsStore: settingsStore)
        let store = makeStore(settingsStore, client)
        client.validationError = ListenBrainzError.invalidToken

        await store.connect(token: "bad", baseURL: URL(string: "https://lb.example")!)

        XCTAssertFalse(store.hasStoredToken)
    }

    func testDisconnectingWhileConnectingStaysDisconnected() async {
        let settingsStore = makeSettingsStore()
        let client = FakeMobileListenBrainzClient(settingsStore: settingsStore)
        let store = makeStore(settingsStore, client)
        client.onValidate = { await store.disconnect() }

        let connected = await store.connect(token: "token", baseURL: URL(string: "https://lb.example")!)

        XCTAssertFalse(connected)
        XCTAssertEqual(store.connectionState, .disconnected)
        XCTAssertFalse(store.hasStoredToken)
    }

    func testDisconnectingWhileRefreshingDoesNotBringTheDataBack() async {
        let settingsStore = makeSettingsStore(username: "open-user", token: "token")
        let client = FakeMobileListenBrainzClient(settingsStore: settingsStore)
        client.recentListens = [listen("Otis")]
        let store = makeStore(settingsStore, client)
        client.onFetchListens = { await store.disconnect() }

        await store.refresh()

        XCTAssertEqual(store.connectionState, .disconnected)
        XCTAssertTrue(store.recentListens.isEmpty)
    }

    func testConnectingAnotherAccountDropsThePreviousOnesData() async {
        let settingsStore = makeSettingsStore(username: "open-user", token: "token")
        let client = FakeMobileListenBrainzClient(settingsStore: settingsStore)
        client.recentListens = [listen("Otis")]
        let store = makeStore(settingsStore, client)
        await store.refresh()
        client.validation = ListenBrainzValidation(isValid: true, username: "other", message: "ok")
        client.recentListensError = ListenBrainzError.transport(message: "offline")

        await store.connect(token: "other-token", baseURL: URL(string: "https://lb.example")!)

        XCTAssertEqual(store.connectionState, .connected(username: "other"))
        XCTAssertTrue(store.recentListens.isEmpty)
        XCTAssertNil(store.widgetSnapshot().recentListen)
    }

    // MARK: Listens

    func testSubmitScrobbleRefusesAnotherAccountsListen() async {
        let settingsStore = makeSettingsStore(username: "open-user", token: "token")
        let client = FakeMobileListenBrainzClient(settingsStore: settingsStore)
        let store = makeStore(settingsStore, client)

        do {
            try await store.submitScrobble(candidate(), for: "someone-else")
            XCTFail("Expected the listen to be refused")
        } catch {
            XCTAssertEqual(error as? MobileListeningError, .listenBrainzDisconnected)
        }
        XCTAssertTrue(client.submittedTracks.isEmpty)
    }

    func testSubmitScrobbleRefusesAFutureDate() async {
        let settingsStore = makeSettingsStore(username: "open-user", token: "token")
        let client = FakeMobileListenBrainzClient(settingsStore: settingsStore)
        let store = makeStore(settingsStore, client)

        do {
            try await store.submitScrobble(candidate(listenedAt: .now.addingTimeInterval(3_600)))
            XCTFail("Expected the listen to be refused")
        } catch {
            XCTAssertEqual(error as? MobileListeningError, .futureListen)
        }
    }

    func testSubmitScrobbleUsesTheKnownStartTime() async throws {
        let settingsStore = makeSettingsStore(username: "open-user", token: "token")
        let client = FakeMobileListenBrainzClient(settingsStore: settingsStore)
        let store = makeStore(settingsStore, client)
        let start = Date(timeIntervalSince1970: 1_700_000_000)

        try await store.submitScrobble(candidate(listenedAt: start.addingTimeInterval(900), startedAt: start))

        XCTAssertEqual(client.submittedTracks.first?.startedAt, start)
    }

    func testSubmittedHistoryAsksForMoreOnlyWhenTheFirstPageIsTooShort() async throws {
        let settingsStore = makeSettingsStore(username: "open-user", token: "token")
        let client = FakeMobileListenBrainzClient(settingsStore: settingsStore)
        // Given 500 listens, one per minute.
        client.recentListens = (0..<500).map { index in
            listen("Track \(index)", at: Date(timeIntervalSince1970: 1_700_000_000 - Double(index) * 60))
        }
        let store = makeStore(settingsStore, client)

        let recent = try await store.submittedHistory(since: Date(timeIntervalSince1970: 1_699_999_000), for: "open-user")
        XCTAssertEqual(recent.listens.count, 100)

        let older = try await store.submittedHistory(since: Date(timeIntervalSince1970: 1_600_000_000), for: "open-user")
        XCTAssertEqual(older.listens.count, 500)
        XCTAssertEqual(older.completeSince, .distantPast, "There is nothing older than the last page.")
    }

    // MARK: Widgets

    func testLaunchingKeepsTheWidgetContentUntilNewDataArrives() async {
        let snapshotStore = MobileWidgetSnapshotStore(defaults: InMemoryUserDefaults.make())
        let settingsStore = makeSettingsStore(username: "open-user", token: "token")
        let client = FakeMobileListenBrainzClient(settingsStore: settingsStore)
        client.recentListens = [listen("Otis")]
        await makeStore(settingsStore, client, widgetSnapshotStore: snapshotStore).refresh()
        let saved = snapshotStore.load()

        // When the next launch happens offline.
        client.recentListensError = ListenBrainzError.transport(message: "offline")
        await makeStore(settingsStore, client, widgetSnapshotStore: snapshotStore).refresh()

        XCTAssertEqual(snapshotStore.load(), saved)
        XCTAssertEqual(saved.recentListen?.trackName, "Otis")
        XCTAssertEqual(saved.connectionState, .connected)
    }

    func testDisconnectingClearsTheWidgetContent() async {
        let snapshotStore = MobileWidgetSnapshotStore(defaults: InMemoryUserDefaults.make())
        let settingsStore = makeSettingsStore(username: "open-user", token: "token")
        let client = FakeMobileListenBrainzClient(settingsStore: settingsStore)
        client.recentListens = [listen("Otis")]
        let store = makeStore(settingsStore, client, widgetSnapshotStore: snapshotStore)
        await store.refresh()

        store.disconnect()

        XCTAssertNil(snapshotStore.load().recentListen)
        XCTAssertEqual(snapshotStore.load().connectionState, .disconnected)
    }

    func testWidgetCountsOnlyTheConnectedAccountsPendingListens() {
        let settingsStore = makeSettingsStore(username: "open-user", token: "token")
        let client = FakeMobileListenBrainzClient(settingsStore: settingsStore)
        let pendingStore = FakePendingStore()
        pendingStore.items = ["open-user", "other", nil].map {
            MobilePendingScrobble(libraryItemID: "1", candidate: candidate(), accountName: $0)
        }

        let store = makeStore(settingsStore, client, pendingScrobbleStore: pendingStore)

        XCTAssertEqual(store.widgetSnapshot().pendingCount, 1)
    }

    // MARK: Requests

    func testASlowerStatsRequestDoesNotReplaceANewerRange() async {
        let settingsStore = makeSettingsStore(username: "open-user", token: "token")
        let client = FakeMobileListenBrainzClient(settingsStore: settingsStore)
        let store = makeStore(settingsStore, client)
        // Given the user picks Week while Year is still loading.
        client.onFetchStats = { range in
            if range == .year {
                await store.refreshStats(range: .week)
            }
        }

        await store.refreshStats(range: .year)

        XCTAssertEqual(store.statsSnapshot?.range, .week)
        XCTAssertFalse(store.isRefreshingStats)
    }

    func testAnArtistSearchResultDoesNotTurnItsDescriptionIntoARelease() async {
        let settingsStore = makeSettingsStore(username: "open-user", token: "token")
        let client = FakeMobileListenBrainzClient(settingsStore: settingsStore)
        let metadata = FakeMobileOpenMetadataClient()
        metadata.searchResults = [
            OpenMusicSearchResult(
                id: "artist-1",
                kind: .artist,
                title: "Stereolab",
                subtitle: nil,
                detail: "Group - GB",
                recordingMBID: nil,
                artistMBID: "artist-1",
                releaseMBID: nil,
                imageURL: nil
            )
        ]
        let store = makeStore(settingsStore, client, openMetadata: metadata)

        await store.searchDiscovery(query: "stereolab", scope: .artists)

        XCTAssertNil(store.searchResults.first?.seed.releaseName)
        XCTAssertEqual(store.searchResults.first?.detail, "Group - GB")
    }

    private func candidate(
        listenedAt: Date = Date(timeIntervalSince1970: 1_700_000_000),
        startedAt: Date? = nil
    ) -> MobileScrobbleCandidate {
        MobileScrobbleCandidate(
            title: "Track",
            artist: "Artist",
            album: nil,
            duration: 180,
            listenedAt: listenedAt,
            startedAt: startedAt,
            source: "Test"
        )
    }

    private func listen(_ title: String, at date: Date = Date(timeIntervalSince1970: 1_700_000_000)) -> ListenBrainzListen {
        ListenBrainzListen(
            id: title,
            trackName: title,
            artistName: "Artist",
            releaseName: nil,
            listenedAt: date,
            recordingMBID: nil,
            recordingMSID: nil,
            artistMBID: nil,
            releaseMBID: nil
        )
    }

    /// Never touches the app group or the queue of the Mac running the tests.
    private func makeStore(
        _ settingsStore: ListenBrainzSettingsStore,
        _ client: FakeMobileListenBrainzClient,
        openMetadata: MobileOpenMetadataClient = FakeMobileOpenMetadataClient(),
        widgetSnapshotStore: MobileWidgetSnapshotStore = MobileWidgetSnapshotStore(defaults: InMemoryUserDefaults.make()),
        pendingScrobbleStore: MobilePendingScrobbleStoring = FakePendingStore(),
        automaticallyHydratesArtwork: Bool = false
    ) -> MobileListeningStore {
        MobileListeningStore(
            settingsStore: settingsStore,
            listenBrainz: client,
            openMetadata: openMetadata,
            widgetSnapshotStore: widgetSnapshotStore,
            pendingScrobbleStore: pendingScrobbleStore,
            automaticallyHydratesArtwork: automaticallyHydratesArtwork
        )
    }

    private func makeSettingsStore(username: String? = nil, token: String? = nil) -> ListenBrainzSettingsStore {
        let defaults = InMemoryUserDefaults.make()
        let tokenStore = MobileListeningTestTokenStore(token: token)
        let store = ListenBrainzSettingsStore(defaults: defaults, tokenStore: tokenStore)
        store.save(
            ListenBrainzSettings(
                isEnabled: username != nil,
                submitNowPlaying: true,
                submitListens: true,
                baseURL: URL(string: "https://lb.example")!,
                username: username
            )
        )
        return store
    }
}

private final class FakeMobileListenBrainzClient: MobileListenBrainzClient {
    private let settingsStore: ListenBrainzSettingsStore

    var validation = ListenBrainzValidation(isValid: true, username: "tester", message: "ok")
    var recentListens: [ListenBrainzListen] = []
    var currentPin: ListenBrainzPinnedRecording?
    var submittedTracks: [Track] = []
    var updatedSettings: [ListenBrainzSettings] = []
    var updatedTokens: [String?] = []
    var statsSnapshot: ListenBrainzStatsSnapshot?
    var recommendations: [ListenBrainzRecommendedRecording] = []
    var followers: [String] = []
    var following: [String] = []
    var similarUsers: [ListenBrainzSimilarUser] = []
    var socialListens: [ListenBrainzSocialListen] = []
    var similarArtists: [ListenBrainzSimilarArtist] = []
    var recentListenRefreshUsernames: [String] = []
    var pinRefreshUsernames: [String] = []
    var statsRefreshes: [(username: String, range: ListenBrainzStatsRange)] = []
    var recommendationRefreshes: [(username: String, count: Int, offset: Int)] = []
    var similarArtistRefreshes: [(seedArtistMBID: String, mode: ListenBrainzSimilarityMode)] = []
    var followerRefreshes: [String] = []
    var followingRefreshes: [String] = []
    var similarUserRefreshes: [(username: String, count: Int)] = []
    var socialListenRefreshes: [(usernames: [String], countPerUser: Int)] = []
    var deletedListens: [(listenedAt: Date, recordingMsid: String)] = []
    var lovedRecordingMBIDs: [String] = []
    var lovedRecordingMSIDs: [String] = []
    var unlovedRecordingMBIDs: [String] = []
    var unlovedRecordingMSIDs: [String] = []
    var pinnedRecordingMBIDs: [String] = []
    var pinnedRecordingMSIDs: [String] = []
    var unpinCurrentCount = 0
    var didClear = false
    var validationError: Error?
    var recentListensError: Error?
    var submitError: Error?
    var onValidate: (() async -> Void)?
    var onFetchListens: (() async -> Void)?
    var onFetchStats: ((ListenBrainzStatsRange) async -> Void)?

    init(settingsStore: ListenBrainzSettingsStore) {
        self.settingsStore = settingsStore
    }

    func update(settings: ListenBrainzSettings, token: String?) throws {
        updatedSettings.append(settings)
        updatedTokens.append(token)
        settingsStore.save(settings)
        if let token {
            try settingsStore.saveToken(token)
        }
    }

    func clear() {
        didClear = true
        var settings = settingsStore.load()
        settings.isEnabled = false
        settings.username = nil
        settingsStore.save(settings)
        settingsStore.clearToken()
    }

    func validate(token: String, baseURL: URL) async throws -> ListenBrainzValidation {
        try await validate()
    }

    func validate() async throws -> ListenBrainzValidation {
        await onValidate?()
        if let validationError { throw validationError }
        return validation
    }

    func fetchRecentListens(username: String, count: Int) async throws -> [ListenBrainzListen] {
        recentListenRefreshUsernames.append(username)
        await onFetchListens?()
        if let recentListensError { throw recentListensError }
        return Array(recentListens.prefix(count))
    }

    func fetchListens(username: String, during period: ClosedRange<Date>, count: Int) async throws -> [ListenBrainzListen] {
        if let recentListensError { throw recentListensError }
        return Array(recentListens.filter { $0.listenedAt.map(period.contains) ?? false }.prefix(count))
    }

    func fetchCurrentPin(username: String) async throws -> ListenBrainzPinnedRecording? {
        pinRefreshUsernames.append(username)
        return currentPin
    }

    func deleteListen(listenedAt: Date, recordingMsid: String) async throws {
        deletedListens.append((listenedAt: listenedAt, recordingMsid: recordingMsid))
    }

    func loveRecording(recordingMbid: String) async throws {
        lovedRecordingMBIDs.append(recordingMbid)
    }

    func loveRecording(recordingMsid: String) async throws {
        lovedRecordingMSIDs.append(recordingMsid)
    }

    func unloveRecording(recordingMbid: String) async throws {
        unlovedRecordingMBIDs.append(recordingMbid)
    }

    func unloveRecording(recordingMsid: String) async throws {
        unlovedRecordingMSIDs.append(recordingMsid)
    }

    func pinRecording(recordingMbid: String, blurb: String?, pinnedUntil: Date?) async throws {
        pinnedRecordingMBIDs.append(recordingMbid)
    }

    func pinRecording(recordingMsid: String, blurb: String?, pinnedUntil: Date?) async throws {
        pinnedRecordingMSIDs.append(recordingMsid)
    }

    func unpinCurrentRecording() async throws {
        unpinCurrentCount += 1
        currentPin = nil
    }

    func fetchStatsSnapshot(username: String, range: ListenBrainzStatsRange, count: Int) async throws -> ListenBrainzStatsSnapshot {
        statsRefreshes.append((username: username, range: range))
        await onFetchStats?(range)
        if let statsSnapshot {
            return statsSnapshot
        }
        return ListenBrainzStatsSnapshot(
            username: username,
            range: range,
            totalListenCount: nil,
            listeningActivity: [],
            topArtists: [],
            topReleases: [],
            topRecordings: [],
            recentListens: [],
            fetchedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
    }

    func fetchRecommendedRecordings(username: String, count: Int, offset: Int) async throws -> [ListenBrainzRecommendedRecording] {
        recommendationRefreshes.append((username: username, count: count, offset: offset))
        return recommendations
    }

    func fetchSimilarArtists(
        seedArtistMBID: String,
        mode: ListenBrainzSimilarityMode,
        maxSimilarArtists: Int,
        maxRecordingsPerArtist: Int,
        popularityRange: ClosedRange<Int>
    ) async throws -> [ListenBrainzSimilarArtist] {
        similarArtistRefreshes.append((seedArtistMBID: seedArtistMBID, mode: mode))
        return similarArtists
    }

    func fetchFollowers(username: String) async throws -> [String] {
        followerRefreshes.append(username)
        return followers
    }

    func fetchFollowing(username: String) async throws -> [String] {
        followingRefreshes.append(username)
        return following
    }

    func fetchSimilarUsers(username: String, count: Int) async throws -> [ListenBrainzSimilarUser] {
        similarUserRefreshes.append((username: username, count: count))
        return Array(similarUsers.prefix(count))
    }

    func fetchSocialListenActivity(usernames: [String], countPerUser: Int) async throws -> [ListenBrainzSocialListen] {
        socialListenRefreshes.append((usernames: usernames, countPerUser: countPerUser))
        return socialListens
    }

    func submitListenReportingFailure(_ track: Track) async throws {
        if let submitError { throw submitError }
        submittedTracks.append(track)
    }
}

private final class FakeMobileOpenMetadataClient: MobileOpenMetadataClient {
    var searchResults: [OpenMusicSearchResult] = []
    var lookupDetails = OpenMusicEntityDetails(
        trackName: "Track",
        artistName: "Artist",
        releaseName: "Release",
        recordingMBID: "recording",
        artistMBID: "artist",
        releaseMBID: "release",
        imageURL: nil,
        artistImageURL: nil,
        artworkResolution: nil,
        artistArtworkResolution: nil,
        artistSummary: nil,
        artistSummaryURL: nil,
        artistSummaryLanguageCode: nil,
        editorialInformation: nil,
        artistBeginDate: nil,
        artistEndDate: nil,
        artistEnded: nil,
        artistArea: nil,
        disambiguation: nil,
        country: nil,
        type: nil,
        tags: [],
        links: [],
        artistConnections: []
    )
    var searches: [(query: String, kind: OpenMusicSearchKind, limit: Int)] = []
    var lookups: [(track: String?, artist: String, release: String?)] = []

    func lookup(track: String?, artist: String, release: String?) async throws -> OpenMusicEntityDetails {
        lookups.append((track: track, artist: artist, release: release))
        return lookupDetails
    }

    func search(query: String, kind: OpenMusicSearchKind, limit: Int) async throws -> [OpenMusicSearchResult] {
        searches.append((query: query, kind: kind, limit: limit))
        return searchResults
    }
}

private extension OpenMusicEntityDetails {
    func replacingArtwork(_ resolution: ArtworkResolution) -> OpenMusicEntityDetails {
        OpenMusicEntityDetails(
            trackName: trackName,
            artistName: artistName,
            releaseName: releaseName,
            recordingMBID: recordingMBID,
            artistMBID: artistMBID,
            releaseMBID: releaseMBID,
            imageURL: resolution.url,
            artistImageURL: artistImageURL,
            artworkResolution: resolution,
            artistArtworkResolution: artistArtworkResolution,
            artistSummary: artistSummary,
            artistSummaryURL: artistSummaryURL,
            artistSummaryLanguageCode: artistSummaryLanguageCode,
            editorialInformation: editorialInformation,
            artistBeginDate: artistBeginDate,
            artistEndDate: artistEndDate,
            artistEnded: artistEnded,
            artistArea: artistArea,
            disambiguation: disambiguation,
            country: country,
            type: type,
            tags: tags,
            links: links,
            artistConnections: artistConnections
        )
    }
}

private final class MobileListeningTestTokenStore: ListenBrainzTokenStoring {
    var token: String?

    init(token: String?) {
        self.token = token
    }

    func readToken() throws -> String? {
        token
    }

    func saveToken(_ token: String) throws {
        self.token = token
    }

    func deleteToken() throws {
        token = nil
    }
}
