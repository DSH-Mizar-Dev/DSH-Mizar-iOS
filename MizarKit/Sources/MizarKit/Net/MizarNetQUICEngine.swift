//
//  MizarNetQUICEngine.swift
//  MizarKit
//
//  The engine's platform adapter: one UDP socket, its receive loop, and a
//  small pump that moves datagrams and clock ticks into `PunchEngineCore`.
//  Candidate gathering, STUN, hello signing/verification, punching,
//  simultaneous-open reconciliation, session reliability and health all live
//  in Mizar-Core.
//

import Foundation
import Security

/// The production engine.
public actor MizarNetQUICEngine: MizarNetEngine {
    public nonisolated let identity: MizarNetIdentity

    private let policy: MizarNetPathPolicy
    private let stunServers: [String]
    private let injectedSocket: (any MizarNetDatagramSocket)?
    private let portMappingOptions: MizarNetPortMappingService.Options?
    private let injectedMapper: (any MizarNetPortMapper)?

    private let incoming: AsyncStream<any MizarNetStream>
    private let incomingContinuation: AsyncStream<any MizarNetStream>.Continuation

    private let core: PunchEngineCore
    private let clockOrigin: ContinuousClock.Instant
    private var socket: (any MizarNetDatagramSocket)?
    private var started = false
    private var receiveTask: Task<Void, Never>?
    private var pumpTask: Task<Void, Never>?

    private var activeDial = false
    private var completedDial: Result<UInt64, MizarNetError>?
    private var offeredCandidates: [MizarNetCandidate] = []
    private var prefetchedClientHelloIds: Set<UInt64> = []
    private var boundAddress: (ip: String, port: UInt16)?
    private var known: Set<UInt64> = []
    private var closedStreams: Set<UInt64> = []
    private var streamQueues: [UInt64: [Data]] = [:]
    private var streamWaiters: [UInt64: [CheckedContinuation<Data?, Never>]] = [:]

    private var mapper: (any MizarNetPortMapper)?
    private var mappingTask: Task<Void, Never>?
    private var intent: MizarNetIntent?
    private var resolvedSTUNServers: [HostPortInfo] = []

    /// The STUN server tried when none are configured.
    public static let defaultSTUNServers = [
        "dshmizar.shirazu-nagisa.com:3478",
    ]

    /// An engine.
    ///
    /// - Parameters:
    ///   - identity: this endpoint's identity.
    ///   - policy: the numbers.
    ///   - stunServers: `host:port` of the STUN servers to ask, in order.
    ///     Empty means host candidates only — a LAN-only configuration.
    ///   - socket: a socket to use instead of binding a fresh one. The NAT
    ///     matrix lab injects a simulated NAT here; production passes
    ///     nothing and gets a bound UDP socket.
    public init(
        identity: MizarNetIdentity,
        policy: MizarNetPathPolicy = .standard,
        stunServers: [String] = MizarNetQUICEngine.defaultSTUNServers,
        socket: (any MizarNetDatagramSocket)? = nil,
        portMapping: MizarNetPortMappingService.Options? = nil,
        portMapper: (any MizarNetPortMapper)? = nil,
    ) throws {
        self.identity = identity
        self.policy = policy
        self.stunServers = stunServers
        self.injectedSocket = socket
        self.portMappingOptions = portMapping
        self.injectedMapper = portMapper
        self.core = try identity.makeEngineCore(policy: policy)
        self.clockOrigin = ContinuousClock.now
        let made = AsyncStream<any MizarNetStream>.makeStream(of: (any MizarNetStream).self, bufferingPolicy: .unbounded)
        self.incoming = made.stream
        self.incomingContinuation = made.continuation
    }

    // MARK: - Lifecycle

    public func start() async throws {
        guard !started else { return }
        let socket = injectedSocket ?? MizarNetUDPSocket()
        try await socket.bind(port: nil)
        self.socket = socket
        do {
            if let local = await socket.localAddress {
                boundAddress = (local.ip, local.port)
                core.setLocalAddress(ip: local.ip, port: local.port)
            }
            resolvedSTUNServers = await resolveSTUNServers()
            core.setStunServers(servers: resolvedSTUNServers)
            let hosts = MizarNetUDPSocket.hostAddresses()
            // The acceptor may answer a hello before any Swift call pushes a
            // per-dial secret. Seed one here so the kernel never has to fall
            // back to its deterministic counter.
            try pushEphemeralSecret()
            try pushRandomSTUNTransactions(count: resolvedSTUNServers.count)
            try core.start(nowMs: nowMs(), hosts: hosts)
        } catch {
            await socket.close()
            self.socket = nil
            boundAddress = nil
            throw Self.mapEngineError(error)
        }
        started = true
        startReceiveLoop()
        startPump()
        await waitForSTUNGathering()
        await adoptPortMappingIfConfigured()
    }

    public func shutdown() async {
        started = false
        mappingTask?.cancel()
        mappingTask = nil
        if let mapper {
            await mapper.remove()
            await mapper.close()
            self.mapper = nil
        }
        receiveTask?.cancel()
        receiveTask = nil
        pumpTask?.cancel()
        pumpTask = nil
        activeDial = false
        completedDial = nil
        offeredCandidates.removeAll()
        prefetchedClientHelloIds.removeAll()
        boundAddress = nil
        intent = nil
        for connectionId in Array(known) {
            finishStream(connectionId)
        }
        known.removeAll()
        closedStreams.removeAll()
        streamQueues.removeAll()
        streamWaiters.removeAll()
        core.shutdown()
        await drainOutbound()
        await socket?.close()
        socket = nil
    }

    // MARK: - MizarNetEngine

    public func dial(ticket: MizarNetTicket, timeout: Duration) async throws -> any MizarNetStream {
        guard started, socket != nil else { throw MizarNetError.engineNotStarted }
        if activeDial { throw MizarNetError.dialInFlight }
        activeDial = true
        completedDial = nil
        defer {
            activeDial = false
            completedDial = nil
        }
        do {
            try pushRandomEntropy()
        } catch {
            throw Self.mapEngineError(error)
        }
        let hints = ticket.direct.compactMap(Self.parseHostPort)
        let timeoutMs = max(1, Self.milliseconds(timeout))
        do {
            if let existing = try core.beginDial(
                nowMs: nowMs(),
                endpointId: ticket.endpointId,
                hints: hints,
                timeoutMs: timeoutMs,
            ) {
                return registerStream(existing)
            }
        } catch {
            throw Self.mapEngineError(error)
        }
        let deadline = ContinuousClock.now.advanced(by: timeout + .milliseconds(500))
        while true {
            if let outcome = completedDial {
                completedDial = nil
                switch outcome {
                case .success(let connectionId):
                    return registerStream(connectionId)
                case .failure(let error):
                    throw error
                }
            }
            if Task.isCancelled {
                try releaseCoreDial()
                throw MizarNetError.dialTimeout(path: .p2p)
            }
            if ContinuousClock.now >= deadline {
                try releaseCoreDial()
                throw MizarNetError.dialTimeout(path: .p2p)
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    public func incomingStreams() async -> AsyncStream<any MizarNetStream> {
        incoming
    }

    public func localCandidates() async -> [MizarNetCandidate] {
        core.localCandidates().compactMap(MizarNetCandidate.init(info:))
    }

    public func offerCandidates(_ candidates: [MizarNetCandidate]) async {
        for candidate in candidates where !offeredCandidates.contains(candidate) {
            if offeredCandidates.count >= 32 { break }
            offeredCandidates.append(candidate)
        }
        do {
            try pushRandomEntropy()
        } catch {
            // Do not let the kernel build a deterministic hello when the
            // platform random source is unavailable.
            return
        }
        core.offerCandidates(
            nowMs: nowMs(),
            candidates: Self.ffiCandidates(candidates),
        )
    }

    public func networkChanged() async {
        guard started else { return }
        // STUN is best-effort here and the protocol method cannot throw; the
        // kernel's fallback transaction counter still lets the gather run.
        _ = try? pushRandomSTUNTransactions(count: resolvedSTUNServers.count)
        core.networkChanged(nowMs: nowMs(), hosts: MizarNetUDPSocket.hostAddresses())
    }

    public func health() async -> MizarNetHealth {
        switch core.health() {
        case .unknown: return .unknown
        case .healthy(let rtt): return .healthy(rttMilliseconds: Int(rtt))
        case .degraded(let rtt, let loss): return .degraded(rttMilliseconds: Int(rtt), lossPercent: Int(loss))
        }
    }

    public func noteIntent(_ intent: MizarNetIntent) async {
        self.intent = intent
        core.noteIntent(intent: intent == .dial ? .dial : .accept)
    }

    // MARK: - Pump

    private func startReceiveLoop() {
        receiveTask?.cancel()
        guard let socket else { return }
        receiveTask = Task.detached { [weak self] in
            for await datagram in socket.events {
                guard let self else { return }
                await self.handleDatagram(datagram)
            }
        }
    }

    private func handleDatagram(_ datagram: MizarNetDatagram) async {
        if let header = MizarNetPunchPacket.parseHeader(datagram.data),
           header.type == .clientHello,
           !known.contains(header.connectionId),
           prefetchedClientHelloIds.insert(header.connectionId).inserted {
            if prefetchedClientHelloIds.count > 64 {
                prefetchedClientHelloIds.removeAll()
            }
            do {
                try pushEphemeralSecret()
            } catch {
                // Never answer a hello with a deterministic fallback secret;
                // dropping this datagram lets the peer retry.
                return
            }
        }
        core.pushInbound(
            nowMs: nowMs(),
            ip: datagram.from.ip,
            port: datagram.from.port,
            bytes: datagram.data,
        )
        await drainOutbound()
        deliverSessionOutput()
    }

    private func startPump() {
        pumpTask?.cancel()
        pumpTask = Task.detached { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(10))
                if Task.isCancelled { break }
                guard let self else { return }
                await self.pump()
            }
        }
    }

    private func pump() async {
        guard started else { return }
        core.poll(nowMs: nowMs())
        await drainOutbound()
        if let outcome = core.takeOutcome() {
            // The dial owns the active slot until it consumes the result.
            // Clearing `activeDial` here let a second dial start and wipe
            // `completedDial` before the first one woke up.
            if activeDial, completedDial == nil {
                switch outcome {
                case .connected(let connectionId):
                    completedDial = .success(connectionId)
                case .failed(let message):
                    completedDial = .failure(Self.error(for: message))
                }
            }
        }
        while let connectionId = core.takeIncoming() {
            prefetchedClientHelloIds.remove(connectionId)
            known.insert(connectionId)
            closedStreams.remove(connectionId)
            incomingContinuation.yield(EngineStream(engine: self, connectionId: connectionId))
        }
        deliverSessionOutput()
    }

    private func deliverSessionOutput() {
        for connectionId in known {
            while let data = core.popMessage(connectionId: connectionId) {
                deliver(data, to: connectionId)
            }
            if !closedStreams.contains(connectionId),
               core.sessionIsClosed(connectionId: connectionId) {
                finishStream(connectionId)
            }
        }
    }

    private func drainOutbound() async {
        guard let socket else { return }
        for datagram in core.drainOutbound() {
            let address = MizarNetSocketAddress(ip: datagram.ip, port: datagram.port)
            try? await socket.send(datagram.bytes, to: address)
        }
    }

    private func waitForSTUNGathering() async {
        guard !resolvedSTUNServers.isEmpty else { return }
        let deadline = ContinuousClock.now.advanced(by: policy.stunBudget + .milliseconds(200))
        while core.gathering(nowMs: nowMs()), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(5))
            if Task.isCancelled { return }
        }
    }

    // MARK: - Streams

    private struct EngineStream: MizarNetStream {
        let engine: MizarNetQUICEngine
        let connectionId: UInt64
        var pathKind: MizarNetPathKind { .p2p }

        func send(_ data: Data) async throws {
            try await engine.sendStream(connectionId, data)
        }

        func receive() async throws -> Data? {
            await engine.receiveStream(connectionId)
        }

        func close() async {
            await engine.closeStream(connectionId)
        }
    }

    private func registerStream(_ connectionId: UInt64) -> any MizarNetStream {
        known.insert(connectionId)
        closedStreams.remove(connectionId)
        return EngineStream(engine: self, connectionId: connectionId)
    }

    private func sendStream(_ connectionId: UInt64, _ data: Data) async throws {
        guard !closedStreams.contains(connectionId) else { throw MizarNetError.streamClosed }
        do {
            try core.send(connectionId: connectionId, bytes: data, nowMs: nowMs())
        } catch {
            finishStream(connectionId)
            throw MizarNetError.streamClosed
        }
        await drainOutbound()
    }

    private func receiveStream(_ connectionId: UInt64) async -> Data? {
        if var queue = streamQueues[connectionId], !queue.isEmpty {
            let first = queue.removeFirst()
            streamQueues[connectionId] = queue
            return first
        }
        if closedStreams.contains(connectionId) {
            return nil
        }
        if known.contains(connectionId), core.sessionIsClosed(connectionId: connectionId) {
            finishStream(connectionId)
            return nil
        }
        return await withCheckedContinuation { continuation in
            streamWaiters[connectionId, default: []].append(continuation)
        }
    }

    private func closeStream(_ connectionId: UInt64) async {
        guard !closedStreams.contains(connectionId) else { return }
        if known.contains(connectionId), !core.sessionIsClosed(connectionId: connectionId) {
            core.closeSession(connectionId: connectionId)
            await drainOutbound()
        }
        finishStream(connectionId)
    }

    private func deliver(_ data: Data, to connectionId: UInt64) {
        if var waiters = streamWaiters[connectionId], !waiters.isEmpty {
            let waiter = waiters.removeFirst()
            streamWaiters[connectionId] = waiters
            waiter.resume(returning: data)
        } else {
            streamQueues[connectionId, default: []].append(data)
        }
    }

    private func finishStream(_ connectionId: UInt64) {
        guard closedStreams.insert(connectionId).inserted else { return }
        known.remove(connectionId)
        if let waiters = streamWaiters.removeValue(forKey: connectionId) {
            for waiter in waiters { waiter.resume(returning: nil) }
        }
        streamQueues.removeValue(forKey: connectionId)
    }

    // MARK: - Port mapping

    private func adoptPortMappingIfConfigured() async {
        let candidate: (any MizarNetPortMapper)?
        if let injectedMapper {
            candidate = injectedMapper
        } else {
            candidate = await openConfiguredMapper()
        }
        guard let candidate else { return }
        await adopt(candidate)
    }

    private func openConfiguredMapper() async -> (any MizarNetPortMapper)? {
        guard let options = portMappingOptions, let socket else { return nil }
        let port = await socket.localAddress?.port ?? 0
        guard port != 0 else { return nil }
        return await MizarNetPortMappingService.open(port: port, options: options)
    }

    private func adopt(_ mapper: any MizarNetPortMapper) async {
        let reflexive = core.localCandidates().first { $0.kind == .serverReflexive }
        guard reflexive != nil else {
            await mapper.remove()
            await mapper.close()
            return
        }
        var mapping = await mapper.current()
        if mapping == nil {
            guard let socketPort = await socket?.localAddress?.port else { return }
            mapping = try? await mapper.map(
                port: socketPort,
                lifetimeSeconds: portMappingOptions?.lifetimeSeconds ?? 0,
            )
        }
        guard let mapping else {
            await mapper.close()
            return
        }
        self.mapper = mapper
        _ = core.notePortMapping(
            nowMs: nowMs(),
            mapping: PortMappingInfo(
                externalPort: mapping.externalPort,
                lifetimeSeconds: mapping.lifetimeSeconds,
            ),
        )
        guard mapping.lifetimeSeconds > 0 else { return }
        let interval = max(1, Int(mapping.lifetimeSeconds / 2))
        mappingTask = Task.detached { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(interval))
                if Task.isCancelled { break }
                await self?.renewMapping()
            }
        }
    }

    private func renewMapping() async {
        guard let mapper else { return }
        guard let renewed = try? await mapper.renew() else {
            mappingTask?.cancel()
            mappingTask = nil
            core.noteMappingFailed()
            return
        }
        core.noteMappingRenewed(
            nowMs: nowMs(),
            mapping: PortMappingInfo(
                externalPort: renewed.externalPort,
                lifetimeSeconds: renewed.lifetimeSeconds,
            ),
        )
    }

    // MARK: - Helpers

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

    private static func parseHostPort(_ text: String) -> HostPortInfo? {
        let parts = text.split(separator: ":", maxSplits: 1)
        guard parts.count == 2, let port = UInt16(parts[1]) else { return nil }
        return HostPortInfo(ip: String(parts[0]), port: port)
    }

    /// The kernel FFI reports dial failures as text. These are the exact
    /// strings `map_engine_error`/`engine_error_message` in Mizar-Core emit;
    /// keep the mapping on whole values rather than matching substrings.
    private enum CoreMessage {
        static let notStarted = "the punch engine is not started"
        static let inFlight = "a dial is already in flight"
        static let timedOut = "the dial timed out"
        static let noCandidates = "no candidate addresses to dial"
        static let badSignature = "the far signature did not verify"
    }

    private static func error(for message: String) -> MizarNetError {
        switch message {
        case CoreMessage.timedOut:
            return .dialTimeout(path: .p2p)
        case CoreMessage.noCandidates:
            return .punchFailed(reason: message)
        case CoreMessage.badSignature:
            return .handshakeFailed(reason: message)
        case CoreMessage.inFlight:
            return .dialInFlight
        case CoreMessage.notStarted:
            return .engineNotStarted
        default:
            return .punchFailed(reason: message)
        }
    }

    private static func mapEngineError(_ error: any Error) -> MizarNetError {
        if let net = error as? MizarNetError { return net }
        if let ffi = error as? FfiError {
            switch ffi {
            case .NotOpen: return .engineNotStarted
            default: return .punchFailed(reason: "the punch could not start")
            }
        }
        return .punchFailed(reason: "the punch could not start")
    }

    private func resolveSTUNServers() async -> [HostPortInfo] {
        var resolved: [HostPortInfo] = []
        for server in stunServers {
            guard let address = await MizarNetUDPSocket.resolve(server) else { continue }
            resolved.append(HostPortInfo(ip: address.ip, port: address.port))
        }
        return resolved
    }

    private func randomData(_ count: Int) throws -> Data {
        var data = Data(count: count)
        let status = data.withUnsafeMutableBytes { buffer in
            SecRandomCopyBytes(kSecRandomDefault, count, buffer.baseAddress!)
        }
        guard status == errSecSuccess else {
            throw MizarNetError.cryptoFailed(
                reason: "the system random source failed (\(status))",
            )
        }
        return data
    }

    private func pushEphemeralSecret() throws {
        let secret = try randomData(32)
        do {
            try core.pushEphemeralSecret(secret: secret)
        } catch {
            throw Self.mapEngineError(error)
        }
    }

    private func pushRandomEntropy() throws {
        let bytes = try randomData(8)
        let id = bytes.withUnsafeBytes { $0.loadUnaligned(as: UInt64.self).bigEndian }
        core.pushConnectionId(id: id)
        try pushEphemeralSecret()
    }

    private func pushRandomSTUNTransactions(count: Int) throws {
        guard count > 0 else { return }
        for _ in 0..<count {
            let transaction = try randomData(12)
            do {
                try core.pushStunTransaction(id: transaction)
            } catch {
                throw Self.mapEngineError(error)
            }
        }
    }

    private static func ffiCandidates(_ candidates: [MizarNetCandidate]) -> [CandidateInfo] {
        candidates.map { candidate in
            CandidateInfo(
                kind: candidate.kind.ffiKind,
                address: candidate.address,
                port: candidate.port,
                priority: Int64(candidate.priority),
            )
        }
    }

    /// Consume a settled core outcome, or reset the kernel when a cancelled
    /// dial is still in flight. `PunchEngineCore` has no cancel-dial call, and
    /// its slot is otherwise held until the attempt's own deadline, making an
    /// immediate retry fail with the kernel's in-flight error.
    private func releaseCoreDial() throws {
        core.poll(nowMs: nowMs())
        if core.takeOutcome() != nil {
            return
        }
        try resetCoreAfterAbortedDial()
    }

    private func resetCoreAfterAbortedDial() throws {
        let activeSessions = Array(known)
        core.shutdown()
        for connectionId in activeSessions {
            finishStream(connectionId)
        }
        known.removeAll()
        prefetchedClientHelloIds.removeAll()
        core.setLocalAddress(
            ip: boundAddress?.ip ?? "",
            port: boundAddress?.port ?? 0,
        )
        core.setStunServers(servers: resolvedSTUNServers)
        try pushEphemeralSecret()
        try pushRandomSTUNTransactions(count: resolvedSTUNServers.count)
        if let intent {
            core.noteIntent(intent: intent == .dial ? .dial : .accept)
        }
        do {
            try core.start(nowMs: nowMs(), hosts: MizarNetUDPSocket.hostAddresses())
        } catch {
            throw Self.mapEngineError(error)
        }
        if !offeredCandidates.isEmpty {
            do {
                // Re-offering candidates may start an acceptor punch, which
                // consumes a fresh connection id and ephemeral secret.
                if intent != .dial { try pushRandomEntropy() }
            } catch {
                throw Self.mapEngineError(error)
            }
            core.offerCandidates(
                nowMs: nowMs(),
                candidates: Self.ffiCandidates(offeredCandidates),
            )
        }
    }
}
