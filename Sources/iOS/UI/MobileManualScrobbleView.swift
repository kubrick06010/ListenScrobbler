import ListenScrobblerCore
import SwiftUI
import WidgetKit

struct MobileManualScrobbleView: View {
    private enum Field: Hashable {
        case title
        case artist
        case album
    }

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var listeningStore: MobileListeningStore

    @State private var title = ""
    @State private var artist = ""
    @State private var album = ""
    @State private var durationMinutes = 3
    @State private var durationSeconds = 0
    @State private var listenedAt = Date()
    @State private var isSubmitting = false
    @State private var result: SubmissionResult?
    @FocusState private var focusedField: Field?

    init(draft: MobileManualScrobbleDraft = .empty) {
        _title = State(initialValue: draft.title)
        _artist = State(initialValue: draft.artist)
        _album = State(initialValue: draft.album)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Track") {
                    TextField("Title", text: $title)
                        .textInputAutocapitalization(.words)
                        .focused($focusedField, equals: .title)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .artist }
                    TextField("Artist", text: $artist)
                        .textInputAutocapitalization(.words)
                        .focused($focusedField, equals: .artist)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .album }
                    TextField("Album", text: $album)
                        .textInputAutocapitalization(.words)
                        .focused($focusedField, equals: .album)
                        .submitLabel(.done)
                }

                Section("Listen") {
                    DatePicker("Listened", selection: $listenedAt, in: ...Date())
                    Stepper(value: $durationMinutes, in: 0...90) {
                        LabeledContent("Minutes", value: "\(durationMinutes)")
                    }
                    Stepper(value: $durationSeconds, in: 0...59) {
                        LabeledContent("Seconds", value: "\(durationSeconds)")
                    }
                }

                if let result {
                    Section {
                        Label(result.message, systemImage: result.symbol)
                            .foregroundStyle(result.tint)
                    }
                }
            }
            .navigationTitle("Add Listen")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task {
                            await submit()
                        }
                    } label: {
                        if isSubmitting {
                            ProgressView()
                        } else {
                            Text("Submit")
                        }
                    }
                    .disabled(!canSubmit || isSubmitting)
                }
            }
            .onAppear {
                if title.isEmpty {
                    focusedField = .title
                }
            }
        }
    }

    private var canSubmit: Bool {
        !trimmed(title).isEmpty &&
        !trimmed(artist).isEmpty &&
        duration >= 30 &&
        listeningStore.hasStoredToken
    }

    private var duration: TimeInterval {
        TimeInterval((durationMinutes * 60) + durationSeconds)
    }

    private func submit() async {
        guard canSubmit else { return }

        isSubmitting = true
        result = nil
        defer { isSubmitting = false }

        let candidate = MobileScrobbleCandidate(
            title: trimmed(title),
            artist: trimmed(artist),
            album: trimmed(album).nilIfBlank,
            duration: duration,
            listenedAt: listenedAt,
            source: "ListenScrobbler iOS Manual"
        )

        do {
            try await listeningStore.submitScrobble(candidate)
            result = SubmissionResult(message: AppLocalization.string("Submitted to ListenBrainz."), symbol: "checkmark.circle", tint: .green)
            title = ""
            artist = ""
            album = ""
            durationMinutes = 3
            durationSeconds = 0
            listenedAt = Date()
            await listeningStore.refresh()
            WidgetCenter.shared.reloadAllTimelines()
        } catch {
            result = SubmissionResult(message: error.localizedDescription, symbol: "exclamationmark.triangle", tint: .red)
        }
    }

    private func trimmed(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private struct SubmissionResult {
    let message: String
    let symbol: String
    let tint: Color
}

private extension String {
    var nilIfBlank: String? {
        isEmpty ? nil : self
    }
}
