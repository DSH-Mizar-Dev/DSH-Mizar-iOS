import Foundation
import MizarKit

/// What the shell asks the pump to dial.
///
/// Empty strings are omitted from hello. A zero handshake timeout keeps the pump default.
struct MizarLinkOpen: Sendable {
    var authority = ""
    var baseURL = ""
    var token = ""
    var appVersion = ""
    var deviceModel = ""
    var engine = ""
    var accountId = ""
    var locale = ""
    var handshakeTimeoutMs: UInt64 = 0
    /// Upgrade headers, in send order. A direct dial leaves this empty.
    var headers: [(String, String)] = []
    /// Far endpoint key. Empty for a direct or relay dial.
    var endpointId = ""
}

/// Direct, relay, and punched sockets driven by the Rust connection pump.
///
/// One task reads the socket. Calls and the event stream wait for that read.
/// A punched route passes a punch transport. The plain socket refuses a
/// `mizar-net:` URL, and the punch transport is only asked to open one.
actor MizarCoreLink: HostLink {
    private let core = CoreHandle()
    private let transport: any WebSocketTransport
    private let spec: MizarLinkOpen
    private let started = Date()
    private var pump: Task<Void, Never>?
    private var waiters: [UUID: CheckedContinuation<Void, Error>] = [:]
    private var frameGeneration: UInt64 = 0
    private var stopped = false

    init(
        spec: MizarLinkOpen,
        timeout: TimeInterval = 20,
        transport: (any WebSocketTransport)? = nil,
    ) {
        self.spec = spec
        self.transport = transport ?? URLSessionWebSocketTransport(timeout: timeout)
    }

    func connect() async throws -> WelcomeFrame {
        let json = try await open(spec)
        let frame = try JSONDecoder().decode(ServerFrame.self, from: Data(json.utf8))
        guard case .welcome(let welcome) = frame else {
            throw MizarError(
                code: "BAD_WELCOME",
                message: "the host did not welcome this phone",
                retryable: true,
            )
        }
        return welcome
    }

    func disconnect() async {
        stopped = true
        core.closeLink()
        try? await applyPending()
        pump?.cancel()
        pump = nil
        let reason = core.closeReason()
        failWaiters(MizarError(
            code: "CONNECTION_CLOSED",
            message: reason.isEmpty ? "disconnected" : reason,
            retryable: true,
        ))
    }

    func closeReason() async -> String? {
        let reason = core.closeReason()
        return reason.isEmpty ? nil : reason
    }

    func request(_ type: String, payload: JSONValue?) async throws -> JSONValue? {
        let json = try await callJSON(method: type, payload: payload)
        if json == "null" { return nil }
        return try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
    }

    func call<Result: Decodable & Sendable>(
        _ method: String,
        payload: JSONValue?,
        as type: Result.Type,
    ) async throws -> Result {
        let value = try await request(method, payload: payload)
        guard let value, value != .null else {
            throw MizarError(
                code: "EMPTY_RESULT",
                message: "\(method) answered without a result",
            )
        }
        return try value.decoded(as: Result.self)
    }

    func requestAll(
        _ requests: [(id: String, method: String, payload: JSONValue?)],
        concurrency: Int,
    ) async -> [String: MizarConnection.CallOutcome] {
        var outcomes: [String: MizarConnection.CallOutcome] = [:]
        var inflight: [(key: String, wire: String)] = []
        var next = 0
        let limit = max(1, concurrency)
        while next < requests.count || !inflight.isEmpty {
            while inflight.count < limit, next < requests.count {
                let item = requests[next]
                next += 1
                do {
                    let wire = try begin(item.method, payload: item.payload)
                    inflight.append((item.id, wire))
                } catch let error as MizarError {
                    outcomes[item.id] = .failure(error)
                } catch {
                    outcomes[item.id] = .failure(MizarError(
                        code: "REQUEST_FAILED",
                        message: String(describing: error),
                        retryable: true,
                    ))
                }
            }
            do {
                try await applyPending()
            } catch let error as MizarError {
                for pair in inflight { outcomes[pair.key] = .failure(error) }
                return outcomes
            } catch {
                let failure = MizarError(
                    code: "REQUEST_FAILED",
                    message: String(describing: error),
                    retryable: true,
                )
                for pair in inflight { outcomes[pair.key] = .failure(failure) }
                return outcomes
            }
            inflight.removeAll { pair in
                switch core.takeCall(id: pair.wire) {
                case .pending:
                    return false
                case .ready(let json):
                    outcomes[pair.key] = .value(jsonValue(json))
                    return true
                case .failed(let code, let message):
                    outcomes[pair.key] = .failure(MizarError(code: code, message: message, retryable: false))
                    return true
                }
            }
            if inflight.isEmpty { continue }
            let seen = frameGeneration
            do {
                try await waitForFrame(after: seen)
            } catch let error as MizarError {
                for pair in inflight where outcomes[pair.key] == nil {
                    outcomes[pair.key] = .failure(error)
                }
                return outcomes
            } catch {
                let failure = MizarError(
                    code: "REQUEST_FAILED",
                    message: String(describing: error),
                    retryable: true,
                )
                for pair in inflight where outcomes[pair.key] == nil {
                    outcomes[pair.key] = .failure(failure)
                }
                return outcomes
            }
        }
        return outcomes
    }

    func events() async -> AsyncStream<ServerFrame> {
        let id = core.openEvents()
        return AsyncStream { continuation in
            let task = Task {
                await self.forwardEvents(id: id, continuation: continuation)
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    func sessionState(_ sessionId: String) async -> SessionState? {
        let code = core.sessionStateCode(sessionId: sessionId)
        guard code >= 0, code <= Int16(UInt8.max) else { return nil }
        return SessionState(rawValue: UInt8(code))
    }

    func streamedText(_ sessionId: String) async -> String {
        core.streamedText(sessionId: sessionId)
    }

    func isStateStale(_ sessionId: String) async -> Bool {
        core.stateIsStale(sessionId: sessionId, nowMs: nowMs())
    }

    func drainStateFrames(_ sessionId: String) async -> [StateFrame] {
        core.drainStateFrames(sessionId: sessionId).compactMap { data in
            try? StateFrame(decoding: data)
        }
    }

    private func open(_ spec: MizarLinkOpen) async throws -> String {
        let headers = spec.headers.map { HeaderPair(name: $0.0, value: $0.1) }
        try core.dispatch(command: .connect(
            authority: spec.authority,
            baseUrl: spec.baseURL,
            token: spec.token,
            appVersion: spec.appVersion,
            deviceModel: spec.deviceModel,
            engine: spec.engine,
            accountId: spec.accountId,
            locale: spec.locale,
            handshakeTimeoutMs: spec.handshakeTimeoutMs,
            headers: headers,
            endpointId: spec.endpointId,
        ))
        try await applyPending()
        startPumpIfNeeded()
        while core.welcomeJson().isEmpty {
            let seen = frameGeneration
            try await waitForFrame(after: seen)
            if core.welcomeJson().isEmpty, !core.closeReason().isEmpty {
                throw MizarError(
                    code: "CONNECTION_CLOSED",
                    message: core.closeReason(),
                    retryable: true,
                )
            }
        }
        return core.welcomeJson()
    }

    func sendSessionPrompt(
        sessionId: String,
        text: String,
        requestId: String,
        mode: String,
    ) async throws -> PromptResult {
        let id: String
        do {
            id = try core.sendPrompt(
                sessionId: sessionId,
                text: text,
                requestId: requestId,
                mode: mode,
            )
        } catch let error as FfiError {
            throw map(error)
        }
        let json = try await waitForCall(id)
        guard json != "null" else {
            throw MizarError(
                code: "EMPTY_RESULT",
                message: "session.prompt answered without a result",
            )
        }
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        return try value.decoded(as: PromptResult.self)
    }

    func sendSessionAttachments(
        sessionId: String,
        text: String,
        requestId: String,
        mode: String,
        attachmentIds: [String],
    ) async throws -> PromptResult {
        let id: String
        do {
            id = try core.sendAttachments(
                sessionId: sessionId,
                text: text,
                requestId: requestId,
                mode: mode,
                attachmentIds: attachmentIds,
            )
        } catch let error as FfiError {
            throw map(error)
        }
        let json = try await waitForCall(id)
        guard json != "null" else {
            throw MizarError(
                code: "EMPTY_RESULT",
                message: "session.prompt answered without a result",
            )
        }
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        return try value.decoded(as: PromptResult.self)
    }

    func cancelSession(_ sessionId: String) async throws {
        try await sessionCall(coreCall: { try core.cancelTurn(sessionId: sessionId) }, method: "session.cancel", as: AcceptanceResult.self)
    }

    func archiveSession(_ sessionId: String) async throws {
        try await sessionCall(coreCall: { try core.archiveSession(sessionId: sessionId) }, method: "session.archive", as: HostArchiveAck.self)
    }

    func answerApproval(requestId: String, outcome: String) async throws -> AcceptanceResult {
        let id: String
        do {
            id = try core.answerApproval(requestId: requestId, outcome: outcome)
        } catch let error as FfiError {
            throw map(error)
        }
        let json = try await waitForCall(id)
        guard json != "null" else {
            throw MizarError(
                code: "EMPTY_RESULT",
                message: "approval.answer answered without a result",
            )
        }
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        return try value.decoded(as: AcceptanceResult.self)
    }

    func answerQuestion(callId: String, answersJson: String) async throws -> AcceptanceResult {
        let id: String
        do {
            id = try core.answerQuestion(callId: callId, answersJson: answersJson)
        } catch let error as FfiError {
            throw map(error)
        }
        let json = try await waitForCall(id)
        guard json != "null" else {
            throw MizarError(
                code: "EMPTY_RESULT",
                message: "question.answer answered without a result",
            )
        }
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        return try value.decoded(as: AcceptanceResult.self)
    }

    func createSession(cwd: String) async throws -> CreateSessionResult {
        let id: String
        do {
            id = try core.createSession(cwd: cwd)
        } catch let error as FfiError {
            throw map(error)
        }
        let json = try await waitForCall(id)
        guard json != "null" else {
            throw MizarError(code: "EMPTY_RESULT", message: "session.create answered without a result")
        }
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        return try value.decoded(as: CreateSessionResult.self)
    }

    func forkSession(sessionId: String, atSeq: Int64) async throws -> HostForkResult {
        let id: String
        do {
            id = try core.forkSession(sessionId: sessionId, atSeq: atSeq)
        } catch let error as FfiError {
            throw map(error)
        }
        let json = try await waitForCall(id)
        guard json != "null" else {
            throw MizarError(code: "EMPTY_RESULT", message: "session.fork answered without a result")
        }
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        return try value.decoded(as: HostForkResult.self)
    }

    func reportPresence(foreground: Bool) async throws -> AcceptanceResult {
        let id: String
        do {
            id = try core.reportPresence(foreground: foreground)
        } catch let error as FfiError {
            throw map(error)
        }
        let json = try await waitForCall(id)
        guard json != "null" else {
            throw MizarError(code: "EMPTY_RESULT", message: "push.presence answered without a result")
        }
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        return try value.decoded(as: AcceptanceResult.self)
    }

    func unregisterPush() async throws -> PushUnregisterResult {
        let id: String
        do {
            id = try core.unregisterPush()
        } catch let error as FfiError {
            throw map(error)
        }
        let json = try await waitForCall(id)
        guard json != "null" else {
            throw MizarError(code: "EMPTY_RESULT", message: "push.unregister answered without a result")
        }
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        return try value.decoded(as: PushUnregisterResult.self)
    }

    func setSessionModel(
        sessionId: String,
        provider: String,
        model: String,
        effort: String,
        includeEffort: Bool,
    ) async throws -> SelectModelResult {
        let id: String
        do {
            id = try core.setModel(
                sessionId: sessionId,
                provider: provider,
                model: model,
                effort: effort,
                includeEffort: includeEffort,
            )
        } catch let error as FfiError {
            throw map(error)
        }
        let json = try await waitForCall(id)
        guard json != "null" else {
            throw MizarError(code: "EMPTY_RESULT", message: "session.model.set answered without a result")
        }
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        return try value.decoded(as: SelectModelResult.self)
    }

    func setSessionPermission(sessionId: String, preset: String) async throws -> SetPermissionResult {
        let id: String
        do {
            id = try core.setPermission(sessionId: sessionId, preset: preset)
        } catch let error as FfiError {
            throw map(error)
        }
        let json = try await waitForCall(id)
        guard json != "null" else {
            throw MizarError(code: "EMPTY_RESULT", message: "session.permission.set answered without a result")
        }
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        return try value.decoded(as: SetPermissionResult.self)
    }

    private func sessionCall<Result: Decodable & Sendable>(
        coreCall: () throws -> String,
        method: String,
        as type: Result.Type,
    ) async throws {
        let id: String
        do {
            id = try coreCall()
        } catch let error as FfiError {
            throw map(error)
        }
        let json = try await waitForCall(id)
        guard json != "null" else {
            throw MizarError(code: "EMPTY_RESULT", message: "\(method) answered without a result")
        }
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        _ = try value.decoded(as: Result.self)
    }

    private func callJSON(method: String, payload: JSONValue?) async throws -> String {
        let id = try begin(method, payload: payload)
        try await applyPending()
        while true {
            switch core.takeCall(id: id) {
            case .pending:
                let seen = frameGeneration
                try await waitForFrame(after: seen)
            case .ready(let json):
                return json
            case .failed(let code, let message):
                throw MizarError(code: code, message: message, retryable: false)
            }
        }
    }

    private func begin(_ method: String, payload: JSONValue?) throws -> String {
        let payloadJSON: String
        if let payload {
            payloadJSON = String(decoding: try payload.encoded(), as: UTF8.self)
        } else {
            payloadJSON = ""
        }
        do {
            return try core.beginCall(method: method, payloadJson: payloadJSON)
        } catch let error as FfiError {
            throw map(error)
        }
    }

    private func map(_ error: FfiError) -> MizarError {
        switch error {
        case .NotOpen:
            MizarError(code: "NOT_OPEN", message: "the link is not open", retryable: true)
        case .BadPayload:
            MizarError(code: "BAD_PAYLOAD", message: "the payload is not json", retryable: false)
        case .EmptyText:
            MizarError(code: "EMPTY_TEXT", message: "the text is empty", retryable: false)
        case .StashMalformedEnvelope:
            MizarError(code: "BAD_PAYLOAD", message: "the stash envelope is malformed", retryable: false)
        case .StashUnsupportedVersion:
            MizarError(code: "BAD_PAYLOAD", message: "the stash envelope version is unsupported", retryable: false)
        case .StashAuthenticationFailed:
            MizarError(code: "AUTHENTICATION_FAILED", message: "the stash envelope could not be opened", retryable: false)
        }
    }

    private func waitForCall(_ id: String) async throws -> String {
        try await applyPending()
        while true {
            switch core.takeCall(id: id) {
            case .pending:
                let seen = frameGeneration
                try await waitForFrame(after: seen)
            case .ready(let json):
                return json
            case .failed(let code, let message):
                throw MizarError(code: code, message: message, retryable: false)
            }
        }
    }

    private func forwardEvents(
        id: UInt64,
        continuation: AsyncStream<ServerFrame>.Continuation,
    ) async {
        while !Task.isCancelled {
            switch core.takeEvent(id: id) {
            case .pending:
                let seen = frameGeneration
                do {
                    try await waitForFrame(after: seen)
                } catch {
                    continuation.finish()
                    return
                }
            case .closed:
                continuation.finish()
                return
            case .frame(let json):
                if let frame = try? JSONDecoder().decode(ServerFrame.self, from: Data(json.utf8)) {
                    continuation.yield(frame)
                }
            }
        }
        continuation.finish()
    }

    private func startPumpIfNeeded() {
        guard pump == nil else { return }
        pump = Task {
            while !Task.isCancelled {
                do {
                    try await receiveNext()
                    if !core.closeReason().isEmpty {
                        stopped = true
                        failWaiters(MizarError(
                            code: "CONNECTION_CLOSED",
                            message: core.closeReason(),
                            retryable: true,
                        ))
                        return
                    }
                    frameGeneration &+= 1
                    resumeWaiters()
                } catch {
                    stopped = true
                    failWaiters(error)
                    return
                }
            }
        }
    }

    private func waitForFrame(after seen: UInt64) async throws {
        if stopped {
            throw MizarError(
                code: "CONNECTION_CLOSED",
                message: core.closeReason().isEmpty ? "the socket is closed" : core.closeReason(),
                retryable: true,
            )
        }
        if frameGeneration != seen { return }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            if stopped {
                continuation.resume(throwing: MizarError(
                    code: "CONNECTION_CLOSED",
                    message: "the socket is closed",
                    retryable: true,
                ))
                return
            }
            if frameGeneration != seen {
                continuation.resume()
                return
            }
            waiters[UUID()] = continuation
        }
    }

    private func resumeWaiters() {
        let pending = waiters
        waiters.removeAll()
        for waiter in pending.values {
            waiter.resume()
        }
    }

    private func failWaiters(_ error: Error) {
        let pending = waiters
        waiters.removeAll()
        for waiter in pending.values {
            waiter.resume(throwing: error)
        }
    }

    private func receiveNext() async throws {
        let frame: WebSocketFrame?
        do {
            frame = try await transport.receive()
        } catch {
            try core.dispatch(command: .socketClosed(reason: ""))
            try await applyPending()
            throw error
        }
        guard let frame else {
            try core.dispatch(command: .socketClosed(reason: ""))
            try await applyPending()
            return
        }
        switch frame {
        case .text(let text):
            try core.dispatch(command: .socketText(text: text))
        case .binary(let data):
            try core.dispatch(command: .socketBinary(bytes: data))
        }
        try await applyPending()
    }

    private func applyPending() async throws {
        let events = core.poll(nowMs: nowMs())
        for event in events {
            switch event {
            case .dial(let url, let headers):
                guard let parsed = URL(string: url) else {
                    throw MizarError(code: "BAD_AUTHORITY", message: "cannot dial \(url)", retryable: false)
                }
                let punch = parsed.scheme == "mizar-net"
                if punch != !spec.endpointId.isEmpty {
                    throw MizarError(
                        code: "P2P_TICKET_INVALID",
                        message: "the ticket could not be used",
                        retryable: false,
                    )
                }
                var http: [String: String] = [:]
                http.reserveCapacity(headers.count)
                for header in headers {
                    http[header.name] = header.value
                }
                try await transport.connect(url: parsed, headers: http)
                startPumpIfNeeded()
            case .outbound(let text):
                try await transport.send(text: text)
            case .hangup:
                await transport.close()
            case .linkFailed(let code, let message):
                throw MizarError(code: code, message: message, retryable: false)
            case .snapshot, .approval, .question, .platformRequest:
                break
            }
        }
    }

    private func jsonValue(_ json: String) -> JSONValue? {
        if json == "null" { return nil }
        return try? JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
    }

    private func nowMs() -> UInt64 {
        let elapsed = Date().timeIntervalSince(started)
        return UInt64(max(0, elapsed) * 1_000)
    }
}
