import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import ListenScrobbler

final class DesktopSubmitterTests: XCTestCase {
    private var root: URL!
    private var defaults: UserDefaults!
    private var suiteName = ""
    private let tokens = MemoryTokenStore(token: "token")

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("DesktopSubmitterTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        suiteName = "DesktopSubmitterTests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        StubURLProtocol.requests = []
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: root)
    }

    /// `logout` in another terminal while the daemon runs.
    func testQueueSurvivesLosingTheToken() async throws {
        let store = makeStore()
        store.saveJobs([job("One"), job("Two")])
        let service = makeService { _ in (200, #"{"status":"ok"}"#) }
        service.clear()
        let submitter = DesktopSubmitter(listenBrainz: service, queueStore: store, log: { _ in })

        await submitter.flushQueue()
        await submitter.scrobble(track("Three"))

        XCTAssertEqual(store.loadJobs().map(\.track.title), ["One", "Two", "Three"])
        XCTAssertEqual(StubURLProtocol.requests.count, 0)
    }

    func testRejectedListenIsSetAsideAndDoesNotBlockTheQueue() async throws {
        let store = makeStore()
        store.saveJobs([job("Bad"), job("Good")])
        let service = makeService { request in
            request.contains(#""track_name":"Bad""#)
                ? (400, #"{"code":400,"error":"listened_at is too low"}"#)
                : (200, #"{"status":"ok"}"#)
        }
        let submitter = DesktopSubmitter(listenBrainz: service, queueStore: store, log: { _ in })

        await submitter.flushQueue()
        await submitter.flushQueue()

        XCTAssertEqual(store.loadJobs().map(\.track.title), ["Bad"])
        XCTAssertEqual(StubURLProtocol.requests.count, 2)
        let summary = await submitter.summary()
        XCTAssertEqual(summary.pending.count, 0)
        XCTAssertEqual(DesktopEntry.queueReport(summary), [
            "queue:     0 pending listen(s)",
            "refused:   Artist — Bad: listened_at is too low",
        ])
    }

    /// A 400 from a proxy or captive portal says nothing about the listen.
    func testBadRequestFromSomethingElseKeepsTheListenPending() async throws {
        let store = makeStore()
        store.saveJobs([job("One")])
        let service = makeService { _ in (400, "<html>Bad Request</html>") }
        let submitter = DesktopSubmitter(listenBrainz: service, queueStore: store, log: { _ in })

        await submitter.flushQueue()

        let pending = await submitter.summary().pending
        XCTAssertEqual(pending.map(\.attempts), [1])
    }

    func testRejectedTokenKeepsTheQueueAndStops() async throws {
        let store = makeStore()
        store.saveJobs([job("One"), job("Two")])
        let service = makeService { _ in (401, #"{"code":401,"error":"Invalid authorization token."}"#) }
        let submitter = DesktopSubmitter(listenBrainz: service, queueStore: store, log: { _ in })

        await submitter.flushQueue()

        XCTAssertEqual(StubURLProtocol.requests.count, 1)
        XCTAssertEqual(store.loadJobs().map(\.track.title), ["One", "Two"])
        XCTAssertEqual(store.loadJobs().first?.lastError, ListenBrainzError.invalidToken.localizedDescription)
        XCTAssertEqual(store.loadJobs().first?.attempts, 0)
    }

    /// A listen that always makes the server fail must not hold back the rest.
    func testListenThatKeepsFailingDoesNotBlockTheQueue() async throws {
        let store = makeStore()
        store.saveJobs([job("Broken"), job("Good")])
        let service = makeService { request in
            request.contains(#""track_name":"Broken""#) ? (500, "") : (200, #"{"status":"ok"}"#)
        }
        let submitter = DesktopSubmitter(listenBrainz: service, queueStore: store, log: { _ in })

        await submitter.flushQueue()
        await submitter.flushQueue()

        XCTAssertEqual(store.loadJobs().map(\.track.title), ["Broken"])
    }

    /// A process killed while sending must find the listen again.
    func testListenIsOnDiskBeforeItIsSent() async throws {
        let store = makeStore()
        let queueFile = store.queueFileURL
        var savedWhileSending = false
        let service = makeService { _ in
            savedWhileSending = (try? String(contentsOf: queueFile, encoding: .utf8))?.contains("Song") == true
            return (200, #"{"status":"ok"}"#)
        }
        let submitter = DesktopSubmitter(listenBrainz: service, queueStore: store, log: { _ in })

        await submitter.scrobble(track("Song"))

        XCTAssertTrue(savedWhileSending)
        XCTAssertEqual(store.loadJobs(), [])
        let last = await submitter.lastListens().first
        XCTAssertEqual(last?.title, "Song")
    }

    func testListensStayWithTheAccountThatHeardThem() async throws {
        let store = makeStore()
        let service = makeService { _ in throw URLError(.notConnectedToInternet) }
        let account = { @Sendable in service.settings.username }
        let submitter = DesktopSubmitter(listenBrainz: service, queueStore: store, accountName: account, log: { _ in })
        await submitter.scrobble(track("Mine"))

        var settings = service.settings
        settings.username = "someone-else"
        try service.update(settings: settings, token: "other-token")
        StubURLProtocol.requests = []
        await submitter.flushQueue()

        XCTAssertEqual(StubURLProtocol.requests.count, 0)
        let summary = await submitter.summary()
        XCTAssertEqual(summary.otherAccounts.map(\.owner), ["tester"])
    }

#if !os(Windows)
    func testListensAreKeptInMemoryWhileTheQueueCannotBeWritten() async throws {
        let store = makeStore()
        let directory = store.queueFileURL.deletingLastPathComponent().path
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory) }
        // Root ignores permissions, for example in a container.
        guard !FileManager.default.isWritableFile(atPath: directory) else { return }
        let service = makeService { _ in throw URLError(.notConnectedToInternet) }
        let submitter = DesktopSubmitter(listenBrainz: service, queueStore: store, log: { _ in })

        await submitter.scrobble(track("Song"))
        let summary = await submitter.summary()
        XCTAssertEqual(summary.pending.map(\.track.title), ["Song"])
        XCTAssertTrue(summary.storage.isSavingBlocked)

        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory)
        await submitter.flushQueue()
        XCTAssertEqual(store.loadJobs().map(\.track.title), ["Song"])
    }

    func testQueueAndTokenAreOnlyReadableByTheOwner() throws {
        let tokens = ListenBrainzTokenStore(appSupportRoot: root)
        try tokens.saveToken("secret")
        let store = makeStore()
        store.saveJobs([job("One")])

        let directory = store.queueFileURL.deletingLastPathComponent()
        XCTAssertEqual(try permissions(directory), 0o700)
        XCTAssertEqual(try permissions(store.queueFileURL), 0o600)
        XCTAssertEqual(try permissions(directory.appendingPathComponent("Secrets")), 0o700)
        XCTAssertEqual(try permissions(directory.appendingPathComponent("Secrets/listenbrainz-token")), 0o600)
    }

    func testOnlyOneDaemonRuns() {
        XCTAssertTrue(DesktopEntry.acquireDaemonLock(in: root))
        XCTAssertFalse(DesktopEntry.acquireDaemonLock(in: root))
    }

    private func permissions(_ url: URL) throws -> Int? {
        (try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue
    }
#endif

    func testDaemonSendsAndRemembersTheListen() async throws {
        let store = makeStore()
        let service = makeService { _ in (200, #"{"status":"ok"}"#) }
        let submitter = DesktopSubmitter(listenBrainz: service, queueStore: store, log: { _ in })
        let playing = Track(title: "Song", artist: "Artist", album: nil, duration: 200, startedAt: Date().addingTimeInterval(-150))

        // The second run is a restarted daemon that finds the same track.
        for expected in [1, 1] {
            let daemon = Task { await DesktopDaemon(monitor: OneTrackMonitor(track: playing), submitter: submitter).run() }
            for _ in 0..<50 where listensSent().count < expected { try await Task.sleep(nanoseconds: 20_000_000) }
            try await Task.sleep(nanoseconds: 100_000_000)
            daemon.cancel()
            await daemon.value
            XCTAssertEqual(listensSent().count, expected)
        }
        XCTAssertEqual(store.loadJobs(), [])
    }

    private func listensSent() -> [URLRequest] {
        StubURLProtocol.requests.filter { String(decoding: $0.httpBodyData ?? Data(), as: UTF8.self).contains(#""single""#) }
    }

    // MARK: - Login

    func testFailedLoginKeepsThePreviousToken() async throws {
        for answer in [(200, #"{"code":200,"message":"Token invalid.","valid":false}"#), (503, "")] {
            let service = makeService { _ in answer }
            let before = service.settings
            var failed = false
            do { _ = try await DesktopEntry.logIn(token: "typo", service: service, account: makeAccount()) } catch { failed = true }
            XCTAssertTrue(failed)
            XCTAssertEqual(tokens.token, "token")
            XCTAssertEqual(service.settings, before)
        }
        let offline = makeService { _ in throw URLError(.notConnectedToInternet) }
        do { _ = try await DesktopEntry.logIn(token: "new", service: offline, account: makeAccount()) } catch {}
        XCTAssertEqual(tokens.token, "token")
        XCTAssertTrue(offline.isReadyForListenSubmission)
    }

    func testLoginStoresTheCheckedToken() async throws {
        let service = makeService { _ in (200, #"{"code":200,"message":"ok","valid":true,"user_name":"new-user"}"#) }

        let username = try await DesktopEntry.logIn(token: "new", service: service, account: makeAccount())

        XCTAssertEqual(username, "new-user")
        XCTAssertEqual(service.settings.username, "new-user")
        XCTAssertEqual(tokens.token, "new")
        XCTAssertEqual(StubURLProtocol.requests.first?.value(forHTTPHeaderField: "Authorization"), "Token new")
    }

    /// The daemon is another process than `login`, so nothing may live only in
    /// the memory of the service.
    func testLoginNameIsReadFromTheFileByARunningDaemon() async throws {
        let daemon = makeAccount()
        let service = makeService { _ in (200, #"{"code":200,"message":"ok","valid":true,"user_name":"bob"}"#) }
        XCTAssertNil(daemon.name)
        _ = try await DesktopEntry.logIn(token: "new", service: service, account: makeAccount())
        XCTAssertEqual(daemon.name, "bob")
        try makeAccount().forget()
        XCTAssertNil(daemon.name)
    }

    func testListensOfANamedAccountAreHeldUntilTheTokenIsKnownToBeTheirs() async throws {
        let store = makeStore()
        store.saveJobs([ScrobbleSubmissionJob(backend: .listenBrainz, track: track("Hers"), owner: "alice")])
        try makeAccount().save(name: "alice")
        let outside = makeAccount(environmentToken: "token")
        for (answer, left) in [(nil, 1), ("bob", 1)] as [(String?, Int)] {
            let service = makeService { request in
                guard let answer else { throw URLError(.notConnectedToInternet) }
                return (200, #"{"code":200,"message":"ok","valid":true,"status":"ok","user_name":"\#(answer)"}"#)
            }
            let submitter = DesktopSubmitter(
                listenBrainz: service, queueStore: store, accountName: { outside.name },
                resolveAccount: { await outside.resolve(using: service) }, log: { _ in }
            )
            await submitter.flushQueue()
            XCTAssertEqual(store.loadJobs().count, left)
        }
        XCTAssertEqual(outside.name, "bob")

        let hers = makeAccount(environmentToken: "token")
        let service = makeService { _ in (200, #"{"code":200,"message":"ok","valid":true,"status":"ok","user_name":"Alice"}"#) }
        await DesktopSubmitter(
            listenBrainz: service, queueStore: store, accountName: { hers.name },
            resolveAccount: { await hers.resolve(using: service) }, log: { _ in }
        ).flushQueue()
        XCTAssertEqual(store.loadJobs().count, 0)
    }

    func testLastListensAreKeptPerPlayerAndTheOldFileIsRead() async throws {
        let store = makeStore()
        let service = makeService { _ in throw URLError(.notConnectedToInternet) }
        let submitter = DesktopSubmitter(listenBrainz: service, queueStore: store, log: { _ in })
        let file = store.queueFileURL.deletingLastPathComponent().appendingPathComponent("last-listen.json")
        func heard(_ title: String, in app: String) -> Track {
            Track(title: title, artist: "Artist", album: nil, duration: 200, startedAt: Date(), sourceApp: app)
        }
        await submitter.enqueue(heard("First", in: "mpv"))
        try JSONEncoder().encode(heard("Old", in: "VLC")).write(to: file)
        await submitter.enqueue(heard("Song", in: "Spotify"))
        await submitter.enqueue(heard("Next", in: "Spotify"))
        let titles = await submitter.lastListens().map(\.title)
        XCTAssertEqual(titles, ["Next", "Old"])
    }

    func testTokenPipedByPowerShellLosesItsByteOrderMark() {
        XCTAssertEqual("\u{FEFF}abc\r\n".trimmingCharacters(in: DesktopEntry.tokenPadding), "abc")
    }

    private func makeAccount(environmentToken: String? = nil) -> DesktopAccount {
        let tokens = tokens
        return DesktopAccount(
            directory: root,
            currentToken: { environmentToken ?? tokens.token },
            environmentToken: { environmentToken }
        )
    }

    func testControlCharactersDoNotReachTheTerminal() {
        XCTAssertEqual(DesktopEntry.printable("a\u{1B}[2Jb\u{07}é"), "a [2Jb é")
    }

    func testUnreadableQueueFileIsNotOverwritten() async throws {
        let store = makeStore()
        let original = Data(#"[{"id":"broken"#.utf8)
        try original.write(to: store.queueFileURL)
        let service = makeService { _ in throw URLError(.notConnectedToInternet) }
        let submitter = DesktopSubmitter(listenBrainz: service, queueStore: store, log: { _ in })

        await submitter.scrobble(track("New"))

        XCTAssertEqual(store.loadJobs().map(\.track.title), ["New"])
        let directory = store.queueFileURL.deletingLastPathComponent()
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        XCTAssertTrue(files.contains { (try? Data(contentsOf: $0)) == original })
        let summary = await submitter.summary()
        XCTAssertEqual(summary.storage.unreadableQueueFiles.count, 1)
    }

    func testOneUnreadableEntryDoesNotTakeTheOthersWithIt() throws {
        let store = makeStore()
        store.saveJobs([job("Good")])
        var text = try String(contentsOf: store.queueFileURL, encoding: .utf8)
        text = "[{\"new\":true}," + text.dropFirst()
        try Data(text.utf8).write(to: store.queueFileURL)

        XCTAssertEqual(store.loadJobs().map(\.track.title), ["Good"])
        store.saveJobs(store.loadJobs())

        let copies = store.storageStatus.unreadableQueueFiles
        XCTAssertEqual(copies.count, 1)
        XCTAssertEqual(try copies.first.map { try Data(contentsOf: $0) }, Data(text.utf8))
    }

    // MARK: - Helpers

    private func makeStore() -> ScrobbleQueueStore {
        ScrobbleQueueStore(appSupportRoot: root)
    }

    private func track(_ title: String) -> Track {
        Track(title: title, artist: "Artist", album: nil, duration: 200, startedAt: Date(timeIntervalSince1970: 1_700_000_000))
    }

    private func job(_ title: String) -> ScrobbleSubmissionJob {
        ScrobbleSubmissionJob(backend: .listenBrainz, track: track(title))
    }

    private func makeService(_ respond: @escaping (String) throws -> (Int, String)) -> ListenBrainzService {
        StubURLProtocol.respond = respond
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        let settings = ListenBrainzSettingsStore(defaults: defaults, tokenStore: tokens)
        settings.save(ListenBrainzSettings(
            isEnabled: true,
            submitNowPlaying: true,
            submitListens: true,
            baseURL: URL(string: "https://listenbrainz.invalid")!,
            username: "tester"
        ))
        return ListenBrainzService(
            settingsStore: settings,
            urlSession: URLSession(configuration: configuration),
            sleep: { _ in }
        )
    }
}

private final class OneTrackMonitor: PlayerMonitor {
    var onEvent: ((PlayerEvent) -> Void)?
    let statusDescription = "test"
    private let track: Track
    init(track: Track) { self.track = track }
    func start() { onEvent?(.trackStarted(track)) }
    func stop() {}
}

final class MemoryTokenStore: ListenBrainzTokenStoring {
    var token: String?
    init(token: String? = nil) { self.token = token }
    func readToken() throws -> String? { token }
    func saveToken(_ token: String) throws { self.token = token }
    func deleteToken() throws { token = nil }
}

/// Answers from the request body (or the URL, for a GET) without a network.
final class StubURLProtocol: URLProtocol {
    nonisolated(unsafe) static var respond: ((String) throws -> (Int, String))?
    nonisolated(unsafe) static var requests: [URLRequest] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        do {
            Self.requests.append(request)
            let text = request.httpBodyData.map { String(decoding: $0, as: UTF8.self) } ?? request.url!.absoluteString
            guard let (status, body) = try Self.respond?(text) else { throw URLError(.badServerResponse) }
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
}
