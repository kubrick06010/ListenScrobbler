import CryptoKit
import Foundation

enum VaultStoreError: LocalizedError, Equatable {
    case unsupportedSchema
    case encodingFailed
    case importTooLarge

    var errorDescription: String? {
        switch self {
        case .unsupportedSchema:
            return AppLocalization.string("This vault file is not supported by this version of ListenScrobbler.")
        case .encodingFailed:
            return AppLocalization.string("The vault file could not be encoded.")
        case .importTooLarge:
            return AppLocalization.string("This file is too large to import into the vault.")
        }
    }
}

enum VaultLoadProblem {
    /// Some or all entries (`skippedEntries` is nil) could not be decoded. The
    /// original bytes are in `copyPath`, so the archive may be written again.
    case unreadable(skippedEntries: Int?, copyPath: String)
    /// The archive exists and its contents are not safe anywhere else, so it
    /// must not be written over.
    case inaccessible(reason: String)

    var message: String {
        switch self {
        case let .unreadable(nil, copyPath):
            return AppLocalization.string("The archive could not be read. The original file was kept at \(copyPath).")
        case let .unreadable(skippedEntries?, copyPath):
            return AppLocalization.string("\(skippedEntries) entries could not be read and were left out. The original file was kept at \(copyPath).")
        case let .inaccessible(reason):
            return AppLocalization.string("The archive could not be opened. Nothing will be saved until it can be: \(reason)")
        }
    }
}

final class VaultFileStore {
    private let fileManager: FileManager
    private let appSupportRoot: URL?
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init(fileManager: FileManager = .default, appSupportRoot: URL? = nil) {
        self.fileManager = fileManager
        self.appSupportRoot = appSupportRoot
        encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
    }

    func accountDirectory(username: String) -> URL {
        let appSupport = appSupportRoot ?? fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let safeUsername = username
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "_")
            .nilIfBlank ?? "local"
        return appSupport
            .appendingPathComponent("ListenScrobbler", isDirectory: true)
            .appendingPathComponent("Vault", isDirectory: true)
            .appendingPathComponent(safeUsername, isDirectory: true)
    }

    func loadEntries<T: Decodable>(_ type: T.Type, from url: URL) -> (entries: [T], problem: VaultLoadProblem?) {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            return ([], nil)
        } catch {
            return ([], .inaccessible(reason: error.localizedDescription))
        }
        if let entries = try? decoder.decode([T].self, from: data) {
            return (entries, nil)
        }

        let elements = try? decoder.decode([LossyDecodable<T>].self, from: data)
        let entries = elements?.compactMap(\.value) ?? []
        do {
            let copyPath = try preserve(data, of: url)
            return (entries, .unreadable(skippedEntries: elements.map { $0.count - entries.count }, copyPath: copyPath))
        } catch {
            return (entries, .inaccessible(reason: error.localizedDescription))
        }
    }

    /// The copy is named after its contents, so that opening the same damaged
    /// archive again does not add another one.
    private func preserve(_ data: Data, of url: URL) throws -> String {
        let digest = SHA256.hash(data: data).prefix(6).map { String(format: "%02x", $0) }.joined()
        let copy = url.deletingPathExtension().appendingPathExtension("unreadable-\(digest).json")
        if (try? Data(contentsOf: copy)) != data {
            try data.write(to: copy, options: .atomic)
        }
        return (copy.path as NSString).abbreviatingWithTildeInPath
    }

    func save<T: Encodable>(_ value: T, to url: URL) throws {
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try encoder.encode(value)
        try data.write(to: url, options: .atomic)
    }

    func readBundle<T: Decodable>(_ type: T.Type, from url: URL) throws -> T {
        if let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > VaultImportLimits.maximumFileSize {
            throw VaultStoreError.importTooLarge
        }
        let data = try Data(contentsOf: url)
        return try decoder.decode(type, from: data)
    }

    func writeBundle<T: Encodable>(_ bundle: T, to url: URL) throws {
        let data = try encoder.encode(bundle)
        try data.write(to: url, options: .atomic)
    }

    func encodedBundleData<T: Encodable>(_ bundle: T) throws -> Data {
        try encoder.encode(bundle)
    }
}

/// One account's archive file. Keeps its contents from being overwritten while
/// they could not be read, and remembers what the user has to be told about it.
private struct VaultArchive<Entry: Codable & Identifiable> {
    private let files: VaultFileStore
    private let url: URL
    private var problem: VaultLoadProblem?

    init(files: VaultFileStore, username: String, fileName: String) {
        self.files = files
        url = files.accountDirectory(username: username).appendingPathComponent(fileName)
    }

    mutating func load() -> [Entry] {
        let result = files.loadEntries(Entry.self, from: url)
        problem = result.problem
        return result.entries
    }

    /// Returns the entries now in the file. They include the ones it already
    /// had if it could not be opened before.
    mutating func save(_ entries: [Entry]) throws -> [Entry] {
        var entries = entries
        if case .inaccessible = problem {
            let known = Set(entries.map(\.id))
            entries += load().filter { !known.contains($0.id) }
            if case let .inaccessible(reason) = problem {
                throw VaultArchiveInaccessible(reason: reason)
            }
        }
        try files.save(entries, to: url)
        return entries
    }

    /// Repeats the problem next to every later message, so that the next action
    /// does not hide it.
    func status(_ message: String) -> String {
        guard let problem else { return message }
        return "\(message) \(problem.message)"
    }

    /// What to say after loading: "nothing here yet" would be wrong for an
    /// archive that could not be read.
    func loadedStatus(isEmpty: Bool, emptyMessage: String, loadedMessage: String) -> String {
        guard isEmpty else { return status(loadedMessage) }
        return problem?.message ?? emptyMessage
    }
}

private struct VaultArchiveInaccessible: LocalizedError {
    let reason: String
    var errorDescription: String? { reason }
}

private func importStatus(added: Int, found: Int, allAdded: String) -> String {
    guard added < found else { return allAdded }
    return AppLocalization.string("Imported \(added) entries; \(found - added) were already in the vault.")
}

@MainActor
final class SharedMusicVaultStore: ObservableObject {
    // Vaults are local-first by design. They preserve enough MusicBrainz/JSPF
    // metadata that archived shares can later become portable playlists or
    // imported records without depending on a single social provider.
    @Published private(set) var entries: [SharedMusicEntry] = []
    @Published private(set) var status = AppLocalization.string("Shared vault ready.")

    private static let fileName = "shared-music.json"

    private let files: VaultFileStore
    private var username: String
    private var archive: VaultArchive<SharedMusicEntry>

    init(username: String = "local", files: VaultFileStore = VaultFileStore()) {
        self.username = username.nilIfBlank ?? "local"
        self.files = files
        archive = VaultArchive(files: files, username: self.username, fileName: Self.fileName)
        reload()
    }

    func configure(username: String?) {
        let resolved = username?.nilIfBlank ?? "local"
        guard resolved.caseInsensitiveCompare(self.username) != .orderedSame else { return }
        self.username = resolved
        reload()
    }

    func add(_ entry: SharedMusicEntry) {
        entries.insert(entry, at: 0)
        persist(AppLocalization.string("Archived share."))
    }

    func delete(_ entry: SharedMusicEntry) {
        entries.removeAll { $0.id == entry.id }
        persist(AppLocalization.string("Deleted share."))
    }

    func export(to url: URL) throws {
        let bundle = SharedMusicVaultBundle(ownerUsername: username, records: entries.map(\.preparedForExport))
        try files.writeBundle(bundle, to: url)
        status = archive.status(AppLocalization.string("Exported \(entries.count) shared entries."))
    }

    func exportJSPF(to url: URL, title: String? = nil) throws {
        let bundle = makeJSPFBundle(title: title)
        try files.writeBundle(bundle, to: url)
        status = archive.status(AppLocalization.string("Exported \(bundle.playlist.track.count) JSPF tracks."))
    }

    func importBundle(from url: URL) throws {
        let bundle = try files.readBundle(SharedMusicVaultBundle.self, from: url)
        guard [SharedMusicVaultBundle.schemaName, SharedMusicVaultBundle.legacySchemaName].contains(bundle.schema),
              bundle.schemaVersion == 1 else {
            throw VaultStoreError.unsupportedSchema
        }
        guard bundle.records.count <= VaultImportLimits.maximumRecordCount else {
            throw VaultStoreError.importTooLarge
        }
        let imported = bundle.records.map { record in
            var copy = record.preparedForImport
            copy.id = UUID()
            copy.ownerUsername = username
            copy.direction = .imported
            copy.source = .fileImport
            copy.receivedAt = copy.receivedAt ?? Date()
            if copy.sender == nil {
                copy.sender = bundle.ownerUsername
            }
            return copy
        }
        let added = merge(imported)
        persist(importStatus(
            added: added,
            found: imported.count,
            allAdded: AppLocalization.string("Imported \(added) shared entries.")
        ))
    }

    func importJSPF(from url: URL) throws {
        let bundle = try files.readBundle(OpenPlaylistBundle.self, from: url)
        guard bundle.playlist.track.count <= VaultImportLimits.maximumRecordCount else {
            throw VaultStoreError.importTooLarge
        }
        let imported = bundle.playlist.track.map { track -> SharedMusicEntry in
            // JSPF extension payloads carry MusicBrainz IDs without making the
            // playlist unreadable to other tools. Keep this path permissive so
            // community-exported playlists can round-trip through the vault.
            let mbids = track.extension?["https://musicbrainz.org/doc/jspf#track"]
            let artistName = track.creator?.nilIfBlank ?? SharedMusicEntry.unknownArtist
            let trackTitle = track.title?.nilIfBlank ?? SharedMusicEntry.unknownTrack
            return SharedMusicEntry(
                id: UUID(),
                ownerUsername: username,
                direction: .imported,
                source: .fileImport,
                entityKind: .track,
                artist: artistName,
                track: trackTitle,
                album: track.album?.nilIfBlank,
                recipients: [],
                sender: bundle.playlist.creator.nilIfBlank,
                message: track.annotation?.nilIfBlank ?? bundle.playlist.annotation?.nilIfBlank,
                isPublic: bundle.playlist.extension?["https://musicbrainz.org/doc/jspf#playlist"]?.publicFlag ?? false,
                compatibilityURL: track.identifier?.nilIfBlank,
                musicBrainzArtistID: mbids?.artistMbid?.nilIfBlank,
                musicBrainzRecordingID: mbids?.recordingMbid?.nilIfBlank ?? musicBrainzRecordingID(from: track.identifier),
                musicBrainzReleaseID: mbids?.releaseMbid?.nilIfBlank,
                imageURL: track.image?.nilIfBlank,
                createdAt: bundle.playlist.date,
                sentAt: nil,
                receivedAt: Date(),
                apiStatus: SharedMusicEntry.importedFromJSPFStatus
            ).preparedForImport
        }
        let added = merge(imported)
        persist(importStatus(
            added: added,
            found: imported.count,
            allAdded: AppLocalization.string("Imported \(added) JSPF entries.")
        ))
    }

    func makeEntry(
        kind: SharedMusicEntry.EntityKind,
        direction: SharedMusicEntry.Direction,
        artist: String,
        track: String?,
        album: String?,
        recipients: [String],
        sender: String?,
        message: String?,
        isPublic: Bool,
        sourceURL: String? = nil,
        imageURL: String? = nil,
        artworkResolution: ArtworkResolution? = nil,
        artistMBID: String? = nil,
        recordingMBID: String? = nil,
        releaseMBID: String? = nil
    ) -> SharedMusicEntry {
        let now = Date()
        return SharedMusicEntry(
            id: UUID(),
            ownerUsername: username,
            direction: direction,
            source: .appLocal,
            entityKind: kind,
            artist: artist.trimmingCharacters(in: .whitespacesAndNewlines),
            track: track?.nilIfBlank,
            album: album?.nilIfBlank,
            recipients: recipients.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty },
            sender: sender?.nilIfBlank,
            message: message?.nilIfBlank,
            isPublic: isPublic,
            compatibilityURL: sourceURL?.nilIfBlank,
            musicBrainzArtistID: artistMBID?.nilIfBlank,
            musicBrainzRecordingID: recordingMBID?.nilIfBlank,
            musicBrainzReleaseID: releaseMBID?.nilIfBlank,
            imageURL: imageURL?.nilIfBlank,
            artworkResolution: artworkResolution,
            createdAt: now,
            sentAt: direction == .sent ? now : nil,
            receivedAt: direction == .received ? now : nil,
            apiStatus: SharedMusicEntry.archivedLocallyStatus
        )
    }

    private func reload() {
        archive = VaultArchive(files: files, username: username, fileName: Self.fileName)
        entries = archive.load()
            .sorted { $0.createdAt > $1.createdAt }
        status = archive.loadedStatus(
            isEmpty: entries.isEmpty,
            emptyMessage: AppLocalization.string("No shared entries archived yet."),
            loadedMessage: AppLocalization.string("Loaded \(entries.count) shared entries.")
        )
    }

    /// Adds the entries the vault does not have yet and returns how many.
    private func merge(_ imported: [SharedMusicEntry]) -> Int {
        let existingKeys = Set(entries.map(dedupeKey))
        let fresh = imported.filter { !existingKeys.contains(dedupeKey($0)) }
        entries = (fresh + entries).sorted { $0.createdAt > $1.createdAt }
        return fresh.count
    }

    private func dedupeKey(_ entry: SharedMusicEntry) -> String {
        [
            entry.entityKind.rawValue,
            entry.musicBrainzRecordingID?.lowercased() ?? "",
            entry.musicBrainzReleaseID?.lowercased() ?? "",
            entry.musicBrainzArtistID?.lowercased() ?? "",
            entry.artist.lowercased(),
            entry.track?.lowercased() ?? "",
            entry.album?.lowercased() ?? "",
            entry.message?.lowercased() ?? "",
            entry.sender?.lowercased() ?? "",
            entry.recipients.joined(separator: ",").lowercased()
        ].joined(separator: "|")
    }

    private func makeJSPFBundle(title: String?) -> OpenPlaylistBundle {
        let exportedTracks = entries
            .filter { $0.entityKind == .track }
            .map { entry in
                OpenPlaylistTrack(
                    identifier: trackIdentifier(for: entry),
                    title: entry.track?.nilIfBlank ?? entry.title,
                    creator: entry.artist.nilIfBlank,
                    album: entry.album?.nilIfBlank,
                    annotation: entry.message?.nilIfBlank,
                    image: VaultLinkPolicy.webLink(entry.imageURL),
                    duration: nil,
                    extension: [
                        "https://musicbrainz.org/doc/jspf#track": OpenPlaylistExtensionPayload(
                            artistMbid: entry.musicBrainzArtistID?.nilIfBlank,
                            recordingMbid: entry.musicBrainzRecordingID?.nilIfBlank,
                            releaseMbid: entry.musicBrainzReleaseID?.nilIfBlank,
                            publicFlag: nil
                        )
                    ]
                )
            }

        let resolvedTitle = title?.nilIfBlank ?? "ListenScrobbler Shared"
        return OpenPlaylistBundle(
            playlist: OpenPlaylistJSPF(
                title: resolvedTitle,
                creator: username,
                annotation: "Exported by ListenScrobbler",
                identifier: "listenscrobbler:shared:\(username.lowercased())",
                date: Date(),
                track: exportedTracks,
                extension: [
                    "https://musicbrainz.org/doc/jspf#playlist": OpenPlaylistExtensionPayload(
                        artistMbid: nil,
                        recordingMbid: nil,
                        releaseMbid: nil,
                        publicFlag: false
                    )
                ]
            )
        )
    }

    private func trackIdentifier(for entry: SharedMusicEntry) -> String? {
        if let recordingMBID = entry.musicBrainzRecordingID?.nilIfBlank {
            return "https://musicbrainz.org/recording/\(recordingMBID)"
        }
        return entry.sourceURL?.nilIfBlank
    }

    private func musicBrainzRecordingID(from identifier: String?) -> String? {
        guard let identifier = identifier?.nilIfBlank else { return nil }
        guard let url = URL(string: identifier) else { return nil }
        guard let host = url.host?.lowercased(),
              host == "musicbrainz.org" || host.hasSuffix(".musicbrainz.org"),
              url.path.contains("/recording/") else {
            return nil
        }
        return url.lastPathComponent.nilIfBlank
    }

    private func persist(_ successStatus: String) {
        do {
            entries = try archive.save(entries).sorted { $0.createdAt > $1.createdAt }
            status = archive.status(successStatus)
        } catch {
            status = AppLocalization.string("Not saved: \(error.localizedDescription)")
        }
    }
}

@MainActor
final class ObsessionVaultStore: ObservableObject {
    @Published private(set) var entries: [ObsessionEntry] = []
    @Published private(set) var status = AppLocalization.string("Obsession vault ready.")

    private static let fileName = "obsessions.json"

    private let files: VaultFileStore
    private var username: String
    private var archive: VaultArchive<ObsessionEntry>

    init(username: String = "local", files: VaultFileStore = VaultFileStore()) {
        self.username = username.nilIfBlank ?? "local"
        self.files = files
        archive = VaultArchive(files: files, username: self.username, fileName: Self.fileName)
        reload()
    }

    func configure(username: String?) {
        let resolved = username?.nilIfBlank ?? "local"
        guard resolved.caseInsensitiveCompare(self.username) != .orderedSame else { return }
        self.username = resolved
        reload()
    }

    func add(_ entry: ObsessionEntry) {
        entries.insert(entry, at: 0)
        persist(AppLocalization.string("Captured obsession."))
    }

    func delete(_ entry: ObsessionEntry) {
        entries.removeAll { $0.id == entry.id }
        persist(AppLocalization.string("Deleted obsession."))
    }

    func export(to url: URL) throws {
        let bundle = ObsessionVaultBundle(ownerUsername: username, records: entries.map(\.preparedForExport))
        try files.writeBundle(bundle, to: url)
        status = archive.status(AppLocalization.string("Exported \(entries.count) obsession entries."))
    }

    func importBundle(from url: URL) throws {
        let bundle = try files.readBundle(ObsessionVaultBundle.self, from: url)
        guard [ObsessionVaultBundle.schemaName, ObsessionVaultBundle.legacySchemaName].contains(bundle.schema),
              bundle.schemaVersion == 1 else {
            throw VaultStoreError.unsupportedSchema
        }
        guard bundle.records.count <= VaultImportLimits.maximumRecordCount else {
            throw VaultStoreError.importTooLarge
        }
        let imported = bundle.records.map { record in
            var copy = record.preparedForImport
            copy.id = UUID()
            copy.ownerUsername = username
            copy.source = .manualImport
            return copy
        }
        let added = merge(imported)
        persist(importStatus(
            added: added,
            found: imported.count,
            allAdded: AppLocalization.string("Imported \(added) obsession entries.")
        ))
    }

    func makeEntry(
        artist: String,
        track: String,
        album: String?,
        note: String?,
        sourceURL: String? = nil,
        imageURL: String? = nil,
        artworkResolution: ArtworkResolution? = nil,
        artistMBID: String? = nil,
        recordingMBID: String? = nil,
        releaseMBID: String? = nil
    ) -> ObsessionEntry {
        let now = Date()
        return ObsessionEntry(
            id: UUID(),
            ownerUsername: username,
            artist: artist.trimmingCharacters(in: .whitespacesAndNewlines),
            track: track.trimmingCharacters(in: .whitespacesAndNewlines),
            album: album?.nilIfBlank,
            note: note?.nilIfBlank,
            imageURL: imageURL?.nilIfBlank,
            artworkResolution: artworkResolution,
            compatibilityURL: sourceURL?.nilIfBlank ?? fallbackTrackURL(artist: artist, track: track),
            musicBrainzArtistID: artistMBID?.nilIfBlank,
            musicBrainzRecordingID: recordingMBID?.nilIfBlank,
            musicBrainzReleaseID: releaseMBID?.nilIfBlank,
            firstSeenAt: now,
            setAt: now,
            endedAt: nil,
            rankMarker: nil,
            source: .userCaptured
        )
    }

    private func reload() {
        archive = VaultArchive(files: files, username: username, fileName: Self.fileName)
        entries = archive.load()
            .sorted { $0.firstSeenAt > $1.firstSeenAt }
        status = archive.loadedStatus(
            isEmpty: entries.isEmpty,
            emptyMessage: AppLocalization.string("No obsessions captured yet."),
            loadedMessage: AppLocalization.string("Loaded \(entries.count) obsessions.")
        )
    }

    /// Adds the entries the vault does not have yet and returns how many.
    private func merge(_ imported: [ObsessionEntry]) -> Int {
        let existingKeys = Set(entries.map(dedupeKey))
        let fresh = imported.filter { !existingKeys.contains(dedupeKey($0)) }
        entries = (fresh + entries).sorted { $0.firstSeenAt > $1.firstSeenAt }
        return fresh.count
    }

    private func dedupeKey(_ entry: ObsessionEntry) -> String {
        [
            entry.musicBrainzRecordingID?.lowercased() ?? "",
            entry.artist.lowercased(),
            entry.track.lowercased(),
            entry.note?.lowercased() ?? "",
            entry.setAt.map { Calendar.current.startOfDay(for: $0).timeIntervalSince1970.description } ?? ""
        ].joined(separator: "|")
    }

    private func persist(_ successStatus: String) {
        do {
            entries = try archive.save(entries).sorted { $0.firstSeenAt > $1.firstSeenAt }
            status = archive.status(successStatus)
        } catch {
            status = AppLocalization.string("Not saved: \(error.localizedDescription)")
        }
    }

    private func fallbackTrackURL(artist: String, track: String) -> String? {
        guard let encodedArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let encodedTrack = track.trimmingCharacters(in: .whitespacesAndNewlines).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              !encodedArtist.isEmpty,
              !encodedTrack.isEmpty else {
            return nil
        }
        return "https://listenbrainz.org/search/\(encodedArtist)%20\(encodedTrack)"
    }
}
