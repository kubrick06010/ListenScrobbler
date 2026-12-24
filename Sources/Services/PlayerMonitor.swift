import Foundation
#if os(macOS)
import AppKit
#endif

enum PlayerEvent {
    case trackStarted(Track)
    /// As `trackStarted`, when the player also says how far into the track it is.
    case playing(Track, position: TimeInterval)
    /// `sourceApp` is the player that paused or stopped, as in
    /// `Track.sourceApp`: it need not be the one that is being counted.
    case paused(sourceApp: String? = nil)
    case resumed
    case stopped(sourceApp: String? = nil)
}

protocol PlayerMonitor: AnyObject {
    var onEvent: ((PlayerEvent) -> Void)? { get set }
    var statusDescription: String { get }
    func start()
    func stop()
}

// Player monitors produce normalized playback events; they should not decide
// scrobble timing or submission policy. That keeps new adapters easy to add:
// emit track/paused/resumed/stopped and let ScrobbleService handle the rest,
// including recognizing a repeated trackStarted as a resume or a duplicate.
final class MultiPlayerMonitor: PlayerMonitor {
    var onEvent: ((PlayerEvent) -> Void)?
    var statusDescription: String {
        adapters.map(\.statusDescription).joined(separator: ", ")
    }

    private let adapters: [PlayerMonitor]

    init(adapters: [PlayerMonitor]) {
        self.adapters = adapters
    }

    func start() {
        for adapter in adapters {
            adapter.onEvent = { [weak self] event in
                self?.onEvent?(event)
            }
            adapter.start()
        }
    }

    func stop() {
        adapters.forEach { $0.stop() }
    }
}

#if os(macOS)
/// Hands playback events over on the main thread in the order the players
/// reported them, while metadata lookups run on a background queue.
///
/// Share one instance between monitors: the order also matters across players.
/// Use it from the main thread only.
final class PlayerEventSequencer {
    private final class Slot {
        var deliver: (() -> Void)?
        var isFilled = false
    }

    private var slots: [Slot] = []
    private var playingReports = 0
    private var reportsBySource: [String: Int] = [:]
    private let lookupTimeout: TimeInterval
    // NSAppleScript may run off the main thread as long as each script stays on
    // one thread at a time (AppleScript Release Notes for OS X 10.6).
    private let lookupQueue = DispatchQueue(label: "org.listenscrobbler.player-metadata", qos: .userInitiated)

    /// `lookupTimeout` limits how long an unanswered permission prompt or a
    /// hung player can hold back later events. A late pause counts as listening.
    init(lookupTimeout: TimeInterval = 2) {
        self.lookupTimeout = lookupTimeout
    }

    func report(from source: String = "", isPlaying: Bool = true, _ deliver: @escaping () -> Void) {
        fill(reserveSlot(source: source, isPlaying: isPlaying), with: deliver)
    }

    /// `deliver` gets `nil` when the lookup does not finish in time.
    func report<Result>(
        from source: String = "",
        isPlaying: Bool = true,
        after lookup: @escaping () -> Result,
        deliver: @escaping (Result?) -> Void
    ) {
        let slot = reserveSlot(source: source, isPlaying: isPlaying)
        let deadline = DispatchTime.now() + lookupTimeout
        lookupQueue.async {
            guard DispatchTime.now() < deadline else { return }
            let result = lookup()
            DispatchQueue.main.async {
                self.fill(slot) { deliver(result) }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: deadline) {
            self.fill(slot) { deliver(nil) }
        }
    }

    /// Looks up what is playing now without holding back any reported event.
    /// `isCurrent` is false when this player reported something in the meantime
    /// or another one started to play.
    func snapshot<Result>(
        of source: String = "",
        _ lookup: @escaping () -> Result,
        deliver: @escaping (_ result: Result, _ isCurrent: Bool) -> Void
    ) {
        let playingReports = playingReports
        let sourceReports = reportsBySource[source]
        lookupQueue.async {
            let result = lookup()
            DispatchQueue.main.async {
                deliver(
                    result,
                    playingReports == self.playingReports && sourceReports == self.reportsBySource[source]
                )
            }
        }
    }

    private func reserveSlot(source: String, isPlaying: Bool) -> Slot {
        let slot = Slot()
        slots.append(slot)
        reportsBySource[source, default: 0] += 1
        if isPlaying { playingReports += 1 }
        return slot
    }

    private func fill(_ slot: Slot, with deliver: @escaping () -> Void) {
        guard !slot.isFilled else { return }
        slot.isFilled = true
        slot.deliver = deliver
        while let next = slots.first, let deliver = next.deliver {
            slots.removeFirst()
            deliver()
        }
    }
}

final class DistributedPlayerMonitor: PlayerMonitor {
    var onEvent: ((PlayerEvent) -> Void)?
    var statusDescription: String {
        isAutomationDenied
            ? AppLocalization.string("\(sourceApp) notifications only (Automation access denied in System Settings)")
            : AppLocalization.string("\(sourceApp) notifications + AppleScript fallback")
    }

    private let notificationName: String
    private let sourceApp: String
    private let metadataProvider: PlayerMetadataProviding?
    private let isSourceRunning: (String) -> Bool
    private let sequencer: PlayerEventSequencer
    private let center = DistributedNotificationCenter.default()
    private var isStarted = false
    private var startID = 0
    private var isAutomationDenied = false
    private var lastTitle: String?

    init(
        notificationName: String,
        sourceApp: String,
        metadataProvider: PlayerMetadataProviding?,
        isSourceRunning: @escaping (String) -> Bool = DistributedPlayerMonitor.defaultIsSourceRunning,
        sequencer: PlayerEventSequencer = PlayerEventSequencer()
    ) {
        self.notificationName = notificationName
        self.sourceApp = sourceApp
        self.metadataProvider = metadataProvider
        self.isSourceRunning = isSourceRunning
        self.sequencer = sequencer
    }

    deinit {
        center.removeObserver(self)
    }

    func start() {
        // A second registration would deliver every notification twice.
        guard !isStarted else { return }
        isStarted = true
        startID += 1
        center.addObserver(
            self,
            selector: #selector(onNotification(_:)),
            name: NSNotification.Name(notificationName),
            object: nil,
            suspensionBehavior: .deliverImmediately
        )
        detectInitialPlayback()
    }

    private func detectInitialPlayback() {
        guard let metadataProvider, isSourceRunning(sourceApp) else { return }

        let sourceApp = sourceApp
        let startID = startID
        sequencer.snapshot(of: sourceApp) {
            (
                track: metadataProvider.fetchMetadata(for: sourceApp).flatMap {
                    Self.track(alreadyPlaying: $0, sourceApp: sourceApp)
                },
                isDenied: metadataProvider.isAutomationDenied(for: sourceApp)
            )
        } deliver: { [weak self] result, isCurrent in
            guard let self, self.isStarted, self.startID == startID else { return }
            self.isAutomationDenied = result.isDenied
            if isCurrent, let track = result.track {
                self.onEvent?(.trackStarted(track))
            }
        }
    }

    private static func track(alreadyPlaying metadata: PlayerMetadata, sourceApp: String) -> Track? {
        guard !metadata.title.isEmpty, !metadata.artist.isEmpty else { return nil }

        let position = min(max(0, metadata.playbackPosition ?? 0), max(0, metadata.duration))
        return Track(
            title: metadata.title,
            artist: metadata.artist,
            album: metadata.album,
            duration: metadata.duration,
            startedAt: Date().addingTimeInterval(-position),
            sourceApp: sourceApp,
            artworkURL: metadata.artworkURL
        )
    }

    private static func defaultIsSourceRunning(_ sourceApp: String) -> Bool {
        let bundleIdentifier: String
        switch sourceApp {
        case "Spotify":
            bundleIdentifier = "com.spotify.client"
        case "Apple Music":
            bundleIdentifier = "com.apple.Music"
        case "iTunes":
            bundleIdentifier = "com.apple.iTunes"
        default:
            return false
        }
        return !NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).isEmpty
    }

    func stop() {
        isStarted = false
        center.removeObserver(self)
    }

    @objc
    private func onNotification(_ notification: Notification) {
        handle(notification.userInfo ?? [:])
    }

    func handle(_ info: [AnyHashable: Any]) {
        guard isStarted else { return }
        // Music.app posts every change under its own name and again under the
        // iTunes one, so the latter only counts when iTunes itself is open.
        if sourceApp == "iTunes", !isSourceRunning(sourceApp) { return }

        let receivedAt = Date()
        let startID = startID
        let isPlaying = PlayerNotificationNormalizer.isPlaying(info)
        // The same title again is a resume, a jump or a replay. Only the
        // position tells them apart, and Music leaves it out.
        let title = PlayerNotificationNormalizer.title(from: info)
        let needsPosition = isPlaying && title != nil && title == lastTitle
        if let title { lastTitle = title }
        guard
            let metadataProvider,
            needsPosition || PlayerNotificationNormalizer.needsMetadataLookup(for: info, sourceApp: sourceApp)
        else {
            sequencer.report(from: sourceApp, isPlaying: isPlaying) { [weak self] in
                self?.deliver(info, fallback: nil, receivedAt: receivedAt, startID: startID)
            }
            return
        }

        let sourceApp = sourceApp
        sequencer.report(from: sourceApp, isPlaying: isPlaying) {
            (
                metadata: metadataProvider.fetchMetadata(for: sourceApp),
                isDenied: metadataProvider.isAutomationDenied(for: sourceApp)
            )
        } deliver: { [weak self] result in
            if let result { self?.isAutomationDenied = result.isDenied }
            self?.deliver(info, fallback: result?.metadata, receivedAt: receivedAt, startID: startID)
        }
    }

    private func deliver(
        _ info: [AnyHashable: Any],
        fallback: PlayerMetadata?,
        receivedAt: Date,
        startID: Int
    ) {
        guard isStarted, self.startID == startID else { return }
        if let event = PlayerNotificationNormalizer.event(
            from: info,
            sourceApp: sourceApp,
            fallback: fallback,
            now: { receivedAt }
        ) {
            onEvent?(event)
        }
    }
}

final class AppleScriptMetadataProvider: PlayerMetadataProviding {
    // Only touched by the caller's lookup queue.
    private var deniedSources: Set<String> = []

    func isAutomationDenied(for sourceApp: String) -> Bool {
        deniedSources.contains(sourceApp)
    }

    func fetchMetadata(for sourceApp: String) -> PlayerMetadata? {
        // Each script returns a list, not joined text: any separator can appear
        // in a title, and numbers turned into text use the system's decimal mark.
        let script: String
        switch sourceApp {
        case "Spotify":
            script = """
            tell application "Spotify"
                if player state is playing then
                    set t to current track
                    return {name of t, artist of t, album of t, duration of t, player position, artwork url of t}
                end if
            end tell
            """
        case "Apple Music":
            script = """
            tell application "Music"
                if player state is playing then
                    set t to current track
                    return {name of t, artist of t, album of t, duration of t, player position}
                end if
            end tell
            """
        case "iTunes":
            script = """
            tell application "iTunes"
                if player state is playing then
                    set t to current track
                    return {name of t, artist of t, album of t, duration of t, player position}
                end if
            end tell
            """
        default:
            return nil
        }

        // Distributed notifications are fast but sometimes omit album/artwork.
        // AppleScript is slower, so keep it as a metadata fallback instead of
        // the primary playback signal.
        return autoreleasepool {
            var error: NSDictionary?
            guard let result = NSAppleScript(source: script)?.executeAndReturnError(&error) else {
                return nil
            }
            if (error?[NSAppleScript.errorNumber] as? Int) == errAEEventNotPermitted {
                deniedSources.insert(sourceApp)
            } else {
                deniedSources.remove(sourceApp)
            }
            return Self.metadata(from: result, sourceApp: sourceApp)
        }
    }

    static func metadata(from result: NSAppleEventDescriptor, sourceApp: String) -> PlayerMetadata? {
        // Not a list when nothing is playing or the script failed. A property
        // without a value, such as a stream's duration, arrives as a type code.
        guard result.numberOfItems >= 5 else { return nil }
        func item(_ index: Int) -> NSAppleEventDescriptor? {
            result.atIndex(index).flatMap { $0.descriptorType == typeType ? nil : $0 }
        }

        // Apple Music reports track durations in seconds, Spotify in milliseconds.
        let unitsPerSecond: Double = sourceApp == "Spotify" ? 1000 : 1
        return PlayerMetadata(
            title: item(1)?.stringValue ?? "",
            artist: item(2)?.stringValue ?? "",
            album: item(3)?.stringValue?.nilIfBlank,
            duration: max(0, item(4)?.doubleValue ?? 0) / unitsPerSecond,
            artworkURL: item(6)?.stringValue?.nilIfBlank,
            playbackPosition: item(5)?.doubleValue
        )
    }
}
#endif

final class PlayerMonitorStub: PlayerMonitor {
    var onEvent: ((PlayerEvent) -> Void)?
    let statusDescription = AppLocalization.string("Stub monitor")

    func start() {
        onEvent?(.trackStarted(Track.preview))
    }

    func stop() {}
}

func makeDefaultPlayerMonitor() -> PlayerMonitor {
#if os(macOS)
    let provider = AppleScriptMetadataProvider()
    let sequencer = PlayerEventSequencer()
    return MultiPlayerMonitor(
        adapters: [
            DistributedPlayerMonitor(notificationName: "com.apple.Music.playerInfo", sourceApp: "Apple Music", metadataProvider: provider, sequencer: sequencer),
            DistributedPlayerMonitor(notificationName: "com.apple.iTunes.playerInfo", sourceApp: "iTunes", metadataProvider: provider, sequencer: sequencer),
            DistributedPlayerMonitor(notificationName: "com.spotify.client.PlaybackStateChanged", sourceApp: "Spotify", metadataProvider: provider, sequencer: sequencer)
        ]
    )
#else
    return PlayerMonitorStub()
#endif
}
