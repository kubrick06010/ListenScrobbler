import MediaPlayer
import ListenScrobblerCore
import OSLog
import SwiftUI
import WidgetKit

@MainActor
final class MusicLibraryScrobbleScanner: ObservableObject {
    typealias ScanSummary = MobileLibraryScanSummary

    enum AuthorizationState: Equatable {
        case unknown
        case authorized
        case denied

        var statusText: String {
            switch self {
            case .unknown:
                return AppLocalization.string("Music library permission has not been requested.")
            case .authorized:
                return AppLocalization.string("Music library scanning is enabled.")
            case .denied:
                return AppLocalization.string("Music library access is unavailable.")
            }
        }
    }

    @Published private(set) var authorizationState: AuthorizationState
    @Published private(set) var isScanning = false
    @Published private(set) var lastSummary: ScanSummary?
    @Published private(set) var lastError: String?
    @Published private(set) var lastScanAt: Date?
    @Published private(set) var pendingScrobbles: [MobilePendingScrobble] = []

    var pendingRetryCount: Int {
        pendingScrobbles.count
    }

    private let defaults: UserDefaults
    private let stateStore: MobileLibraryScanStateStore
    private let pendingStore: MobilePendingScrobbleStore
    private let lastScanAtKey = "ios.music-library-scrobbler.last-scan-at"
    private let logger = Logger(subsystem: "org.listenscrobbler.app.ios", category: "music-library-scanner")

    /// The account whose old data could not be moved yet, for example because
    /// the disk is full. A new baseline must not replace the old one.
    private var unfinishedMigration: (() throws -> Void)?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.stateStore = MobileLibraryScanStateStore(defaults: defaults)
        self.pendingStore = MobilePendingScrobbleStore(defaults: defaults)
        self.authorizationState = Self.authorizationState(from: MPMediaLibrary.authorizationStatus())
        self.lastScanAt = defaults.object(forKey: lastScanAtKey) as? Date
        refreshPendingScrobbles()
        logger.info("Music library scanner initialized with authorization \(String(describing: self.authorizationState), privacy: .public)")
    }

    /// Hands data saved by versions that did not record an account to the one
    /// configured now. Call it at launch, before the user can switch accounts.
    func migrateLegacyData(accountName: String) {
        let accountName = accountName.isEmpty ? nil : accountName
        let migration = { [pendingStore, stateStore] in
            try pendingStore.migrateLegacyData(accountName: accountName)
            try stateStore.migrateLegacyData(accountName: accountName)
        }
        do {
            try migration()
        } catch {
            unfinishedMigration = migration
            logger.error("Music library data migration failed: \(error.localizedDescription, privacy: .private)")
        }
        refreshPendingScrobbles()
    }

    func scan(using listeningStore: MobileListeningStore) async {
        // A scan and a retry must never submit the same queue at once.
        guard !isScanning else { return }
        guard case let .connected(accountName) = listeningStore.connectionState else {
            lastError = MobileListeningError.listenBrainzDisconnected.localizedDescription
            return
        }
        logger.info("Music library scan started")
        isScanning = true
        lastError = nil
        defer { isScanning = false }

        let status = await requestAuthorizationIfNeeded()
        authorizationState = Self.authorizationState(from: status)
        guard status == .authorized else {
            logger.warning("Music library scan blocked by authorization status \(String(describing: status), privacy: .public)")
            lastError = AppLocalization.string("Allow Media & Apple Music access in Settings to scan local plays.")
            return
        }

        do {
            try unfinishedMigration?()
            unfinishedMigration = nil
        } catch {
            fail(error, listeningStore: listeningStore)
            return
        }

        // Before reading, so a play that ends meanwhile counts as new next time.
        let readAt = Date()
        let current = await Self.readLibrary()
        logger.info("Music library query returned \(current.count, privacy: .public) songs")

        do {
            let result = try await engine(accountName: accountName, listeningStore: listeningStore)
                .scan(current: current, readAt: readAt)
            recordScanFinished()
            await finish(result, listeningStore: listeningStore)
        } catch {
            fail(error, listeningStore: listeningStore)
        }
    }

    /// Submits plays that an earlier scan could not deliver.
    func retryPending(using listeningStore: MobileListeningStore) async {
        guard !isScanning, case let .connected(accountName) = listeningStore.connectionState else { return }
        refreshPendingScrobbles()
        guard pendingScrobbles.contains(where: { $0.belongs(to: accountName) }) else { return }
        logger.info("Retrying pending music library scrobbles")
        isScanning = true
        defer { isScanning = false }

        do {
            let result = try await engine(accountName: accountName, listeningStore: listeningStore).retryPending()
            await finish(result, listeningStore: listeningStore)
        } catch {
            fail(error, listeningStore: listeningStore)
        }
    }

    private func engine(accountName: String, listeningStore: MobileListeningStore) -> MobileLibraryScanEngine {
        MobileLibraryScanEngine(
            accountName: accountName,
            stateStore: stateStore,
            pendingStore: pendingStore,
            history: { try await listeningStore.submittedHistory(since: $0, for: accountName) },
            historyDuring: { try await listeningStore.submittedHistory(during: $0, for: accountName) },
            submit: { try await listeningStore.submitScrobble($0, for: accountName) }
        )
    }

    private func finish(_ result: MobileLibraryScanResult, listeningStore: MobileListeningStore) async {
        let summary = result.summary
        lastError = result.lastError
        lastSummary = summary
        refreshPendingScrobbles()
        logger.info("Music library scan finished baseline=\(summary.baselineCreated, privacy: .public) detected=\(summary.detected, privacy: .public) submitted=\(summary.submitted, privacy: .public) alreadySubmitted=\(summary.alreadySubmitted, privacy: .public) undated=\(summary.undatedPlays, privacy: .public) retrySubmitted=\(summary.retrySubmitted, privacy: .public) retryFailed=\(summary.retryFailed, privacy: .public) failed=\(summary.failed, privacy: .public) pending=\(summary.pending, privacy: .public)")

        if result.shouldRefreshListens {
            await listeningStore.refresh()
        } else {
            listeningStore.updateWidgetSnapshot()
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    private func fail(_ error: Error, listeningStore: MobileListeningStore) {
        logger.error("Music library scan failed: \(error.localizedDescription, privacy: .private)")
        lastError = error.localizedDescription
        refreshPendingScrobbles()
        listeningStore.updateWidgetSnapshot()
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Forgets which plays were seen. Listens waiting to be sent are kept.
    func resetBaseline() {
        guard !isScanning else { return }
        logger.info("Music library scan baseline reset")
        do {
            try stateStore.remove()
        } catch {
            lastError = error.localizedDescription
            return
        }
        defaults.removeObject(forKey: lastScanAtKey)
        lastSummary = nil
        lastError = nil
        lastScanAt = nil
    }

    /// Gives the listens of an unknown account to this one and sends them.
    func claimUnownedListens(for accountName: String, using listeningStore: MobileListeningStore) async {
        guard !isScanning, case .connected(accountName) = listeningStore.connectionState else { return }
        do {
            var queue = try pendingStore.load()
            for index in queue.indices where queue[index].accountName == nil {
                queue[index].accountName = accountName
            }
            try pendingStore.save(queue)
        } catch {
            lastError = error.localizedDescription
            return
        }
        await retryPending(using: listeningStore)
    }

    /// Deletes the unsent listens of one account and those whose account is
    /// unknown; other accounts keep theirs.
    func clearPendingRetries(accountName: String) {
        guard !isScanning else { return }
        logger.info("Music library pending retry queue cleared")
        do {
            try pendingStore.save(pendingStore.load().filter { !$0.belongs(to: accountName) && $0.accountName != nil })
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
        refreshPendingScrobbles()
    }

    func refreshPendingScrobbles() {
        do {
            pendingScrobbles = try pendingStore.load()
        } catch {
            logger.error("Pending queue could not be read: \(error.localizedDescription, privacy: .private)")
        }
    }

    private func requestAuthorizationIfNeeded() async -> MPMediaLibraryAuthorizationStatus {
        let current = MPMediaLibrary.authorizationStatus()
        guard current == .notDetermined else { return current }

        logger.info("Requesting Media & Apple Music authorization")
        return await withCheckedContinuation { continuation in
            MPMediaLibrary.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }

    /// Runs outside the main actor: a large library takes seconds to read.
    private nonisolated static func readLibrary() async -> [String: MobileLibraryItemSnapshot] {
        let items = MPMediaQuery.songs().items ?? []
        return Dictionary(
            items.map { item in
                (
                    String(item.persistentID),
                    MobileLibraryItemSnapshot(
                        playCount: item.playCount,
                        lastPlayedAt: item.lastPlayedDate,
                        title: item.title,
                        artist: item.artist,
                        album: item.albumTitle,
                        duration: item.playbackDuration
                    )
                )
            },
            uniquingKeysWith: { first, _ in first }
        )
    }

    private func recordScanFinished(date: Date = Date()) {
        lastScanAt = date
        defaults.set(date, forKey: lastScanAtKey)
    }

    private static func authorizationState(from status: MPMediaLibraryAuthorizationStatus) -> AuthorizationState {
        switch status {
        case .authorized:
            return .authorized
        case .notDetermined:
            return .unknown
        default:
            return .denied
        }
    }
}
