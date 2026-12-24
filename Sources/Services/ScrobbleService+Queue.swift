import Foundation

// Sending queued listens, and what to do when that fails.
@MainActor
extension ScrobbleService {
    private enum SubmissionFailure {
        /// The service, or the way to it, is not working: wait before sending
        /// it anything.
        case serviceUnavailable(retryAfter: TimeInterval?)
        /// Perhaps only this listen: try it again later without delaying others.
        case listenFailed
        /// Pointless to repeat until the user signs in or saves a new token.
        case needsAuthentication
        /// The service refused this listen for good.
        case rejected
    }

    func submitQueued() async {
        // Jobs whose backend is switched off, signed out or has a rejected
        // token are held in the queue. On their own they are no reason to run.
        guard scrobblingEnabled, !submittableBackends.isEmpty else {
            cancelRetrySchedule()
            return
        }
        // Connectivity, proxy and manual retries can all fire while a pass is
        // already running. Overlapping passes would submit the same jobs twice;
        // the running pass reschedules itself if anything is left.
        guard !isSubmittingQueue else { return }
        cancelRetrySchedule()
        // The timer may fire a moment early.
        let deadline = retryClock().addingTimeInterval(0.5)
        servicePauses = servicePauses.filter { $0.value.until > deadline }
        let dueJobs = jobsDue(by: deadline)
        guard !dueJobs.isEmpty else {
            scheduleRetryIfNeeded()
            return
        }
        isSubmittingQueue = true
        queueSubmitAttempts += 1
        lastAPIError = nil
        if !isListenBrainzTokenRejected {
            listenBrainzLastError = nil
        }

        if dueJobs.contains(where: { $0.backend == .listenBrainz }), !isListenBrainzAccountIdentified {
            await identifyListenBrainzAccount()
        }

        for dueJob in dueJobs {
            // Checked per job: a failure earlier in this pass can take the
            // backend out of action for the jobs that follow, and the user can
            // remove jobs or switch submissions off while a request is running.
            guard scrobblingEnabled else { break }
            guard let job = queuedSubmissionJobs.first(where: { $0.id == dueJob.id }),
                  canSubmit(to: job.backend), servicePauses[job.backend] == nil else { continue }
            if job.backend == .listenBrainz {
                guard isListenBrainzAccountIdentified, !belongsToAnotherUser(job) else { continue }
            }
            let credentials = listenBrainzCredentials
            do {
                switch job.backend {
                case .compatibility:
                    try await api.scrobble(job.track)
                case .listenBrainz:
                    try await listenBrainz.submitListenReportingFailure(job.track)
                    listenBrainzStatus = AppLocalization.string("Submitted listen")
                }
                handleSubmitted(job)
            } catch {
                // A cancelled request is not an attempt: the next pass sends it.
                guard !isCancellation(error) else { break }
                if (error as? ListenBrainzRequestFailure)?.error == .invalidToken {
                    rejectedListenBrainzCredentials = credentials
                }
                handleSubmissionFailure(of: job, error: error)
            }
        }

        isSubmittingQueue = false
        if submittableBackends.isEmpty {
            resetRetryBackoff()
        } else {
            scheduleRetryIfNeeded()
        }
    }

    /// New listens go first, so one that keeps making the service fail cannot
    /// stand in their way.
    private func jobsDue(by deadline: Date) -> [ScrobbleSubmissionJob] {
        let dueJobs = submittableJobs.filter { nextAttemptDate(for: $0) <= deadline }
        return dueJobs.filter { $0.attempts == 0 } + dueJobs.filter { $0.attempts > 0 }
    }

    // Both edit and save the live queue job by job: tracks that finished
    // playing, or a queue the user cleared, while the request was running must
    // not be undone, and quitting halfway must not send a listen again.

    private func handleSubmitted(_ job: ScrobbleSubmissionJob) {
        recentScrobbles[job.track.fingerprint] = .now
        lastSubmittedAt = .now
        // The service works, so jobs that failed because of it can go now.
        retryHolds = retryHolds.filter { !$0.value.isServiceWide && $0.key != job.id }
        retryDelaySeconds = initialRetryDelaySeconds
        queuedSubmissionJobs.removeAll { $0.id == job.id }
        persistQueue()
    }

    private func handleSubmissionFailure(of job: ScrobbleSubmissionJob, error: Error) {
        queueSubmitFailures += 1
        if let failure = error as? ListenBrainzRequestFailure {
            handleListenBrainz(error: failure.error)
        } else {
            handle(error: error)
        }

        let attempts = job.attempts + 1
        let failure = submissionFailure(for: error)
        switch failure {
        case let .serviceUnavailable(retryAfter):
            holdRetry(of: job.id, attempts: attempts, isServiceWide: true)
            pauseSubmissions(to: job.backend, retryAfter: retryAfter)
        case .listenFailed:
            holdRetry(of: job.id, attempts: attempts, isServiceWide: false)
        case .needsAuthentication:
            // Keep the job until the user signs in again. Signing out
            // holds the remaining jobs for the same backend.
            if job.backend == .compatibility {
                signOut()
            }
        case .rejected:
            break
        }

        guard let index = queuedSubmissionJobs.firstIndex(where: { $0.id == job.id }) else { return }
        queuedSubmissionJobs[index].attempts = attempts
        queuedSubmissionJobs[index].lastError = error.localizedDescription
        if case .rejected = failure {
            queuedSubmissionJobs[index].rejectedAt = .now
        }
        persistQueue()
    }

    private func holdRetry(of jobID: UUID, attempts: Int, isServiceWide: Bool) {
        // 2^13 already exceeds the maximum.
        let delay = min(1 << min(attempts, 13), maximumRetryDelaySeconds)
        retryHolds[jobID] = RetryHold(
            until: retryClock().addingTimeInterval(Double(delay) * retryJitter()),
            isServiceWide: isServiceWide
        )
    }

    func pauseSubmissions(to backend: ScrobbleBackend, retryAfter: TimeInterval?) {
        let requested = retryAfter.flatMap { $0.isFinite && $0 > 0 ? min($0, 24 * 60 * 60) : nil }
        let delay = max(requested ?? 0, Double(retryDelaySeconds) * retryJitter())
        servicePauses[backend] = ServicePause(
            until: retryClock().addingTimeInterval(delay),
            isRequiredByServer: requested != nil
        )
        retryDelaySeconds = min(retryDelaySeconds * 2, maximumRetryDelaySeconds)
    }

    func queueCurrentTrack() {
        guard let currentTrack, scrobblingEnabled else { return }
        queueIfEligible(currentTrack)
    }

    /// The user asked for everything to be tried again, so this includes the
    /// listens a service refused.
    func retryQueueNow() async {
        guard scrobblingEnabled else { return }
        if queuedSubmissionJobs.contains(where: \.isRejected) {
            for index in queuedSubmissionJobs.indices {
                queuedSubmissionJobs[index].rejectedAt = nil
            }
            persistQueue()
        }
        resetRetryBackoff(includingServerPauses: true)
        await submitQueued()
    }

    func retryJob(id: UUID) async {
        guard scrobblingEnabled, let index = queuedSubmissionJobs.firstIndex(where: { $0.id == id }) else { return }
        queuedSubmissionJobs[index].rejectedAt = nil
        persistQueue()
        retryHolds[id] = nil
        endServicePauses()
        await submitQueued()
    }

    func removeJob(id: UUID) {
        queuedSubmissionJobs.removeAll { $0.id == id }
        retryHolds[id] = nil
        persistQueue()
        if submittableBackends.isEmpty {
            resetRetryBackoff()
        }
    }

    /// Whether a job was queued for the old compatibility service and has no
    /// session to be sent with. Nothing will happen to it without the user.
    func isWaitingForCompatibilityService(_ job: ScrobbleSubmissionJob) -> Bool {
        job.backend == .compatibility && !canSubmit(to: .compatibility)
    }

    /// Redirects a listen queued for the compatibility service. Only on request:
    /// the user may already have it in ListenBrainz from another source.
    func sendJobToListenBrainz(id: UUID) {
        guard let index = queuedSubmissionJobs.firstIndex(where: { $0.id == id }),
              queuedSubmissionJobs[index].backend == .compatibility else { return }
        let job = queuedSubmissionJobs[index]
        let redirected = ScrobbleSubmissionJob(
            backend: .listenBrainz,
            track: job.track,
            createdAt: job.createdAt,
            owner: listenBrainzUsername?.nilIfBlank
        )
        if queuedSubmissionJobs.contains(where: { $0.fingerprint == redirected.fingerprint }) {
            queuedSubmissionJobs.remove(at: index)
        } else {
            queuedSubmissionJobs[index] = redirected
        }
        persistQueue()
        scheduleRetryIfNeeded()
    }

    private func retryAfterInterruption() async {
        guard scrobblingEnabled else { return }
        resetRetryBackoff()
        await submitQueued()
    }

    /// The network path came back or the Mac woke up: retry now rather than
    /// waiting out a backoff that may have grown to two hours while offline.
    func handleConnectivityRestored() {
        guard !queuedSubmissionJobs.isEmpty else { return }
        guard connectivityRetryTask == nil else { return }
        connectivityRetryTask = Task { [weak self] in
            await self?.retryAfterInterruption()
            self?.connectivityRetryTask = nil
        }
    }

    /// The user edited the proxy. Clients read the session per request, so a
    /// fresh attempt goes through the new proxy.
    func handleProxySettingsChanged() {
        guard !queuedSubmissionJobs.isEmpty else { return }
        proxyRetryTask?.cancel()
        let delay = proxyRetryDebounceNanoseconds
        proxyRetryTask = Task { [weak self] in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
            }
            guard !Task.isCancelled else { return }
            await self?.retryAfterInterruption()
        }
    }

    func clearQueue() {
        queuedSubmissionJobs.removeAll()
        resetRetryBackoff()
        persistQueue()
    }

    /// Call after every change to `queuedSubmissionJobs`.
    func persistQueue() {
        queuedScrobbles = uniqueQueuedTracks(from: queuedSubmissionJobs)
        queueStore.saveJobs(queuedSubmissionJobs)
        let status = queueStore.storageStatus
        if status != queueStorageStatus {
            queueStorageStatus = status
        }
    }

    private func submissionFailure(for error: Error) -> SubmissionFailure {
        if let failure = error as? ListenBrainzRequestFailure {
            if failure.isPermanentRejection { return .rejected }
            switch (failure.error, failure.statusCode) {
            case (.missingToken, _), (.invalidToken, _):
                return .needsAuthentication
            case (_, 413), (_, 422):
                return .listenFailed
            default:
                // Without a connection, during an outage, or with a wrong
                // server address or proxy, every listen would fail the same way.
                return .serviceUnavailable(retryAfter: failure.retryAfter)
            }
        }
        guard let apiError = error as? CompatibilityAPIError else {
            return .serviceUnavailable(retryAfter: nil)
        }
        switch apiError {
        case let .rateLimited(retryAfter):
            return .serviceUnavailable(retryAfter: retryAfter.map(TimeInterval.init))
        case .networkUnavailable, .transport, .invalidResponse:
            return .serviceUnavailable(retryAfter: nil)
        case .missingSession, .invalidCredentials, .invalidSession:
            return .needsAuthentication
        case .api:
            return .rejected
        }
    }

    func scheduleRetryIfNeeded() {
        // Held or rejected jobs alone must not schedule anything, or the timer
        // would fire forever without sending a single request.
        guard scrobblingEnabled else { return }
        // The running pass schedules the next one itself when it ends.
        guard !isSubmittingQueue else { return }
        guard let dueDate = submittableJobs.map(nextAttemptDate).min() else { return }

        let now = retryClock()
        let shortestDelay = max(1, Double(initialRetryDelaySeconds) * retryJitter())
        let fireDate = max(now.addingTimeInterval(shortestDelay), dueDate)
        // A new listen must not wait for the retry of an older one.
        if let nextRetryAt, nextRetryAt <= fireDate { return }
        isRetryScheduled = true
        nextRetryAt = fireDate
        let delay = fireDate.timeIntervalSince(now)

        retryTask?.cancel()
        retryTask = Task {
            await sleepFunction(UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard !Task.isCancelled else { return }
                self.isRetryScheduled = false
                self.nextRetryAt = nil
                // Clear task reference before submit; submitQueued() may reset retry state.
                self.retryTask = nil
            }
            guard !Task.isCancelled else { return }
            await submitQueued()
        }
    }

    private func nextAttemptDate(for job: ScrobbleSubmissionJob) -> Date {
        max(
            retryHolds[job.id]?.until ?? .distantPast,
            servicePauses[job.backend]?.until ?? .distantPast
        )
    }

    /// Call after a change to a backend's settings or session. Jobs that were
    /// held until now start with a fresh backoff instead of waiting out one
    /// that grew for another backend; if nothing is left to send, a pending
    /// retry is dropped.
    func updateRetrySchedule(previouslySubmittable: Set<ScrobbleBackend>) {
        let submittable = submittableBackends
        if submittable.isEmpty || !submittable.isSubset(of: previouslySubmittable) {
            resetRetryBackoff()
        }
        scheduleRetryIfNeeded()
    }

    func cancelRetrySchedule() {
        retryTask?.cancel()
        retryTask = nil
        isRetryScheduled = false
        nextRetryAt = nil
    }

    func resetRetryBackoff(includingServerPauses: Bool = false) {
        cancelRetrySchedule()
        retryDelaySeconds = initialRetryDelaySeconds
        retryHolds.removeAll()
        endServicePauses(includingServerPauses: includingServerPauses)
    }

    private func endServicePauses(includingServerPauses: Bool = false) {
        servicePauses = servicePauses.filter { $0.value.isRequiredByServer && !includingServerPauses }
    }

    /// Whether a listen was heard by a ListenBrainz user other than the one who
    /// is connected now. It waits until that user connects again. While nobody
    /// knows whose the current token is, nothing is ruled out.
    func belongsToAnotherUser(_ job: ScrobbleSubmissionJob) -> Bool {
        guard job.backend == .listenBrainz, let owner = job.owner, isListenBrainzAccountIdentified else { return false }
        return owner.caseInsensitiveCompare(listenBrainzUsername ?? "") != .orderedSame
    }

    func adoptOwnerlessJobs() {
        guard let username = listenBrainzUsername?.nilIfBlank,
              queuedSubmissionJobs.contains(where: { $0.backend == .listenBrainz && $0.owner == nil }) else { return }
        for index in queuedSubmissionJobs.indices
        where queuedSubmissionJobs[index].backend == .listenBrainz && queuedSubmissionJobs[index].owner == nil {
            queuedSubmissionJobs[index].owner = username
        }
        persistQueue()
    }

    func canSubmit(to backend: ScrobbleBackend) -> Bool {
        switch backend {
        case .compatibility:
            // Without credentials for the service the app runs a preview client
            // that accepts any sign-in and discards what it is given.
            return isAuthenticated && api.isConfigured
        case .listenBrainz:
            return listenBrainz.isReadyForListenSubmission && !isListenBrainzTokenRejected
        }
    }

    func uniqueQueuedTracks(from jobs: [ScrobbleSubmissionJob]) -> [Track] {
        var seen: Set<String> = []
        return jobs.compactMap { job in
            guard !seen.contains(job.track.fingerprint) else { return nil }
            seen.insert(job.track.fingerprint)
            return job.track
        }
    }

    /// Backends that have jobs to be sent and can take them right now.
    var submittableBackends: Set<ScrobbleBackend> {
        Set(submittableJobs.map(\.backend))
    }

    var submittableJobs: [ScrobbleSubmissionJob] {
        let backends = Set(queuedSubmissionJobs.map(\.backend)).filter { canSubmit(to: $0) }
        return queuedSubmissionJobs.filter {
            !$0.isRejected && backends.contains($0.backend) && !belongsToAnotherUser($0)
        }
    }

    var activeSubmissionBackends: [ScrobbleBackend] {
        var backends: [ScrobbleBackend] = []
        if canSubmit(to: .compatibility) {
            backends.append(.compatibility)
        }
        if listenBrainz.isReadyForListenSubmission {
            backends.append(.listenBrainz)
        }
        return backends
    }
}
