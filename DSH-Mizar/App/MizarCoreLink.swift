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
}

/// The shell side of the Rust connection pump.
///
/// The pump chooses the URL and the frames. This actor only opens the socket
/// and carries bytes. `AppModel` does not call it yet.
actor MizarCoreLink {
    private let core = CoreHandle()
    private let transport: URLSessionWebSocketTransport
    private let started = Date()

    init(timeout: TimeInterval = 20) {
        transport = URLSessionWebSocketTransport(timeout: timeout)
    }

    /// Dial a direct host and wait until it welcomes this phone.
    func open(authority: String, token: String) async throws -> String {
        try await open(MizarLinkOpen(authority: authority, token: token))
    }

    /// Dial the route in `spec` and return the welcome JSON.
    func open(_ spec: MizarLinkOpen) async throws -> String {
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
        ))
        try await applyPending()
        while core.welcomeJson().isEmpty {
            try await receiveNext()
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

    /// Close the pump and the socket it opened.
    func close() async {
        core.closeLink()
        try? await applyPending()
    }

    /// Send one request and wait until the host answers.
    ///
    /// An empty payload omits the JSON body. The result is JSON text, or `null`.
    func call(method: String, payloadJSON: String = "") async throws -> String {
        let id = try core.beginCall(method: method, payloadJson: payloadJSON)
        try await applyPending()
        while true {
            switch core.takeCall(id: id) {
            case .pending:
                try await receiveNext()
            case .ready(let json):
                return json
            case .failed(let code, let message):
                throw MizarError(code: code, message: message, retryable: false)
            }
        }
    }

    /// Read one socket frame into the pump and perform whatever it queues next.
    func receiveNext() async throws {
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
                var http: [String: String] = [:]
                http.reserveCapacity(headers.count)
                for header in headers {
                    http[header.name] = header.value
                }
                try await transport.connect(url: parsed, headers: http)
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

    private func nowMs() -> UInt64 {
        let elapsed = Date().timeIntervalSince(started)
        return UInt64(max(0, elapsed) * 1_000)
    }
}
