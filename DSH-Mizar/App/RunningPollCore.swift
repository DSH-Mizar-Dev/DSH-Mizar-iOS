import Foundation
import MizarKit

/// The foreground poll state machine, backed by `Mizar-Core`.
///
/// The shell owns the timer task and the connection; the start/stop rules and
/// the failure rate limit live in Rust.
final class RunningPoll: @unchecked Sendable {
    enum Action: Sendable, Equatable {
        case start
        case stop
        case none
    }

    private static let defaults = RunningPollCore()

    static let interval = Duration.milliseconds(Int64(defaults.intervalMs()))
    static let localInterval = Duration.milliseconds(Int64(defaults.localIntervalMs()))
    static let heldPromptInterval = Duration.milliseconds(Int64(defaults.heldPromptIntervalMs()))

    private let core = RunningPollCore()

    var isPolling: Bool { core.isPolling() }

    init() {}

    static func shouldPoll(
        anySessionRunning: Bool,
        conversationTurnIsRunning: Bool = false,
        appIsActive: Bool,
    ) -> Bool {
        defaults.shouldPoll(
            anySessionRunning: anySessionRunning,
            conversationTurnIsRunning: conversationTurnIsRunning,
            appIsActive: appIsActive,
        )
    }

    @discardableResult
    func observe(
        anySessionRunning: Bool,
        conversationTurnIsRunning: Bool = false,
        appIsActive: Bool,
    ) -> Action {
        switch core.observe(
            anySessionRunning: anySessionRunning,
            conversationTurnIsRunning: conversationTurnIsRunning,
            appIsActive: appIsActive,
        ) {
        case .start: return .start
        case .stop: return .stop
        case .none: return .none
        }
    }

    static func markingSessionRunning(in sessions: [SessionRow], sessionId: String) -> [SessionRow] {
        let index = defaults.markIndex(
            sessionIds: sessions.map(\.sessionId),
            running: sessions.map(\.running),
            sessionId: sessionId,
        )
        guard index >= 0, Int(index) < sessions.count else { return sessions }
        var marked = sessions
        marked[Int(index)] = sessions[Int(index)].settingRunning(true)
        return marked
    }

    static func anySessionRunning(in sessions: [SessionRow]) -> Bool {
        defaults.anyRunning(running: sessions.map(\.running))
    }
}

/// When a failing poll should rebuild the socket, backed by `Mizar-Core`.
final class PollRecovery: @unchecked Sendable {
    static let failuresBeforeReconnect = 2
    static let minimumInterval: Duration = .seconds(30)

    private let core = PollRecoveryCore()

    var failures: Int { Int(core.failures()) }

    init() {}

    func recordSuccess() {
        core.recordSuccess()
    }

    func recordFailure() {
        core.recordFailure()
    }

    /// Monotonic milliseconds chosen by the caller.
    func reconnectIsDue(connectionMissing: Bool, nowMs: UInt64) -> Bool {
        core.reconnectIsDue(connectionMissing: connectionMissing, nowMs: nowMs)
    }

    func noteAttempt(nowMs: UInt64) {
        core.noteAttempt(nowMs: nowMs)
    }

    func reset() {
        core.reset()
    }
}
