import AppKit
import SwiftUI

private enum PreferencesSection: String, CaseIterable, Identifiable {
    case general = "General"
    case listenBrainz = "ListenBrainz"
    case network = "Network"
    case advanced = "Advanced"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .listenBrainz: return "waveform.path.ecg.rectangle"
        case .network: return "network"
        case .advanced: return "gearshape.2"
        }
    }

    var subtitle: String {
        switch self {
        case .general:
            return AppLocalization.string("Startup and app behaviour")
        case .listenBrainz:
            return AppLocalization.string("Token, now playing, listens, and charts")
        case .network:
            return AppLocalization.string("Proxy and connectivity")
        case .advanced:
            return AppLocalization.string("Operational status")
        }
    }

    var title: String {
        switch self {
        case .general: return AppLocalization.string("General")
        case .listenBrainz: return "ListenBrainz"
        case .network: return AppLocalization.string("Network")
        case .advanced: return AppLocalization.string("Advanced")
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject private var scrobbleService: ScrobbleService
    @EnvironmentObject private var launchAtLoginController: LaunchAtLoginController
    @EnvironmentObject private var localizationController: LocalizationController
    @EnvironmentObject private var proxySettingsController: ProxySettingsController

    @State private var selectedSection: PreferencesSection? = .listenBrainz
    @State private var proxyPortText = ""
    @State private var listenBrainzToken = ""
    @State private var listenBrainzBaseURL = "https://api.listenbrainz.org"
    @State private var listenBrainzEnabled = false
    @State private var listenBrainzSubmitNowPlaying = true
    @State private var listenBrainzSubmitListens = true
    @State private var isOpenMusicOnboardingPresented = false
    @State private var isLanguageRestartPromptPresented = false
    @State private var hasLoadedInitialSettings = false
    @State private var isConfirmingDisconnect = false

    var body: some View {
        NavigationSplitView {
            List(PreferencesSection.allCases, selection: $selectedSection) { section in
                Label {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(section.title)
                            .font(.custom("Avenir Next Demi Bold", size: 13))
                        Text(section.subtitle)
                            .font(.custom("Avenir Next Regular", size: 11))
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: section.symbol)
                }
                .tag(section)
                .padding(.vertical, 3)
            }
            .listStyle(.sidebar)
            .navigationTitle("Preferences")
            .navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 240)
        } detail: {
            ScrollView {
                Group {
                    switch selectedSection ?? .general {
                    case .general:
                        generalPane
                    case .listenBrainz:
                        listenBrainzPane
                    case .network:
                        networkPane
                    case .advanced:
                        advancedPane
                    }
                }
                .padding(24)
            }
            .background(Color.clear)
        }
        .sheet(isPresented: $isOpenMusicOnboardingPresented) {
            MacOpenMusicOnboardingView {
                isOpenMusicOnboardingPresented = false
            }
            .frame(width: 760, height: 620)
        }
        .alert("Restart ListenScrobbler?", isPresented: $isLanguageRestartPromptPresented) {
            Button("Restart Now") {
                restartApplication()
            }
            Button("Later", role: .cancel) {}
        } message: {
            Text("The selected language will be applied throughout ListenScrobbler after it restarts.")
        }
        .task {
            launchAtLoginController.refreshStatus()
            proxySettingsController.reload()
            proxyPortText = proxySettingsController.settings.port.map(String.init) ?? ""
            reloadListenBrainzForm()
            hasLoadedInitialSettings = true
        }
    }

    private var generalPane: some View {
        VStack(alignment: .leading, spacing: 16) {
            preferencesHeader(
                title: "General",
                subtitle: "Core app behavior that should stay easy to reach."
            )

            GroupBox("Language") {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("App Language", selection: $localizationController.selectedLanguage) {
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
                    .pickerStyle(.menu)
                    .onChange(of: localizationController.selectedLanguage) { _ in
                        guard hasLoadedInitialSettings else { return }
                        isLanguageRestartPromptPresented = true
                    }

                    if localizationController.selectedLanguage.isSystem {
                        Text("Follow the language selected for this device.")
                            .font(.custom("Avenir Next Regular", size: 12))
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Some system-provided features follow the device language.")
                            .font(.custom("Avenir Next Regular", size: 12))
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.custom("Avenir Next Medium", size: 12))
                .padding(.top, 2)
            }

            GroupBox("Listening Submissions") {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle("Enable listening submissions", isOn: Binding(
                        get: { scrobbleService.scrobblingEnabled },
                        set: { _ in scrobbleService.toggleScrobbling() }
                    ))

                    LabeledContent("Now Playing Delay", value: "\(scrobbleService.nowPlayingDelaySeconds)s")
                    LabeledContent("Retry Backoff (current)", value: "\(scrobbleService.retryDelaySeconds)s")
                }
                .font(.custom("Avenir Next Medium", size: 12))
                .padding(.top, 2)
            }

            GroupBox("Startup") {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle("Launch at login", isOn: Binding(
                        get: { launchAtLoginController.isEnabled },
                        set: { enabled in
                            Task { await launchAtLoginController.setEnabled(enabled) }
                        }
                    ))
                    .disabled(launchAtLoginController.isApplyingChange)

                    Text("If Dock icon is hidden, the app starts silently in the menu bar on login.")
                        .font(.custom("Avenir Next Regular", size: 12))
                        .foregroundStyle(.secondary)

                    LabeledContent("Login Item", value: launchAtLoginController.statusDescription)

                    if let lastError = launchAtLoginController.lastErrorMessage {
                        Text(lastError)
                            .font(.custom("Avenir Next Regular", size: 12))
                            .foregroundStyle(.red)
                    }
                }
                .font(.custom("Avenir Next Medium", size: 12))
                .padding(.top, 2)
            }
        }
    }

    private var networkPane: some View {
        VStack(alignment: .leading, spacing: 16) {
            preferencesHeader(
                title: "Network",
                subtitle: "Corporate-friendly proxy controls applied centrally to music service requests."
            )

            GroupBox("Proxy") {
                VStack(alignment: .leading, spacing: 12) {
                    Picker("Proxy Mode", selection: Binding(
                        get: { proxySettingsController.settings.mode },
                        set: { mode in
                            proxySettingsController.settings.mode = mode
                            proxySettingsController.save()
                        }
                    )) {
                        ForEach(ProxyMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    if proxySettingsController.settings.usesManualProxy {
                        HStack(spacing: 12) {
                            TextField("Host", text: Binding(
                                get: { proxySettingsController.settings.host },
                                set: { value in
                                    proxySettingsController.settings.host = value
                                    proxySettingsController.save()
                                }
                            ))

                            TextField("Port", text: Binding(
                                get: { proxyPortText },
                                set: { value in
                                    proxyPortText = value
                                    proxySettingsController.settings.port = Int(value)
                                    proxySettingsController.save()
                                }
                            ))
                            .frame(width: 90)
                        }

                        TextField("Username (optional)", text: Binding(
                            get: { proxySettingsController.settings.username },
                            set: { value in
                                proxySettingsController.settings.username = value
                                proxySettingsController.save()
                            }
                        ))

                        SecureField("Password (optional)", text: Binding(
                            get: { proxySettingsController.settings.password },
                            set: { value in
                                proxySettingsController.settings.password = value
                                proxySettingsController.save()
                            }
                        ))
                    }

                    if proxySettingsController.settings.hasRequiredEndpoint {
                        Text(proxySettingsController.statusDescription)
                            .font(.custom("Avenir Next Regular", size: 12))
                            .foregroundStyle(.secondary)
                    } else {
                        VStack(alignment: .leading, spacing: 2) {
                            Label {
                                Text(proxySettingsController.statusDescription)
                            } icon: {
                                Image(systemName: "exclamationmark.triangle.fill")
                            }
                            Text("No requests are sent until the proxy has a host and port.")
                        }
                        .font(.custom("Avenir Next Regular", size: 12))
                        .foregroundStyle(.red)
                    }
                }
                .textFieldStyle(.roundedBorder)
                .font(.custom("Avenir Next Medium", size: 12))
                .padding(.top, 2)
            }
        }
    }

    private var listenBrainzPane: some View {
        VStack(alignment: .leading, spacing: 16) {
            preferencesHeader(
                title: "ListenBrainz",
                subtitle: "The primary ListenScrobbler identity for submissions, charts, and social music data."
            )

            ListenBrainzAccountSetupPanel(
                connectionSummary: scrobbleService.listenBrainzStatus,
                connectedUsername: scrobbleService.listenBrainzUsername,
                hasError: scrobbleService.listenBrainzLastError != nil,
                showOnboarding: {
                    isOpenMusicOnboardingPresented = true
                }
            )

            GroupBox("Connection") {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle("Enable ListenBrainz", isOn: appliedOnChange($listenBrainzEnabled))

                    SecureField("User token", text: $listenBrainzToken)
                    TextField("API base URL", text: $listenBrainzBaseURL)

                    HStack(spacing: 10) {
                        Button("Save & Validate") {
                            Task { await saveListenBrainzSettings(validate: true) }
                        }
                        .buttonStyle(.borderedProminent)

                        Button("Save") {
                            Task { await saveListenBrainzSettings(validate: false) }
                        }
                        .buttonStyle(.bordered)

                        Button(role: .destructive) {
                            isConfirmingDisconnect = true
                        } label: {
                            Text("Disconnect")
                        }
                        .buttonStyle(.bordered)
                        .confirmationDialog(
                            "Disconnect ListenBrainz?",
                            isPresented: $isConfirmingDisconnect,
                            titleVisibility: .visible
                        ) {
                            Button("Disconnect", role: .destructive) {
                                scrobbleService.disconnectListenBrainz()
                                listenBrainzToken = ""
                                reloadListenBrainzForm()
                            }
                            Button("Cancel", role: .cancel) {}
                        } message: {
                            Text("The saved token will be removed from this Mac. Pending listens stay in the queue.")
                        }
                    }

                    LabeledContent("Status", value: scrobbleService.listenBrainzStatus)
                    if let username = scrobbleService.listenBrainzUsername {
                        LabeledContent("User", value: username)
                    }
                    if let error = scrobbleService.listenBrainzLastError {
                        Text(error)
                            .font(.custom("Avenir Next Regular", size: 12))
                            .foregroundStyle(.red)
                    }
                }
                .textFieldStyle(.roundedBorder)
                .font(.custom("Avenir Next Medium", size: 12))
                .padding(.top, 2)
            }

            GroupBox("Submissions") {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle("Send now playing", isOn: appliedOnChange($listenBrainzSubmitNowPlaying))
                    Toggle("Submit completed listens", isOn: appliedOnChange($listenBrainzSubmitListens))

                    Text("ListenBrainz is the primary destination for now playing, completed listens, charts, and open social discovery.")
                        .font(.custom("Avenir Next Regular", size: 12))
                        .foregroundStyle(.secondary)
                }
                .font(.custom("Avenir Next Medium", size: 12))
                .padding(.top, 2)
            }
        }
    }

    private var advancedPane: some View {
        VStack(alignment: .leading, spacing: 16) {
            preferencesHeader(
                title: "Advanced",
                subtitle: "Operational state and backend detail. Keep this out of the day-to-day surface area."
            )

            GroupBox("Status") {
                VStack(alignment: .leading, spacing: 8) {
                    LabeledContent("Backend", value: scrobbleService.localizedBackendName)
                    LabeledContent(
                        "Auth State",
                        value: scrobbleService.isAuthenticated
                            ? AppLocalization.string("Authenticated")
                            : AppLocalization.string("Not authenticated")
                    )
                    LabeledContent("Session", value: scrobbleService.sessionStatus)
                    LabeledContent("ListenBrainz", value: scrobbleService.listenBrainzStatus)
                    LabeledContent("Capabilities", value: scrobbleService.capabilitiesStatus)
                    LabeledContent("Validation", value: scrobbleService.localizedValidationSource)
                }
                .font(.custom("Avenir Next Medium", size: 12))
                .padding(.top, 2)
            }
        }
    }

    private func preferencesHeader(title: LocalizedStringKey, subtitle: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.custom("Avenir Next Demi Bold", size: 24))
            Text(subtitle)
                .font(.custom("Avenir Next Regular", size: 13))
                .foregroundStyle(.secondary)
        }
    }

    private func reloadListenBrainzForm() {
        listenBrainzEnabled = scrobbleService.listenBrainzEnabled
        listenBrainzSubmitNowPlaying = scrobbleService.listenBrainzSubmitNowPlaying
        listenBrainzSubmitListens = scrobbleService.listenBrainzSubmitListens
        listenBrainzBaseURL = scrobbleService.listenBrainzBaseURL.absoluteString
    }

    /// Applies a switch as soon as the user changes it. The token and the base
    /// URL may be half typed, so those still wait for Save.
    private func appliedOnChange(_ value: Binding<Bool>) -> Binding<Bool> {
        Binding(
            get: { value.wrappedValue },
            set: { newValue in
                value.wrappedValue = newValue
                Task {
                    await scrobbleService.configureListenBrainz(
                        token: nil,
                        baseURL: scrobbleService.listenBrainzBaseURL,
                        isEnabled: listenBrainzEnabled,
                        submitNowPlaying: listenBrainzSubmitNowPlaying,
                        submitListens: listenBrainzSubmitListens
                    )
                }
            }
        )
    }

    private func saveListenBrainzSettings(validate: Bool) async {
        let fallbackBaseURL = URL(string: "https://api.listenbrainz.org")!
        await scrobbleService.configureListenBrainz(
            token: listenBrainzToken,
            baseURL: URL(string: listenBrainzBaseURL) ?? fallbackBaseURL,
            isEnabled: listenBrainzEnabled,
            submitNowPlaying: listenBrainzSubmitNowPlaying,
            submitListens: listenBrainzSubmitListens
        )
        if validate {
            await scrobbleService.validateListenBrainz()
        }
        listenBrainzToken = ""
        reloadListenBrainzForm()
    }

    private func restartApplication() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = true

        NSWorkspace.shared.openApplication(
            at: Bundle.main.bundleURL,
            configuration: configuration
        ) { _, error in
            guard error == nil else { return }
            DispatchQueue.main.async {
                NSApp.terminate(nil)
            }
        }
    }
}
