import Foundation

/// A socket that can ask the host for one answer.
///
/// `MizarConnection` is the Swift pump. The app's Rust-backed link conforms to
/// the same calls, so a convenience such as `sessionNarrative` has one body.
public protocol MizarCalling: Sendable {
    func request(_ type: String, payload: JSONValue?) async throws -> JSONValue?

    func call<Result: Decodable & Sendable>(
        _ method: String,
        payload: JSONValue?,
        as type: Result.Type,
    ) async throws -> Result
}

extension MizarConnection: MizarCalling {}

public extension MizarCalling {
    func request(_ type: String) async throws -> JSONValue? {
        try await request(type, payload: nil)
    }

    func call<Result: Decodable & Sendable>(
        _ method: String,
        as type: Result.Type,
    ) async throws -> Result {
        try await call(method, payload: nil, as: type)
    }

    /// The process snapshot for one session.
    ///
    /// Open and reconnect call this once. Live changes arrive as
    /// `narrative.update` and `narrative.answer` rather than a poll.
    func sessionNarrative(sessionId: String) async throws -> SessionNarrativeSnapshot {
        try await call(
            "session.narrative",
            payload: .object(["sessionId": .string(sessionId)]),
            as: SessionNarrativeSnapshot.self,
        )
    }
}
