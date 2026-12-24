import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Command-line front end of the headless desktop scrobbler.
public enum DesktopEntry {
    static let usage = """
    listenscrobbler — headless ListenBrainz scrobbler (experimental desktop port)

    USAGE
      listenscrobbler login                Ask for a ListenBrainz user token, check it and store it
      listenscrobbler logout               Forget the stored token
      listenscrobbler status               Show account, queue and platform status
      listenscrobbler doctor               Check the platform media-session helper
      listenscrobbler run [--dry-run]      Watch the desktop player and scrobble
      listenscrobbler submit --artist A --title T [--album X] [--duration SECONDS]
      listenscrobbler watch                Print raw snapshot lines from the platform helper (debug)
      listenscrobbler parse                Read snapshot lines on stdin, print events (debug)

    `login` reads the token from standard input, so it can also be piped in. The
    token can also be provided with LISTENBRAINZ_TOKEN.
    """

    public static func run(arguments: [String]) async -> Int32 {
        var args = Array(arguments.dropFirst())
        let command = args.isEmpty ? "help" : args.removeFirst()
        let service = makeService()
        let account = makeAccount(service: service)

        switch command {
        case "login":
            guard args.isEmpty else {
                fail("""
                The token is no longer accepted as an argument, because arguments stay in the shell
                history and other programs can see them. Consider resetting the token you just typed at
                https://listenbrainz.org/settings/, then run `listenscrobbler login` and paste the new one.
                """)
                return 64
            }
            guard let token = SecretPrompt.readLine(prompt: "ListenBrainz user token: ")?
                .trimmingCharacters(in: tokenPadding).nilIfBlank else {
                fail("no token given; copy yours from https://listenbrainz.org/settings/")
                return 64
            }
            do {
                let username = try await logIn(token: token, service: service, account: account)
                print("Logged in as \(username ?? "?").")
                if tokenFromEnvironment != nil {
                    print("LISTENBRAINZ_TOKEN is set and will be used instead of this token.")
                }
                return 0
            } catch {
                fail("login failed, nothing was changed: \(error.localizedDescription)")
                return 1
            }

        case "logout":
            service.clear()
            try? account.forget()
            guard service.token == nil || tokenFromEnvironment != nil else {
                fail("the stored token could not be removed")
                return 1
            }
            print("Token removed.")
            if tokenFromEnvironment != nil {
                print("LISTENBRAINZ_TOKEN is still set and will be used.")
            }
            let summary = await makeSubmitter(service: service, account: account).summary()
            let pending = summary.pending.count + summary.otherAccounts.count
            if pending > 0 {
                print("\(pending) pending listen(s) are kept until you log in again.")
            }
            return 0

        case "status":
            print("platform:  \(DesktopPlatformSupport.platformName)")
            await account.resolve(using: service)
            print("account:   \(accountDescription(service, account: account))")
            queueReport(await makeSubmitter(service: service, account: account).summary()).forEach { print($0) }
            DesktopPlatformSupport.diagnostics().forEach { print("player:    \($0)") }
            return 0

        case "doctor":
            DesktopPlatformSupport.diagnostics().forEach { print($0) }
            return DesktopPlatformSupport.defaultPlayerSource() == nil ? 1 : 0

        case "run":
            let dryRun = args.contains("--dry-run")
            guard dryRun || service.isReadyForListenSubmission else {
                fail("not logged in: run `listenscrobbler login` or set LISTENBRAINZ_TOKEN")
                return 1
            }
            guard let source = DesktopPlatformSupport.defaultPlayerSource() else {
                fail("no media-session adapter for \(DesktopPlatformSupport.platformName) yet")
                return 1
            }
            guard dryRun || acquireDaemonLock(in: ScrobbleQueueStore().queueFileURL.deletingLastPathComponent()) else {
                fail("another `listenscrobbler run` is active")
                return 1
            }
            log("listening via \(source.name) (\(DesktopPlatformSupport.platformName))\(dryRun ? ", dry run" : "")")
            let daemon = DesktopDaemon(
                monitor: LineProcessPlayerMonitor(source: source),
                submitter: makeSubmitter(service: service, account: account, dryRun: dryRun)
            )
            await daemon.run()
            return 0

        case "submit":
            guard let artist = value(of: "--artist", in: args), let title = value(of: "--title", in: args) else {
                fail("usage: listenscrobbler submit --artist A --title T [--album X] [--duration SECONDS]")
                return 64
            }
            let track = Track(
                title: title,
                artist: artist,
                album: value(of: "--album", in: args),
                duration: value(of: "--duration", in: args).flatMap(Double.init).flatMap { $0.isFinite ? $0 : nil } ?? 0,
                startedAt: Date(),
                sourceApp: "listenscrobbler CLI"
            )
            do {
                try await service.submitListen(track)
                print("Submitted.")
                return 0
            } catch {
                fail("submit failed: \(error.localizedDescription)")
                return 1
            }

        case "watch":
            guard let source = DesktopPlatformSupport.defaultPlayerSource() else {
                fail("no media-session adapter for \(DesktopPlatformSupport.platformName) yet")
                return 1
            }
            let process = Process()
            process.executableURL = source.executableURL
            process.arguments = source.arguments
            do {
                // Inherit stdout/stderr so helper output and errors are visible as-is.
                try process.run()
            } catch {
                fail("cannot start \(source.executableURL.path): \(error.localizedDescription)")
                return 1
            }
            process.waitUntilExit()
            return process.terminationStatus

        case "parse":
            var normalizer = PlayerSnapshotNormalizer()
            var session = DesktopScrobbleSession()
            while let line = readLine() {
                guard let snapshot = normalizer.snapshot(forLine: line) else {
                    print("ignored: \(line)")
                    continue
                }
                for event in normalizer.events(for: snapshot) {
                    print("event: \(event)")
                    session.handle(event, at: Date()).forEach { print("action: \($0)") }
                }
            }
            return 0

        default:
            print(usage)
            return command == "help" || command == "--help" || command == "-h" ? 0 : 64
        }
    }

    // MARK: - Helpers

    /// Windows PowerShell puts a byte order mark before text that it pipes.
    static let tokenPadding = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}"))

    /// Checks the token before replacing the stored one.
    static func logIn(token: String, service: ListenBrainzService, account: DesktopAccount) async throws -> String? {
        let validation = try await service.validate(candidateToken: token)
        // A running daemon must never see the new token with the old name.
        try account.forget()
        try service.update(settings: service.settings, token: token)
        var settings = enabledSettings(service.settings)
        settings.username = validation.username
        try service.update(settings: settings, token: nil)
        // Without the file the name is asked for again when it is needed.
        if let username = validation.username?.nilIfBlank { try? account.save(name: username) }
        return validation.username
    }

    static func queueReport(_ summary: DesktopSubmitter.QueueSummary) -> [String] {
        var lines = ["queue:     \(summary.pending.count) pending listen(s)"]
        if let error = summary.pending.compactMap(\.lastError).last {
            lines.append("           last error: \(error)")
        }
        for (owner, jobs) in Dictionary(grouping: summary.otherAccounts, by: { $0.owner ?? "?" }).sorted(by: { $0.key < $1.key }) {
            lines.append("held:      \(jobs.count) listen(s) heard as \(owner), sent when that account logs in")
        }
        for job in summary.rejected {
            lines.append("refused:   \(printable(job.track.artist)) — \(printable(job.track.title)): \(job.lastError ?? "?")")
        }
        if summary.storage.isSavingBlocked {
            lines.append("warning:   the queue file cannot be written")
        }
        for file in summary.storage.unreadableQueueFiles {
            lines.append("warning:   listens that could not be read are kept in \(file.path)")
        }
        return lines
    }

    private static func accountDescription(_ service: ListenBrainzService, account: DesktopAccount) -> String {
        guard service.token != nil else { return "not logged in" }
        let name = account.name ?? "name not known yet"
        return tokenFromEnvironment == nil ? name : "\(name) (token from LISTENBRAINZ_TOKEN)"
    }

    /// Two daemons would count every listen twice. Held until the process ends.
    static func acquireDaemonLock(in directory: URL) -> Bool {
#if os(Windows)
        return true
#else
        let descriptor = open(directory.appendingPathComponent("daemon.lock").path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return true }
        return flock(descriptor, LOCK_EX | LOCK_NB) == 0 || errno != EWOULDBLOCK
#endif
    }

    /// Titles come from web pages too; keep control sequences out of terminals.
    static func printable(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map { $0.properties.generalCategory == .control ? " " : $0 }))
    }

    private static func makeService() -> ListenBrainzService {
        let settingsStore = ListenBrainzSettingsStore(tokenStore: EnvironmentTokenStore())
        // Having a token is what counts: outside Apple platforms these settings
        // may not outlive the process that saved them.
        if settingsStore.token()?.nilIfBlank != nil, !settingsStore.load().isEnabled {
            settingsStore.save(enabledSettings(settingsStore.load()))
        }
        return ListenBrainzService(settingsStore: settingsStore)
    }

    private static func makeAccount(service: ListenBrainzService) -> DesktopAccount {
        DesktopAccount(
            directory: ScrobbleQueueStore().queueFileURL.deletingLastPathComponent(),
            currentToken: { service.token },
            environmentToken: { tokenFromEnvironment }
        )
    }

    private static func makeSubmitter(
        service: ListenBrainzService,
        account: DesktopAccount,
        dryRun: Bool = false
    ) -> DesktopSubmitter {
        DesktopSubmitter(
            listenBrainz: service,
            queueStore: ScrobbleQueueStore(),
            accountName: { account.name },
            resolveAccount: { await account.resolve(using: service) },
            dryRun: dryRun,
            log: { log($0) }
        )
    }

    private static func enabledSettings(_ settings: ListenBrainzSettings) -> ListenBrainzSettings {
        var settings = settings
        settings.isEnabled = true
        settings.submitNowPlaying = true
        settings.submitListens = true
        return settings
    }

    private static func value(of flag: String, in args: [String]) -> String? {
        guard let index = args.firstIndex(of: flag), args.indices.contains(index + 1) else { return nil }
        return args[index + 1].nilIfBlank
    }

    static func log(_ message: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        try? FileHandle.standardOutput.write(contentsOf: Data("[\(stamp)] \(printable(message))\n".utf8))
    }

    private static func fail(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }
}

private var tokenFromEnvironment: String? {
    ProcessInfo.processInfo.environment["LISTENBRAINZ_TOKEN"]?.nilIfBlank
}

/// `LISTENBRAINZ_TOKEN` wins over the stored file so headless services (systemd,
/// Task Scheduler, containers) can inject the secret without writing it.
private struct EnvironmentTokenStore: ListenBrainzTokenStoring {
    private let fileStore = ListenBrainzTokenStore()

    func readToken() throws -> String? {
        try tokenFromEnvironment ?? fileStore.readToken()
    }

    func saveToken(_ token: String) throws { try fileStore.saveToken(token) }
    func deleteToken() throws { try fileStore.deleteToken() }
}
