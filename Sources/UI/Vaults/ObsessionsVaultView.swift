import SwiftUI
import WebKit
import AppKit
import UniformTypeIdentifiers

struct ObsessionsVaultView: View {
    @EnvironmentObject private var scrobbleService: ScrobbleService
    @ObservedObject var store: ObsessionVaultStore
    @State private var query = ""
    @State private var selectedEntryID: ObsessionEntry.ID?
    @State private var isObsessionComposerPresented = false

    private var mergedEntries: [ObsessionEntry] {
        let localRecordingMBIDs = Set(store.entries.compactMap { $0.musicBrainzRecordingID?.nilIfBlank?.lowercased() })
        let remoteEntries = listenBrainzPinEntries.filter { entry in
            guard let recordingMBID = entry.musicBrainzRecordingID?.nilIfBlank?.lowercased() else { return true }
            return !localRecordingMBIDs.contains(recordingMBID)
        }
        return (store.entries + remoteEntries).sorted {
            ($0.setAt ?? $0.firstSeenAt) > ($1.setAt ?? $1.firstSeenAt)
        }
    }

    private var filteredEntries: [ObsessionEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return mergedEntries }
        return mergedEntries.filter { entry in
            entry.track.localizedCaseInsensitiveContains(trimmed) ||
            entry.artist.localizedCaseInsensitiveContains(trimmed) ||
            (entry.note?.localizedCaseInsensitiveContains(trimmed) ?? false) ||
            entry.source.displayName.localizedCaseInsensitiveContains(trimmed)
        }
    }

    private var listenBrainzPinEntries: [ObsessionEntry] {
        var seenRowIDs = Set<Int>()
        return ([scrobbleService.listenBrainzCurrentPin].compactMap { $0 } + scrobbleService.listenBrainzPinnedHistory)
            .filter { seenRowIDs.insert($0.id).inserted }
            .map { pin in
                let createdAt = pin.createdAt ?? Date()
                let recordingMBID = pin.recordingMbid?.nilIfBlank
                return ObsessionEntry(
                    id: listenBrainzPinObsessionID(rowID: pin.id),
                    ownerUsername: pin.userName?.nilIfBlank ?? scrobbleService.listenBrainzUsername ?? "listenbrainz",
                    artist: pin.artistName,
                    track: pin.trackName,
                    album: nil,
                    note: pin.blurb?.nilIfBlank,
                    imageURL: nil,
                    compatibilityURL: recordingMBID.map { "https://listenbrainz.org/player/?recording_mbids=\($0)" },
                    musicBrainzArtistID: nil,
                    musicBrainzRecordingID: recordingMBID,
                    musicBrainzReleaseID: nil,
                    firstSeenAt: createdAt,
                    setAt: createdAt,
                    endedAt: pin.pinnedUntil,
                    rankMarker: nil,
                    source: .listenBrainzPin
                )
            }
    }

    /// Looked up instead of stored, so that an entry that is gone (deleted, or
    /// from another account) does not stay on screen.
    private var selectedEntry: ObsessionEntry? {
        mergedEntries.first { $0.id == selectedEntryID }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                obsessionsHeader
                obsessionsToolbar
                obsessionsMetrics
                obsessionsTimeline
            }
            .padding(24)
        }
        .onAppear {
            store.configure(username: scrobbleService.sessionUsername)
            selectedEntryID = selectedEntryID ?? mergedEntries.first?.id
        }
        .task(id: scrobbleService.listenBrainzUsername ?? "obsessions-listenbrainz-pins") {
            guard scrobbleService.listenBrainzEnabled else { return }
            if scrobbleService.listenBrainzCurrentPin == nil && scrobbleService.listenBrainzPinnedHistory.isEmpty {
                await scrobbleService.refreshListenBrainzPins()
            }
        }
        .onChange(of: scrobbleService.sessionUsername ?? "local") { username in
            store.configure(username: username)
            selectedEntryID = mergedEntries.first?.id
        }
        .sheet(isPresented: $isObsessionComposerPresented) {
            ObsessionComposerView(store: store, currentTrack: scrobbleService.currentTrack, draft: nil) { entry in
                selectedEntryID = entry.id
            }
            .frame(width: 560, height: 460)
            .padding()
        }
    }

    private var obsessionsHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Obsessions")
                    .font(.custom("Avenir Next Demi Bold", size: 28))
                Text("Local-first")
                    .font(.custom("Avenir Next Demi Bold", size: 10))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color(red: 0.83, green: 0.06, blue: 0.09), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                Spacer()
                Button { importObsessionBundle() } label: {
                    Label("Import", systemImage: "tray.and.arrow.down")
                }
                .buttonStyle(.bordered)
                Button { exportObsessionBundle() } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)
                .disabled(store.entries.isEmpty)
            }

            Text("Obsessions are stored only on this Mac, together with any `.listenscrobbler-obsessions.json` files you import. They stay the same when you change your ListenBrainz account, and are private unless you export or pin them.")
                .font(.custom("Avenir Next Regular", size: 13))
                .foregroundStyle(.secondary)
        }
        .appPanelStyle()
    }

    private var obsessionsToolbar: some View {
        HStack(spacing: 10) {
            Label("Track intensity, notes, and official-page provenance", systemImage: "sparkles")
                .font(.custom("Avenir Next Medium", size: 13))
                .foregroundStyle(.secondary)
            Spacer()
            Text(store.status)
                .font(.custom("Avenir Next Medium", size: 12))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            if scrobbleService.listenBrainzPinsStatus != AppLocalization.string("Not loaded") {
                Label(scrobbleService.listenBrainzPinsStatus, systemImage: "pin")
                    .font(.custom("Avenir Next Medium", size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            TextField("Search obsessions", text: $query)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 320)
        }
        .appPanelStyle()
    }

    private var obsessionsMetrics: some View {
        LazyVGrid(columns: [
            GridItem(.flexible(minimum: 220), spacing: 10),
            GridItem(.flexible(minimum: 220), spacing: 10),
            GridItem(.flexible(minimum: 220), spacing: 10)
        ], spacing: 10) {
            VaultMetricCard(
                title: AppLocalization.string("Captured obsessions"),
                value: "\(store.entries.count)",
                detail: AppLocalization.string("\(notesCount) with text memories")
            )
            VaultMetricCard(
                title: AppLocalization.string("Imports"),
                value: "\(importedCount)",
                detail: AppLocalization.string("Recovered from portable bundle files")
            )
            VaultMetricCard(
                title: AppLocalization.string("ListenBrainz pins"),
                value: "\(listenBrainzPinEntries.count)",
                detail: AppLocalization.string("Remote pins mixed into the timeline")
            )
        }
    }

    private var obsessionsTimeline: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Obsession Timeline", systemImage: "heart.text.square")
                        .font(.custom("Avenir Next Demi Bold", size: 16))
                    Spacer()
                    Button {
                        isObsessionComposerPresented = true
                    } label: {
                        Label("Capture", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                }

                if filteredEntries.isEmpty {
                    VaultEmptyState(
                        title: AppLocalization.string("No obsessions captured"),
                        detail: AppLocalization.string("Capture a track from Now Playing or import a bundle.")
                    )
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(filteredEntries) { entry in
                            ObsessionTimelineRow(entry: entry, isSelected: selectedEntryID == entry.id)
                                .rowButton(isSelected: selectedEntryID == entry.id) { selectedEntryID = entry.id }
                        }
                    }
                }
            }
            .appPanelStyle()

            ObsessionDetailView(entry: selectedEntry ?? filteredEntries.first) { entry in
                store.delete(entry)
                selectedEntryID = mergedEntries.first?.id
            }
            .frame(minWidth: 300, maxWidth: 420)
            .appPanelStyle()
        }
    }

    private var notesCount: Int { store.entries.filter { !($0.note?.isBlank ?? true) }.count }
    private var importedCount: Int { store.entries.filter { $0.source != .userCaptured }.count }

    private func exportObsessionBundle() {
        guard let url = savePanelURL(
            defaultName: "listenscrobbler-obsessions.listenscrobbler-obsessions.json",
            message: AppLocalization.string("The file will contain every captured obsession with its notes.")
        ) else { return }
        do {
            try store.export(to: url)
        } catch {
            presentVaultError(error)
        }
    }

    private func importObsessionBundle() {
        guard let url = openPanelURL() else { return }
        do {
            try store.importBundle(from: url)
            selectedEntryID = store.entries.first?.id
        } catch {
            presentVaultError(error)
        }
    }
}
