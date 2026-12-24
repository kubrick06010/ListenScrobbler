import AppKit
import WebKit
import XCTest
@testable import ListenScrobbler

final class NetworkConfigurationTests: XCTestCase {
    // MARK: Manual proxy

    func testIncompleteManualProxySendsNothing() async {
        let incomplete = [
            ProxySettings(mode: .http, host: "", port: 8080),
            ProxySettings(mode: .http, host: "proxy.test", port: nil),
            ProxySettings(mode: .socks5, host: "  ", port: 1080),
            ProxySettings(mode: .socks5, host: "proxy.test", port: 70_000)
        ]
        for settings in incomplete {
            XCTAssertFalse(settings.hasRequiredEndpoint)
            let session = URLSession.compatibilitySession(proxySettings: settings)
            defer { session.invalidateAndCancel() }
            XCTAssertFalse(session === URLSession.shared, "The system configuration must not be used instead.")
            do {
                _ = try await session.data(from: URL(string: "https://example.test")!)
                XCTFail("A request left through an incomplete proxy")
            } catch {
                XCTAssertEqual((error as? URLError)?.code, .cannotConnectToHost)
                XCTAssertEqual(error.localizedDescription, AppLocalization.string("No requests are sent until the proxy has a host and port."))
            }
        }
    }

    func testListenIsRejectedWithAClearErrorWhenTheProxyIsIncomplete() async {
        let store = ListenBrainzSettingsStore(defaults: InMemoryUserDefaults.make(), tokenStore: FixedTokenStore())
        store.save(ListenBrainzSettings(
            isEnabled: true,
            submitNowPlaying: true,
            submitListens: true,
            baseURL: URL(string: "https://api.listenbrainz.org")!,
            username: nil
        ))
        let session = URLSession.compatibilitySession(proxySettings: ProxySettings(mode: .http))
        let service = ListenBrainzService(settingsStore: store, sessionProvider: { session })

        do {
            try await service.submitListen(.preview)
            XCTFail("The listen must stay unsent")
        } catch {
            XCTAssertEqual(
                error as? ListenBrainzError,
                .transport(message: AppLocalization.string("No requests are sent until the proxy has a host and port."))
            )
        }
    }

    @MainActor
    func testCancelledSubmissionStaysInTheQueue() async {
        let root = makeTemporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let queue = ScrobbleQueueStore(appSupportRoot: root)
        queue.saveJobs([ScrobbleSubmissionJob(backend: .listenBrainz, track: .preview)])
        let settings = ListenBrainzSettingsStore(defaults: InMemoryUserDefaults.make(), tokenStore: FixedTokenStore())
        settings.save(ListenBrainzSettings(
            isEnabled: true,
            submitNowPlaying: true,
            submitListens: true,
            baseURL: URL(string: "https://api.listenbrainz.org")!,
            username: "tester"
        ))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CancellingURLProtocol.self]
        let session = URLSession(configuration: configuration)
        let service = ScrobbleService(
            api: CompatibilityAPIStub(),
            listenBrainz: ListenBrainzService(settingsStore: settings, sessionProvider: { session }),
            musicBrainz: MusicBrainzService(urlSession: session, anonymousArtworkEnabled: false),
            monitor: IdleMonitor(),
            sessionStore: NoAccounts(),
            queueStore: queue,
            sleepFunction: { _ in try? await Task.sleep(nanoseconds: 60_000_000_000) },
            reachabilityMonitor: IdleReachability()
        )

        await service.submitQueued()

        XCTAssertEqual(service.queuedSubmissionJobs.count, 1)
        XCTAssertEqual(queue.loadJobs().count, 1)
        XCTAssertNil(service.lastSubmittedAt)
    }

    func testHTTPProxyCredentialsAnswerOnlyTheProxyAndOnlyOnce() {
        let session = URLSession.compatibilitySession(
            proxySettings: ProxySettings(mode: .http, host: "proxy.test", port: 8080, username: "user", password: "pass")
        )
        defer { session.invalidateAndCancel() }
        let proxy = session.configuration.connectionProxyDictionary
        XCTAssertEqual(proxy?["HTTPSProxy"] as? String, "proxy.test")
        XCTAssertEqual(proxy?["HTTPSPort"] as? Int, 8080)
        XCTAssertNil(
            session.configuration.httpAdditionalHeaders?["Proxy-Authorization"],
            "A session header is also sent to the destination server."
        )

        let proxySpace = URLProtectionSpace(
            proxyHost: "proxy.test", port: 8080, type: NSURLProtectionSpaceHTTPSProxy,
            realm: nil, authenticationMethod: NSURLAuthenticationMethodHTTPBasic
        )
        let serverSpace = URLProtectionSpace(
            host: "example.test", port: 443, protocol: "https",
            realm: nil, authenticationMethod: NSURLAuthenticationMethodHTTPBasic
        )
        XCTAssertEqual(credential(from: session, for: proxySpace)?.user, "user")
        XCTAssertEqual(credential(from: session, for: proxySpace)?.password, "pass")
        XCTAssertNil(credential(from: session, for: proxySpace, failures: 1), "Rejected credentials must not loop.")
        XCTAssertNil(credential(from: session, for: serverSpace), "A server must not receive the proxy password.")
    }

    func testSOCKSProxyCredentialsUseTheKeysURLSessionReads() {
        let session = URLSession.compatibilitySession(
            proxySettings: ProxySettings(mode: .socks5, host: "proxy.test", port: 1080, username: "user", password: "pass")
        )
        defer { session.invalidateAndCancel() }
        let proxy = session.configuration.connectionProxyDictionary
        XCTAssertEqual(proxy?["SOCKSProxy"] as? String, "proxy.test")
        XCTAssertEqual(proxy?["SOCKSPort"] as? Int, 1080)
        XCTAssertEqual(proxy?[kCFStreamPropertySOCKSUser as String] as? String, "user")
        XCTAssertEqual(proxy?[kCFStreamPropertySOCKSPassword as String] as? String, "pass")
    }

    func testReplacedSessionStillAcceptsTasksFromCallersThatHoldIt() {
        var settings = ProxySettings(mode: .none)
        let cache = ProxyAwareURLSessionCache(loadSettings: { settings })
        let held = cache.currentSession()
        settings = ProxySettings(mode: .http, host: "proxy.test", port: 8080)
        XCTAssertFalse(cache.currentSession() === held)

        // Raises an Objective-C exception if the session is already invalid.
        held.dataTask(with: URL(string: "https://example.test")!).cancel()
    }

    func testDashboardColorSamplerUsesTheInjectedSession() async {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SolidImageURLProtocol.self]
        let session = URLSession(configuration: configuration)
        let sampler = ArtworkColorSampler(sessionProvider: { session })

        let color = await sampler.dominantColor(for: URL(string: "https://example.test/cover.png")!)

        XCTAssertNotNil(color)
    }

    // MARK: Proxy password

    func testProxyPasswordIsKeptOutOfUserDefaultsInAnOwnerOnlyFile() throws {
        let root = makeTemporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let defaults = InMemoryUserDefaults.make()
        let store = ProxySettingsStore(defaults: defaults, passwordStore: ProxyPasswordFileStore(appSupportRoot: root))
        var settings = ProxySettings(mode: .http, host: "proxy.test", port: 8080, username: "user", password: "s3cret")

        store.save(settings)

        XCTAssertFalse(storedText(defaults).contains("s3cret"))
        XCTAssertEqual(store.load(), settings)
        let file = passwordFile(in: root)
        XCTAssertEqual(try permissions(file), 0o600)
        XCTAssertEqual(try permissions(file.deletingLastPathComponent()), 0o700)

        settings.password = ""
        store.save(settings)
        XCTAssertEqual(store.load(), settings)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testPasswordSavedByEarlierVersionsMovesToTheFile() throws {
        let root = makeTemporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let defaults = InMemoryUserDefaults.make()
        let settings = ProxySettings(mode: .socks5, host: "proxy.test", port: 1080, username: "user", password: "s3cret")
        defaults.set(try JSONEncoder().encode(settings), forKey: ProxySettings.userDefaultsKey)
        let store = ProxySettingsStore(defaults: defaults, passwordStore: ProxyPasswordFileStore(appSupportRoot: root))

        XCTAssertEqual(store.load(), settings)

        XCTAssertFalse(storedText(defaults).contains("s3cret"))
        XCTAssertEqual(try String(contentsOf: passwordFile(in: root), encoding: .utf8), "s3cret")
        XCTAssertEqual(store.load(), settings)
    }

    func testPasswordStaysInUserDefaultsWhenTheNewCopyCannotBeConfirmed() throws {
        let defaults = InMemoryUserDefaults.make()
        let settings = ProxySettings(mode: .http, host: "proxy.test", port: 8080, username: "user", password: "s3cret")
        defaults.set(try JSONEncoder().encode(settings), forKey: ProxySettings.userDefaultsKey)
        let store = ProxySettingsStore(defaults: defaults, passwordStore: BrokenPasswordStore())

        XCTAssertEqual(store.load(), settings)
        XCTAssertEqual(store.load(), settings)
        store.save(settings)
        XCTAssertEqual(store.load(), settings)
    }

    // MARK: Token in the Keychain (iOS), with a fake Keychain

    func testTokenFileMovesToTheKeychainAndIsThenRemoved() throws {
        let root = makeTemporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        // Given a token that is still in the folder of the first app name.
        let legacy = root.appendingPathComponent("OpenScrobbler/Secrets", isDirectory: true)
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        try Data("token".utf8).write(to: legacy.appendingPathComponent("listenbrainz-token"))
        let keychain = FakeSecretItem()

        XCTAssertEqual(try makeTokenStore(keychain, root).readToken(), "token")
        XCTAssertEqual(keychain.data, Data("token".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: tokenFile(in: root).path))

        try makeTokenStore(keychain, root).saveToken("new-token")
        XCTAssertEqual(try makeTokenStore(keychain, root).readToken(), "new-token")
        XCTAssertFalse(FileManager.default.fileExists(atPath: tokenFile(in: root).path))

        try makeTokenStore(keychain, root).deleteToken()
        XCTAssertNil(try makeTokenStore(keychain, root).readToken(), "The token of the first app must not come back.")
    }

    func testTokenSurvivesAnUnusableKeychainAndMovesOnceItWorks() throws {
        for failure in [FakeSecretItem.Failure.throwsOnWrite, .losesWrites] {
            let root = makeTemporaryRoot()
            defer { try? FileManager.default.removeItem(at: root) }
            try ListenBrainzTokenStore(appSupportRoot: root).saveToken("token")
            let keychain = FakeSecretItem()
            keychain.failure = failure

            XCTAssertEqual(try makeTokenStore(keychain, root).readToken(), "token")
            XCTAssertTrue(FileManager.default.fileExists(atPath: tokenFile(in: root).path))

            // A token saved meanwhile replaces the old one, also when the
            // Keychain already holds an earlier value.
            keychain.data = Data("stale".utf8)
            try makeTokenStore(keychain, root).saveToken("new-token")
            XCTAssertEqual(try makeTokenStore(keychain, root).readToken(), "new-token")

            keychain.failure = nil
            XCTAssertEqual(try makeTokenStore(keychain, root).readToken(), "new-token")
            XCTAssertEqual(keychain.data, Data("new-token".utf8))
            XCTAssertFalse(FileManager.default.fileExists(atPath: tokenFile(in: root).path))
        }
    }

    func testStoredFlagDoesNotReplaceATokenThatIsGoneWhenItIsNotAuthoritative() throws {
        let defaults = InMemoryUserDefaults.make()
        let keychain = FakeSecretItem()
        let root = makeTemporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ListenBrainzSettingsStore(
            defaults: defaults,
            tokenStore: makeTokenStore(keychain, root),
            tokenFlagIsAuthoritative: false
        )
        try store.saveToken("token")
        XCTAssertTrue(store.hasStoredToken())

        keychain.failsReads = true
        XCTAssertTrue(store.hasStoredToken(), "A locked Keychain does not mean that the token is gone.")

        keychain.failsReads = false
        keychain.data = nil
        XCTAssertFalse(store.hasStoredToken(), "A restored backup brings the flag without the token.")
    }

    // MARK: Helpers

    private func credential(from session: URLSession, for space: URLProtectionSpace, failures: Int = 0) -> URLCredential? {
        let challenge = URLAuthenticationChallenge(
            protectionSpace: space, proposedCredential: nil, previousFailureCount: failures,
            failureResponse: nil, error: nil, sender: NoChallengeSender()
        )
        var answer: URLCredential?
        let task = session.dataTask(with: URL(string: "https://example.test")!)
        (session.delegate as? ProxyCredentialDelegate)?.urlSession(session, task: task, didReceive: challenge) { _, credential in
            answer = credential
        }
        return answer
    }

    private func makeTokenStore(_ keychain: FakeSecretItem, _ root: URL) -> ListenBrainzKeychainTokenStore {
        ListenBrainzKeychainTokenStore(keychain: keychain, file: ListenBrainzTokenStore(appSupportRoot: root))
    }

    private func makeTemporaryRoot() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("ListenScrobblerNetworkTests-\(UUID().uuidString)", isDirectory: true)
    }

    private func passwordFile(in root: URL) -> URL {
        root.appendingPathComponent("ListenScrobbler/Secrets/proxy-password")
    }

    private func tokenFile(in root: URL) -> URL {
        root.appendingPathComponent("ListenScrobbler/Secrets/listenbrainz-token")
    }

    private func permissions(_ url: URL) throws -> Int? {
        (try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue
    }

    @MainActor
    func testWebViewsFollowTheProxySettingsOrStayAway() {
        XCTAssertNotNil(WebViewProxy.configuration(for: ProxySettings()))
        XCTAssertNil(WebViewProxy.configuration(for: ProxySettings(mode: .none)))
        XCTAssertNil(WebViewProxy.configuration(for: ProxySettings(mode: .http, host: "proxy.test")))

        for mode in [ProxyMode.http, .socks5] {
            let configuration = WebViewProxy.configuration(for: ProxySettings(mode: mode, host: "proxy.test", port: 8080))
            if #available(macOS 14.0, *) {
                XCTAssertEqual(configuration?.websiteDataStore.proxyConfigurations.count, 1)
                XCTAssertEqual(configuration?.websiteDataStore.isPersistent, false)
            } else {
                XCTAssertNil(configuration)
            }
        }
    }

    private func storedText(_ defaults: UserDefaults) -> String {
        String(decoding: defaults.data(forKey: ProxySettings.userDefaultsKey) ?? Data(), as: UTF8.self)
    }
}

private struct FixedTokenStore: ListenBrainzTokenStoring {
    func readToken() throws -> String? { "token" }
    func saveToken(_ token: String) throws {}
    func deleteToken() throws {}
}

private final class CancellingURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.cancelled)) }
    override func stopLoading() {}
}

private final class IdleMonitor: PlayerMonitor {
    var onEvent: ((PlayerEvent) -> Void)?
    let statusDescription = "Idle"
    func start() {}
    func stop() {}
}

private final class IdleReachability: NetworkReachabilityMonitoring {
    var onConnectivityRestored: (() -> Void)?
    func start() {}
    func stop() {}
}

private struct NoAccounts: CompatibilityAccountsStoring {
    func save(_ session: CompatibilitySession) {}
    func load() -> CompatibilitySession? { nil }
    func clear() {}
    func allSessions() -> [CompatibilitySession] { [] }
    func setActive(username: String?) {}
    func remove(username: String) {}
}

private struct BrokenPasswordStore: ProxyPasswordStoring {
    func readPassword() -> String? { nil }
    func savePassword(_ password: String) throws { throw CocoaError(.fileWriteNoPermission) }
}

private final class FakeSecretItem: SecretItemStoring {
    enum Failure {
        case throwsOnWrite
        case losesWrites
    }

    var data: Data?
    var failure: Failure?
    var failsReads = false

    func read() throws -> Data? {
        if failsReads { throw CocoaError(.fileReadNoPermission) }
        return data
    }

    func write(_ data: Data) throws {
        switch failure {
        case .throwsOnWrite: throw CocoaError(.fileWriteNoPermission)
        case .losesWrites: break
        case nil: self.data = data
        }
    }

    func delete() throws { data = nil }
}

private final class NoChallengeSender: NSObject, URLAuthenticationChallengeSender {
    func use(_ credential: URLCredential, for challenge: URLAuthenticationChallenge) {}
    func continueWithoutCredential(for challenge: URLAuthenticationChallenge) {}
    func cancel(_ challenge: URLAuthenticationChallenge) {}
}

private final class SolidImageURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: bitmap?.representation(using: .png, properties: [:]) ?? Data())
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
