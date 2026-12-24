import Foundation

/// Whose token is in use. The name decides which queued listens may be sent,
/// so while it is unknown the listens of a named account are held.
///
/// It is kept in a file beside the queue: outside Apple platforms
/// `UserDefaults` are not reliably written when the process ends, and a
/// running daemon would not notice a login made in another terminal.
final class DesktopAccount: @unchecked Sendable {
    private let fileURL: URL
    private let currentToken: () -> String?
    private let environmentToken: () -> String?
    private let lock = NSLock()
    /// The answer of ListenBrainz for a token that has no stored name.
    private var checked: (token: String, name: String)?

    init(
        directory: URL,
        currentToken: @escaping () -> String?,
        environmentToken: @escaping () -> String? = { nil }
    ) {
        fileURL = directory.appendingPathComponent("account.json")
        self.currentToken = currentToken
        self.environmentToken = environmentToken
    }

    var name: String? {
        guard let token = currentToken() else { return nil }
        // The stored name says nothing about a token from outside.
        if environmentToken() == nil, let stored = storedName { return stored }
        lock.lock()
        defer { lock.unlock() }
        return checked?.token == token ? checked?.name : nil
    }

    /// Asks ListenBrainz for the name if it is not known yet. Without an answer
    /// it stays unknown and is asked for again the next time.
    func resolve(using service: ListenBrainzService) async {
        guard name == nil, let token = currentToken(),
              let answer = try? await service.validate(candidateToken: token).username?.nilIfBlank else { return }
        remember(token: token, name: answer)
    }

    func save(name: String) throws {
        try JSONEncoder().encode(["username": name]).write(to: fileURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    func forget() throws {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        try FileManager.default.removeItem(at: fileURL)
    }

    private var storedName: String? {
        (try? Data(contentsOf: fileURL))
            .flatMap { try? JSONDecoder().decode([String: String].self, from: $0) }?["username"]?.nilIfBlank
    }

    private func remember(token: String, name: String) {
        lock.lock()
        defer { lock.unlock() }
        checked = (token, name)
    }
}
