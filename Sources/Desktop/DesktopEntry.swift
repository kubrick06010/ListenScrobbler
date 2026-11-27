import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Command-line front end of the headless desktop scrobbler.
public enum DesktopEntry {
    static let usage = """
    listenscrobbler — headless ListenBrainz scrobbler (experimental desktop port)

    USAGE
      listenscrobbler login <token>        Validate and store a ListenBrainz user token
      listenscrobbler logout               Forget the stored token
      listenscrobbler status               Show account, queue and platform status
      listenscrobbler doctor               Check the platform media-session helper
      listenscrobbler run [--dry-run]      Watch the desktop player and scrobble
      listenscrobbler submit --artist A --title T [--album X] [--duration SECONDS]
      listenscrobbler watch                Print raw snapshot lines from the platform helper (debug)
      listenscrobbler parse                Read snapshot lines on stdin, print events (debug)

    The token can also be provided with LISTENBRAINZ_TOKEN.
    """

    public static func run(arguments: [String]) async -> Int32 {
        var args = Array(arguments.dropFirst())
        let command = args.isEmpty ? "help" : args.removeFirst()
        let service = makeService()

        switch command {
        case "login":
            guard let token = args.first?.nilIfBlank else {
                fail("usage: listenscrobbler login <token>")
                return 64
            }
            do {
                try service.update(settings: enabledSettings(service.settings), token: token)
                let validation = try await service.validate()
                print("Logged in as \(validation.username ?? "?").")
                return 0
            } catch {
                service.clear()
                fail("login failed: \(error.localizedDescription)")
                return 1
            }

        case "logout":
            service.clear()
            print("Token removed.")
            return 0

        case "status":
            let submitter = makeSubmitter(service: service)
            print("platform:  \(DesktopPlatformSupport.platformName)")
            print("account:   \(service.token == nil ? "not logged in" : (service.settings.username ?? "token stored"))")
            print("queue:     \(await submitter.pendingCount()) pending listen(s)")
            DesktopPlatformSupport.diagnostics().forEach { print("player:    \($0)") }
            return 0

        case "doctor":
            DesktopPlatformSupport.diagnostics().forEach { print($0) }
            return DesktopPlatformSupport.defaultPlayerSource() == nil ? 1 : 0

        case "run":
            let dryRun = args.contains("--dry-run")
            guard dryRun || service.isReadyForListenSubmission else {
                fail("not logged in: run `listenscrobbler login <token>` or set LISTENBRAINZ_TOKEN")
                return 1
            }
            guard let source = DesktopPlatformSupport.defaultPlayerSource() else {
                fail("no media-session adapter for \(DesktopPlatformSupport.platformName) yet")
                return 1
            }
            log("listening via \(source.name) (\(DesktopPlatformSupport.platformName))\(dryRun ? ", dry run" : "")")
            let daemon = DesktopDaemon(
                monitor: LineProcessPlayerMonitor(source: source),
                submitter: makeSubmitter(service: service, dryRun: dryRun)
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
                duration: value(of: "--duration", in: args).flatMap(Double.init) ?? 0,
                startedAt: Date(),
                sourceApp: "listenscrobbler CLI"
            )
            do {
                try await service.submitListen(track)
                print(service.isReadyForListenSubmission ? "Submitted." : "Not logged in; nothing sent.")
                return service.isReadyForListenSubmission ? 0 : 1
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
                guard let snapshot = PlayerSnapshot(line: line) else {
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

    private static func makeService() -> ListenBrainzService {
        let settingsStore = ListenBrainzSettingsStore(tokenStore: EnvironmentTokenStore())
        if ProcessInfo.processInfo.environment["LISTENBRAINZ_TOKEN"]?.nilIfBlank != nil,
           !settingsStore.load().isEnabled {
            settingsStore.save(enabledSettings(settingsStore.load()))
        }
        return ListenBrainzService(settingsStore: settingsStore)
    }

    private static func makeSubmitter(service: ListenBrainzService, dryRun: Bool = false) -> DesktopSubmitter {
        DesktopSubmitter(
            listenBrainz: service,
            queueStore: ScrobbleQueueStore(),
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
        FileHandle.standardOutput.write(Data("[\(stamp)] \(message)\n".utf8))
    }

    private static func fail(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }
}

/// `LISTENBRAINZ_TOKEN` wins over the stored file so headless services (systemd,
/// Task Scheduler, containers) can inject the secret without writing it.
private struct EnvironmentTokenStore: ListenBrainzTokenStoring {
    private let fileStore = ListenBrainzTokenStore()

    func readToken() throws -> String? {
        if let token = ProcessInfo.processInfo.environment["LISTENBRAINZ_TOKEN"]?.nilIfBlank {
            return token
        }
        return try fileStore.readToken()
    }

    func saveToken(_ token: String) throws { try fileStore.saveToken(token) }
    func deleteToken() throws { try fileStore.deleteToken() }
}
