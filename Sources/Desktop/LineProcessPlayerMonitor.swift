import Foundation

/// A platform helper process that prints `PlayerSnapshot` lines on stdout.
struct PlayerLineSource {
    let name: String
    let executableURL: URL
    let arguments: [String]
    /// Maps a raw player identifier (MPRIS bus name, Windows AppUserModelID)
    /// to the friendly name stored as `sourceApp` / `media_player`.
    let displayName: (String) -> String
}

/// `PlayerMonitor` adapter that runs a `PlayerLineSource` and restarts it if it
/// exits (players come and go; helpers may crash). Uses only Foundation's
/// `Process`, which is available on macOS, GNU/Linux and Windows.
final class LineProcessPlayerMonitor: PlayerMonitor {
    var onEvent: ((PlayerEvent) -> Void)?
    var statusDescription: String { "\(source.name): \(state)" }

    private let source: PlayerLineSource
    private let restartDelay: TimeInterval
    private let queue = DispatchQueue(label: "org.listenscrobbler.desktop.player-lines")
    private var process: Process?
    private var normalizer: PlayerSnapshotNormalizer
    private var buffer = Data()
    private var isRunning = false
    private var state = "idle"

    init(source: PlayerLineSource, restartDelay: TimeInterval = 3) {
        self.source = source
        self.restartDelay = restartDelay
        self.normalizer = PlayerSnapshotNormalizer(displayName: source.displayName)
    }

    func start() {
        queue.async {
            self.isRunning = true
            self.launch()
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

    private func launch() {
        guard isRunning else { return }
        let process = Process()
        let output = Pipe()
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
            guard let line = String(data: lineData, encoding: .utf8),
                  let snapshot = PlayerSnapshot(line: line) else { continue }
            for event in normalizer.events(for: snapshot) {
                onEvent?(event)
            }
        }
    }
}
