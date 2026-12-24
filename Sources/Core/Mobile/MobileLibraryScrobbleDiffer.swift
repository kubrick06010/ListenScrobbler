import Foundation

public struct MobileLibraryItemSnapshot: Codable, Equatable {
    public let playCount: Int
    public let lastPlayedAt: Date?
    public let title: String?
    public let artist: String?
    public let album: String?
    public let duration: TimeInterval

    public init(
        playCount: Int,
        lastPlayedAt: Date?,
        title: String?,
        artist: String?,
        album: String?,
        duration: TimeInterval
    ) {
        self.playCount = playCount
        self.lastPlayedAt = lastPlayedAt
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
    }
}

public struct MobileLibraryScrobbleDelta: Equatable {
    public let id: String
    public let candidate: MobileScrobbleCandidate
}

public struct MobileLibraryChanges: Equatable {
    /// Plays that can be submitted with their real date.
    public let deltas: [MobileLibraryScrobbleDelta]
    /// The snapshots to compare the next scan with.
    public let snapshots: [String: MobileLibraryItemSnapshot]
    /// Further plays the counts prove, but whose date iOS does not keep.
    public let undatedPlays: Int
}

/// Finds plays by comparing the library with the previous scan.
///
/// iOS exposes a play count and the date of the *last* play, nothing else. A
/// song played four times between two scans therefore yields one listen with a
/// real date; the other three are counted in `undatedPlays` and not submitted,
/// because ListenBrainz needs a `listened_at` and any value would be invented.
public enum MobileLibraryScrobbleDiffer {
    public static func changes(
        since state: MobileLibraryScanState,
        current: [String: MobileLibraryItemSnapshot],
        source: String = "Music Library"
    ) -> MobileLibraryChanges {
        var deltas: [MobileLibraryScrobbleDelta] = []
        var snapshots = state.snapshots
        var undatedPlays = 0

        for (id, item) in current.sorted(by: { $0.key < $1.key }) {
            guard let previous = state.snapshots[id] else {
                snapshots[id] = item
                // The song joined the library, or iOS gave it a new identifier,
                // since the last scan. Only a play after that scan is known to
                // be new; how many of the earlier ones are is unknowable.
                if item.playCount > 0,
                   let playedAt = item.lastPlayedAt, playedAt > state.lastScanAt,
                   let candidate = candidate(for: item, playedAt: playedAt, source: source) {
                    deltas.append(MobileLibraryScrobbleDelta(id: id, candidate: candidate))
                }
                continue
            }

            // A count only goes down when the library was reset or restored.
            // Keeping the old maximum would hide every play until it is passed.
            if item.playCount < previous.playCount {
                snapshots[id] = item
                continue
            }

            // Without a newer date the previous snapshot stays, so the plays
            // are found once iOS has synced the date.
            guard item.playCount > previous.playCount,
                  let playedAt = item.lastPlayedAt,
                  playedAt > previous.lastPlayedAt ?? .distantPast else {
                continue
            }

            // Counts synced late from another device can predate the first scan.
            guard playedAt > state.trackingSince else {
                snapshots[id] = item
                continue
            }

            guard let candidate = candidate(for: item, playedAt: playedAt, source: source) else { continue }
            snapshots[id] = item
            deltas.append(MobileLibraryScrobbleDelta(id: id, candidate: candidate))
            undatedPlays += item.playCount - previous.playCount - 1
        }

        return MobileLibraryChanges(deltas: deltas, snapshots: snapshots, undatedPlays: undatedPlays)
    }

    private static func candidate(
        for item: MobileLibraryItemSnapshot,
        playedAt: Date,
        source: String
    ) -> MobileScrobbleCandidate? {
        guard let title = nonBlank(item.title), let artist = nonBlank(item.artist) else {
            return nil
        }

        return MobileScrobbleCandidate(
            title: title,
            artist: artist,
            album: nonBlank(item.album),
            duration: item.duration,
            listenedAt: playedAt,
            // The library dates a play when it ends; ListenBrainz wants its start.
            startedAt: playedAt.addingTimeInterval(-max(0, item.duration)),
            source: source
        )
    }

    private static func nonBlank(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed?.isEmpty == false ? trimmed : nil
    }
}
