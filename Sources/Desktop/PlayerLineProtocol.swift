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

    init?(line: String) {
        let fields = line
            .trimmingCharacters(in: .newlines)
            .split(separator: Self.fieldSeparator, omittingEmptySubsequences: false)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
        guard fields.count >= 4,
              let status = Status(rawValue: fields[0].capitalized) else {
            return nil
        }
        func field(_ index: Int) -> String? {
            fields.indices.contains(index) ? fields[index].nilIfBlank : nil
        }
        func seconds(_ index: Int) -> TimeInterval? {
            field(index).flatMap(Double.init).map { $0 / 1_000_000 }
        }
        self.init(
            status: status,
            player: fields[1],
            artist: fields[2],
            title: fields[3],
            album: field(4),
            duration: seconds(5) ?? 0,
            position: seconds(6)
        )
    }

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

    init(displayName: @escaping (String) -> String = { $0 }) {
        self.displayName = displayName
    }

    mutating func events(for snapshot: PlayerSnapshot, now: Date = Date()) -> [PlayerEvent] {
        // Another player pausing/stopping must not interrupt the active one.
        if let activePlayer, snapshot.player != activePlayer, snapshot.status != .playing {
            return []
        }

        defer {
            activeStatus = snapshot.status
            if snapshot.status == .stopped {
                activePlayer = nil
                activeKey = nil
            }
        }

        switch snapshot.status {
        case .stopped:
            return activeKey == nil ? [] : [.stopped]
        case .paused:
            guard snapshot.trackKey == activeKey, activeStatus == .playing else { return [] }
            return [.paused]
        case .playing:
            guard !snapshot.artist.isEmpty, !snapshot.title.isEmpty else { return [] }
            if snapshot.trackKey == activeKey {
                return activeStatus == .paused ? [.resumed] : []
            }
            activePlayer = snapshot.player
            activeKey = snapshot.trackKey
            let position = min(max(0, snapshot.position ?? 0), max(0, snapshot.duration))
            let source = displayName(snapshot.player)
            return [
                .trackStarted(
                    Track(
                        title: snapshot.title,
                        artist: snapshot.artist,
                        album: snapshot.album,
                        duration: snapshot.duration,
                        startedAt: now.addingTimeInterval(-position),
                        sourceApp: source,
                        sourceMetadata: TrackSourceMetadata(mediaPlayer: source)
                    )
                ),
            ]
        }
    }
}
