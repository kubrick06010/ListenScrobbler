import Foundation
import OSLog

public struct MobilePendingScrobble: Codable, Equatable, Identifiable {
    public let id: String
    public let libraryItemID: String
    public let candidate: MobileScrobbleCandidate
    /// The ListenBrainz account that was connected when the play was found.
    /// `nil` when that is unknown; such an item is kept but never submitted.
    public let accountName: String?
    public var attempts: Int
    public var lastError: String?
    public var createdAt: Date
    public var updatedAt: Date
    /// ListenBrainz refused this listen for good. It stays visible but is not
    /// sent again. Optional because older queues do not have it.
    public var isRefused: Bool?

    public init(
        libraryItemID: String,
        candidate: MobileScrobbleCandidate,
        accountName: String?,
        attempts: Int = 0,
        lastError: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.libraryItemID = libraryItemID
        self.candidate = candidate
        self.accountName = accountName
        self.attempts = attempts
        self.lastError = lastError
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.id = Self.makeID(libraryItemID: libraryItemID, candidate: candidate)
    }

    public var fingerprint: String {
        id
    }

    public static func makeID(libraryItemID: String, candidate: MobileScrobbleCandidate) -> String {
        [
            libraryItemID,
            candidate.title,
            candidate.artist,
            candidate.album ?? "",
            String(Int(candidate.listenedAt.timeIntervalSince1970)),
            String(Int(candidate.duration.rounded())),
            candidate.source,
            candidate.sourceMetadata?.musicService ?? "",
            candidate.sourceMetadata?.originURL ?? "",
            candidate.sourceMetadata?.spotifyID ?? ""
        ].joined(separator: "\u{1f}")
    }

    public func belongs(to account: String) -> Bool {
        accountName?.caseInsensitiveCompare(account) == .orderedSame
    }

    public mutating func recordFailure(_ message: String, at date: Date = Date()) {
        attempts += 1
        lastError = message
        updatedAt = date
    }
}

public protocol MobilePendingScrobbleStoring {
    func load() throws -> [MobilePendingScrobble]
    func save(_ pending: [MobilePendingScrobble]) throws
}

public final class MobilePendingScrobbleStore: MobilePendingScrobbleStoring {
    static let legacyKey = "ios.music-library-scrobbler.pending"

    private let file: MobileDataFile
    private let defaults: UserDefaults
    private let logger = Logger(subsystem: "org.listenscrobbler.app.ios", category: "music-library-scanner")

    public init(directory: URL? = nil, defaults: UserDefaults = .standard) {
        self.file = MobileDataFile(name: "pending-listens.json", directory: directory)
        self.defaults = defaults
    }

    public func load() throws -> [MobilePendingScrobble] {
        guard let data = try file.read() else { return [] }
        if let pending = try? JSONDecoder().decode([MobilePendingScrobble].self, from: data) {
            return pending
        }
        let salvaged = try salvage(data)
        try save(salvaged)
        return salvaged
    }

    public func save(_ pending: [MobilePendingScrobble]) throws {
        try file.write(JSONEncoder().encode(pending))
    }

    /// Moves the queue of earlier versions out of `UserDefaults`. Those
    /// versions did not record an account, so the caller names it.
    public func migrateLegacyData(accountName: String?) throws {
        guard let data = defaults.data(forKey: Self.legacyKey) else { return }

        let legacy = try (try? JSONDecoder().decode([MobilePendingScrobble].self, from: data)) ?? salvage(data)
        var pending = try load()
        for item in legacy where !pending.contains(where: { $0.id == item.id }) {
            pending.append(
                MobilePendingScrobble(
                    libraryItemID: item.libraryItemID,
                    candidate: item.candidate,
                    accountName: accountName,
                    attempts: item.attempts,
                    lastError: item.lastError,
                    createdAt: item.createdAt,
                    updatedAt: item.updatedAt
                )
            )
        }
        try save(pending)
        defaults.removeObject(forKey: Self.legacyKey)
    }

    /// Recovers the readable items after keeping a copy of the original.
    private func salvage(_ data: Data) throws -> [MobilePendingScrobble] {
        try file.preserveUnreadableCopy(of: data)
        let entries = (try? JSONDecoder().decode([SalvagedEntry].self, from: data)) ?? []
        let salvaged = entries.compactMap(\.item)
        logger.error("Pending queue was damaged; recovered \(salvaged.count, privacy: .public) of \(entries.count, privacy: .public) items and kept a copy")
        return salvaged
    }

    private struct SalvagedEntry: Decodable {
        let item: MobilePendingScrobble?

        init(from decoder: Decoder) {
            item = try? MobilePendingScrobble(from: decoder)
        }
    }
}
