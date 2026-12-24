import ListenScrobblerCore
import SwiftUI
import WidgetKit

struct MobileAccountView: View {
    @EnvironmentObject private var listeningStore: MobileListeningStore
    @EnvironmentObject private var localizationController: LocalizationController
    @EnvironmentObject private var musicLibraryScanner: MusicLibraryScrobbleScanner
    let showOnboarding: () -> Void
    @State private var token = ""
    @State private var isPendingQueuePresented = false
    @State private var isResetConfirmationPresented = false
    @State private var diagnosticsSnapshot: MobileDiagnosticsSnapshot?
    @State private var listenExportSnapshot: MobileScrobbleExportSnapshot?
    @State private var isLanguageChangeNoticePresented = false

    var body: some View {
        Form {
            Section {
                MobileListenBrainzSetupGuide(
                    connectionState: listeningStore.connectionState,
                    showOnboarding: showOnboarding
                )
            }

            Section {
                Picker("Language", selection: $localizationController.selectedLanguage) {
                    HStack(spacing: 5) {
                        Text("System Language")
                        Text(verbatim: "— \(localizationController.systemLanguageName)")
                            .foregroundStyle(.secondary)
                    }
                    .tag(AppLanguage.system)

                    ForEach(localizationController.availableLanguages) { language in
                        Text(verbatim: language.nativeName)
                            .tag(AppLanguage(rawValue: language.identifier))
                    }
                }
                .onChange(of: localizationController.selectedLanguage) {
                    isLanguageChangeNoticePresented = true
                }
            } header: {
                Text("App")
            } footer: {
                if localizationController.selectedLanguage.isSystem {
                    Text("Follow the language selected for this device.")
                } else {
                    Text("Some system-provided features follow the device language.")
                }
            }

            Section("ListenBrainz") {
                Text(listeningStore.connectionState.statusText)
                    .foregroundStyle(.secondary)

                if let issue = listeningStore.connectionIssue {
                    Label(issue, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }

                SecureField("User token", text: $token)
                    .textContentType(.password)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                Button {
                    Task {
                        if await listeningStore.connect(token: token) {
                            token = ""
                        }
                        WidgetCenter.shared.reloadAllTimelines()
                        await musicLibraryScanner.retryPending(using: listeningStore)
                    }
                } label: {
                    Label("Connect", systemImage: "person.badge.key")
                }
                .disabled(
                    token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || listeningStore.connectionState == .loading
                )

                if listeningStore.hasStoredToken {
                    Button(role: .destructive) {
                        listeningStore.disconnect()
                        WidgetCenter.shared.reloadAllTimelines()
                    } label: {
                        Label("Disconnect", systemImage: "xmark.circle")
                    }
                }
            }

            Section("Music Library Scrobbling") {
                HStack(spacing: 12) {
                    Image("LibraryScan")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 34, height: 34)
                        .accessibilityHidden(true)

                    Text(musicLibraryScanner.authorizationState.statusText)
                        .foregroundStyle(.secondary)
                }

                if let summary = musicLibraryScanner.lastSummary {
                    Text(summary.message)
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    LabeledContent("Detected", value: "\(summary.detected)")
                    LabeledContent("Submitted", value: "\(summary.submitted + summary.retrySubmitted)")
                    LabeledContent("Failed", value: "\(summary.failed)")

                    if summary.alreadySubmitted > 0 {
                        LabeledContent("Already on ListenBrainz", value: "\(summary.alreadySubmitted)")
                    }

                    if summary.undatedPlays > 0 {
                        LabeledContent("Plays Without a Date", value: "\(summary.undatedPlays)")
                        Text("iOS only keeps the date of a song's last play. Earlier repeats since the previous scan are not submitted, because their times would be invented.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                if let lastScanAt = musicLibraryScanner.lastScanAt {
                    LabeledContent(
                        "Last Scan",
                        value: AppLocalization.date(lastScanAt, date: .abbreviated, time: .shortened)
                    )
                }

                LabeledContent("Pending Retry", value: "\(musicLibraryScanner.pendingRetryCount)")

                if musicLibraryScanner.pendingRetryCount > 0 {
                    Button {
                        musicLibraryScanner.refreshPendingScrobbles()
                        isPendingQueuePresented = true
                    } label: {
                        Label("Pending Queue", systemImage: "tray.full")
                    }
                }

                if let error = musicLibraryScanner.lastError {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }

                Button {
                    Task {
                        await musicLibraryScanner.scan(using: listeningStore)
                    }
                } label: {
                    if musicLibraryScanner.isScanning {
                        Label("Scanning", systemImage: "hourglass")
                    } else {
                        Label("Scan Music Library", systemImage: "music.note.list")
                    }
                }
                .disabled(musicLibraryScanner.isScanning || !listeningStore.hasStoredToken)

                Button(role: .destructive) {
                    isResetConfirmationPresented = true
                } label: {
                    Label("Reset Scan Baseline", systemImage: "arrow.counterclockwise")
                }
                .disabled(musicLibraryScanner.isScanning)
                .confirmationDialog(
                    "Reset the scan baseline?",
                    isPresented: $isResetConfirmationPresented,
                    titleVisibility: .visible
                ) {
                    Button("Reset Scan Baseline", role: .destructive) {
                        musicLibraryScanner.resetBaseline()
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Plays since the last scan will not be submitted. Listens waiting to be sent are kept.")
                }
            }

            Section("Mobile Scope") {
                Text("Music library scanning compares local play counts with a saved baseline. The first scan does not submit old history; later scans submit detected new plays to ListenBrainz. Listens that could not be sent stay pending and are sent automatically later.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("Scrobble Export") {
                LabeledContent("Loaded Listens", value: "\(listeningStore.recentListens.count)")
                LabeledContent("Pending Retry", value: "\(musicLibraryScanner.pendingRetryCount)")

                Button {
                    musicLibraryScanner.refreshPendingScrobbles()
                    listenExportSnapshot = MobileScrobbleExportSnapshot.make(
                        listeningStore: listeningStore,
                        pendingScrobbles: musicLibraryScanner.pendingScrobbles
                    )
                } label: {
                    Label("Export Listening Data", systemImage: "square.and.arrow.up")
                }
            }

            Section("Beta Diagnostics") {
                LabeledContent("ListenBrainz", value: listeningStore.connectionState.statusText)
                LabeledContent("Music Access", value: musicLibraryScanner.authorizationState.statusText)
                LabeledContent("Pending Retry", value: "\(musicLibraryScanner.pendingRetryCount)")

                Button {
                    musicLibraryScanner.refreshPendingScrobbles()
                    diagnosticsSnapshot = MobileDiagnosticsSnapshot.make(
                        listeningStore: listeningStore,
                        musicLibraryScanner: musicLibraryScanner
                    )
                } label: {
                    Label("Export Diagnostics", systemImage: "doc.text.magnifyingglass")
                }
            }

            Section("Open Music Data") {
                Text("ListenScrobbler submits listens to ListenBrainz and uses official ListenBrainz logo assets from the MetaBrainz Design System.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                Link(destination: URL(string: "https://listenbrainz.org/")!) {
                    Label("ListenBrainz", systemImage: "link")
                }
            }
        }
        .navigationTitle("Account")
        .alert("Language Changed", isPresented: $isLanguageChangeNoticePresented) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("The selected language will be applied throughout ListenScrobbler the next time you open the app.")
        }
        .sheet(isPresented: $isPendingQueuePresented) {
            MobilePendingQueueView(accountName: listeningStore.configuredUsername) {
                listeningStore.updateWidgetSnapshot()
                WidgetCenter.shared.reloadAllTimelines()
            }
            .environmentObject(musicLibraryScanner)
            .environmentObject(listeningStore)
        }
        .sheet(item: $diagnosticsSnapshot) { snapshot in
            MobileDiagnosticsView(snapshot: snapshot)
        }
        .sheet(item: $listenExportSnapshot) { snapshot in
            MobileScrobbleExportView(snapshot: snapshot)
        }
    }
}

private struct MobileScrobbleExportSnapshot: Identifiable {
    let id = UUID()
    let generatedAt: Date
    let username: String
    let listens: [MobileListenSummary]
    let pendingScrobbles: [MobilePendingScrobble]

    @MainActor
    static func make(
        listeningStore: MobileListeningStore,
        pendingScrobbles: [MobilePendingScrobble]
    ) -> MobileScrobbleExportSnapshot {
        MobileScrobbleExportSnapshot(
            generatedAt: Date(),
            username: listeningStore.configuredUsername,
            listens: listeningStore.recentListens,
            pendingScrobbles: pendingScrobbles
        )
    }

    var jsonText: String {
        let payload = MobileScrobbleExportPayload(
            generatedAt: generatedAt,
            username: Self.nonBlank(username),
            listens: listens.map(MobileScrobbleExportListen.init(listen:)),
            pendingScrobbles: pendingScrobbles.map(MobileScrobbleExportPending.init(item:))
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(payload),
              let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }

    var csvText: String {
        var rows = [
            [
                "kind",
                "track",
                "artist",
                "release",
                "listened_at",
                "recording_mbid",
                "recording_msid",
                "artist_mbid",
                "release_mbid",
                "source",
                "attempts",
                "last_error"
            ]
        ]

        rows.append(contentsOf: listens.map { listen in
            [
                "listen",
                listen.trackName,
                listen.artistName,
                listen.releaseName ?? "",
                listen.listenedAt.map(Self.isoDate) ?? "",
                listen.recordingMBID ?? "",
                listen.recordingMSID ?? "",
                listen.artistMBID ?? "",
                listen.releaseMBID ?? "",
                "ListenBrainz",
                "",
                ""
            ]
        })

        rows.append(contentsOf: pendingScrobbles.map { item in
            [
                "pending",
                item.candidate.title,
                item.candidate.artist,
                item.candidate.album ?? "",
                Self.isoDate(item.candidate.listenedAt),
                "",
                "",
                "",
                "",
                item.candidate.source,
                "\(item.attempts)",
                item.lastError ?? ""
            ]
        })

        return rows
            .map { $0.map(Self.csvEscape).joined(separator: ",") }
            .joined(separator: "\n")
    }

    private static func isoDate(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }

    private static func csvEscape(_ value: String) -> String {
        let escaped = value.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(escaped)\""
    }

    private static func nonBlank(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

private struct MobileScrobbleExportPayload: Codable {
    let generatedAt: Date
    let username: String?
    let listens: [MobileScrobbleExportListen]
    let pendingScrobbles: [MobileScrobbleExportPending]
}

private struct MobileScrobbleExportListen: Codable {
    let trackName: String
    let artistName: String
    let releaseName: String?
    let listenedAt: Date?
    let recordingMBID: String?
    let recordingMSID: String?
    let artistMBID: String?
    let releaseMBID: String?
    let imageURL: String?

    init(listen: MobileListenSummary) {
        trackName = listen.trackName
        artistName = listen.artistName
        releaseName = listen.releaseName
        listenedAt = listen.listenedAt
        recordingMBID = listen.recordingMBID
        recordingMSID = listen.recordingMSID
        artistMBID = listen.artistMBID
        releaseMBID = listen.releaseMBID
        imageURL = listen.imageURL
    }
}

private struct MobileScrobbleExportPending: Codable {
    let title: String
    let artist: String
    let album: String?
    let listenedAt: Date
    let source: String
    let attempts: Int
    let lastError: String?

    init(item: MobilePendingScrobble) {
        title = item.candidate.title
        artist = item.candidate.artist
        album = item.candidate.album
        listenedAt = item.candidate.listenedAt
        source = item.candidate.source
        attempts = item.attempts
        lastError = item.lastError
    }
}

private struct MobileScrobbleExportView: View {
    @Environment(\.dismiss) private var dismiss
    let snapshot: MobileScrobbleExportSnapshot
    @State private var format: ExportFormat = .json

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Format", selection: $format) {
                    ForEach(ExportFormat.allCases) { format in
                        Text(format.title).tag(format)
                    }
                }
                .pickerStyle(.segmented)
                .padding()

                ScrollView {
                    Text(exportText)
                        .font(.system(.caption, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding()
                }
            }
            .navigationTitle("Scrobble Export")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }

                ToolbarItem(placement: .confirmationAction) {
                    ShareLink(item: exportText) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
    }

    private var exportText: String {
        switch format {
        case .json:
            return snapshot.jsonText
        case .csv:
            return snapshot.csvText
        }
    }

    private enum ExportFormat: String, CaseIterable, Identifiable {
        case json
        case csv

        var id: String { rawValue }

        var title: String {
            rawValue.uppercased()
        }
    }
}

private struct MobilePendingQueueView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var musicLibraryScanner: MusicLibraryScrobbleScanner
    @EnvironmentObject private var listeningStore: MobileListeningStore
    let accountName: String
    let didClear: () -> Void
    @State private var isClearConfirmationPresented = false

    private var canClear: Bool {
        musicLibraryScanner.pendingScrobbles.contains { $0.belongs(to: accountName) } || hasUnownedListens
    }

    private var hasUnownedListens: Bool {
        musicLibraryScanner.pendingScrobbles.contains { $0.accountName == nil }
    }

    var body: some View {
        NavigationStack {
            List {
                if hasUnownedListens, case .connected = listeningStore.connectionState {
                    Section {
                        Button("Send to ListenBrainz") {
                            Task { await musicLibraryScanner.claimUnownedListens(for: accountName, using: listeningStore) }
                        }
                        .disabled(musicLibraryScanner.isScanning)
                    } footer: {
                        Text("Some listens were saved without their account. They will be sent as \(accountName).")
                    }
                }

                ForEach(musicLibraryScanner.pendingScrobbles) { item in
                    MobilePendingScrobbleRow(item: item, isForConnectedAccount: item.belongs(to: accountName))
                }
            }
            .navigationTitle("Pending Queue")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }

                if canClear {
                    ToolbarItem(placement: .destructiveAction) {
                        Button("Clear", role: .destructive) {
                            isClearConfirmationPresented = true
                        }
                        .disabled(musicLibraryScanner.isScanning)
                    }
                }
            }
            .confirmationDialog(
                "Delete the listens waiting to be sent?",
                isPresented: $isClearConfirmationPresented,
                titleVisibility: .visible
            ) {
                Button("Clear", role: .destructive) {
                    musicLibraryScanner.clearPendingRetries(accountName: accountName)
                    didClear()
                    dismiss()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("They were never submitted and cannot be recovered. Listens of other accounts are kept.")
            }
            .onAppear {
                musicLibraryScanner.refreshPendingScrobbles()
            }
        }
    }
}

private struct MobileListenBrainzSetupGuide: View {
    let connectionState: MobileListeningStore.ConnectionState
    let showOnboarding: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image("ListenPulse")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 40, height: 40)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text("Guided Setup")
                        .font(.headline)
                    Label(statusText, systemImage: statusSymbol)
                        .font(.subheadline)
                        .foregroundStyle(statusTint)
                }
            }

            ForEach(ListenBrainzSetupGuide.steps) { step in
                MobileSetupStepRow(step: step)
            }

            VStack(alignment: .leading, spacing: 8) {
                Button {
                    showOnboarding()
                } label: {
                    Label("Open Onboarding", systemImage: "sparkles")
                }

                Link(destination: ListenBrainzSetupGuide.musicBrainzSignupURL) {
                    Label("Create Account", systemImage: "person.crop.circle.badge.plus")
                }

                Link(destination: ListenBrainzSetupGuide.tokenURL) {
                    Label("Open User Token", systemImage: "key")
                }

                Link(destination: ListenBrainzSetupGuide.addDataURL) {
                    Label("Add Existing Data", systemImage: "arrow.down.doc")
                }
            }
            .buttonStyle(.bordered)
        }
        .padding(.vertical, 4)
    }

    private var statusText: String {
        connectionState.statusText
    }

    private var statusSymbol: String {
        switch connectionState {
        case .connected:
            return "checkmark.seal"
        case .failed:
            return "exclamationmark.triangle"
        case .loading:
            return "hourglass"
        case .disconnected:
            return "person.badge.key"
        }
    }

    private var statusTint: Color {
        switch connectionState {
        case .connected:
            return .green
        case .failed:
            return .red
        default:
            return .secondary
        }
    }
}

struct MobileOpenMusicOnboardingView: View {
    let complete: () -> Void
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedPage = 0

    var body: some View {
        NavigationStack {
            TabView(selection: $selectedPage) {
                introPage
                    .tag(0)

                featuresPage
                    .tag(1)

                setupPage
                    .tag(2)
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .background(onboardingBackground.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) {
                onboardingFooter
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        complete()
                    }
                }
            }
        }
    }

    private var introPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                OpenMusicOnboardingBadge()

                VStack(alignment: .leading, spacing: 12) {
                    Text(ListenBrainzSetupGuide.headline)
                        .font(.largeTitle.weight(.bold))
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(ListenBrainzSetupGuide.summary)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 10) {
                    ForEach(["Scrobble", "Discover", "Export"], id: \.self) { label in
                        Text(LocalizedStringKey(label))
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(.thinMaterial, in: Capsule())
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var featuresPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("What carries forward")
                    .font(.title.bold())

                ForEach(ListenBrainzSetupGuide.onboardingFeatures) { feature in
                    OnboardingFeatureRow(feature: feature)
                }
            }
            .padding(20)
        }
    }

    private var setupPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Setup checklist")
                    .font(.title.bold())

                ForEach(Array(ListenBrainzSetupGuide.steps.enumerated()), id: \.element.id) { offset, step in
                    MobileSetupStepRow(step: step, index: offset + 1)
                        .padding(14)
                        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }

                VStack(spacing: 10) {
                    ForEach(ListenBrainzSetupGuide.onboardingActions) { action in
                        Button {
                            openURL(action.url)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: action.symbolName)
                                    .frame(width: 24, height: 24)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(action.title)
                                        .font(.subheadline.weight(.semibold))
                                    Text(action.detail)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "arrow.up.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .accessibilityHidden(true)
                            }
                            .padding(12)
                            .background(.background.opacity(0.72), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 8)
            }
            .padding(20)
        }
    }

    private var onboardingFooter: some View {
        HStack(spacing: 12) {
            Button {
                complete()
            } label: {
                Label("Skip", systemImage: "xmark")
            }
            .buttonStyle(.bordered)

            Button {
                if selectedPage < 2 {
                    withAnimation(reduceMotion ? nil : .snappy) {
                        selectedPage += 1
                    }
                } else {
                    complete()
                }
            } label: {
                Group {
                    if selectedPage < 2 {
                        Label("Continue", systemImage: "arrow.right")
                    } else {
                        Label("Start Scrobbling", systemImage: "checkmark")
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(16)
        .background(.bar)
    }

    private var onboardingBackground: some View {
        LinearGradient(
            colors: [
                Color(red: 0.58, green: 0.02, blue: 0.04).opacity(0.24),
                Color(.systemBackground),
                Color(red: 0.08, green: 0.11, blue: 0.16).opacity(0.18)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

private struct OpenMusicOnboardingBadge: View {
    var body: some View {
        HStack(spacing: 10) {
            Image("ListenPulse")
                .resizable()
                .scaledToFit()
                .frame(width: 48, height: 48)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(ListenBrainzSetupGuide.eyebrow)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color(red: 0.83, green: 0.06, blue: 0.09))
                Text("ListenScrobbler")
                    .font(.headline)
            }
        }
        .padding(12)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

private struct OnboardingFeatureRow: View {
    let feature: ListenBrainzOnboardingFeature

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: feature.symbolName)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .background(Color(red: 0.83, green: 0.06, blue: 0.09), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text(feature.title)
                    .font(.headline)
                Text(feature.detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

private struct MobileSetupStepRow: View {
    let step: ListenBrainzSetupStep
    var index: Int?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                Image(systemName: step.symbolName)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color(red: 0.83, green: 0.06, blue: 0.09))
                    .frame(width: 26, height: 26)

                if let index {
                    Text("\(index)")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 16, height: 16)
                        .background(Color(red: 0.83, green: 0.06, blue: 0.09), in: Circle())
                        .offset(x: 5, y: 5)
                }
            }
            .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 3) {
                Text(step.title)
                    .font(.subheadline.weight(.semibold))
                Text(step.detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if let actionTitle = step.actionTitle, let actionURL = step.actionURL {
                    Link(destination: actionURL) {
                        Label(actionTitle, systemImage: "arrow.up.right")
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .padding(.top, 4)
                }
            }
        }
    }
}

private struct MobilePendingScrobbleRow: View {
    let item: MobilePendingScrobble
    let isForConnectedAccount: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.candidate.title)
                    .font(.headline)
                Text(item.candidate.artist)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            if let album = item.candidate.album, !album.isEmpty {
                Label(album, systemImage: "opticaldisc")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if !isForConnectedAccount {
                if let accountName = item.accountName {
                    Text("Waiting for the account \(accountName)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Kept because its account is unknown")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                GridRow {
                    Text("Attempts")
                        .foregroundStyle(.secondary)
                    Text("\(item.attempts)")
                }
                GridRow {
                    Text("Listened")
                        .foregroundStyle(.secondary)
                    Text(AppLocalization.date(item.candidate.listenedAt, date: .abbreviated, time: .shortened))
                }
                GridRow {
                    Text("Updated")
                        .foregroundStyle(.secondary)
                    Text(AppLocalization.date(item.updatedAt, date: .abbreviated, time: .shortened))
                }
            }
            .font(.caption)

            if let lastError = item.lastError, !lastError.isEmpty {
                Text(lastError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .padding(.vertical, 4)
    }
}
