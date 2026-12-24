import ListenScrobblerCore
import SwiftUI
import WidgetKit

struct MobileListensView: View {
    @EnvironmentObject private var listeningStore: MobileListeningStore
    let openManualScrobble: () -> Void
    @State private var listenPendingDeletion: MobileListenSummary?
    @State private var actionError: String?

    var body: some View {
        // Asks the Keychain, so once for the whole list and not for each row.
        let hasToken = listeningStore.hasStoredToken
        return List {
            if listeningStore.recentListens.isEmpty {
                ContentUnavailableView(
                    "No listens loaded",
                    systemImage: "music.note.list",
                    description: Text("Connect ListenBrainz or pull to refresh.")
                )
            } else {
                ForEach(listeningStore.recentListens) { listen in
                    NavigationLink {
                        MobileMusicDetailView(seed: listenSeed(listen))
                    } label: {
                        HStack(alignment: .center, spacing: 12) {
                            MobileArtworkThumbnail(urlString: listen.imageURL, size: 52)

                            VStack(alignment: .leading, spacing: 4) {
                                Text(listen.trackName)
                                    .font(.headline)
                                Text(listen.artistName)
                                    .foregroundStyle(.secondary)
                                if let releaseName = listen.releaseName, !releaseName.isEmpty {
                                    Text(releaseName)
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .swipeActions(edge: .leading, allowsFullSwipe: false) {
                        Button {
                            perform { await listeningStore.loveListen(listen) }
                        } label: {
                            Label("Love", systemImage: "heart.fill")
                        }
                        .tint(.pink)
                        .disabled(!canSendFeedback(listen, hasToken: hasToken))

                        Button {
                            perform { await listeningStore.unloveListen(listen) }
                        } label: {
                            Label("Unlove", systemImage: "heart.slash")
                        }
                        .tint(.gray)
                        .disabled(!canSendFeedback(listen, hasToken: hasToken))

                        Button {
                            perform {
                                if listeningStore.isCurrentPin(listen) {
                                    return await listeningStore.unpinCurrent()
                                }
                                return await listeningStore.pinListen(listen)
                            }
                        } label: {
                            if listeningStore.isCurrentPin(listen) {
                                Label("Unpin", systemImage: "pin.slash")
                            } else {
                                Label("Pin", systemImage: "pin")
                            }
                        }
                        .tint(.orange)
                        .disabled(!canSendFeedback(listen, hasToken: hasToken))
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            listenPendingDeletion = listen
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                        .disabled(!canDelete(listen))
                    }
                }
            }
        }
        .navigationTitle("Listens")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    openManualScrobble()
                } label: {
                    Image(systemName: "plus")
                }
                .disabled(!hasToken)
                .accessibilityLabel("Add Listen")
                .accessibilityIdentifier("listens.add")
            }
        }
        .overlay {
            if listeningStore.isRefreshing {
                ProgressView()
                    .controlSize(.large)
            }
        }
        .refreshable {
            await listeningStore.refresh()
            WidgetCenter.shared.reloadAllTimelines()
        }
        .mobileActionErrorAlert($actionError)
        .confirmationDialog(
            "Delete this ListenBrainz listen?",
            isPresented: Binding(
                get: { listenPendingDeletion != nil },
                set: { isPresented in
                    if !isPresented {
                        listenPendingDeletion = nil
                    }
                }
            ),
            titleVisibility: .visible
        ) {
            if let listen = listenPendingDeletion {
                Button("Delete Listen", role: .destructive) {
                    perform { await listeningStore.deleteListen(listen) }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("ListenBrainz schedules deletions, so counts may update after the next hourly cleanup.")
        }
    }

    private func perform(_ action: @escaping () async -> Bool) {
        Task {
            if await action() {
                WidgetCenter.shared.reloadAllTimelines()
            } else {
                actionError = listeningStore.listenActionStatus
            }
        }
    }

    private func canDelete(_ listen: MobileListenSummary) -> Bool {
        listen.listenedAt != nil && listen.recordingMSID?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }

    private func canSendFeedback(_ listen: MobileListenSummary, hasToken: Bool) -> Bool {
        hasToken &&
            (listen.recordingMBID?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ||
                listen.recordingMSID?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
    }

    private func listenSeed(_ listen: MobileListenSummary) -> MobileMusicDetailSeed {
        MobileMusicDetailSeed(
            kind: .track,
            trackName: listen.trackName,
            artistName: listen.artistName,
            releaseName: listen.releaseName,
            recordingMBID: listen.recordingMBID,
            recordingMSID: listen.recordingMSID,
            artistMBID: listen.artistMBID,
            releaseMBID: listen.releaseMBID,
            artworkResolution: listen.artworkResolution
        )
    }
}

extension View {
    /// Tells the user that a listen action failed.
    func mobileActionErrorAlert(_ message: Binding<String?>) -> some View {
        alert(
            Text(verbatim: message.wrappedValue ?? ""),
            isPresented: Binding(
                get: { message.wrappedValue != nil },
                set: { if !$0 { message.wrappedValue = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        }
    }
}

private struct MobileArtworkThumbnail: View {
    let urlString: String?
    let size: CGFloat

    var body: some View {
        Group {
            if let urlString, let url = URL(string: urlString) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case let .success(image):
                        image.resizable().scaledToFill()
                    default:
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityHidden(true)
    }

    private var placeholder: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.thinMaterial)
            Image(systemName: "music.note")
                .foregroundStyle(.secondary)
        }
    }
}
