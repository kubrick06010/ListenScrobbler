import Foundation

/// The service listens could be sent to before ListenBrainz. Nothing implements it
/// any more except the preview below: it remains so that sessions and queued
/// listens written by old versions can still be read.
protocol CompatibilityAPI {
    var isConfigured: Bool { get }
    var isAuthenticated: Bool { get }
    var sessionUsername: String? { get }
    func restoreSession(_ session: CompatibilitySession)
    func clearSession()
    func validateSession() async throws -> CompatibilitySessionValidation
    func nowPlaying(_ track: Track) async throws
    func scrobble(_ track: Track) async throws
}

struct CompatibilitySession: Codable, Equatable {
    let name: String
    let key: String
}

struct CompatibilityCapabilities: Equatable {
    let canScrobble: Bool
    let canUseRadio: Bool
    let isSubscriber: Bool
    let accountType: String?

    static let unknown = CompatibilityCapabilities(
        canScrobble: true,
        canUseRadio: false,
        isSubscriber: false,
        accountType: nil
    )
}

struct CompatibilitySessionValidation: Equatable {
    let isValid: Bool
    let checkedAt: Date
    let fromCache: Bool
    let capabilities: CompatibilityCapabilities
}

enum CompatibilityAPIError: LocalizedError {
    case missingSession
    case invalidResponse
    case invalidCredentials
    case invalidSession
    case rateLimited(retryAfter: Int?)
    case networkUnavailable
    case transport
    case api(code: Int, message: String)

    var errorDescription: String? {
        switch self {
        case .missingSession:
            return AppLocalization.string("Compatibility session is missing. Please sign in.")
        case .invalidResponse:
            return AppLocalization.string("Unexpected response from the compatibility service.")
        case .invalidCredentials:
            return AppLocalization.string("Invalid compatibility credentials.")
        case .invalidSession:
            return AppLocalization.string("Compatibility session expired or invalid.")
        case let .rateLimited(retryAfter):
            if let retryAfter {
                return AppLocalization.localizedStringWithFormat(
                    AppLocalization.string("Rate limited by the compatibility service. Retry in about %lld seconds."),
                    Int64(retryAfter)
                )
            }
            return AppLocalization.string("Rate limited by the compatibility service.")
        case .networkUnavailable:
            return AppLocalization.string("Network is unavailable.")
        case .transport:
            return AppLocalization.string("Could not reach the compatibility service.")
        case let .api(code, message):
            return AppLocalization.localizedStringWithFormat(AppLocalization.string("Compatibility API error %lld: %@"), Int64(code), message)
        }
    }

    var recoverySuggestion: String {
        switch self {
        case .missingSession, .invalidSession:
            return AppLocalization.string("Sign in again to refresh your compatibility session.")
        case .invalidCredentials:
            return AppLocalization.string("Verify your compatibility credentials and try again.")
        case let .rateLimited(retryAfter):
            if let retryAfter {
                return AppLocalization.localizedStringWithFormat(AppLocalization.string("Wait %lld seconds, then retry."), Int64(retryAfter))
            }
            return AppLocalization.string("Wait a few minutes before retrying.")
        case .networkUnavailable, .transport:
            return AppLocalization.string("Check network connectivity. Queued listens will retry automatically.")
        case .invalidResponse, .api:
            return AppLocalization.string("Retry later. If this persists, inspect compatibility API status and credentials.")
        }
    }
}

final class CompatibilityAPIStub: CompatibilityAPI {
    let isConfigured = false
    private(set) var isAuthenticated = false
    private var session: CompatibilitySession?
    var sessionUsername: String? { session?.name }

    func restoreSession(_ session: CompatibilitySession) {
        self.session = session
        isAuthenticated = true
    }

    func clearSession() {
        session = nil
        isAuthenticated = false
    }

    func validateSession() async throws -> CompatibilitySessionValidation {
        CompatibilitySessionValidation(
            isValid: isAuthenticated,
            checkedAt: .now,
            fromCache: false,
            capabilities: .unknown
        )
    }

    func nowPlaying(_ track: Track) async throws {
        _ = track
    }

    func scrobble(_ track: Track) async throws {
        _ = track
    }
}
