import Foundation

/// Submits now-playing and listens to ListenBrainz. Every listen is written to
/// the queue (same job format as the macOS app, `ScrobbleQueueStore`) before it
/// is sent and removed once ListenBrainz has accepted it, so neither an error
/// nor a killed process loses it. A listen sent twice because of that keeps its
/// timestamp, which ListenBrainz recognises as the same listen.
actor DesktopSubmitter {
    struct QueueSummary {
        var pending: [ScrobbleSubmissionJob] = []
        /// Heard with another account than the current one; held until then.
        var otherAccounts: [ScrobbleSubmissionJob] = []
        /// Refused by ListenBrainz for good; kept in the file but not resent.
        var rejected: [ScrobbleSubmissionJob] = []
        var storage = ScrobbleQueueStorageStatus()
    }

    private let listenBrainz: ListenBrainzService
    private let queueStore: ScrobbleQueueStoring
    private let accountName: @Sendable () -> String?
    private let resolveAccount: @Sendable () async -> Void
    private let log: @Sendable (String) -> Void
    private let dryRun: Bool
    private var isFlushing = false
    private var lastProblem: String?
    /// The queue while it cannot be written to disk.
    private var unsavedJobs: [ScrobbleSubmissionJob]?

    init(
        listenBrainz: ListenBrainzService,
        queueStore: ScrobbleQueueStoring,
        accountName: @escaping @Sendable () -> String? = { nil },
        resolveAccount: @escaping @Sendable () async -> Void = {},
        dryRun: Bool = false,
        log: @escaping @Sendable (String) -> Void
    ) {
        self.listenBrainz = listenBrainz
        self.queueStore = queueStore
        self.accountName = accountName
        self.resolveAccount = resolveAccount
        self.dryRun = dryRun
        self.log = log
    }

    func nowPlaying(_ track: Track) async {
        log("▶︎ \(track.artist) — \(track.title) [\(track.sourceApp ?? "?")]")
        guard !dryRun else { return }
        do {
            _ = try await listenBrainz.nowPlaying(track)
        } catch {
            log("now playing failed: \(error.localizedDescription)")
        }
    }

    func scrobble(_ track: Track) async {
        enqueue(track)
        await flushQueue()
    }

    /// Keeps the listen safe without waiting for the network.
    func enqueue(_ track: Track) {
        log("✓ listen \(track.artist) — \(track.title)")
        guard !dryRun else { return }
        let job = ScrobbleSubmissionJob(backend: .listenBrainz, track: track, owner: accountName())
        var jobs = loadJobs()
        if !jobs.contains(where: { $0.fingerprint == job.fingerprint }) {
            jobs.append(job)
            saveJobs(jobs)
        }
        let earlier = lastListens().filter { $0.sourceApp != track.sourceApp }
        if let data = try? JSONEncoder().encode(Array(([track] + earlier).prefix(10))) {
            try? data.write(to: lastListenURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: lastListenURL.path)
        }
    }

    /// The last listen of each player counted by this or an earlier run of the
    /// daemon, newest first. Earlier versions stored a single listen.
    func lastListens() -> [Track] {
        guard let data = try? Data(contentsOf: lastListenURL) else { return [] }
        if let tracks = try? JSONDecoder().decode([Track].self, from: data) { return tracks }
        return (try? JSONDecoder().decode(Track.self, from: data)).map { [$0] } ?? []
    }

    /// Sends the queue, least tried and oldest first, so that a listen that
    /// keeps failing cannot hold back the others. Stops at the first failure
    /// that is not about the listen itself, so an offline machine does not
    /// hammer the API.
    func flushQueue() async {
        guard !dryRun, !isFlushing else { return }
        isFlushing = true
        defer { isFlushing = false }
        if let unsavedJobs { saveJobs(unsavedJobs) }
        await resolveAccount()

        var tried: Set<UUID> = []
        // The queue is read again each time: listens arrive while sending.
        while let job = nextJob(excluding: tried) {
            tried.insert(job.id)
            do {
                try await listenBrainz.submitListenReportingFailure(job.track)
                replaceJob(job, with: nil)
                lastProblem = nil
                if job.attempts > 0 {
                    log("✓ queued listen sent: \(job.track.artist) — \(job.track.title)")
                }
            } catch {
                let failure = error as? ListenBrainzRequestFailure
                var failed = job
                failed.lastError = error.localizedDescription
                if failure?.isPermanentRejection == true {
                    failed.rejectedAt = Date()
                    replaceJob(job, with: failed)
                    log("listen refused by ListenBrainz, set aside: \(job.track.artist) — \(job.track.title): \(error.localizedDescription)")
                    continue
                }
                if failure?.error != .missingToken, failure?.error != .invalidToken {
                    failed.attempts += 1
                }
                replaceJob(job, with: failed)
                if lastProblem != error.localizedDescription {
                    lastProblem = error.localizedDescription
                    log("listens cannot be sent now, \(summary().pending.count) kept in the queue: \(error.localizedDescription)")
                }
                return
            }
        }
    }

    func summary() -> QueueSummary {
        var summary = QueueSummary()
        for job in loadJobs() where job.backend == .listenBrainz {
            if job.isRejected {
                summary.rejected.append(job)
            } else if isForCurrentAccount(job) {
                summary.pending.append(job)
            } else {
                summary.otherAccounts.append(job)
            }
        }
        summary.storage = queueStore.storageStatus
        return summary
    }

    // MARK: - Queue

    private var lastListenURL: URL {
        queueStore.queueFileURL.deletingLastPathComponent().appendingPathComponent("last-listen.json")
    }

    private func nextJob(excluding tried: Set<UUID>) -> ScrobbleSubmissionJob? {
        summary().pending
            .filter { !tried.contains($0.id) }
            .min { ($0.attempts, $0.createdAt) < ($1.attempts, $1.createdAt) }
    }

    private func isForCurrentAccount(_ job: ScrobbleSubmissionJob) -> Bool {
        guard let owner = job.owner else { return true }
        return owner.lowercased() == accountName()?.lowercased()
    }

    private func replaceJob(_ job: ScrobbleSubmissionJob, with replacement: ScrobbleSubmissionJob?) {
        guard replacement != job else { return }
        saveJobs(loadJobs().compactMap { $0.id == job.id ? replacement : $0 })
    }

    private func loadJobs() -> [ScrobbleSubmissionJob] {
        unsavedJobs ?? queueStore.loadJobs()
    }

    private func saveJobs(_ jobs: [ScrobbleSubmissionJob]) {
        queueStore.saveJobs(jobs)
        guard queueStore.storageStatus.isSavingBlocked else {
            unsavedJobs = nil
            return
        }
        if unsavedJobs == nil {
            log("cannot write \(queueStore.queueFileURL.path): the queue is only in memory")
        }
        unsavedJobs = jobs
    }
}

/// Wires a `PlayerMonitor` to the timing rules and the submitter. Events and
/// clock ticks flow through one `AsyncStream`, so they are handled strictly in
/// order without locks. Each carries the time it happened: handling it late
/// must not count as listening time.
final class DesktopDaemon {
    private enum Input {
        case event(PlayerEvent)
        case tick
        case retry
    }

    private let monitor: PlayerMonitor
    private let submitter: DesktopSubmitter
    private let retryInterval: TimeInterval

    init(monitor: PlayerMonitor, submitter: DesktopSubmitter, retryInterval: TimeInterval = 120) {
        self.monitor = monitor
        self.submitter = submitter
        self.retryInterval = retryInterval
    }

    func run() async {
        let (stream, continuation) = AsyncStream<(input: Input, date: Date)>.makeStream()
        monitor.onEvent = { continuation.yield((.event($0), Date())) }
        monitor.start()

        let ticker = Task {
            var seconds = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                seconds += 1
                continuation.yield((.tick, Date()))
                if seconds % max(1, Int(retryInterval)) == 0 { continuation.yield((.retry, Date())) }
            }
        }
        defer {
            ticker.cancel()
            monitor.stop()
        }

        let submitter = submitter
        var session = DesktopScrobbleSession(lastListened: await submitter.lastListens())
        var previousDate: Date?
        Task { await submitter.flushQueue() }
        for await (input, date) in stream {
            // There is a tick every second, so a larger step means that the
            // computer slept or its clock was changed.
            if let previousDate {
                let step = date.timeIntervalSince(previousDate)
                if step < 0 || step > 10 { session.skipTime(step) }
            }
            previousDate = date

            let actions: [DesktopScrobbleSession.Action]
            switch input {
            case let .event(event):
                actions = session.handle(event, at: date)
            case .tick:
                actions = session.tick(at: date)
            case .retry:
                Task { await submitter.flushQueue() }
                actions = []
            }
            for action in actions {
                switch action {
                case let .nowPlaying(track):
                    Task { await submitter.nowPlaying(track) }
                case let .scrobble(track):
                    await submitter.enqueue(track)
                    Task { await submitter.flushQueue() }
                }
            }
        }
    }
}
