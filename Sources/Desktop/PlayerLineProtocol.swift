import Foundation

/// One snapshot of a desktop media session, as emitted by a platform helper.
///
/// Every desktop platform speaks the same tab-separated line format so the
/// event logic below is written and tested once:
///
///     status \t player \t artist \t title \t album \t length_us \t position_us
///
/// - GNU/Linux: `playerctl --follow` over MPRIS (D-Bus).
/// - Windows: a PowerShell helper polling the System Media Transport Controls.
///
/// `status` is `Playing`, `Paused` or `Stopped`; lengths are microseconds
/// (MPRIS' native unit) and may be empty.
struct PlayerSnapshot: Equatable {
    enum Status: String {
        case playing = "Playing"
        case paused = "Paused"
        case stopped = "Stopped"
    }

    let status: Status
    let player: String
    let artist: String
    let title: String
    let album: String?
    let duration: TimeInterval
    let position: TimeInterval?

    static let fieldSeparator: Character = "\t"

    init(
        status: Status,
        player: String,
        artist: String,
        title: String,
        album: String? = nil,
        duration: TimeInterval = 0,
        position: TimeInterval? = nil
    ) {
        self.status = status
        self.player = player
        self.artist = artist
        self.title = title
        self.album = album
        self.duration = duration
        self.position = position
    }

    /// Helpers always print the seven fields. An empty line means that there is
    /// no player left (`playerctl --follow`).
    static let fieldCount = 7

    init?(line: String) {
        let line = line.trimmingCharacters(in: .newlines)
        guard !line.isEmpty else {
            self.init(status: .stopped, player: "", artist: "", title: "")
            return
        }
        var fields = line
            .split(separator: Self.fieldSeparator, omittingEmptySubsequences: false)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
        guard fields.count >= 4,
              let status = Status(rawValue: fields[0].capitalized) else {
            return nil
        }
        if fields.count > Self.fieldCount {
            // A tab inside the metadata, most likely the title. The fields
            // around it keep their place counting from the ends.
            let titleEnd = fields.count - 3
            fields.replaceSubrange(3..<titleEnd, with: [fields[3..<titleEnd].joined(separator: " ")])
        }
        func field(_ index: Int) -> String? {
            fields.indices.contains(index) ? fields[index].nilIfBlank : nil
        }
        func seconds(_ index: Int) -> TimeInterval? {
            // `Double` also parses "inf" and "nan", which no date can hold.
            field(index).flatMap(Double.init).flatMap { $0.isFinite ? $0 / 1_000_000 : nil }
        }
        self.init(
            status: status,
            player: fields[1],
            artist: fields[2],
            title: fields[3],
            album: field(4),
            duration: max(0, seconds(5) ?? 0),
            position: seconds(6)
        )
    }

    var hasTrack: Bool { !artist.isEmpty && !title.isEmpty }

    var trackKey: String {
        "\(player)|\(artist.lowercased())|\(title.lowercased())"
    }
}

/// Turns a stream of snapshots into the `PlayerEvent`s that the scrobbling
/// rules understand, following the single most recently *playing* player.
struct PlayerSnapshotNormalizer {
    var displayName: (String) -> String = { $0 }
    private var activePlayer: String?
    private var activeKey: String?
    private var activeStatus: PlayerSnapshot.Status?
    private var activeTrack: Track?
    /// Furthest position reported for the active track.
    private var furthestPosition: TimeInterval = 0
    private var incompleteLine: String?
    /// The last line came from another, silent player. Some helpers say nothing
    /// more in that state, not even that the active player was closed.
    private var heardSilentPlayer = false

    init(displayName: @escaping (String) -> String = { $0 }) {
        self.displayName = displayName
    }

    /// Joins lines that were split by a line break inside the metadata.
    mutating func snapshot(forLine line: String) -> PlayerSnapshot? {
        let line = line.trimmingCharacters(in: .newlines)
        let separator = PlayerSnapshot.fieldSeparator
        let startsSnapshot = line.split(separator: separator, omittingEmptySubsequences: false).first
            .map { line.contains(separator) && PlayerSnapshot.Status(rawValue: String($0).capitalized) != nil } ?? false
        var whole = line
        if let incompleteLine, !startsSnapshot {
            whole = incompleteLine + " " + line
        }
        incompleteLine = nil
        if startsSnapshot || whole != line,
           whole.filter({ $0 == separator }).count < PlayerSnapshot.fieldCount - 1 {
            incompleteLine = whole
            return nil
        }
        return PlayerSnapshot(line: whole)
    }

    /// - Parameter isStillPlaying: asked about the active player when only
    ///   another, silent one is reported, which happens when the active player
    ///   was closed but also when the other one was just paused.
    mutating func events(
        for snapshot: PlayerSnapshot,
        now: Date = Date(),
        isStillPlaying: (String) -> Bool = { _ in true }
    ) -> [PlayerEvent] {
        heardSilentPlayer = false
        if let activePlayer, !snapshot.player.isEmpty, snapshot.player != activePlayer {
            guard snapshot.status == .playing else {
                heardSilentPlayer = true
                return activeStatus == .playing && !isStillPlaying(activePlayer) ? stop() : []
            }
            // Something without a title, such as a video call, does not
            // replace the music.
            guard snapshot.hasTrack else { return [] }
        }

        switch snapshot.status {
        case .stopped:
            return stop()
        case .paused:
            guard snapshot.trackKey == activeKey else { return stop() }
            noteProgress(snapshot)
            guard activeStatus == .playing else { return [] }
            activeStatus = .paused
            return [.paused]
        case .playing:
            // An advertisement or video without an artist ends the track.
            guard snapshot.hasTrack else { return stop() }
            guard snapshot.trackKey == activeKey, !isRestart(snapshot) else { return start(snapshot, now: now) }
            noteProgress(snapshot)
            var events: [PlayerEvent] = activeStatus == .paused ? [.resumed] : []
            activeStatus = .playing
            if let track = trackWithNewDetails(from: snapshot) {
                activeTrack = track
                events.append(.trackStarted(track))
            }
            return events
        }
    }

    /// To be called now and then: ends the active track if its player was closed
    /// without the helper reporting it.
    mutating func checkActivePlayer(isStillPlaying: (String) -> Bool) -> [PlayerEvent] {
        guard heardSilentPlayer, activeStatus == .playing, let activePlayer,
              !isStillPlaying(activePlayer) else { return [] }
        return stop()
    }

    /// The helper is gone, so what is playing is unknown until the next one
    /// reports.
    mutating func helperExited() -> [PlayerEvent] {
        incompleteLine = nil
        guard activeKey != nil, activeStatus == .playing else { return [] }
        activeStatus = .paused
        return [.paused]
    }

    private mutating func start(_ snapshot: PlayerSnapshot, now: Date) -> [PlayerEvent] {
        // After a track change that was seen as it happened, the new track has
        // not been heard yet. Many players still report the position of the
        // previous track at that moment.
        let sawChange = activeKey != nil && activePlayer == snapshot.player && activeKey != snapshot.trackKey
        let position = sawChange ? 0 : min(max(0, snapshot.position ?? 0), snapshot.duration)
        activePlayer = snapshot.player
        activeKey = snapshot.trackKey
        activeStatus = .playing
        furthestPosition = position
        let source = displayName(snapshot.player)
        let track = Track(
            title: snapshot.title,
            artist: snapshot.artist,
            album: snapshot.album,
            duration: snapshot.duration,
            startedAt: now.addingTimeInterval(-position),
            sourceApp: source,
            sourceMetadata: TrackSourceMetadata(mediaPlayer: source)
        )
        activeTrack = track
        return [.trackStarted(track)]
    }

    private mutating func stop() -> [PlayerEvent] {
        let wasActive = activeKey != nil
        activePlayer = nil
        activeKey = nil
        activeStatus = nil
        activeTrack = nil
        return wasActive ? [.stopped] : []
    }

    private mutating func noteProgress(_ snapshot: PlayerSnapshot) {
        furthestPosition = max(furthestPosition, snapshot.position ?? 0)
    }

    /// The track reached its end and is back at the beginning: it repeats.
    private func isRestart(_ snapshot: PlayerSnapshot) -> Bool {
        guard let position = snapshot.position, snapshot.duration >= 30 else { return false }
        return position <= 10 && furthestPosition >= snapshot.duration - 10
    }

    /// Players often publish the length or album after the title, or replace
    /// the length of the previous track a moment later.
    private func trackWithNewDetails(from snapshot: PlayerSnapshot) -> Track? {
        guard let track = activeTrack else { return nil }
        let duration = snapshot.duration > 0 ? snapshot.duration : track.duration
        guard abs(duration - track.duration) > 1 || (track.album == nil && snapshot.album != nil) else { return nil }
        return Track(
            id: track.id,
            title: track.title,
            artist: track.artist,
            album: snapshot.album ?? track.album,
            duration: duration,
            startedAt: track.startedAt,
            sourceApp: track.sourceApp,
            sourceMetadata: track.sourceMetadata
        )
    }
}
