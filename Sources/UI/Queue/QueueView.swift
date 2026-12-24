import SwiftUI
import WebKit
import AppKit
import UniformTypeIdentifiers

struct QueueView: View {
    @EnvironmentObject private var scrobbleService: ScrobbleService

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Submission Queue")
                    .font(.custom("Avenir Next Demi Bold", size: 28))
                    .accessibilityIdentifier("queue.title")
                Spacer()
                Text("\(scrobbleService.queuedSubmissionJobs.count) jobs")
                    .font(.custom("Avenir Next Medium", size: 13))
                    .foregroundStyle(.secondary)
            }

            if scrobbleService.queueStorageStatus != ScrobbleQueueStorageStatus() {
                QueueStorageNotice(status: scrobbleService.queueStorageStatus)
            }

            if scrobbleService.queuedSubmissionJobs.isEmpty {
                Text("Queue is empty. Tracks that pass threshold rules will appear here for each enabled backend.")
                    .font(.custom("Avenir Next Regular", size: 14))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                    .appPanelStyle()
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(scrobbleService.queuedSubmissionJobs) { job in
                            QueueSubmissionRow(job: job)
                        }
                    }
                }
            }
            Spacer()
        }
        .padding(24)
    }
}

private struct QueueStorageNotice: View {
    let status: ScrobbleQueueStorageStatus

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if status.isSavingBlocked {
                Label(
                    "The queue could not be saved. Pending listens will be lost if you quit the app.",
                    systemImage: "exclamationmark.triangle.fill"
                )
            }
            if !status.unreadableQueueFiles.isEmpty {
                Label(
                    "Some pending listens could not be read and will not be submitted. They are kept in a separate file. Move or delete that file to hide this message.",
                    systemImage: "exclamationmark.triangle.fill"
                )
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting(status.unreadableQueueFiles)
                }
                .buttonStyle(.bordered)
            }
        }
        .font(.custom("Avenir Next Medium", size: 13))
        .foregroundStyle(.orange)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .appPanelStyle()
        .accessibilityIdentifier("queue.storageNotice")
    }
}

private struct QueueSubmissionRow: View {
    @EnvironmentObject private var scrobbleService: ScrobbleService
    let job: ScrobbleSubmissionJob
    @State private var resolvedArtworkResolution: ArtworkResolution?

    var body: some View {
        HStack(spacing: 10) {
            artwork

            VStack(alignment: .leading, spacing: 2) {
                Text(job.track.title).font(.custom("Avenir Next Medium", size: 14))
                Text(job.track.artist).font(.custom("Avenir Next Regular", size: 13)).foregroundStyle(.secondary)
                if let album = job.track.album, !album.isEmpty {
                    Text(album).font(.custom("Avenir Next Regular", size: 12)).foregroundStyle(.secondary)
                }
                if let lastError = job.lastError {
                    Text(lastError)
                        .font(.custom("Avenir Next Regular", size: 11))
                        .foregroundStyle(.red)
                        .lineLimit(2)
                }
                if job.isRejected {
                    Text("Not accepted. It will not be sent again unless you retry it.")
                        .font(.custom("Avenir Next Regular", size: 11))
                        .foregroundStyle(.secondary)
                } else if isWaitingForCompatibilityService {
                    Text("Queued for the old compatibility service, which is not connected.")
                        .font(.custom("Avenir Next Regular", size: 11))
                        .foregroundStyle(.secondary)
                }
                if let owner = otherOwner {
                    Text("Heard by \(owner). It will be sent when that ListenBrainz account is connected again.")
                        .font(.custom("Avenir Next Regular", size: 11))
                        .foregroundStyle(.secondary)
                }
                if job.isRejected || isWaitingForCompatibilityService || otherOwner != nil {
                    actions
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                Text(job.backend.displayName)
                    .font(.custom("Avenir Next Demi Bold", size: 11))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.accentColor.opacity(0.12), in: Capsule())
                Text(AppLocalization.date(job.track.startedAt, date: .omitted, time: .shortened))
                    .font(.custom("Avenir Next Regular", size: 11))
                    .foregroundStyle(.secondary)
                if job.attempts > 0 {
                    Text("\(job.attempts) tries")
                        .font(.custom("Avenir Next Regular", size: 10))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(10)
        .appPanelStyle()
        .task(id: artworkTaskID) {
            guard job.track.artworkResolution?.automaticArtworkResolution == nil else { return }
            guard let resolution = await scrobbleService.resolveArtworkForQueuedJob(job) else { return }
            resolvedArtworkResolution = resolution
        }
    }

    private var isWaitingForCompatibilityService: Bool {
        scrobbleService.isWaitingForCompatibilityService(job)
    }

    private var otherOwner: String? {
        scrobbleService.belongsToAnotherUser(job) ? job.owner : nil
    }

    private var actions: some View {
        HStack(spacing: 8) {
            if job.isRejected, otherOwner == nil {
                Button("Retry now") {
                    Task { await scrobbleService.retryJob(id: job.id) }
                }
                .disabled(!scrobbleService.scrobblingEnabled)
            }
            if isWaitingForCompatibilityService {
                Button("Send to ListenBrainz") {
                    scrobbleService.sendJobToListenBrainz(id: job.id)
                }
                .disabled(!scrobbleService.listenBrainzEnabled)
            }
            Button("Remove", role: .destructive) {
                scrobbleService.removeJob(id: job.id)
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .padding(.top, 2)
    }

    @ViewBuilder
    private var artwork: some View {
        if let urlString = effectiveArtworkResolution?.url.nilIfBlank,
           let url = URL(string: urlString) {
            CachedAsyncImage(url: url) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                artworkPlaceholder
            }
            .frame(width: 44, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        } else {
            artworkPlaceholder
        }
    }

    private var artworkPlaceholder: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(0.07))
            Image(systemName: "music.note")
                .foregroundStyle(.orange)
        }
        .frame(width: 44, height: 44)
    }

    private var artworkTaskID: String? {
        guard job.track.artworkResolution?.automaticArtworkResolution == nil else { return nil }
        return "\(job.track.artist)::\(job.track.title)::\(job.track.album ?? "")"
    }

    private var effectiveArtworkResolution: ArtworkResolution? {
        job.track.artworkResolution?.automaticArtworkResolution
            ?? resolvedArtworkResolution?.automaticArtworkResolution
    }
}
