import Foundation

enum ProxyMode: String, Codable, CaseIterable, Identifiable {
    case system
    case none
    case http
    case socks5

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system:
            return AppLocalization.string("Auto Detect")
        case .none:
            return AppLocalization.string("No Proxy")
        case .http:
            return "HTTP"
        case .socks5:
            return "SOCKS5"
        }
    }
}

struct ProxySettings: Codable, Equatable {
    var mode: ProxyMode = .system
    var host: String = ""
    var port: Int? = nil
    var username: String = ""
    var password: String = ""

    static let userDefaultsKey = "network.proxySettings"

    var usesManualProxy: Bool {
        mode == .http || mode == .socks5
    }

    var hasRequiredEndpoint: Bool {
        guard usesManualProxy else { return true }
        return !normalizedHost.isEmpty && normalizedPort != nil
    }

    var normalizedHost: String {
        host.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var normalizedPort: Int? {
        guard let port, (1...65_535).contains(port) else { return nil }
        return port
    }

    var normalizedUsername: String? {
        let trimmed = username.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    var normalizedPassword: String? {
        password.isEmpty ? nil : password
    }
}

extension Notification.Name {
    /// Posted after the user saves proxy settings. Network clients read the
    /// session lazily, so observers only need to retry pending work.
    static let proxySettingsDidChange = Notification.Name("ListenScrobbler.proxySettingsDidChange")
}

protocol ProxySettingsStoring {
    func load() -> ProxySettings
    func save(_ settings: ProxySettings)
}

protocol ProxyPasswordStoring {
    func readPassword() -> String?
    /// An empty password removes the stored one.
    func savePassword(_ password: String) throws
}

/// Keeps the proxy password next to the ListenBrainz token, in a file only the
/// user can read. See `ListenBrainzTokenStore` for why this is not the Keychain.
final class ProxyPasswordFileStore: ProxyPasswordStoring {
    private let fileManager: FileManager
    private let fileURL: URL

    init(fileManager: FileManager = .default, appSupportRoot: URL? = nil) {
        self.fileManager = fileManager
        let appSupport = appSupportRoot ?? fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        self.fileURL = appSupport
            .appendingPathComponent("ListenScrobbler", isDirectory: true)
            .appendingPathComponent("Secrets", isDirectory: true)
            .appendingPathComponent("proxy-password")
    }

    func readPassword() -> String? {
        (try? Data(contentsOf: fileURL)).flatMap { String(data: $0, encoding: .utf8) }
    }

    func savePassword(_ password: String) throws {
        guard !password.isEmpty else {
            if fileManager.fileExists(atPath: fileURL.path) {
                try fileManager.removeItem(at: fileURL)
            }
            return
        }
        let directory = fileURL.deletingLastPathComponent()
        try fileManager.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        try Data(password.utf8).write(to: fileURL, options: .atomic)
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}

/// The settings live in `UserDefaults`, except for the password. A password
/// stays there only while its own store has not been confirmed to hold it,
/// which is also how the passwords saved by earlier versions are moved over.
final class ProxySettingsStore: ProxySettingsStoring {
    /// The app's own settings. Test launches get throwaway ones, so they never
    /// read or move the developer's proxy password.
    static let app: ProxySettingsStore = AppLaunchIsolation.isTestLaunch()
        ? ProxySettingsStore(defaults: InMemoryUserDefaults.make(), passwordStore: VolatileProxyPasswordStore())
        : ProxySettingsStore()

    // Requests load the settings from any thread, and moving a password must
    // not undo one saved meanwhile. Recursive because writing to
    // `UserDefaults` notifies its observers synchronously.
    private static let lock = NSRecursiveLock()

    private let defaults: UserDefaults
    private let passwordStore: ProxyPasswordStoring

    init(defaults: UserDefaults = .standard, passwordStore: ProxyPasswordStoring = ProxyPasswordFileStore()) {
        self.defaults = defaults
        self.passwordStore = passwordStore
    }

    func load() -> ProxySettings {
        Self.lock.withLock {
            guard let data = defaults.data(forKey: ProxySettings.userDefaultsKey),
                  var settings = try? JSONDecoder().decode(ProxySettings.self, from: data) else {
                return ProxySettings()
            }
            if settings.password.isEmpty {
                settings.password = passwordStore.readPassword() ?? ""
            } else if storePassword(settings.password) {
                persist(settings, includingPassword: false)
            }
            return settings
        }
    }

    func save(_ settings: ProxySettings) {
        Self.lock.withLock {
            persist(settings, includingPassword: !storePassword(settings.password))
        }
    }

    /// Whether the password store now holds exactly this password.
    private func storePassword(_ password: String) -> Bool {
        if (passwordStore.readPassword() ?? "") == password { return true }
        try? passwordStore.savePassword(password)
        return (passwordStore.readPassword() ?? "") == password
    }

    private func persist(_ settings: ProxySettings, includingPassword: Bool) {
        var settings = settings
        if !includingPassword { settings.password = "" }
        guard let data = try? JSONEncoder().encode(settings) else { return }
        defaults.set(data, forKey: ProxySettings.userDefaultsKey)
    }
}

private final class VolatileProxyPasswordStore: ProxyPasswordStoring {
    private var password: String?

    func readPassword() -> String? { password }
    func savePassword(_ password: String) { self.password = password.isEmpty ? nil : password }
}

/// Answers the proxy's request for credentials. URLSession ignores
/// `kCFProxyUsernameKey` and `kCFProxyPasswordKey`, and a `Proxy-Authorization`
/// header set on the session would also be sent to the destination server
/// inside the encrypted tunnel, so a challenge is the only safe way in.
final class ProxyCredentialDelegate: NSObject, URLSessionTaskDelegate {
    private let username: String
    private let password: String

    init(username: String, password: String) {
        self.username = username
        self.password = password
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard challenge.protectionSpace.isProxy(), challenge.previousFailureCount == 0 else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(user: username, password: password, persistence: .forSession))
    }
}

/// Fails every request before it leaves the Mac. A manual proxy without a host
/// or port must not fall back to a connection the user meant to avoid.
final class IncompleteProxyURLProtocol: URLProtocol {
    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [IncompleteProxyURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost, userInfo: [
            NSLocalizedDescriptionKey: AppLocalization.string("No requests are sent until the proxy has a host and port.")
        ]))
    }

    override func stopLoading() {}
}

@MainActor
final class ProxySettingsController: ObservableObject {
    @Published var settings: ProxySettings

    private let store: ProxySettingsStoring

    init(store: ProxySettingsStoring = ProxySettingsStore.app) {
        self.store = store
        self.settings = store.load()
    }

    func reload() {
        settings = store.load()
    }

    func save() {
        store.save(settings)
        NotificationCenter.default.post(name: .proxySettingsDidChange, object: nil)
    }

    var statusDescription: String {
        switch settings.mode {
        case .system:
            return AppLocalization.string("Using macOS system proxy settings.")
        case .none:
            return AppLocalization.string("Direct connection without a proxy.")
        case .http:
            if let port = settings.normalizedPort, !settings.normalizedHost.isEmpty {
                return AppLocalization.localizedStringWithFormat(AppLocalization.string("HTTP proxy %@:%lld"), settings.normalizedHost, Int64(port))
            }
            return AppLocalization.string("HTTP proxy needs a host and port.")
        case .socks5:
            if let port = settings.normalizedPort, !settings.normalizedHost.isEmpty {
                return AppLocalization.localizedStringWithFormat(AppLocalization.string("SOCKS5 proxy %@:%lld"), settings.normalizedHost, Int64(port))
            }
            return AppLocalization.string("SOCKS5 proxy needs a host and port.")
        }
    }
}
