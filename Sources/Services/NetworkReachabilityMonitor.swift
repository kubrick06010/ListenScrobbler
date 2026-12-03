import AppKit
import Foundation
import Network

/// Signals moments when a previously failing network request is likely to
/// succeed: the network path becomes usable again, or the Mac wakes from sleep.
///
/// The scrobble queue backs off exponentially up to two hours. Without these
/// signals a queue that failed while offline could wait that long after the
/// connection came back.
protocol NetworkReachabilityMonitoring: AnyObject {
    /// Called on the main queue.
    var onConnectivityRestored: (() -> Void)? { get set }
    func start()
    func stop()
}

final class NetworkReachabilityMonitor: NetworkReachabilityMonitoring {
    var onConnectivityRestored: (() -> Void)?

    private let pathMonitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "org.listenscrobbler.reachability")
    private var lastStatus: NWPath.Status?
    private var wakeObserver: NSObjectProtocol?
    private var isStarted = false

    func start() {
        guard !isStarted else { return }
        isStarted = true

        pathMonitor.pathUpdateHandler = { [weak self] path in
            // Runs on `queue`; `lastStatus` is only touched there.
            guard let self else { return }
            let previous = self.lastStatus
            self.lastStatus = path.status
            // The first update reports the current state, not a transition.
            guard path.status == .satisfied, let previous, previous != .satisfied else { return }
            DispatchQueue.main.async { [weak self] in
                self?.onConnectivityRestored?()
            }
        }
        pathMonitor.start(queue: queue)

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.onConnectivityRestored?()
        }
    }

    /// Final: `NWPathMonitor` cannot be restarted once cancelled.
    func stop() {
        guard isStarted else { return }
        isStarted = false
        pathMonitor.cancel()
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
        wakeObserver = nil
    }

    deinit {
        stop()
    }
}
