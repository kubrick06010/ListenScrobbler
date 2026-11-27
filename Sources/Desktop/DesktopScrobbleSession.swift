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

    func elapsed(at now: Date) -> TimeInterval {
        accumulated + (playingSince.map { max(0, now.timeIntervalSince($0)) } ?? 0)
    }

    mutating func handle(_ event: PlayerEvent, at now: Date) -> [Action] {
        switch event {
        case let .trackStarted(track):
            var actions = finalize(at: now)
            currentTrack = track
            // Monitors back-date `startedAt` by the player position, so a track
            // that was already playing at startup keeps its progress.
            accumulated = min(max(0, now.timeIntervalSince(track.startedAt)), max(0, track.duration))
            playingSince = now
            isPlaying = true
            hasScrobbledCurrent = false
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

    private mutating func finalize(at now: Date) -> [Action] {
        scrobbleIfEligible(at: now)
    }

    private mutating func scrobbleIfEligible(at now: Date) -> [Action] {
        guard let track = currentTrack, !hasScrobbledCurrent, Self.isScrobblable(track) else { return [] }
        guard elapsed(at: now) >= Self.threshold(for: track) else { return [] }
        hasScrobbledCurrent = true
        return [.scrobble(track)]
    }
}
