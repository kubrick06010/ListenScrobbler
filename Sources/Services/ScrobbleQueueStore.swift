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
    /// The ListenBrainz user who heard this, if known.
    var owner: String?
    var attempts: Int
    var lastError: String?
    /// Set when the service refused this listen for good. The job stays in the
    /// queue with `lastError` as the reason, but is not sent again.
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
        return ScrobbleSubmissionJob(
            id: id,
            backend: backend,
            track: sanitizedTrack,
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
    /// submitted: untouched copies of the queue file, or the file itself while
    /// it has not been possible to copy it.
    var unreadableQueueFiles: [URL] = []
    /// The last changes to the queue are not on disk.
    var isSavingBlocked = false
}

protocol ScrobbleQueueStoring {
    var queueFileURL: URL { get }
    var storageStatus: ScrobbleQueueStorageStatus { get }
    func load() -> [Track]
    func save(_ tracks: [Track])
    func loadJobs() -> [ScrobbleSubmissionJob]
    func saveJobs(_ jobs: [ScrobbleSubmissionJob])
}

extension ScrobbleQueueStoring {
    var storageStatus: ScrobbleQueueStorageStatus { ScrobbleQueueStorageStatus() }

    /// Updates only the typed artwork value for an existing job. This default
    /// implementation keeps lightweight test stores source-compatible while
    /// allowing queue surfaces to persist a newly resolved result.
    func persistArtworkResolution(_ resolution: ArtworkResolution, for jobID: UUID) {
        let updatedJobs = loadJobs().map { job -> ScrobbleSubmissionJob in
            guard job.id == jobID else { return job }
            return ScrobbleSubmissionJob(
                id: job.id,
                backend: job.backend,
                track: job.track.replacingArtworkResolution(resolution.automaticArtworkResolution),
                createdAt: job.createdAt,
                owner: job.owner,
                attempts: job.attempts,
                lastError: job.lastError,
                rejectedAt: job.rejectedAt
            )
        }
        saveJobs(updatedJobs)
    }
}

extension ScrobbleQueueStoring {
    func loadJobs() -> [ScrobbleSubmissionJob] {
        load().map { ScrobbleSubmissionJob(backend: .compatibility, track: $0) }
    }

    func saveJobs(_ jobs: [ScrobbleSubmissionJob]) {
        var seen: Set<String> = []
        let tracks = jobs.compactMap { job -> Track? in
            guard !seen.contains(job.track.fingerprint) else { return nil }
            seen.insert(job.track.fingerprint)
            return job.persistableJob.track
        }
        save(tracks)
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
            job = ScrobbleSubmissionJob(backend: .compatibility, track: track)
        } else {
            job = nil
        }
    }
}

final class ScrobbleQueueStore: ScrobbleQueueStoring {
    let queueFileURL: URL
    private let legacyQueueFileURLs: [URL]
    private let fileManager: FileManager
    /// The queue file holds something that has not been kept safe yet, so it
    /// must not be overwritten.
    private var needsRescue = false
    private var isSavingBlocked = false

    init(fileManager: FileManager = .default, appSupportRoot: URL? = nil) {
        self.fileManager = fileManager
        let appSupport = appSupportRoot ?? fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("ListenScrobbler", isDirectory: true)
        try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        // Listening history is private. On Windows these bits only control the
        // read-only flag; the profile folder's access list protects the file.
        try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        queueFileURL = dir.appendingPathComponent("scrobble-queue.json")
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
        restrictToOwner(queueFileURL)
    }

    var storageStatus: ScrobbleQueueStorageStatus {
        ScrobbleQueueStorageStatus(
            unreadableQueueFiles: unreadableQueueFiles + (needsRescue ? [queueFileURL] : []),
            isSavingBlocked: isSavingBlocked
        )
    }

    func load() -> [Track] {
        guard let data = try? Data(contentsOf: queueFileURL) else { return [] }
        return ((try? JSONDecoder().decode([Track].self, from: data)) ?? [])
            .map { $0.replacingArtworkResolution($0.persistableArtworkResolution) }
    }

    func save(_ tracks: [Track]) {
        let sanitizedTracks = tracks.map { $0.replacingArtworkResolution($0.persistableArtworkResolution) }
        write(sanitizedTracks)
    }

    func loadJobs() -> [ScrobbleSubmissionJob] {
        guard fileManager.fileExists(atPath: queueFileURL.path) else {
            needsRescue = false
            return []
        }
        guard let data = try? Data(contentsOf: queueFileURL) else {
            // Leave the file alone: the problem may be gone the next time. It
            // is only moved out of the way if something has to be saved.
            needsRescue = true
            return []
        }
        let entries = data.isEmpty ? [] : try? JSONDecoder().decode([QueueFileEntry?].self, from: data)
        let jobs = (entries ?? []).compactMap { $0?.job }
        needsRescue = (entries == nil || jobs.count != entries?.count) && !keepUnreadableCopy(of: data)
        return jobs.map(\.persistableJob)
    }

    func saveJobs(_ jobs: [ScrobbleSubmissionJob]) {
        write(jobs.map(\.persistableJob))
    }

    private func write<T: Encodable>(_ entries: [T]) {
        do {
            if needsRescue {
                // Unlike copying, this also works for a file that cannot be read.
                try fileManager.moveItem(at: queueFileURL, to: makeUnreadableFileURL())
                needsRescue = false
            }
            try JSONEncoder().encode(entries).write(to: queueFileURL, options: .atomic)
            restrictToOwner(queueFileURL)
            isSavingBlocked = false
        } catch {
            isSavingBlocked = true
        }
    }

    private func restrictToOwner(_ url: URL) {
        try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    // MARK: - Unreadable queue files

    private var unreadableFilePrefix: String {
        queueFileURL.deletingPathExtension().lastPathComponent + ".unreadable-"
    }

    private var unreadableQueueFiles: [URL] {
        let directory = queueFileURL.deletingLastPathComponent()
        let names = (try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.filter { $0.hasPrefix(unreadableFilePrefix) }.sorted().map { directory.appendingPathComponent($0) }
    }

    private func makeUnreadableFileURL() -> URL {
        queueFileURL.deletingLastPathComponent()
            .appendingPathComponent("\(unreadableFilePrefix)\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(8)).json")
    }

    private func keepUnreadableCopy(of data: Data) -> Bool {
        // The queue file is only rewritten when the queue changes, so the same
        // content can be found several times.
        if unreadableQueueFiles.contains(where: { (try? Data(contentsOf: $0)) == data }) {
            return true
        }
        let url = makeUnreadableFileURL()
        guard (try? data.write(to: url, options: .atomic)) != nil else { return false }
        restrictToOwner(url)
        return true
    }

    private func migrateLegacyQueueIfNeeded() {
        guard !fileManager.fileExists(atPath: queueFileURL.path) else { return }
        for legacyQueueFileURL in legacyQueueFileURLs {
            guard fileManager.fileExists(atPath: legacyQueueFileURL.path) else { continue }
            guard let data = try? Data(contentsOf: legacyQueueFileURL), !data.isEmpty else { continue }
            // A damaged older queue must not hide a valid queue in another
            // legacy location or be deleted as though migration succeeded.
            let decoder = JSONDecoder()
            guard (try? decoder.decode([ScrobbleSubmissionJob].self, from: data)) != nil
                || (try? decoder.decode([Track].self, from: data)) != nil else { continue }
            do {
                try data.write(to: queueFileURL, options: .atomic)
                try? fileManager.removeItem(at: legacyQueueFileURL)
                return
            } catch {
                // Keep the original so a later launch can retry migration.
            }
        }
    }
}
