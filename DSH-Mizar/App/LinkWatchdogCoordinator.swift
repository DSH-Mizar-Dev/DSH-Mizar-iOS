import Foundation
import MizarKit

/// Keeps the socket answering while the app is on screen.
///
/// A TCP socket can stay "connected" after the network carrying it disappears.
/// The shell owns the timer task, the connection object and the ping deadline;
/// Mizar-Core's `LinkWatchdogCore` owns the miss count, the gate and the drop
/// decision.
@MainActor
final class LinkWatchdogCoordinator {
    /// The capabilities the watchdog needs from a live connection.
    protocol Connection: AnyObject, Sendable {
        func watchdogPing(within timeout: Duration) async -> Bool
        func watchdogDisconnect() async
        func watchdogCloseReason() async -> String?
    }

    struct Operations {
        var isAppActive: @MainActor () -> Bool
        var isReconnecting: @MainActor () -> Bool
        var currentConnection: @MainActor () -> (any Connection)?
        var isLocalRoute: @MainActor () -> Bool
        var ping: @MainActor (any Connection, Duration) async -> Bool
        var dropDisconnectedSocket: @MainActor (any Connection) async -> Void
        var log: @MainActor (String) -> Void
    }

    private let core = LinkWatchdogCore()
    private let sleep: @MainActor (Duration) async throws -> Void
    private var watchdog: Task<Void, Never>?

    var isRunning: Bool { watchdog != nil }
    var missCount: Int { Int(core.missCount()) }

    private var interval: Duration {
        .milliseconds(Int64(core.intervalMs()))
    }

    private var probeTimeout: Duration {
        .milliseconds(Int64(core.probeTimeoutMs()))
    }

    init(
        sleep: @escaping @MainActor (Duration) async throws -> Void = {
            try await Task.sleep(for: $0)
        },
    ) {
        self.sleep = sleep
    }

    /// Replace the watchdog for the current socket.
    func start(using operations: Operations) {
        stop()
        guard core.start(
            appActive: operations.isAppActive(),
            hasConnection: operations.currentConnection() != nil,
        ) else { return }

        let interval = self.interval
        let probeTimeout = self.probeTimeout
        watchdog = Task { [weak self, sleep] in
            while !Task.isCancelled {
                do {
                    try await sleep(interval)
                } catch {
                    return
                }
                guard let self, !Task.isCancelled else { return }
                guard self.core.tickGate(
                    appActive: operations.isAppActive(),
                    reconnecting: operations.isReconnecting(),
                    hasConnection: operations.currentConnection() != nil,
                ) else {
                    return
                }
                guard let watched = operations.currentConnection() else { return }

                let answered = await operations.ping(watched, probeTimeout)
                guard !Task.isCancelled else { return }
                let decision = self.core.onProbe(
                    stillCurrent: operations.currentConnection() === watched,
                    answered: answered,
                    localRoute: operations.isLocalRoute(),
                )
                switch decision {
                case .keepGoing:
                    continue
                case .ignored:
                    return
                case .drop:
                    operations.log(self.core.dropLog())
                    await operations.dropDisconnectedSocket(watched)
                    return
                }
            }
        }
    }

    /// Stop the current watchdog and forget any partial miss sequence.
    func stop() {
        watchdog?.cancel()
        watchdog = nil
        core.stop()
    }
}
