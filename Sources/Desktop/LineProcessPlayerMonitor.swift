import Foundation

/// A platform helper process that prints `PlayerSnapshot` lines on stdout.
struct PlayerLineSource {
    let name: String
    let executableURL: URL
    let arguments: [String]
    /// Maps a raw player identifier (MPRIS bus name, Windows AppUserModelID)
    /// to the friendly name stored as `sourceApp` / `media_player`.
    let displayName: (String) -> String
    /// Whether the player with this raw identifier is playing right now, for
    /// helpers that report one player at a time.
    var isStillPlaying: (String) -> Bool = { _ in true }
}

/// `PlayerMonitor` adapter that runs a `PlayerLineSource` and restarts it if it
/// exits (players come and go; helpers may crash). Uses only Foundation's
/// `Process`, which is available on macOS, GNU/Linux and Windows.
final class LineProcessPlayerMonitor: PlayerMonitor {
    var onEvent: ((PlayerEvent) -> Void)?
    var statusDescription: String { "\(source.name): \(state)" }

    private let source: PlayerLineSource
    private let restartDelay: TimeInterval
    private let checkInterval: TimeInterval
    private let queue = DispatchQueue(label: "org.listenscrobbler.desktop.player-lines")
    private var process: Process?
    private var normalizer: PlayerSnapshotNormalizer
    private var buffer = Data()
    private var isRunning = false
    private var state = "idle"

    init(source: PlayerLineSource, restartDelay: TimeInterval = 3, checkInterval: TimeInterval = 15) {
        self.source = source
        self.restartDelay = restartDelay
        self.checkInterval = checkInterval
        self.normalizer = PlayerSnapshotNormalizer(displayName: source.displayName)
    }

    func start() {
        queue.async {
            self.isRunning = true
            self.launch()
            self.scheduleCheck()
        }
    }

    func stop() {
        queue.sync {
            isRunning = false
            process?.terminate()
            process = nil
            state = "stopped"
        }
    }

    private func scheduleCheck() {
        queue.asyncAfter(deadline: .now() + checkInterval) { [weak self] in
            guard let self, self.isRunning else { return }
            self.normalizer.checkActivePlayer(isStillPlaying: self.source.isStillPlaying).forEach { self.onEvent?($0) }
            self.scheduleCheck()
        }
    }

    private func launch() {
        guard isRunning else { return }
        let process = Process()
        let output = Pipe()
        buffer.removeAll()
        process.executableURL = source.executableURL
        process.arguments = source.arguments
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard let self else { return }
            self.queue.async { self.consume(chunk) }
        }
        process.terminationHandler = { [weak self] finished in
            output.fileHandleForReading.readabilityHandler = nil
            guard let self else { return }
            self.queue.async {
                self.normalizer.helperExited().forEach { self.onEvent?($0) }
                self.state = "helper exited (\(finished.terminationStatus)), restarting"
                self.queue.asyncAfter(deadline: .now() + self.restartDelay) { self.launch() }
            }
        }
        do {
            try process.run()
            self.process = process
            state = "running"
        } catch {
            state = "cannot start \(source.executableURL.path): \(error.localizedDescription)"
            queue.asyncAfter(deadline: .now() + restartDelay * 10) { self.launch() }
        }
    }

    private func consume(_ chunk: Data) {
        guard !chunk.isEmpty else { return }
        buffer.append(chunk)
        while let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
            let lineData = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)
            // Repairs invalid UTF-8: dropping the line would miss the track.
            let line = String(decoding: lineData, as: UTF8.self)
            guard let snapshot = normalizer.snapshot(forLine: line) else { continue }
            for event in normalizer.events(for: snapshot, isStillPlaying: source.isStillPlaying) {
                onEvent?(event)
            }
        }
    }
}
