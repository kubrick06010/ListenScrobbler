import Foundation

enum ScrobbleBackend: String, Codable, CaseIterable, Hashable, Identifiable {
    case compatibility
    case listenBrainz

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .compatibility:
            return AppLocalization.string("Compatibility Adapter")
        case .listenBrainz:
            return "ListenBrainz"
        }
    }
}

struct ScrobbleSubmissionJob: Identifiable, Codable, Hashable {
    let id: UUID
    let backend: ScrobbleBackend
    let track: Track
    let createdAt: Date
    /// The ListenBrainz user who heard this. Unknown for jobs from older
    /// versions and while a new token has not been identified yet.
    var owner: String?
    var attempts: Int
    var lastError: String?
    /// Set when the service refused this listen for good. The job stays in the
    /// queue with `lastError` as the reason, but is only sent again by hand.
    var rejectedAt: Date?

    var isRejected: Bool { rejectedAt != nil }

    init(
        id: UUID = UUID(),
        backend: ScrobbleBackend,
        track: Track,
        createdAt: Date = .now,
        owner: String? = nil,
        attempts: Int = 0,
        lastError: String? = nil,
        rejectedAt: Date? = nil
    ) {
        self.id = id
        self.backend = backend
        self.track = track
        self.createdAt = createdAt
        self.owner = owner
        self.attempts = attempts
        self.lastError = lastError
        self.rejectedAt = rejectedAt
    }

    var fingerprint: String {
        "\(backend.rawValue)|\(track.fingerprint)"
    }
}

extension ScrobbleSubmissionJob {
    /// Strips credentialed artwork that may have been written by an older
    /// build while retaining the queue job itself.
    var persistableJob: ScrobbleSubmissionJob {
        let sanitizedTrack = track.replacingArtworkResolution(track.persistableArtworkResolution)
        guard sanitizedTrack != track else { return self }
        return replacingTrack(sanitizedTrack)
    }

    func replacingTrack(_ track: Track) -> ScrobbleSubmissionJob {
        ScrobbleSubmissionJob(
            id: id,
            backend: backend,
            track: track,
            createdAt: createdAt,
            owner: owner,
            attempts: attempts,
            lastError: lastError,
            rejectedAt: rejectedAt
        )
    }
}

/// Problems with the queue file that the user should know about.
struct ScrobbleQueueStorageStatus: Equatable {
    /// Files with queue entries this version could not read, which are never
    /// submitted. Usually untouched copies of the queue file; the queue file
    /// itself while it has not been possible to copy it. Reported for as long
    /// as the files exist, so a loss cannot go unnoticed.
    var unreadableQueueFiles: [URL] = []
    /// Pending listens are only in memory and would be lost on quit.
    var isSavingBlocked = false
}

protocol ScrobbleQueueStoring {
    var queueFileURL: URL { get }
    var storageStatus: ScrobbleQueueStorageStatus { get }
    func loadJobs() -> [ScrobbleSubmissionJob]
    func saveJobs(_ jobs: [ScrobbleSubmissionJob])
    /// Records that a listen is about to be counted. Returns false if the same
    /// playback was already counted by an earlier launch or another running
    /// copy of the app, that is, if one that started less than `minimumSpacing`
    /// apart is on record.
    func claimListen(_ track: Track, minimumSpacing: TimeInterval) -> Bool
}

extension ScrobbleQueueStoring {
    var storageStatus: ScrobbleQueueStorageStatus { ScrobbleQueueStorageStatus() }
    func claimListen(_ track: Track, minimumSpacing: TimeInterval) -> Bool { true }
}

/// Writes files that hold listening history or credentials, so that they are
/// never readable by other users, not even while they are being written.
enum OwnerOnlyFile {
    static func write(_ data: Data, to url: URL) throws {
        let temporaryURL = url.deletingLastPathComponent()
            .appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString)")
        let descriptor = open(temporaryURL.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw posixError() }
        do {
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            try handle.write(contentsOf: data)
            try handle.close()
            guard rename(temporaryURL.path, url.path) == 0 else { throw posixError() }
        } catch {
            unlink(temporaryURL.path)
            throw error
        }
    }

    /// Narrows a file written by an older version.
    static func restrict(_ url: URL, fileManager: FileManager) {
        let attributes = try? fileManager.attributesOfItem(atPath: url.path)
        guard let mode = (attributes?[.posixPermissions] as? NSNumber)?.intValue, mode & 0o077 != 0 else { return }
        try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private static func posixError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}

/// One element of the queue file. Decoding never throws, so an entry that this
/// version does not understand cannot take the rest of the queue with it.
private struct QueueFileEntry: Decodable {
    let job: ScrobbleSubmissionJob?

    init(from decoder: Decoder) {
        if let job = try? ScrobbleSubmissionJob(from: decoder) {
            self.job = job
        } else if let track = try? Track(from: decoder) {
            // The oldest queue files hold bare tracks, saved before the app
            // supported ListenBrainz. They wait until the user decides.
            job = ScrobbleSubmissionJob(backend: .compatibility, track: track)
        } else {
            job = nil
        }
    }

    /// The readable jobs and the number of unreadable entries, or nil if the
    /// data is not a list at all.
    static func decodeQueue(_ data: Data) -> (jobs: [ScrobbleSubmissionJob], unreadableCount: Int)? {
        guard let entries = try? JSONDecoder().decode([QueueFileEntry?].self, from: data) else { return nil }
        let jobs = entries.compactMap { $0?.job }
        return (jobs, entries.count - jobs.count)
    }
}

final class ScrobbleQueueStore: ScrobbleQueueStoring {
    let queueFileURL: URL
    private let legacyQueueFileURLs: [URL]
    private let countedListensFileURL: URL
    private let fileManager: FileManager
    /// The current queue file holds something that has not been kept safe yet,
    /// so it must not be overwritten.
    private var needsRescue = false
    private var isSavingBlocked = false
    /// Every listen this copy of the app has read or written. Others in the
    /// file were added by another running copy.
    private var knownFingerprints: Set<String> = []

    init(fileManager: FileManager = .default, appSupportRoot: URL? = nil) {
        self.fileManager = fileManager
        let appSupport = appSupportRoot ?? fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("ListenScrobbler", isDirectory: true)
        try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        queueFileURL = dir.appendingPathComponent("scrobble-queue.json")
        countedListensFileURL = dir.appendingPathComponent("counted-listens.json")
        legacyQueueFileURLs = [
            appSupport
                .appendingPathComponent("OpenScrobbler", isDirectory: true)
                .appendingPathComponent("scrobble-queue.json"),
            appSupport
                .appendingPathComponent("LegacyOpenScrobbler", isDirectory: true)
                .appendingPathComponent("scrobble-queue.json"),
            appSupport
                .appendingPathComponent("LegacyListenScrobbler", isDirectory: true)
                .appendingPathComponent("scrobble-queue.json")
        ]
        migrateLegacyQueueIfNeeded()
        OwnerOnlyFile.restrict(queueFileURL, fileManager: fileManager)
    }

    var storageStatus: ScrobbleQueueStorageStatus {
        ScrobbleQueueStorageStatus(
            unreadableQueueFiles: unreadableQueueFiles + (needsRescue ? [queueFileURL] : []),
            isSavingBlocked: isSavingBlocked
        )
    }

    func loadJobs() -> [ScrobbleSubmissionJob] {
        let data: Data
        do {
            data = try Data(contentsOf: queueFileURL)
        } catch CocoaError.fileReadNoSuchFile {
            return []
        } catch {
            // Leave the file alone: the problem may be gone at the next launch.
            // It is only moved out of the way if something has to be saved.
            needsRescue = true
            return []
        }
        guard !data.isEmpty else { return [] }

        let queue = QueueFileEntry.decodeQueue(data)
        if queue == nil || queue?.unreadableCount != 0 {
            needsRescue = !keepUnreadableCopy(of: data)
        }
        let jobs = (queue?.jobs ?? []).map(\.persistableJob)
        knownFingerprints.formUnion(jobs.map(\.fingerprint))
        return jobs
    }

    func saveJobs(_ jobs: [ScrobbleSubmissionJob]) {
        guard !needsRescue || moveQueueFileAside() else {
            isSavingBlocked = true
            return
        }
        needsRescue = false
        let lock = lockCountedListens()
        defer { lock.map { _ = close($0) } }
        knownFingerprints.formUnion(jobs.map(\.fingerprint))
        let jobsOfOtherCopies = (try? Data(contentsOf: queueFileURL))
            .flatMap(QueueFileEntry.decodeQueue)?.jobs
            .filter { !knownFingerprints.contains($0.fingerprint) } ?? []
        do {
            try OwnerOnlyFile.write(
                JSONEncoder().encode((jobs + jobsOfOtherCopies).map(\.persistableJob)),
                to: queueFileURL
            )
            isSavingBlocked = false
        } catch {
            isSavingBlocked = true
        }
    }

    // MARK: - Unreadable queue files

    private var unreadableFilePrefix: String {
        queueFileURL.deletingPathExtension().lastPathComponent + ".unreadable-"
    }

    private var unreadableQueueFiles: [URL] {
        let directory = queueFileURL.deletingLastPathComponent()
        let names = (try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.filter { $0.hasPrefix(unreadableFilePrefix) }.sorted().map(directory.appendingPathComponent)
    }

    private func makeUnreadableFileURL() -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let name = unreadableFilePrefix + formatter.string(from: Date())
        let directory = queueFileURL.deletingLastPathComponent()
        var url = directory.appendingPathComponent("\(name).json")
        var suffix = 2
        while fileManager.fileExists(atPath: url.path) {
            url = directory.appendingPathComponent("\(name)-\(suffix).json")
            suffix += 1
        }
        return url
    }

    private func keepUnreadableCopy(of data: Data) -> Bool {
        // The queue file is only rewritten when the queue changes, so several
        // launches can find the same content.
        if unreadableQueueFiles.contains(where: { (try? Data(contentsOf: $0)) == data }) {
            return true
        }
        return (try? OwnerOnlyFile.write(data, to: makeUnreadableFileURL())) != nil
    }

    private func moveQueueFileAside() -> Bool {
        do {
            // Unlike copying, this also works for a file that cannot be read.
            try fileManager.moveItem(at: queueFileURL, to: makeUnreadableFileURL())
            return true
        } catch {
            return !fileManager.fileExists(atPath: queueFileURL.path)
        }
    }

    // MARK: - Counted listens

    private struct CountedListen: Codable {
        let track: String
        let startedAt: Date
    }

    func claimListen(_ track: Track, minimumSpacing: TimeInterval) -> Bool {
        // Two copies of the app reach the threshold at the same moment, so the
        // check and the update must be one step across processes. If that is
        // not possible, a duplicate is better than a lost listen.
        guard let lock = lockCountedListens() else { return true }
        defer { close(lock) }

        // Music.app posts both its own and the legacy iTunes notification.
        let player = track.sourceApp == "iTunes" ? "Apple Music" : track.sourceApp ?? ""
        let key = [player, track.artist, track.title].joined(separator: "|").lowercased()
        var listens = (try? Data(contentsOf: countedListensFileURL))
            .flatMap { try? JSONDecoder().decode([CountedListen].self, from: $0) } ?? []
        guard !listens.contains(where: {
            $0.track == key && abs($0.startedAt.timeIntervalSince(track.startedAt)) < minimumSpacing
        }) else {
            return false
        }
        listens.append(CountedListen(track: key, startedAt: track.startedAt))
        if let data = try? JSONEncoder().encode(Array(listens.suffix(20))) {
            try? OwnerOnlyFile.write(data, to: countedListensFileURL)
        }
        return true
    }

    /// Keeps other copies of the app out until the returned file is closed.
    private func lockCountedListens() -> Int32? {
        let lock = open(countedListensFileURL.path + ".lock", O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard lock >= 0 else { return nil }
        var attemptsLeft = 25
        while flock(lock, LOCK_EX | LOCK_NB) != 0 {
            attemptsLeft -= 1
            guard attemptsLeft > 0 else {
                close(lock)
                return nil
            }
            usleep(10_000)
        }
        return lock
    }

    // MARK: - Migration

    private func migrateLegacyQueueIfNeeded() {
        guard !fileManager.fileExists(atPath: queueFileURL.path) else { return }
        for legacyQueueFileURL in legacyQueueFileURLs {
            guard fileManager.fileExists(atPath: legacyQueueFileURL.path) else { continue }
            guard let data = try? Data(contentsOf: legacyQueueFileURL), !data.isEmpty else { continue }
            // A damaged older queue must not hide a valid queue in another
            // legacy location or be deleted as though migration succeeded.
            // One with some readable entries moves over byte for byte, and
            // loading it keeps the rest safe.
            guard let queue = QueueFileEntry.decodeQueue(data),
                  !queue.jobs.isEmpty || queue.unreadableCount == 0 else { continue }
            do {
                try OwnerOnlyFile.write(data, to: queueFileURL)
                try? fileManager.removeItem(at: legacyQueueFileURL)
                return
            } catch {
                // Keep the original so a later launch can retry migration.
            }
        }
    }
}
