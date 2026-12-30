import Foundation
import MizarKit

/// The live socket AppModel keeps, whether the pump is Swift or Rust.
///
/// Direct, relay, and punched routes use ``MizarCoreLink``. The on-device
/// kernel still uses ``MizarConnection``. Both answer this protocol, so the
/// screen has one writer for a connection.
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
    func sendSessionPrompt(
        sessionId: String,
        text: String,
        requestId: String,
        mode: String,
    ) async throws -> PromptResult
    func sendSessionAttachments(
        sessionId: String,
        text: String,
        requestId: String,
        mode: String,
        attachmentIds: [String],
    ) async throws -> PromptResult
    func cancelSession(_ sessionId: String) async throws
    func archiveSession(_ sessionId: String) async throws
    func answerApproval(requestId: String, outcome: String) async throws -> AcceptanceResult
    func answerQuestion(callId: String, answersJson: String) async throws -> AcceptanceResult
    func createSession(cwd: String) async throws -> CreateSessionResult
    func forkSession(sessionId: String, atSeq: Int64) async throws -> HostForkResult
    func reportPresence(foreground: Bool) async throws -> AcceptanceResult
    func unregisterPush() async throws -> PushUnregisterResult
    func setSessionModel(
        sessionId: String,
        provider: String,
        model: String,
        effort: String,
        includeEffort: Bool,
    ) async throws -> SelectModelResult
    func setSessionPermission(sessionId: String, preset: String) async throws -> SetPermissionResult
}

/// The host's answer to `session.archive`. The flag is decoded and then ignored:
/// a refusal arrives as an error frame, and `archived: false` on an ok frame is
/// still an answer the screen already treats as success.
struct HostArchiveAck: Decodable, Sendable {
    let archived: Bool
}

/// The host's answer to `session.fork`: the new session id.
struct HostForkResult: Decodable, Sendable {
    let sessionId: String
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

    func sendSessionPrompt(
        sessionId: String,
        text: String,
        requestId: String,
        mode: String,
    ) async throws -> PromptResult {
        var fields: [String: JSONValue] = [
            "sessionId": .string(sessionId),
            "text": .string(text),
            "requestId": .string(requestId),
        ]
        if !mode.isEmpty {
            fields["mode"] = .string(mode)
        }
        return try await call("session.prompt", payload: .object(fields), as: PromptResult.self)
    }

    func sendSessionAttachments(
        sessionId: String,
        text: String,
        requestId: String,
        mode: String,
        attachmentIds: [String],
    ) async throws -> PromptResult {
        var fields: [String: JSONValue] = [
            "sessionId": .string(sessionId),
            "requestId": .string(requestId),
            "attachmentIds": .array(attachmentIds.map { .string($0) }),
        ]
        if !text.isEmpty {
            fields["text"] = .string(text)
        }
        if !mode.isEmpty {
            fields["mode"] = .string(mode)
        }
        return try await call("session.prompt", payload: .object(fields), as: PromptResult.self)
    }

    func cancelSession(_ sessionId: String) async throws {
        _ = try await call(
            "session.cancel",
            payload: .object(["sessionId": .string(sessionId)]),
            as: AcceptanceResult.self,
        )
    }

    func archiveSession(_ sessionId: String) async throws {
        _ = try await call(
            "session.archive",
            payload: .object(["sessionId": .string(sessionId)]),
            as: HostArchiveAck.self,
        )
    }

    func answerApproval(requestId: String, outcome: String) async throws -> AcceptanceResult {
        try await call(
            "approval.answer",
            payload: .object([
                "requestId": .string(requestId),
                "outcome": .string(outcome),
            ]),
            as: AcceptanceResult.self,
        )
    }

    func answerQuestion(callId: String, answersJson: String) async throws -> AcceptanceResult {
        let batch = try JSONDecoder().decode(JSONValue.self, from: Data(answersJson.utf8))
        guard case .object(let batchFields) = batch else {
            throw MizarError(code: "BAD_PAYLOAD", message: "question.answer batch is not an object")
        }
        var fields: [String: JSONValue] = ["callId": .string(callId)]
        for (key, value) in batchFields {
            fields[key] = value
        }
        return try await call(
            "question.answer",
            payload: .object(fields),
            as: AcceptanceResult.self,
        )
    }

    func createSession(cwd: String) async throws -> CreateSessionResult {
        try await call(
            "session.create",
            payload: .object(["cwd": .string(cwd)]),
            as: CreateSessionResult.self,
        )
    }

    func forkSession(sessionId: String, atSeq: Int64) async throws -> HostForkResult {
        try await call(
            "session.fork",
            payload: .object([
                "sessionId": .string(sessionId),
                "atSeq": .integer(atSeq),
            ]),
            as: HostForkResult.self,
        )
    }

    func reportPresence(foreground: Bool) async throws -> AcceptanceResult {
        try await call(
            "push.presence",
            payload: .object(["foreground": .bool(foreground)]),
            as: AcceptanceResult.self,
        )
    }

    func unregisterPush() async throws -> PushUnregisterResult {
        try await call("push.unregister", as: PushUnregisterResult.self)
    }

    func setSessionModel(
        sessionId: String,
        provider: String,
        model: String,
        effort: String,
        includeEffort: Bool,
    ) async throws -> SelectModelResult {
        var fields: [String: JSONValue] = [
            "sessionId": .string(sessionId),
            "provider": .string(provider),
            "model": .string(model),
        ]
        if includeEffort {
            fields["reasoningEffort"] = .string(effort)
        }
        return try await call(
            "session.model.set",
            payload: .object(fields),
            as: SelectModelResult.self,
        )
    }

    func setSessionPermission(sessionId: String, preset: String) async throws -> SetPermissionResult {
        try await call(
            "session.permission.set",
            payload: .object([
                "sessionId": .string(sessionId),
                "preset": .string(preset),
            ]),
            as: SetPermissionResult.self,
        )
    }
}

extension MizarConnection: HostLink {}

/// The host's answer to `ping`: its clock. The watchdog only cares that it decoded.
struct HostPingResult: Decodable, Sendable {
    let time: Double?
}
