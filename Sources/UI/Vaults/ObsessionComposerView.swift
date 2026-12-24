import SwiftUI
import WebKit
import AppKit
import UniformTypeIdentifiers

struct ObsessionComposerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var scrobbleService: ScrobbleService
    @ObservedObject var store: ObsessionVaultStore
    var currentTrack: Track? = nil
    let draft: ObsessionDraft?
    let onSave: (ObsessionEntry) -> Void
    @State private var track = ""
    @State private var artist = ""
    @State private var album = ""
    @State private var note = ""
    /// Not remembered: publishing a private note has to be chosen every time.
    @State private var pinOnCapture = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Capture Obsession")
                .font(.custom("Avenir Next Demi Bold", size: 24))
            TextField("Track", text: $track)
                .textFieldStyle(.roundedBorder)
            TextField("Artist", text: $artist)
                .textFieldStyle(.roundedBorder)
            TextField("Album", text: $album)
                .textFieldStyle(.roundedBorder)
            TextEditor(text: $note)
                .font(.custom("Avenir Next Regular", size: 13))
                .frame(minHeight: 160)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25)))
            if scrobbleService.listenBrainzEnabled {
                VStack(alignment: .leading, spacing: 2) {
                    Toggle("Also pin on ListenBrainz (public)", isOn: $pinOnCapture)
                    Text("The pin is public, includes the note, and replaces your current pin.")
                        .font(.custom("Avenir Next Regular", size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            HStack {
                Button {
                    if let url = store.makeEntry(
                        artist: artist,
                        track: track,
                        album: album,
                        note: note,
                        sourceURL: resolvedSourceURL,
                        imageURL: resolvedImageURL,
                        artworkResolution: resolvedArtworkResolution,
                        artistMBID: resolvedArtistMBID,
                        recordingMBID: resolvedRecordingMBID,
                        releaseMBID: resolvedReleaseMBID
                    ).sourceURL.flatMap(URL.init(string:)) {
                        openURL(url)
                    }
                } label: {
                    Label("Open Source Link", systemImage: "arrow.up.right.square")
                }
                .buttonStyle(.bordered)
                .disabled(track.isBlank || artist.isBlank)
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Save Memory") {
                    let entry = store.makeEntry(
                        artist: artist,
                        track: track,
                        album: album,
                        note: note,
                        sourceURL: resolvedSourceURL,
                        imageURL: resolvedImageURL,
                        artworkResolution: resolvedArtworkResolution,
                        artistMBID: resolvedArtistMBID,
                        recordingMBID: resolvedRecordingMBID,
                        releaseMBID: resolvedReleaseMBID
                    )
                    store.add(entry)
                    onSave(entry)
                    if pinOnCapture {
                        pinObsessionIfPossible(entry)
                    }
                    dismiss()
                }
                    .buttonStyle(.borderedProminent)
                    .disabled(track.isBlank || artist.isBlank)
            }
        }
        .onAppear {
            if let draft {
                track = draft.track
                artist = draft.artist
                album = draft.album ?? ""
                return
            }
            guard track.isBlank, artist.isBlank, let currentTrack else { return }
            track = currentTrack.title
            artist = currentTrack.artist
            album = currentTrack.album ?? ""
        }
    }

    // The fields can be edited, or describe something other than what is playing,
    // so the draft and the current track only contribute when they still match.
    private var matchingDraft: ObsessionDraft? {
        guard let draft,
              isSameVaultTrack(artist: artist, track: track, otherArtist: draft.artist, otherTrack: draft.track) else {
            return nil
        }
        return draft
    }

    private var matchesCurrentTrack: Bool {
        isSameVaultTrack(
            artist: artist,
            track: track,
            otherArtist: scrobbleService.currentTrackDetails?.artist ?? scrobbleService.currentTrack?.artist,
            otherTrack: scrobbleService.currentTrackDetails?.name ?? scrobbleService.currentTrack?.title
        )
    }

    private var currentEntityDetails: OpenMusicEntityDetails? {
        matchesCurrentTrack ? scrobbleService.currentOpenEntityDetails : nil
    }

    private var resolvedSourceURL: String? {
        matchingDraft?.sourceURL ?? (matchesCurrentTrack ? scrobbleService.currentTrackDetails?.url : nil)
    }

    private var resolvedImageURL: String? {
        resolvedArtworkResolution?.url
    }

    private var resolvedArtworkResolution: ArtworkResolution? {
        if matchesCurrentTrack,
           let resolution = scrobbleService.currentTrackArtworkResolution?.automaticArtworkResolution {
            return resolution
        }
        return matchingDraft?.artworkResolution?.automaticArtworkResolution
    }

    private var resolvedArtistMBID: String? {
        matchingDraft?.artistMBID ?? currentEntityDetails?.artistMBID
    }

    private var resolvedRecordingMBID: String? {
        matchingDraft?.recordingMBID ?? currentEntityDetails?.recordingMBID
    }

    private var resolvedReleaseMBID: String? {
        matchingDraft?.releaseMBID ?? currentEntityDetails?.releaseMBID
    }

    private func pinObsessionIfPossible(_ entry: ObsessionEntry) {
        Task {
            _ = await scrobbleService.pinListenBrainzTrack(
                title: entry.track,
                artist: entry.artist,
                album: entry.album,
                recordingMbid: entry.musicBrainzRecordingID?.nilIfBlank,
                blurb: entry.note
            )
        }
    }
}
