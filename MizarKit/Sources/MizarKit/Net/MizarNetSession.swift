//
//  MizarNetSession.swift
//  MizarKit
//
//  One session: a reliable, ordered, message-preserving channel over the
//  shared UDP socket.
//
//  The packet state machine — per-packet AEAD, ack-based reliability,
//  reordering, retransmits, keepalives and idle health — lives in Mizar-Core
//  (`PunchSessionCore`). This actor owns the socket, timers and delivery
//  continuations.
//

import CryptoKit
import Foundation

/// Which side of the handshake a session was built from. Decides key
/// direction, nothing else.
enum MizarNetSessionRole: Sendable {
    case dialer
    case acceptor
}

/// One session on the engine's socket.
public actor MizarNetSession: MizarNetStream {
    public nonisolated let pathKind: MizarNetPathKind = .p2p

    /// The connection id this session multiplexes under.
    public nonisolated let connectionId: UInt64
    /// The far endpoint's identity.
    public nonisolated let remoteEndpointId: String
    /// This side's ephemeral public key — what a ServerHello answers with,
    /// and what the far side agreed against.
    public nonisolated let localEphemeralPublicKey: Data
    /// Whether this session was started by a punch of ours rather than by a
    /// hello we received. The engine's reconcile uses it to pick the
    /// session the dialer's punch started — a rule both sides of a
    /// simultaneous open can compute without negotiating.
    public nonisolated let fromOwnPunch: Bool

    private let socket: any MizarNetDatagramSocket
    private let remote: MizarNetSocketAddress
    private let onClose: @Sendable (UInt64) async -> Void
    private let core: PunchSessionCore
    private let clockOrigin: ContinuousClock.Instant

    // Delivery.
    private var queued: [Data] = []
    private var waiters: [CheckedContinuation<Data?, Never>] = []

    private var closed = false
    private var timers: [Task<Void, Never>] = []

    /// Build a session from a completed handshake.
    ///
    /// - Throws: ``MizarNetError/handshakeFailed(reason:)`` when the far
    ///   ephemeral key cannot be parsed — the caller has already verified
    ///   the signature by this point, so this is a malformed-key failure,
    ///   not a trust failure.
    init(
        role: MizarNetSessionRole,
        connectionId: UInt64,
        remote: MizarNetSocketAddress,
        remoteEndpointId: String,
        localEphemeral: Curve25519.KeyAgreement.PrivateKey,
        remoteEphemeralPublicKey: Data,
        localEndpointId: String,
        socket: any MizarNetDatagramSocket,
        policy: MizarNetPathPolicy,
        fromOwnPunch: Bool,
        onClose: @escaping @Sendable (UInt64) async -> Void,
    ) throws {
        self.connectionId = connectionId
        self.remote = remote
        self.remoteEndpointId = remoteEndpointId
        self.localEphemeralPublicKey = localEphemeral.publicKey.rawRepresentation
        self.fromOwnPunch = fromOwnPunch
        self.socket = socket
        self.onClose = onClose
        self.clockOrigin = ContinuousClock.now
        let openInfo = PunchSessionOpenInfo(
            role: role == .dialer ? .dialer : .acceptor,
            connectionId: connectionId,
            localEndpointId: localEndpointId,
            remoteEndpointId: remoteEndpointId,
            localEphemeralSecret: localEphemeral.rawRepresentation,
            remoteEphemeralPublic: remoteEphemeralPublicKey,
            nowMs: 0,
            fromOwnPunch: fromOwnPunch,
            chunkBytes: UInt32(clamping: policy.streamChunkBytes),
            keepaliveMs: Self.milliseconds(policy.keepaliveInterval),
        )
        do {
            self.core = try PunchSessionCore.open(config: openInfo)
        } catch {
            throw MizarNetError.handshakeFailed(reason: "the remote ephemeral key is not usable")
        }
    }

    /// Start the session's timers.
    ///
    /// Separate from `init` because an actor initialiser is a nonisolated
    /// context: the engine calls this the moment the session exists, before
    /// anything can send or receive on it, which is early enough that no
    /// packet can arrive at a session whose ack timer is not running yet.
    func activate() {
        startTimers()
    }

    // MARK: - Sending

    /// Send one message.
    public func send(_ data: Data) async throws {
        guard !closed else { throw MizarNetError.streamClosed }
        do {
            try core.send(payload: data, nowMs: nowMs())
        } catch {
            throw MizarNetError.streamClosed
        }
        try await drainOutbound(strict: true)
    }

    // MARK: - Receiving

    /// Await the next message.
    ///
    /// - Returns: the message, or `nil` when the peer closed the session.
    public func receive() async throws -> Data? {
        if !queued.isEmpty { return queued.removeFirst() }
        if closed { return nil }
        return await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    /// One datagram from the engine's receive loop. The loop is sequential,
    /// which is what keeps packet order intact.
    func receiveDatagram(_ data: Data) async {
        guard !closed else { return }
        core.receiveDatagram(data: data, nowMs: nowMs())
        try? await drainOutbound(strict: false)
        while let message = core.popMessage() {
            deliver(message)
        }
        if core.isClosed() {
            await finishClosed()
        }
    }

    private func deliver(_ message: Data) {
        if let waiter = waiters.first {
            waiters.removeFirst()
            waiter.resume(returning: message)
        } else {
            queued.append(message)
        }
    }

    // MARK: - Timers

    private func startTimers() {
        timers.append(Task.detached { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(25))
                if Task.isCancelled { break }
                guard let self else { return }
                await self.tick()
            }
        })
    }

    private func tick() async {
        guard !closed else { return }
        core.tick(nowMs: nowMs())
        try? await drainOutbound(strict: false)
        while let message = core.popMessage() {
            deliver(message)
        }
        if core.isClosed() {
            await finishClosed()
        }
    }

    private func drainOutbound(strict: Bool) async throws {
        for packet in core.drainOutbound() {
            do {
                try await socket.send(packet, to: remote)
            } catch {
                if strict { throw error }
            }
        }
    }

    private func nowMs() -> UInt64 {
        let duration = clockOrigin.duration(to: ContinuousClock.now)
        let seconds = max(0, duration.components.seconds)
        let attoseconds = max(0, duration.components.attoseconds)
        return UInt64(seconds) * 1_000
            + UInt64(attoseconds / 1_000_000_000_000_000)
    }

    private static func milliseconds(_ duration: Duration) -> UInt64 {
        let seconds = max(0, duration.components.seconds)
        let attoseconds = max(0, duration.components.attoseconds)
        return UInt64(seconds) * 1_000
            + UInt64(attoseconds / 1_000_000_000_000_000)
    }

    // MARK: - Health and close

    /// The session's read on itself.
    func health() -> MizarNetHealth {
        switch core.health() {
        case .unknown:
            return .unknown
        case let .healthy(rttMs):
            return .healthy(rttMilliseconds: Int(rttMs))
        case let .degraded(rttMs, lossPercent):
            return .degraded(
                rttMilliseconds: Int(rttMs),
                lossPercent: Int(lossPercent),
            )
        }
    }

    /// Close the session: say so on the wire, stop the timers, and let the
    /// engine drop its reference.
    public func close() async {
        guard !closed else { return }
        if !core.isClosed() {
            core.close()
        }
        try? await drainOutbound(strict: false)
        await finishClosed()
    }

    private func finishClosed() async {
        guard !closed else { return }
        closed = true
        for timer in timers { timer.cancel() }
        timers.removeAll()
        for waiter in waiters {
            waiter.resume(returning: nil)
        }
        waiters.removeAll()
        queued.removeAll()
        await onClose(connectionId)
    }
}
