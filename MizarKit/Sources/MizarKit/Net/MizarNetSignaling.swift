//
//  MizarNetSignaling.swift
//  MizarKit
//
//  What two endpoints say to each other before they can talk directly.
//
//  Hole punching needs a side channel: the two peers must learn each other's
//  candidate addresses and agree on *when* to start sending, or the packets
//  cross in flight and both NATs drop them. That side channel is signaling,
//  and it is deliberately the only part of MizarNet that needs a server.
//
//  For DSH-Mizar the server already exists. The relay holds a long-lived
//  connection to the computer (the tunnel) and one to the phone (the bridged
//  room socket), and the room id is derived from the same token both ends
//  already present — so signaling rides the relay, addressed by room, and
//  costs one new frame type. That is why this file defines a *transport
//  protocol* rather than a relay client: the kernel does not care what
//  carries the bytes, only that they arrive in order.
//
//  The messages are small by construction — a hello is a key id plus a
//  handful of candidates, a few kilobytes at most — because they share the
//  relay's frame budget with the Mizar protocol itself.
//

import Foundation

/// One endpoint's announcement of itself.
public struct MizarNetHello: Sendable, Equatable, Codable {
    /// The announcing endpoint's id.
    public let endpointId: String
    /// The addresses it can be reached on, best first.
    public let candidates: [MizarNetCandidate]
    /// The pairing token, when the phone is the one announcing itself.
    ///
    /// The desktop's signal endpoint sits on the machine's whole network, so a
    /// channel that has not said who it is must not be told where this one is:
    /// the phone presents the same device token the Mizar handshake uses, and
    /// the desktop stays silent until it verifies. The desktop's own hello
    /// carries no token — by then the phone has already proved it belongs.
    public let token: String?

    public init(endpointId: String, candidates: [MizarNetCandidate], token: String? = nil) {
        self.endpointId = endpointId
        self.candidates = candidates
        self.token = token
    }
}

/// A signaling message.
///
/// The envelope is `{"v":1,"type":...}`; `v` mismatches are dropped by the
/// decoder's caller, the same tolerance the Mizar protocol itself has for
/// unknown frames. Adding a variant later is additive.
public enum MizarNetSignal: Sendable, Equatable {
    /// "I am this key, and here is where I am."
    case hello(MizarNetHello)
    /// "Here are more places I am." Sent after the hello when a STUN answer
    /// or a network change produces addresses the peer does not have yet.
    case candidates([MizarNetCandidate])
    /// "I am going away." Best-effort; a dead peer says nothing at all.
    case bye(reason: String)

    /// The signaling format version.
    public static let version = 1
}

extension MizarNetSignal {
    fileprivate var wireValue: SignalMessageInfo {
        switch self {
        case .hello(let hello):
            return .hello(
                endpointId: hello.endpointId,
                candidates: hello.candidates.map { candidate in
                    CandidateInfo(
                        kind: candidate.kind.ffiKind,
                        address: candidate.address,
                        port: candidate.port,
                        priority: Int64(candidate.priority),
                    )
                },
                token: hello.token,
            )
        case .candidates(let candidates):
            return .candidates(candidates: candidates.map { candidate in
                CandidateInfo(
                    kind: candidate.kind.ffiKind,
                    address: candidate.address,
                    port: candidate.port,
                    priority: Int64(candidate.priority),
                )
            })
        case .bye(let reason):
            return .bye(reason: reason)
        }
    }

    fileprivate init(wireValue: SignalMessageInfo) {
        switch wireValue {
        case let .hello(endpointId, candidates, token):
            let decoded = candidates.compactMap(MizarNetCandidate.init(info:))
            self = .hello(MizarNetHello(endpointId: endpointId, candidates: decoded, token: token))
        case let .candidates(candidates):
            self = .candidates(candidates.compactMap(MizarNetCandidate.init(info:)))
        case let .bye(reason):
            self = .bye(reason: reason)
        }
    }
}

private extension MizarNetCandidate {
    init?(info: CandidateInfo) {
        guard let kind = Kind(ffiKind: info.kind) else { return nil }
        self.init(
            kind: kind,
            address: info.address,
            port: info.port,
            wirePriority: Int(info.priority),
        )
    }
}

/// The JSON text form used on the wire, encoded and decoded by Mizar-Core.
enum MizarNetSignalingJSON {
    static func encode(_ signal: MizarNetSignal) throws -> String {
        CoreHandle().mizarNetSignalEncode(message: signal.wireValue)
    }

    static func decode(_ text: String) throws -> MizarNetSignal {
        do {
            return MizarNetSignal(wireValue: try CoreHandle().mizarNetSignalDecode(text: text))
        } catch {
            throw MizarNetError.signalingFailed(reason: "the signal frame could not be decoded")
        }
    }
}

/// Whatever carries signaling bytes.
///
/// One consumer by design: ``MizarNetConnection`` drains the stream. An
/// `AsyncStream` has a single iterator, which is exactly the ownership the
/// kernel wants — the connection owns the signaling channel for its lifetime.
public protocol MizarNetSignalingTransport: Sendable {
    /// Send one signal.
    func send(_ signal: MizarNetSignal) async throws
    /// The signals arriving from the peer.
    func signals() -> AsyncStream<MizarNetSignal>
    /// Close the channel.
    func close() async
}

/// Signaling over any ``WebSocketTransport``.
///
/// The relay's signal endpoint (a room-scoped WebSocket that forwards opaque
/// frames to the other side) is not deployed yet, so this actor takes the
/// socket as a parameter rather than building one: it is testable against the
/// scripted stub today, and wiring it to `URLSessionWebSocketTransport` when
/// the relay ships is a two-line change at the call site.
///
/// The pump task exists because a `WebSocketTransport` answers one frame per
/// `receive()` call while the kernel wants a stream; this actor is the
/// adapter between the two shapes.
public actor WebSocketSignalingTransport: MizarNetSignalingTransport {
    private let socket: any WebSocketTransport
    /// The stream is a constant, so handing it out crosses no isolation
    /// boundary: `signals()` is `nonisolated` for exactly that reason.
    private nonisolated let stream: AsyncStream<MizarNetSignal>
    private let continuation: AsyncStream<MizarNetSignal>.Continuation
    private var pump: Task<Void, Never>?
    private var closed = false

    /// Wrap a socket.
    /// - Parameter socket: the (not yet connected) socket to carry signals.
    public init(socket: any WebSocketTransport) {
        self.socket = socket
        let made = AsyncStream<MizarNetSignal>.makeStream(of: MizarNetSignal.self, bufferingPolicy: .unbounded)
        self.stream = made.stream
        self.continuation = made.continuation
    }

    /// Connect the underlying socket and start pumping frames into signals.
    public func open(url: URL, headers: [String: String] = [:]) async throws {
        guard pump == nil, !closed else { return }
        try await socket.connect(url: url, headers: headers)
        let socket = self.socket
        let continuation = self.continuation
        pump = Task.detached {
            while !Task.isCancelled {
                let text: String
                do {
                    guard let frame = try await socket.receive() else { break }
                    // Signaling is JSON only; a binary frame on this channel is
                    // not part of the protocol and is skipped rather than
                    // decoded as text.
                    guard case .text(let body) = frame else { continue }
                    text = body
                } catch {
                    // A transport failure ends the channel: there is no
                    // reconnect here because the *connection* owns retry
                    // policy, and a signaling channel that silently skips
                    // messages is worse than one that reports itself gone.
                    break
                }
                if let signal = try? MizarNetSignalingJSON.decode(text) {
                    continuation.yield(signal)
                }
                // An undecodable frame is dropped, not fatal: the relay may
                // one day multiplex other traffic on the same socket.
            }
            continuation.finish()
        }
    }

    public func send(_ signal: MizarNetSignal) async throws {
        guard !closed else {
            throw MizarNetError.signalingFailed(reason: "the channel is closed")
        }
        try await socket.send(text: try MizarNetSignalingJSON.encode(signal))
    }

    public nonisolated func signals() -> AsyncStream<MizarNetSignal> {
        stream
    }

    public func close() async {
        guard !closed else { return }
        closed = true
        pump?.cancel()
        pump = nil
        await socket.close()
        continuation.finish()
    }
}
