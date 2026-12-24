import Foundation

/// How the app introduces itself to the music services it queries. They ask
/// for a version and a working contact address in the User-Agent.
enum AppUserAgent {
    static let contactURL = "https://github.com/kubrick06010/ListenScrobbler"

    static func value(version: String?) -> String {
        "ListenScrobbler/\(version?.nilIfBlank ?? "dev") ( \(contactURL) )"
    }

    /// The version comes from the main bundle: this file is also compiled into
    /// the iOS framework, whose own version is unrelated to the app's.
    static let installed = value(
        version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    )
}
