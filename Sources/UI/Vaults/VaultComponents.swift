import SwiftUI
import WebKit
import AppKit
import UniformTypeIdentifiers

struct VaultMetricCard: View {
    let title: String
    let value: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.custom("Avenir Next Medium", size: 12))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.custom("Avenir Next Demi Bold", size: 28))
            Text(detail)
                .font(.custom("Avenir Next Regular", size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .appPanelStyle()
    }
}

struct SharedTimelineRow: View {
    let entry: SharedMusicEntry
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(tint.opacity(0.20))
                if let url = entry.displayArtworkURL {
                    CachedAsyncImage(url: url) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        Color.clear
                    }
                    .frame(width: 52, height: 52)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(Color.black.opacity(0.24))
                }
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .frame(width: 52, height: 52)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(vaultDisplayName(entry.title))
                        .font(.custom("Avenir Next Demi Bold", size: 14))
                        .lineLimit(1)
                    Text(entry.direction.displayName)
                        .font(.custom("Avenir Next Demi Bold", size: 9))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
                Text(vaultDisplayName(entry.artist))
                    .font(.custom("Avenir Next Regular", size: 12))
                    .foregroundStyle(.secondary)
                Text(entry.message ?? entry.participantSummary)
                    .font(.custom("Avenir Next Regular", size: 12))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 5) {
                Text(vaultDate(entry.createdAt))
                    .font(.custom("Avenir Next Medium", size: 11))
                    .foregroundStyle(.secondary)
                Text(entry.source.displayName)
                    .font(.custom("Avenir Next Medium", size: 11))
                    .foregroundStyle(tint)
            }
        }
        .padding(10)
        .background(isSelected ? tint.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isSelected ? tint.opacity(0.42) : Color.white.opacity(0.06), lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var icon: String {
        switch entry.entityKind {
        case .track: return "music.note"
        case .album: return "rectangle.stack.fill"
        case .artist: return "person.wave.2.fill"
        }
    }

    private var tint: Color {
        switch entry.direction {
        case .sent: return .cyan
        case .received: return .pink
        case .imported: return .orange
        }
    }
}

struct ObsessionTimelineRow: View {
    @EnvironmentObject private var scrobbleService: ScrobbleService
    let entry: ObsessionEntry
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.purple.opacity(0.20))
                if let url = entry.displayArtworkURL {
                    CachedAsyncImage(url: url) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        Color.clear
                    }
                    .frame(width: 52, height: 52)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(Color.black.opacity(0.24))
                }
                Image(systemName: "heart.text.square")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.purple)
            }
            .frame(width: 52, height: 52)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(entry.track)
                        .font(.custom("Avenir Next Demi Bold", size: 14))
                        .lineLimit(1)
                    Text(entry.source.displayName)
                        .font(.custom("Avenir Next Demi Bold", size: 9))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    if isPinnedOnListenBrainz(entry, scrobbleService: scrobbleService) {
                        Label("Pinned", systemImage: "pin.fill")
                            .font(.custom("Avenir Next Demi Bold", size: 9))
                            .foregroundStyle(.white)
                            .labelStyle(.titleAndIcon)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.green.opacity(0.82), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                }
                Text(entry.artist)
                    .font(.custom("Avenir Next Regular", size: 13))
                    .foregroundStyle(.secondary)
                Text(entry.note ?? AppLocalization.string("No note captured."))
                    .font(.custom("Avenir Next Regular", size: 12))
                    .lineLimit(2)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 5) {
                Text(vaultDate(entry.setAt ?? entry.firstSeenAt))
                    .font(.custom("Avenir Next Medium", size: 11))
                    .foregroundStyle(.secondary)
                if let rank = entry.rankMarker {
                    Text(rank)
                        .font(.custom("Avenir Next Medium", size: 11))
                        .foregroundStyle(.purple)
                }
            }
        }
        .padding(10)
        .background(isSelected ? Color.purple.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isSelected ? Color.purple.opacity(0.42) : Color.white.opacity(0.06), lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

struct SharedDetailView: View {
    let entry: SharedMusicEntry?
    let onDelete: (SharedMusicEntry) -> Void
    @State private var entryPendingDeletion: SharedMusicEntry?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Shared Card")
                .font(.custom("Avenir Next Demi Bold", size: 16))

            if let entry {
                VaultHeroCard(
                    title: vaultDisplayName(entry.title),
                    subtitle: vaultDisplayName(entry.artist),
                    label: entry.entityKind.displayName,
                    tint: .cyan,
                    artworkURL: entry.displayArtworkURL
                )
                Label(entry.participantSummary, systemImage: "person.2.fill")
                    .font(.custom("Avenir Next Medium", size: 13))
                Label(vaultDate(entry.createdAt), systemImage: "calendar")
                    .font(.custom("Avenir Next Medium", size: 13))
                Label(entry.apiStatusDisplayName, systemImage: "checkmark.seal")
                    .font(.custom("Avenir Next Medium", size: 13))
                Divider()
                Text(entry.message ?? AppLocalization.string("No message attached."))
                    .font(.custom("Avenir Next Regular", size: 13))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                HStack {
                    if let urlString = entry.sourceURL, let url = URL(string: urlString) {
                        Link(destination: url) {
                            Label("Open Source Link", systemImage: "arrow.up.right.square")
                        }
                        .buttonStyle(.bordered)
                        .help(url.absoluteString)
                    }
                    Button(role: .destructive) {
                        entryPendingDeletion = entry
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    .buttonStyle(.bordered)
                }
            } else {
                Text("Select a shared entry.")
                    .font(.custom("Avenir Next Regular", size: 13))
                    .foregroundStyle(.secondary)
            }
        }
        .confirmationDialog(
            "Delete this entry from the vault?",
            isPresented: Binding(
                get: { entryPendingDeletion != nil },
                set: { if !$0 { entryPendingDeletion = nil } }
            ),
            titleVisibility: .visible,
            presenting: entryPendingDeletion
        ) { entry in
            Button("Delete", role: .destructive) { onDelete(entry) }
            Button("Cancel", role: .cancel) {}
        } message: { entry in
            Text(verbatim: "\(vaultDisplayName(entry.artist)) - \(vaultDisplayName(entry.title))")
        }
    }
}

struct ObsessionDetailView: View {
    @EnvironmentObject private var scrobbleService: ScrobbleService
    let entry: ObsessionEntry?
    let onDelete: (ObsessionEntry) -> Void
    @State private var entryPendingDeletion: ObsessionEntry?
    @State private var entryPendingPinChange: ObsessionEntry?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Obsession Card")
                .font(.custom("Avenir Next Demi Bold", size: 16))

            if let entry {
                VaultHeroCard(
                    title: entry.track,
                    subtitle: entry.artist,
                    label: AppLocalization.string("Track"),
                    tint: .purple,
                    artworkURL: entry.displayArtworkURL
                )
                Label(vaultDate(entry.setAt ?? entry.firstSeenAt), systemImage: "calendar")
                    .font(.custom("Avenir Next Medium", size: 13))
                Label(entry.source.displayName, systemImage: "archivebox")
                    .font(.custom("Avenir Next Medium", size: 13))
                if isPinnedOnListenBrainz(entry, scrobbleService: scrobbleService) {
                    Label("Pinned on ListenBrainz", systemImage: "pin.fill")
                        .font(.custom("Avenir Next Demi Bold", size: 13))
                        .foregroundStyle(.green)
                }
                Divider()
                Text(entry.note ?? AppLocalization.string("No note captured."))
                    .font(.custom("Avenir Next Regular", size: 13))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                HStack {
                    if let urlString = entry.sourceURL, let url = URL(string: urlString) {
                        Link(destination: url) {
                            Label("Open Source Link", systemImage: "arrow.up.right.square")
                        }
                        .buttonStyle(.bordered)
                        .help(url.absoluteString)
                    }
                    Button {
                        entryPendingPinChange = entry
                    } label: {
                        if listenBrainzPinRowID(for: entry, scrobbleService: scrobbleService) == nil {
                            Label("Pin on ListenBrainz", systemImage: "pin")
                        } else {
                            Label("Delete ListenBrainz Pin", systemImage: "pin.slash")
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(!canToggleListenBrainzPin(entry, scrobbleService: scrobbleService))
                    if entry.source != .listenBrainzPin {
                        Button(role: .destructive) {
                            entryPendingDeletion = entry
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                        .buttonStyle(.bordered)
                    }
                }
            } else {
                Text("Select an obsession.")
                    .font(.custom("Avenir Next Regular", size: 13))
                    .foregroundStyle(.secondary)
            }
        }
        .confirmationDialog(
            "Delete this entry from the vault?",
            isPresented: Binding(
                get: { entryPendingDeletion != nil },
                set: { if !$0 { entryPendingDeletion = nil } }
            ),
            titleVisibility: .visible,
            presenting: entryPendingDeletion
        ) { entry in
            Button("Delete", role: .destructive) { onDelete(entry) }
            Button("Cancel", role: .cancel) {}
        } message: { entry in
            Text(verbatim: "\(entry.artist) - \(entry.track)")
        }
        .confirmationDialog(
            pendingPinChangeDeletes ? "Delete this pin from ListenBrainz?" : "Pin this track on ListenBrainz?",
            isPresented: Binding(
                get: { entryPendingPinChange != nil },
                set: { if !$0 { entryPendingPinChange = nil } }
            ),
            titleVisibility: .visible,
            presenting: entryPendingPinChange
        ) { entry in
            if listenBrainzPinRowID(for: entry, scrobbleService: scrobbleService) == nil {
                Button("Pin on ListenBrainz") { toggleListenBrainzPin(entry) }
            } else {
                Button("Delete ListenBrainz Pin", role: .destructive) { toggleListenBrainzPin(entry) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { entry in
            if listenBrainzPinRowID(for: entry, scrobbleService: scrobbleService) == nil {
                Text("The pin is public, includes the note, and replaces your current pin.")
            } else {
                Text(verbatim: "\(entry.artist) - \(entry.track)")
            }
        }
    }

    private var pendingPinChangeDeletes: Bool {
        entryPendingPinChange.map { listenBrainzPinRowID(for: $0, scrobbleService: scrobbleService) != nil } ?? false
    }

    private func toggleListenBrainzPin(_ entry: ObsessionEntry) {
        if let rowID = listenBrainzPinRowID(for: entry, scrobbleService: scrobbleService) {
            Task { _ = await scrobbleService.deleteListenBrainzPin(rowID: rowID, title: entry.track) }
            return
        }

        Task {
            _ = await scrobbleService.pinListenBrainzTrack(
                title: entry.track,
                artist: entry.artist,
                album: entry.album,
                recordingMbid: pinRecordingMBID(for: entry, scrobbleService: scrobbleService),
                blurb: entry.note
            )
        }
    }
}

struct VaultHeroCard: View {
    let title: String
    let subtitle: String
    let label: String
    let tint: Color
    var artworkURL: URL? = nil

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(tint.opacity(0.22))
            if let url = artworkURL {
                CachedAsyncImage(url: url) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Color.clear
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(Color.black.opacity(0.42))
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(label)
                    .font(.custom("Avenir Next Demi Bold", size: 10))
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.custom("Avenir Next Demi Bold", size: 22))
                    .lineLimit(2)
                Text(subtitle)
                    .font(.custom("Avenir Next Medium", size: 13))
                    .foregroundStyle(.secondary)
            }
            .padding(14)
        }
        .frame(height: 170)
    }
}

struct VaultEmptyState: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.custom("Avenir Next Demi Bold", size: 14))
            Text(detail)
                .font(.custom("Avenir Next Regular", size: 12))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
