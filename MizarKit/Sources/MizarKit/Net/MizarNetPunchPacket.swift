//
//  MizarNetPunchPacket.swift
//  MizarKit
//
//  The MZP1 wire format lives in `MizarCore` (`mizar-protocol::punch`); this
//  keeps the public packet models for the engine and tests.
//

import Foundation

/// What a datagram is.
public enum MizarNetPacketType: UInt8, Sendable, CaseIterable {
    case clientHello = 1
    case serverHello = 2
    case data = 3
    case keepalive = 4
    case close = 5
    case ack = 6
}

/// The fixed header, parsed.
public struct MizarNetPacketHeader: Sendable, Equatable {
    public let type: MizarNetPacketType
    public let connectionId: UInt64
    public let payloadLength: Int
}

/// What a hello carries, whichever direction it travels.
public struct MizarNetHandshake: Sendable, Equatable {
    /// The sender's endpoint id.
    public let endpointId: String
    /// The sender's ephemeral X25519 public key, 32 bytes.
    public let ephemeralPublicKey: Data
    /// The Ed25519 signature over the canonical handshake message.
    public let signature: Data
}

/// A parsed data packet.
public struct MizarNetDataPacket: Sendable, Equatable {
    public let connectionId: UInt64
    public let packetNumber: UInt32
    /// Packet numbers the sender has delivered, piggybacked here.
    public let acks: [UInt32]
    /// The length of the whole message this chunk belongs to.
    public let messageLength: Int
    /// The sealed chunk, tag included.
    public let sealed: Data
    /// The bytes the AEAD authenticates: header + packet number + message
    /// length.
    public let authenticatedData: Data
}

enum MizarNetPunchPacket {
    static let magic = Data("MZP1".utf8)
    static let headerLength = 15
    static let maxAcksPerPacket = 8
    static let maxDatagramBytes = 1200

    private static let core = CoreHandle()

    // MARK: - Header

    static func header(type: MizarNetPacketType, connectionId: UInt64, payloadLength: Int) -> Data {
        (try? core.mizarNetPacketHeader(
            kind: type.rawValue,
            connectionId: connectionId,
            payloadLength: UInt32(clamping: payloadLength),
        )) ?? Data()
    }

    static func parseHeader(_ data: Data) -> MizarNetPacketHeader? {
        guard let parsed = core.mizarNetParseHeader(data: data),
              let type = MizarNetPacketType(rawValue: parsed.kind) else { return nil }
        return MizarNetPacketHeader(
            type: type,
            connectionId: parsed.connectionId,
            payloadLength: Int(parsed.payloadLength),
        )
    }

    // MARK: - Handshake

    static func handshakeMessage(
        type: MizarNetPacketType,
        connectionId: UInt64,
        ephemeralPublicKey: Data,
        endpointId: String,
    ) -> Data {
        (try? core.mizarNetHandshakeMessage(
            kind: type.rawValue,
            connectionId: connectionId,
            ephemeralPublicKey: ephemeralPublicKey,
            endpointId: endpointId,
        )) ?? Data()
    }

    static func hello(
        type: MizarNetPacketType,
        connectionId: UInt64,
        endpointId: String,
        ephemeralPublicKey: Data,
        signature: Data,
    ) -> Data {
        (try? core.mizarNetHello(
            kind: type.rawValue,
            connectionId: connectionId,
            endpointId: endpointId,
            ephemeralPublicKey: ephemeralPublicKey,
            signature: signature,
        )) ?? Data()
    }

    static func clientHello(
        connectionId: UInt64,
        endpointId: String,
        ephemeralPublicKey: Data,
        signature: Data,
    ) -> Data {
        hello(type: .clientHello, connectionId: connectionId, endpointId: endpointId,
              ephemeralPublicKey: ephemeralPublicKey, signature: signature)
    }

    static func serverHello(
        connectionId: UInt64,
        endpointId: String,
        ephemeralPublicKey: Data,
        signature: Data,
    ) -> Data {
        hello(type: .serverHello, connectionId: connectionId, endpointId: endpointId,
              ephemeralPublicKey: ephemeralPublicKey, signature: signature)
    }

    static func parseHello(_ data: Data) -> (header: MizarNetPacketHeader, handshake: MizarNetHandshake)? {
        guard let parsed = core.mizarNetParseHello(data: data),
              let type = MizarNetPacketType(rawValue: parsed.header.kind) else { return nil }
        return (
            header: MizarNetPacketHeader(
                type: type,
                connectionId: parsed.header.connectionId,
                payloadLength: Int(parsed.header.payloadLength),
            ),
            handshake: MizarNetHandshake(
                endpointId: parsed.handshake.endpointId,
                ephemeralPublicKey: parsed.handshake.ephemeralPublicKey,
                signature: parsed.handshake.signature,
            ),
        )
    }

    // MARK: - Data

    static func data(
        connectionId: UInt64,
        packetNumber: UInt32,
        acks: [UInt32],
        messageLength: Int,
        sealed: Data,
    ) -> Data {
        core.mizarNetDataPacket(
            connectionId: connectionId,
            packetNumber: packetNumber,
            acks: acks,
            messageLength: UInt32(clamping: messageLength),
            sealed: sealed,
        )
    }

    static func parseData(_ data: Data) -> MizarNetDataPacket? {
        guard let parsed = core.mizarNetParseData(data: data) else { return nil }
        return MizarNetDataPacket(
            connectionId: parsed.connectionId,
            packetNumber: parsed.packetNumber,
            acks: parsed.acks,
            messageLength: Int(parsed.messageLength),
            sealed: parsed.sealed,
            authenticatedData: parsed.authenticated,
        )
    }

    // MARK: - Control packets

    static func ack(connectionId: UInt64, acks: [UInt32]) -> Data {
        core.mizarNetAckPacket(connectionId: connectionId, acks: acks)
    }

    static func parseAcks(_ data: Data) -> (connectionId: UInt64, acks: [UInt32])? {
        guard let parsed = core.mizarNetParseAcks(data: data) else { return nil }
        return (parsed.connectionId, parsed.acks)
    }

    static func keepalive(connectionId: UInt64) -> Data {
        core.mizarNetKeepalive(connectionId: connectionId)
    }

    static func close(connectionId: UInt64, reason: String) -> Data {
        core.mizarNetClosePacket(connectionId: connectionId, reason: reason)
    }

    static func parseClose(_ data: Data) -> (connectionId: UInt64, reason: String)? {
        guard let parsed = core.mizarNetParseClose(data: data) else { return nil }
        return (parsed.connectionId, parsed.reason)
    }
}
