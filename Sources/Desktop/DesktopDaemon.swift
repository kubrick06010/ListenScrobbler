import Foundation

/// Submits now-playing and listens to ListenBrainz, persisting failed listens
/// in the same job format the macOS app uses (`ScrobbleQueueStore`).
actor DesktopSubmitter {
    private let listenBrainz: ListenBrainzService
    private let queueStore: ScrobbleQueueStoring
    private let log: @Sendable (String) -> Void
    private let dryRun: Bool

    init(
        listenBrainz: ListenBrainzService,
        queueStore: ScrobbleQueueStoring,
        dryRun: Bool = false,
        log: @escaping @Sendable (String) -> Void
    ) {
        self.listenBrainz = listenBrainz
        self.queueStore = queueStore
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
        log("✓ listen \(track.artist) — \(track.title)")
        guard !dryRun else { return }
        do {
            try await listenBrainz.submitListen(track)
        } catch {
            log("listen submit failed, queued: \(error.localizedDescription)")
            var jobs = queueStore.loadJobs()
            let job = ScrobbleSubmissionJob(backend: .listenBrainz, track: track, attempts: 1, lastError: error.localizedDescription)
            if !jobs.contains(where: { $0.fingerprint == job.fingerprint }) {
                jobs.append(job)
                queueStore.saveJobs(jobs)
            }
        }
    }

    /// Retries queued ListenBrainz jobs oldest first; stops at the first
    /// failure so an offline machine does not hammer the API.
    func flushQueue() async {
        guard !dryRun else { return }
        var jobs = queueStore.loadJobs()
        guard jobs.contains(where: { $0.backend == .listenBrainz }) else { return }
        var remaining: [ScrobbleSubmissionJob] = []
        var blocked = false
        for var job in jobs {
            guard job.backend == .listenBrainz, !blocked else {
                remaining.append(job)
                continue
            }
            do {
                try await listenBrainz.submitListen(job.track)
                log("✓ queued listen sent: \(job.track.artist) — \(job.track.title)")
            } catch {
                job.attempts += 1
                job.lastError = error.localizedDescription
                remaining.append(job)
                blocked = true
            }
        }
        jobs = remaining
        queueStore.saveJobs(jobs)
    }

    func pendingCount() -> Int {
        queueStore.loadJobs().filter { $0.backend == .listenBrainz }.count
    }
}

/// Wires a `PlayerMonitor` to the timing rules and the submitter. Events and
/// clock ticks flow through one `AsyncStream`, so they are handled strictly in
/// order without locks.
final class DesktopDaemon {
    private enum Input {
        case event(PlayerEvent)
        case tick
        case retry
    }

    private let monitor: PlayerMonitor
    private let submitter: DesktopSubmitter
    private let retryInterval: TimeInterval
    private var session = DesktopScrobbleSession()

    init(monitor: PlayerMonitor, submitter: DesktopSubmitter, retryInterval: TimeInterval = 120) {
        self.monitor = monitor
        self.submitter = submitter
        self.retryInterval = retryInterval
    }

    func run() async {
        let (stream, continuation) = AsyncStream<Input>.makeStream()
        monitor.onEvent = { continuation.yield(.event($0)) }
        monitor.start()

        let ticker = Task {
            var seconds = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                seconds += 1
                continuation.yield(.tick)
                if seconds % max(1, Int(retryInterval)) == 0 { continuation.yield(.retry) }
            }
        }
        defer {
            ticker.cancel()
            monitor.stop()
        }

        await submitter.flushQueue()
        for await input in stream {
            let actions: [DesktopScrobbleSession.Action]
            switch input {
            case let .event(event):
                actions = session.handle(event, at: Date())
            case .tick:
                actions = session.tick(at: Date())
            case .retry:
                await submitter.flushQueue()
                actions = []
            }
            for action in actions {
                switch action {
                case let .nowPlaying(track):
                    let submitter = submitter
                    Task { await submitter.nowPlaying(track) }
                case let .scrobble(track):
                    await submitter.scrobble(track)
                }
            }
        }
    }
}
