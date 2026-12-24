import Foundation

extension URLSession {
    static func compatibilitySession(proxySettings: ProxySettings) -> URLSession {
        switch proxySettings.mode {
        case .system:
            return .shared
        case .none:
            let configuration = URLSessionConfiguration.ephemeral
            configuration.connectionProxyDictionary = [
                kCFNetworkProxiesHTTPEnable as String: 0,
                kCFNetworkProxiesHTTPSEnable as String: 0,
                kCFNetworkProxiesSOCKSEnable as String: 0
            ]
            return URLSession(configuration: configuration)
        case .http, .socks5:
            guard proxySettings.hasRequiredEndpoint,
                  let port = proxySettings.normalizedPort else {
                return IncompleteProxyURLProtocol.makeSession()
            }
            let configuration = URLSessionConfiguration.ephemeral
            var proxy: [AnyHashable: Any] = [
                kCFNetworkProxiesHTTPEnable as String: 0,
                kCFNetworkProxiesHTTPSEnable as String: 0,
                kCFNetworkProxiesSOCKSEnable as String: 0
            ]
            switch proxySettings.mode {
            case .http:
                proxy[kCFNetworkProxiesHTTPEnable as String] = 1
                proxy[kCFNetworkProxiesHTTPSEnable as String] = 1
                proxy[kCFNetworkProxiesHTTPProxy as String] = proxySettings.normalizedHost
                proxy[kCFNetworkProxiesHTTPSProxy as String] = proxySettings.normalizedHost
                proxy[kCFNetworkProxiesHTTPPort as String] = port
                proxy[kCFNetworkProxiesHTTPSPort as String] = port
            case .socks5:
                proxy[kCFNetworkProxiesSOCKSEnable as String] = 1
                proxy[kCFNetworkProxiesSOCKSProxy as String] = proxySettings.normalizedHost
                proxy[kCFNetworkProxiesSOCKSPort as String] = port
            default:
                break
            }
            var credentialDelegate: ProxyCredentialDelegate?
            if let username = proxySettings.normalizedUsername {
                let password = proxySettings.normalizedPassword ?? ""
                if proxySettings.mode == .socks5 {
                    proxy[kCFStreamPropertySOCKSUser as String] = username
                    proxy[kCFStreamPropertySOCKSPassword as String] = password
                } else {
                    credentialDelegate = ProxyCredentialDelegate(username: username, password: password)
                }
            }
            configuration.connectionProxyDictionary = proxy
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            return URLSession(configuration: configuration, delegate: credentialDelegate, delegateQueue: nil)
        }
    }
}

final class ProxyAwareURLSessionCache: @unchecked Sendable {
    static let shared = ProxyAwareURLSessionCache()

    private let lock = NSLock()
    private let loadSettings: () -> ProxySettings
    private let makeSession: (ProxySettings) -> URLSession
    private let invalidationDelay: TimeInterval
    private var cachedSettings: ProxySettings?
    private var cachedSession: URLSession?

    init(
        loadSettings: @escaping () -> ProxySettings = { ProxySettingsStore.app.load() },
        makeSession: @escaping (ProxySettings) -> URLSession = { URLSession.compatibilitySession(proxySettings: $0) },
        invalidationDelay: TimeInterval = 60
    ) {
        self.loadSettings = loadSettings
        self.makeSession = makeSession
        self.invalidationDelay = invalidationDelay
    }

    func currentSession() -> URLSession {
        let settings = loadSettings()
        lock.lock()
        defer { lock.unlock() }
        if let cachedSession, cachedSettings == settings {
            return cachedSession
        }
        let previous = cachedSession
        let session = makeSession(settings)
        cachedSettings = settings
        cachedSession = session
        // `.shared` is returned for the system settings and must never be
        // invalidated.
        if let previous, previous !== URLSession.shared, previous !== session {
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + invalidationDelay) {
                previous.finishTasksAndInvalidate()
            }
        }
        return session
    }
}
