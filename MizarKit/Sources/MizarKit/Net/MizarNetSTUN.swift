//
//  MizarNetSTUN.swift
//  MizarKit
//
//  The one question a STUN server can answer: what do I look like from the
//  outside?
//
//  A punch needs the *server-reflexive* address — the public ip:port the
//  NAT maps the socket to — because that is the address the far peer has to
//  send to. RFC 5389's Binding transaction is the whole protocol for
//  asking: a 20-byte request with a random transaction id, and a response
//  carrying XOR-MAPPED-ADDRESS.
//
//  Only the parts a punch client needs are implemented. No SOFTWARE, no
//  FINGERPRINT, no realm/authenticator: coturn, Google's servers and every
//  other mainstream responder answer a bare binding request, and every
//  attribute this engine does not understand is skipped by length, the way
//  the RFC requires.
//
//  Everything here is pure functions over Data — the socket that carries
//  the bytes is the engine's business — so the codec is testable without a
//  network, and the engine is testable against a fake responder.
//

import Foundation

/// The one question a STUN server can answer: what do I look like from the
/// outside?
///
/// A punch needs the *server-reflexive* address — the public ip:port the
/// NAT maps the socket to — because that is the address the far peer has to
/// send to. RFC 5389's Binding transaction is the whole protocol for
/// asking: a 20-byte request with a random transaction id, and a response
/// carrying XOR-MAPPED-ADDRESS.
///
/// Only the parts a punch client needs are implemented. No SOFTWARE, no
/// FINGERPRINT, no realm/authenticator: coturn, Google's servers and every
/// other mainstream responder answer a bare binding request, and every
/// attribute this engine does not understand is skipped by length, the way
/// the RFC requires.
///
/// Everything here is pure functions over Data — the socket that carries
/// the bytes is the engine's business — so the codec is testable without a
/// network, and the engine is testable against a fake responder.
///
/// Public because the NAT matrix lab (a separate target) speaks the same
/// wire format: its simulated NAT forwards real binding requests to a real
/// responder, and both sides of that conversation use these constants.
public enum MizarNetSTUN {
    /// The magic cookie every STUN message starts with, after the type.
    public static let magicCookie: UInt32 = 0x2112A442
    /// The fixed header: type, length, cookie, transaction id.
    public static let headerLength = 20
    /// Binding Request.
    public static let bindingRequestType: UInt16 = 0x0001
    /// Binding Success Response.
    public static let bindingSuccessResponseType: UInt16 = 0x0101
    /// MAPPED-ADDRESS — the pre-XOR form, still answered by old servers.
    public static let mappedAddressAttribute: UInt16 = 0x0001
    /// XOR-MAPPED-ADDRESS — the form everything modern answers with.
    public static let xorMappedAddressAttribute: UInt16 = 0x0020

    /// Whether a datagram is a STUN message rather than one of ours.
    ///
    /// Our packets start with the ASCII magic `MZP1`, which cannot collide
    /// with the cookie, so the first four bytes are a reliable discriminator.
    public static func looksLikeSTUN(_ data: Data) -> Bool {
        CoreHandle().stunLooksLikeStun(data: data)
    }

    /// The transaction id of a datagram, if it is long enough to carry one.
    public static func transactionId(of data: Data) -> Data? {
        CoreHandle().stunTransactionId(data: data)
    }

    /// A random 12-byte transaction id.
    public static func randomTransactionId() -> Data {
        var id = Data(count: 12)
        _ = id.withUnsafeMutableBytes { buffer in
            SecRandomCopyBytes(kSecRandomDefault, 12, buffer.baseAddress!)
        }
        return id
    }

    /// A Binding Request.
    ///
    /// Zero attributes, so the length field is zero: the simplest request
    /// the RFC allows.
    public static func bindingRequest(transactionId: Data) -> Data {
        CoreHandle().stunBindingRequest(transactionId: transactionId)
    }

    /// The outcome of a binding transaction.
    public struct MappedAddress {
        public let ip: String
        public let port: UInt16
    }

    /// Parse a Binding Success Response.
    ///
    /// - Parameters:
    ///   - data: the datagram.
    ///   - expectedTransactionId: the id the request carried. A response
    ///     for a different transaction is somebody else's answer.
    /// - Returns: the mapped address, or `nil` when this is not a usable
    ///   answer — wrong type, wrong transaction, or no address attribute.
    public static func parseBindingResponse(
        _ data: Data,
        expectedTransactionId: Data,
    ) -> MappedAddress? {
        guard let mapped = CoreHandle().stunParseBindingResponse(
            data: data,
            expectedTransactionId: expectedTransactionId,
        ) else { return nil }
        return MappedAddress(ip: mapped.ip, port: mapped.port)
    }
}

private extension Data {
    mutating func appendUInt16(_ value: UInt16) {
        append(UInt8(value >> 8))
        append(UInt8(value & 0xFF))
    }

    mutating func appendUInt32(_ value: UInt32) {
        append(UInt8(value >> 24))
        append(UInt8((value >> 16) & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
        append(UInt8(value & 0xFF))
    }
}
