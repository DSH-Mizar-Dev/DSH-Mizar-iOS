import Foundation
import MizarKit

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

    /// Ask the pump to connect, then perform the dial and writes it queued.
    func open(authority: String, token: String) async throws {
        try core.dispatch(command: .connect(authority: authority, token: token))
        try await applyPending()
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
            case .dial(let url):
                guard let parsed = URL(string: url) else {
                    throw MizarError(code: "BAD_AUTHORITY", message: "cannot dial \(url)", retryable: false)
                }
                try await transport.connect(url: parsed, headers: [:])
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
