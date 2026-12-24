import Foundation

/// Headless port of the playback-timing rules in `ScrobbleService`
/// (`handleTrackStarted` / `handlePaused` / `finalizeCurrentTrackIfNeeded`).
///
/// It is a pure state machine with an injected clock so the rules can be unit
/// tested without timers or a UI: feed it `PlayerEvent`s and periodic `tick`s,
/// and it returns what the daemon should submit.
struct DesktopScrobbleSession {
    enum Action: Equatable {
        case nowPlaying(Track)
        case scrobble(Track)
    }

    /// Same policy as `ScrobbleService.threshold(for:)`.
    static func threshold(for track: Track) -> TimeInterval {
        min(240, max(30, track.duration * 0.5))
    }

    /// Same policy as `ScrobbleService.isTrackScrobblable(_:)`.
    static func isScrobblable(_ track: Track) -> Bool {
        !track.artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !track.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && track.duration >= 30
    }

    private(set) var currentTrack: Track?
    private(set) var isPlaying = false
    private var accumulated: TimeInterval = 0
    private var playingSince: Date?
    private var hasScrobbledCurrent = false
    /// By player: a track paused in one stays counted while another plays.
    private var lastListened: [String?: Track]

    /// - Parameter lastListened: the last listen of each player counted by an
    ///   earlier run, newest first.
    init(lastListened: [Track] = []) {
        self.lastListened = Dictionary(lastListened.map { ($0.sourceApp, $0) }, uniquingKeysWith: { first, _ in first })
    }

    func elapsed(at now: Date) -> TimeInterval {
        accumulated + (playingSince.map { max(0, now.timeIntervalSince($0)) } ?? 0)
    }

    mutating func handle(_ event: PlayerEvent, at now: Date) -> [Action] {
        switch event {
        case let .trackStarted(track) where track.id == currentTrack?.id:
            // The same play with details that arrived late, such as its length.
            currentTrack = track
            return tick(at: now)
        case let .trackStarted(track):
            var actions = finalize(at: now)
            currentTrack = track
            // Monitors back-date `startedAt` by the player position, so a track
            // that was already playing at startup keeps its progress.
            accumulated = min(max(0, now.timeIntervalSince(track.startedAt)), max(0, track.duration))
            playingSince = now
            isPlaying = true
            hasScrobbledCurrent = isAlreadyCounted(track, at: now)
            actions.append(.nowPlaying(track))
            actions += tick(at: now)
            return actions
        case .paused:
            guard isPlaying else { return [] }
            accumulated = elapsed(at: now)
            playingSince = nil
            isPlaying = false
            return []
        case .resumed:
            guard !isPlaying, currentTrack != nil else { return [] }
            playingSince = now
            isPlaying = true
            return tick(at: now)
        case .stopped:
            let actions = finalize(at: now)
            currentTrack = nil
            accumulated = 0
            playingSince = nil
            isPlaying = false
            hasScrobbledCurrent = false
            return actions
        }
    }

    /// Call periodically (the daemon uses one second) while playing.
    mutating func tick(at now: Date) -> [Action] {
        guard isPlaying else { return [] }
        return scrobbleIfEligible(at: now)
    }

    /// Leaves out time in which nothing can have been heard.
    mutating func skipTime(_ interval: TimeInterval) {
        playingSince = playingSince?.addingTimeInterval(interval)
    }

    /// A track first seen beyond the point where the previous listen of the
    /// same track was counted is still that play: the player, its helper or
    /// the daemon was restarted. A new play starts near zero, and a pause does
    /// not last more than a day.
    private func isAlreadyCounted(_ track: Track, at now: Date) -> Bool {
        guard let last = lastListened[track.sourceApp] else { return false }
        return last.artist.lowercased() == track.artist.lowercased()
            && last.title.lowercased() == track.title.lowercased()
            && now.timeIntervalSince(last.startedAt) < 24 * 60 * 60
            && now.timeIntervalSince(track.startedAt) + 5 >= Self.threshold(for: track)
    }

    private mutating func finalize(at now: Date) -> [Action] {
        scrobbleIfEligible(at: now)
    }

    private mutating func scrobbleIfEligible(at now: Date) -> [Action] {
        guard let track = currentTrack, !hasScrobbledCurrent, Self.isScrobblable(track) else { return [] }
        guard elapsed(at: now) >= Self.threshold(for: track) else { return [] }
        hasScrobbledCurrent = true
        lastListened[track.sourceApp] = track
        return [.scrobble(track)]
    }
}
