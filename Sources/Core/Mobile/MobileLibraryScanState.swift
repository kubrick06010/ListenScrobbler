import Foundation
import OSLog

/// What the last Music library scan saw, and for which account.
public struct MobileLibraryScanState: Codable, Equatable {
    /// `nil` when the data predates account tracking and nobody was signed in.
    public var accountName: String?
    /// Plays up to this moment are old history and are never submitted.
    public var trackingSince: Date
    /// When the library was read, not when the submissions finished.
    public var lastScanAt: Date
    public var snapshots: [String: MobileLibraryItemSnapshot]

    public init(
        accountName: String?,
        trackingSince: Date,
        lastScanAt: Date,
        snapshots: [String: MobileLibraryItemSnapshot]
    ) {
        self.accountName = accountName
        self.trackingSince = trackingSince
        self.lastScanAt = lastScanAt
        self.snapshots = snapshots
    }
}

public protocol MobileLibraryScanStateStoring {
    func load() throws -> MobileLibraryScanState?
    func save(_ state: MobileLibraryScanState) throws
    func remove() throws
}

/// Keeps the scan state in a file: a snapshot of a whole library is far too
/// large for `UserDefaults`, where earlier versions stored it.
public final class MobileLibraryScanStateStore: MobileLibraryScanStateStoring {
    static let legacySnapshotsKey = "ios.music-library-scrobbler.snapshots"
    static let legacyLastScanAtKey = "ios.music-library-scrobbler.last-scan-at"

    private let file: MobileDataFile
    private let defaults: UserDefaults
    private let logger = Logger(subsystem: "org.listenscrobbler.app.ios", category: "music-library-scanner")

    public init(directory: URL? = nil, defaults: UserDefaults = .standard) {
        self.file = MobileDataFile(name: "music-library-scan.json", directory: directory)
        self.defaults = defaults
    }

    public func load() throws -> MobileLibraryScanState? {
        guard let data = try file.read() else { return nil }
        do {
            return try JSONDecoder().decode(MobileLibraryScanState.self, from: data)
        } catch {
            logger.error("Music library baseline is unreadable; keeping a copy and starting a new one")
            try file.preserveUnreadableCopy(of: data)
            try file.remove()
            return nil
        }
    }

    public func save(_ state: MobileLibraryScanState) throws {
        try file.write(JSONEncoder().encode(state))
    }

    public func remove() throws {
        try file.remove()
    }

    /// Moves the baseline out of `UserDefaults`. The old key is removed only
    /// once the file is written, so an interrupted migration runs again.
    public func migrateLegacyData(accountName: String?, now: Date = Date()) throws {
        guard let data = defaults.data(forKey: Self.legacySnapshotsKey) else { return }

        if try file.read() == nil {
            if let snapshots = try? JSONDecoder().decode([String: MobileLibraryItemSnapshot].self, from: data) {
                // Older versions did not record when scanning began. The last
                // scan is the latest it can have been, so nothing older slips in.
                let lastScanAt = defaults.object(forKey: Self.legacyLastScanAtKey) as? Date ?? now
                try save(
                    MobileLibraryScanState(
                        accountName: accountName,
                        trackingSince: lastScanAt,
                        lastScanAt: lastScanAt,
                        snapshots: snapshots
                    )
                )
            } else {
                logger.error("Legacy music library baseline is unreadable; keeping a copy")
                try file.preserveUnreadableCopy(of: data)
            }
        }
        defaults.removeObject(forKey: Self.legacySnapshotsKey)
    }
}
