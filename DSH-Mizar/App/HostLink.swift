import Foundation
import MizarKit

/// The live socket AppModel keeps, whether the pump is Swift or Rust.
///
/// Direct and relay routes use ``MizarCoreLink``. A punched route and the
/// on-device kernel still use ``MizarConnection``. Both answer this protocol,
/// so the screen has one writer for a connection.
protocol HostLink: AnyObject, MizarCalling, LinkWatchdogCoordinator.Connection {
    func connect() async throws -> WelcomeFrame
    func disconnect() async
    func closeReason() async -> String?
    func events() async -> AsyncStream<ServerFrame>
    func requestAll(
        _ requests: [(id: String, method: String, payload: JSONValue?)],
        concurrency: Int,
    ) async -> [String: MizarConnection.CallOutcome]
    func sessionState(_ sessionId: String) async -> SessionState?
    func streamedText(_ sessionId: String) async -> String
    func isStateStale(_ sessionId: String) async -> Bool
    func drainStateFrames(_ sessionId: String) async -> [StateFrame]
}

extension HostLink {
    func watchdogPing(within timeout: Duration) async -> Bool {
        await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                do {
                    _ = try await self.call("ping", as: HostPingResult.self)
                    return true
                } catch {
                    return false
                }
            }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return false
            }
            let answered = await group.next() ?? false
            group.cancelAll()
            return answered
        }
    }

    func watchdogDisconnect() async {
        await disconnect()
    }

    func watchdogCloseReason() async -> String? {
        await closeReason()
    }
}

extension MizarConnection: HostLink {}

/// The host's answer to `ping`: its clock. The watchdog only cares that it decoded.
struct HostPingResult: Decodable, Sendable {
    let time: Double?
}
