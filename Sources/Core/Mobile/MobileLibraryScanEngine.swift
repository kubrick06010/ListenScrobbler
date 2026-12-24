import Foundation

public struct MobileLibraryScanSummary: Equatable {
    public var detected: Int
    public var submitted: Int
    public var failed: Int
    public var retried: Int
    public var retrySubmitted: Int
    public var retryFailed: Int
    public var pending: Int
    public var baselineCreated: Bool
    /// Plays ListenBrainz already had, for example from the Mac app.
    public var alreadySubmitted: Int
    /// Plays that were counted but not submitted because they have no date.
    public var undatedPlays: Int

    public init(
        detected: Int = 0,
        submitted: Int = 0,
        failed: Int = 0,
        retried: Int = 0,
        retrySubmitted: Int = 0,
        retryFailed: Int = 0,
        pending: Int = 0,
        baselineCreated: Bool = false,
        alreadySubmitted: Int = 0,
        undatedPlays: Int = 0
    ) {
        self.detected = detected
        self.submitted = submitted
        self.failed = failed
        self.retried = retried
        self.retrySubmitted = retrySubmitted
        self.retryFailed = retryFailed
        self.pending = pending
        self.baselineCreated = baselineCreated
        self.alreadySubmitted = alreadySubmitted
        self.undatedPlays = undatedPlays
    }

    public var message: String {
        if baselineCreated {
            return AppLocalization.string("Baseline created. Future scans will submit new plays.")
        }
        if retried > 0, detected == 0 {
            if retryFailed > 0 {
                return AppLocalization.localizedStringWithFormat(
                    AppLocalization.string("Submitted %d pending plays. %d still pending retry."),
                    retrySubmitted,
                    pending
                )
            }
            return AppLocalization.localizedStringWithFormat(AppLocalization.string("Submitted %d pending plays."), retrySubmitted)
        }
        if detected == 0 {
            return AppLocalization.string("No new Music library plays detected.")
        }
        if failed > 0 {
            return AppLocalization.localizedStringWithFormat(
                AppLocalization.string("Submitted %d of %d detected plays. %d pending retry."),
                submitted,
                detected,
                pending
            )
        }
        return AppLocalization.localizedStringWithFormat(AppLocalization.string("Submitted %d new plays."), submitted)
    }
}

public struct MobileLibraryScanResult: Equatable {
    public let summary: MobileLibraryScanSummary
    public let lastError: String?

    public var shouldRefreshListens: Bool {
        summary.submitted > 0 || summary.retrySubmitted > 0
    }
}

/// The account's most recent listens on ListenBrainz.
public struct MobileSubmittedHistory: Equatable {
    public let listens: [MobileListenSummary]
    /// `listens` has no gaps after this moment.
    public let completeSince: Date

    public init(listens: [MobileListenSummary], completeSince: Date) {
        self.listens = listens
        self.completeSince = completeSince
    }
}

/// Turns library changes into listens on ListenBrainz.
///
/// The app can be killed at any point, so every step is written down first:
/// new plays join the queue, then the baseline moves past them, and only then
/// is anything sent. A play leaves the queue once ListenBrainz has accepted it.
/// If the app dies in between, the play is sent again with the same time and
/// track, which `history` recognises and ListenBrainz itself ignores.
public struct MobileLibraryScanEngine {
    private let accountName: String
    private let stateStore: MobileLibraryScanStateStoring
    private let pendingStore: MobilePendingScrobbleStoring
    private let history: (Date) async throws -> MobileSubmittedHistory
    private let historyDuring: (ClosedRange<Date>) async throws -> MobileSubmittedHistory
    private let submit: (MobileScrobbleCandidate) async throws -> Void

    /// - Parameter history: Returns the account's listens since a date. Nothing
    ///   is submitted when it throws, because a play could be a duplicate.
    /// - Parameter historyDuring: Returns the account's listens in a period, for
    ///   plays older than what `history` could return.
    public init(
        accountName: String,
        stateStore: MobileLibraryScanStateStoring,
        pendingStore: MobilePendingScrobbleStoring,
        history: @escaping (Date) async throws -> MobileSubmittedHistory,
        historyDuring: @escaping (ClosedRange<Date>) async throws -> MobileSubmittedHistory,
        submit: @escaping (MobileScrobbleCandidate) async throws -> Void
    ) {
        self.accountName = accountName
        self.stateStore = stateStore
        self.pendingStore = pendingStore
        self.history = history
        self.historyDuring = historyDuring
        self.submit = submit
    }

    /// - Parameter readAt: When `current` was read from the library.
    public func scan(
        current: [String: MobileLibraryItemSnapshot],
        readAt: Date
    ) async throws -> MobileLibraryScanResult {
        let pending = try pendingStore.load()

        // Another account's baseline says nothing about which plays belong to
        // this one, so a new account starts from here.
        guard var state = try stateStore.load(),
              state.accountName?.caseInsensitiveCompare(accountName) == .orderedSame else {
            try stateStore.save(
                MobileLibraryScanState(
                    accountName: accountName,
                    trackingSince: readAt,
                    lastScanAt: readAt,
                    snapshots: current
                )
            )
            let ownPending = pending.filter { $0.belongs(to: accountName) }
            return MobileLibraryScanResult(
                summary: MobileLibraryScanSummary(pending: ownPending.count, baselineCreated: true),
                lastError: nil
            )
        }

        let changes = MobileLibraryScrobbleDiffer.changes(since: state, current: current)
        let detected = changes.deltas
            .map { MobilePendingScrobble(libraryItemID: $0.id, candidate: $0.candidate, accountName: accountName) }
            .filter { item in !pending.contains { $0.id == item.id } }
        if !detected.isEmpty {
            try pendingStore.save(pending + detected)
        }

        state.snapshots = changes.snapshots
        state.lastScanAt = readAt
        do {
            try stateStore.save(state)
        } catch {
            // The next scan will find the same plays again.
            if !detected.isEmpty {
                try? pendingStore.save(pending)
            }
            throw error
        }

        return try await submitPending(
            detectedIDs: Set(detected.map(\.id)),
            undatedPlays: changes.undatedPlays
        )
    }

    /// Submits what earlier scans could not, without reading the library.
    public func retryPending() async throws -> MobileLibraryScanResult {
        try await submitPending(detectedIDs: [], undatedPlays: 0)
    }

    private func submitPending(
        detectedIDs: Set<String>,
        undatedPlays: Int
    ) async throws -> MobileLibraryScanResult {
        var queue = try pendingStore.load()
        // Items that failed before go last, so one that ListenBrainz refuses
        // every time cannot hold up the others.
        let items = queue
            .filter { $0.belongs(to: accountName) && $0.isRefused != true }
            .sorted { ($0.attempts, $0.createdAt, $0.id) < ($1.attempts, $1.createdAt, $1.id) }
        var submittedIDs: Set<String> = []
        var alreadySubmittedIDs: Set<String> = []

        func result(lastError: String?) -> MobileLibraryScanResult {
            let retriedIDs = Set(items.map(\.id)).subtracting(detectedIDs)
            let doneIDs = submittedIDs.union(alreadySubmittedIDs)
            return MobileLibraryScanResult(
                summary: MobileLibraryScanSummary(
                    detected: detectedIDs.count,
                    submitted: submittedIDs.intersection(detectedIDs).count,
                    failed: detectedIDs.subtracting(doneIDs).count,
                    retried: retriedIDs.count,
                    retrySubmitted: submittedIDs.intersection(retriedIDs).count,
                    retryFailed: retriedIDs.subtracting(doneIDs).count,
                    pending: items.count - doneIDs.count,
                    alreadySubmitted: alreadySubmittedIDs.count,
                    undatedPlays: undatedPlays
                ),
                lastError: lastError
            )
        }

        guard let earliest = items.map(\.candidate.possibleStart.lowerBound).min() else {
            return result(lastError: nil)
        }
        let known: MobileSubmittedHistory
        do {
            known = try await history(earliest)
        } catch {
            return result(lastError: error.localizedDescription)
        }

        var lastError: String?
        for item in items {
            do {
                let period = item.candidate.possibleStart
                var isKnown = known.contains(item.candidate)
                if !isKnown, period.lowerBound < known.completeSince {
                    let older = try await historyDuring(period)
                    isKnown = older.contains(item.candidate)
                    guard isKnown || period.lowerBound >= older.completeSince else {
                        throw MobileListeningError.historyUnavailable
                    }
                }
                if isKnown {
                    alreadySubmittedIDs.insert(item.id)
                } else {
                    try await submit(item.candidate)
                    submittedIDs.insert(item.id)
                }
                queue.removeAll { $0.id == item.id }
                try pendingStore.save(queue)
            } catch {
                guard let index = queue.firstIndex(where: { $0.id == item.id }) else {
                    // Submitted, but the queue could not be saved.
                    throw error
                }
                lastError = error.localizedDescription
                queue[index].recordFailure(error.localizedDescription)
                if case MobileListeningError.listenRefused = error {
                    queue[index].isRefused = true
                }
                try pendingStore.save(queue)
                if Self.affectsEveryItem(error) { break }
            }
        }
        return result(lastError: lastError)
    }

    /// Whether trying the next item is pointless: no connection, no usable
    /// token, or a server that is down or asks us to slow down.
    private static func affectsEveryItem(_ error: Error) -> Bool {
        switch error {
        case is CancellationError, is URLError, MobileListeningError.listenBrainzDisconnected:
            return true
        case ListenBrainzError.missingToken, ListenBrainzError.invalidToken,
             ListenBrainzError.rateLimited, ListenBrainzError.transport:
            return true
        case let ListenBrainzError.api(message):
            return message.contains("HTTP 5")
        default:
            return false
        }
    }
}

extension MobileScrobbleCandidate {
    /// Every moment at which this play can have started, with a minute to spare
    /// for pauses and clock differences. Apple does not document whether the
    /// library dates a play at its end or its start, so both are covered.
    var possibleStart: ClosedRange<Date> {
        listenedAt.addingTimeInterval(-max(0, duration) - 60)...listenedAt.addingTimeInterval(60)
    }
}

extension MobileSubmittedHistory {
    func contains(_ candidate: MobileScrobbleCandidate) -> Bool {
        listens.contains { listen in
            guard let listenedAt = listen.listenedAt else { return false }
            return candidate.possibleStart.contains(listenedAt)
                && Self.normalized(listen.trackName) == Self.normalized(candidate.title)
                && Self.normalized(listen.artistName) == Self.normalized(candidate.artist)
        }
    }

    private static func normalized(_ value: String) -> String {
        value
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
