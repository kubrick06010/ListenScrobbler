import Foundation

/// Tests run inside the real app: the unit-test bundle is hosted by it and the
/// UI tests launch it. Those launches must never touch the developer's player,
/// ListenBrainz token, accounts, or queue file, nor submit anything.
enum AppLaunchIsolation {
    static let uiTestArgument = "--ui-test"

    static func isTestLaunch(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        arguments: [String] = ProcessInfo.processInfo.arguments
    ) -> Bool {
        // XCTest injects several variables into its host process, and which of
        // them carry a value depends on the Xcode version. Only their presence
        // is checked: XCTestConfigurationFilePath, for one, can be empty.
        environment.keys.contains { $0.hasPrefix("XCTest") }
            || arguments.contains(uiTestArgument)
    }

    @MainActor
    static func makeScrobbleService(isTestLaunch: Bool = AppLaunchIsolation.isTestLaunch()) -> ScrobbleService {
        isTestLaunch ? makeIsolatedScrobbleService() : ScrobbleService()
    }

    /// Every dependency with a side effect is passed explicitly. Leaving one
    /// out evaluates its default argument, and creating the default stores is
    /// already enough to create directories and migrate legacy files.
    @MainActor
    static func makeIsolatedScrobbleService() -> ScrobbleService {
        let session = OfflineURLProtocol.makeSession()
        return ScrobbleService(
            api: CompatibilityAPIStub(),
            listenBrainz: ListenBrainzService(
                settingsStore: ListenBrainzSettingsStore(
                    defaults: InMemoryUserDefaults.make(),
                    tokenStore: VolatileTokenStore()
                ),
                urlSession: session
            ),
            musicBrainz: MusicBrainzService(urlSession: session, anonymousArtworkEnabled: false),
            monitor: SilentPlayerMonitor(),
            sessionStore: VolatileAccountsStore(),
            queueStore: VolatileQueueStore(),
            reachabilityMonitor: SilentReachabilityMonitor()
        )
    }
}

/// `UserDefaults` that never reaches the preferences daemon. A uniquely named
/// suite is not enough for throwaway settings: once something has been written,
/// `removePersistentDomain(forName:)` empties the plist but leaves it on disk.
final class InMemoryUserDefaults: UserDefaults {
    private let lock = NSLock()
    private var values: [String: Any] = [:]

    static func make() -> InMemoryUserDefaults {
        // The name is fixed so that even an accessor that is not overridden
        // below could not create one plist per instance.
        InMemoryUserDefaults(suiteName: "ListenScrobbler.InMemoryUserDefaults")!
    }

    override func object(forKey defaultName: String) -> Any? {
        lock.withLock { values[defaultName] }
    }

    override func set(_ value: Any?, forKey defaultName: String) {
        lock.withLock { values[defaultName] = value }
    }

    override func removeObject(forKey defaultName: String) {
        lock.withLock { values[defaultName] = nil }
    }

    // The typed accessors are not documented to go through the methods above.
    override func set(_ value: Bool, forKey defaultName: String) { set(value as Any?, forKey: defaultName) }
    override func set(_ value: Int, forKey defaultName: String) { set(value as Any?, forKey: defaultName) }
    override func set(_ value: Float, forKey defaultName: String) { set(value as Any?, forKey: defaultName) }
    override func set(_ value: Double, forKey defaultName: String) { set(value as Any?, forKey: defaultName) }
    override func set(_ url: URL?, forKey defaultName: String) { set(url as Any?, forKey: defaultName) }
    override func bool(forKey defaultName: String) -> Bool { number(defaultName)?.boolValue ?? false }
    override func integer(forKey defaultName: String) -> Int { number(defaultName)?.intValue ?? 0 }
    override func float(forKey defaultName: String) -> Float { number(defaultName)?.floatValue ?? 0 }
    override func double(forKey defaultName: String) -> Double { number(defaultName)?.doubleValue ?? 0 }
    override func data(forKey defaultName: String) -> Data? { object(forKey: defaultName) as? Data }
    override func string(forKey defaultName: String) -> String? { object(forKey: defaultName) as? String }
    override func url(forKey defaultName: String) -> URL? { object(forKey: defaultName) as? URL }
    override func array(forKey defaultName: String) -> [Any]? { object(forKey: defaultName) as? [Any] }
    override func stringArray(forKey defaultName: String) -> [String]? { object(forKey: defaultName) as? [String] }
    override func dictionary(forKey defaultName: String) -> [String: Any]? {
        object(forKey: defaultName) as? [String: Any]
    }

    private func number(_ defaultName: String) -> NSNumber? {
        object(forKey: defaultName) as? NSNumber
    }
}

/// Unlike `PlayerMonitorStub`, which announces a preview track when started,
/// this monitor never reports playback.
private final class SilentPlayerMonitor: PlayerMonitor {
    var onEvent: ((PlayerEvent) -> Void)?
    let statusDescription = AppLocalization.string("Stub monitor")

    func start() {}
    func stop() {}
}

private final class SilentReachabilityMonitor: NetworkReachabilityMonitoring {
    var onConnectivityRestored: (() -> Void)?

    func start() {}
    func stop() {}
}

private final class VolatileTokenStore: ListenBrainzTokenStoring {
    private var token: String?

    func readToken() throws -> String? { token }
    func saveToken(_ token: String) throws { self.token = token }
    func deleteToken() throws { token = nil }
}

private final class VolatileAccountsStore: CompatibilityAccountsStoring {
    private var sessions: [CompatibilitySession] = []
    private var activeUsername: String?

    func save(_ session: CompatibilitySession) {
        remove(username: session.name)
        sessions.append(session)
        activeUsername = session.name
    }

    func load() -> CompatibilitySession? {
        sessions.first { $0.name == activeUsername } ?? sessions.first
    }

    func clear() {
        if let activeUsername { remove(username: activeUsername) }
    }

    func allSessions() -> [CompatibilitySession] { sessions }
    func setActive(username: String?) { activeUsername = username }

    func remove(username: String) {
        sessions.removeAll { $0.name.caseInsensitiveCompare(username) == .orderedSame }
        if activeUsername == username { activeUsername = sessions.first?.name }
    }
}

private final class VolatileQueueStore: ScrobbleQueueStoring {
    // Required by the protocol; nothing is ever read from or written to it.
    let queueFileURL = URL(fileURLWithPath: "/dev/null")
    private var jobs: [ScrobbleSubmissionJob] = []

    func load() -> [Track] { jobs.map(\.track) }
    func save(_ tracks: [Track]) {
        jobs = tracks.map { ScrobbleSubmissionJob(backend: .listenBrainz, track: $0) }
    }
    func loadJobs() -> [ScrobbleSubmissionJob] { jobs }
    func saveJobs(_ jobs: [ScrobbleSubmissionJob]) { self.jobs = jobs }
}

/// Fails every request before it leaves the process, so an isolated launch
/// cannot submit a listen even if a test types a token into Settings.
private final class OfflineURLProtocol: URLProtocol {
    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [OfflineURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }

    override func stopLoading() {}
}
