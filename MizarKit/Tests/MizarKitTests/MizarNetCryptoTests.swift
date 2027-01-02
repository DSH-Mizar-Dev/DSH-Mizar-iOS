//
//  MizarNetCryptoTests.swift
//  MizarKitTests
//
//  The handshake arithmetic through the kernel bridge, cross-checked against
//  the committed wire fixture and an independent CryptoKit implementation.
//

import CryptoKit
import Foundation
import Testing

@testable import MizarKit

struct MizarNetCryptoTests {
    private func dialerIdentity() throws -> MizarNetIdentity {
        try MizarNetIdentity.derived(from: Data(repeating: 1, count: 32), purpose: .host)
    }

    private func acceptorIdentity() throws -> MizarNetIdentity {
        try MizarNetIdentity.derived(from: Data(repeating: 2, count: 32), purpose: .device)
    }

    private func agreement() throws -> AgreementKeys {
        let dialer = try dialerIdentity()
        let acceptor = try acceptorIdentity()
        let dialerSecret = try MizarNetTestCrypto.randomSecret()
        let acceptorSecret = try MizarNetTestCrypto.randomSecret()
        let dialerPublic = try MizarNetTestCrypto.publicKey(from: dialerSecret)
        let acceptorPublic = try MizarNetTestCrypto.publicKey(from: acceptorSecret)
        let salt = MizarNetTestCrypto.sessionSalt(
            localEndpointId: dialer.endpointId,
            remoteEndpointId: acceptor.endpointId,
        )
        let dialerShared = try #require(try MizarNetTestCrypto.sharedSecret(
            secret: dialerSecret,
            remotePublicKey: acceptorPublic,
        ))
        let acceptorShared = try #require(try MizarNetTestCrypto.sharedSecret(
            secret: acceptorSecret,
            remotePublicKey: dialerPublic,
        ))
        let dialerKeys = try MizarNetTestCrypto.sessionKeyBytes(
            sharedSecret: dialerShared,
            salt: salt,
            localIsDialer: true,
        )
        let acceptorKeys = try MizarNetTestCrypto.sessionKeyBytes(
            sharedSecret: acceptorShared,
            salt: salt,
            localIsDialer: false,
        )
        return AgreementKeys(
            dialerSeal: dialerKeys.seal,
            dialerOpen: dialerKeys.open,
            acceptorSeal: acceptorKeys.seal,
            acceptorOpen: acceptorKeys.open,
        )
    }

    @Test("both sides agree, and each direction has its own key")
    func agreementIsMutual() throws {
        let keys = try agreement()
        let message = Data("a frame".utf8)
        let sealed = try MizarNetTestCrypto.seal(
            message,
            key: keys.dialerSeal,
            packetNumber: 7,
            authenticatedData: Data("header".utf8),
        )
        #expect(MizarNetTestCrypto.open(
            sealed,
            key: keys.acceptorOpen,
            packetNumber: 7,
            authenticatedData: Data("header".utf8),
        ) == message)

        // The dialer's own open key is not its seal key: a reflected packet
        // does not decrypt.
        #expect(MizarNetTestCrypto.open(
            sealed,
            key: keys.dialerOpen,
            packetNumber: 7,
            authenticatedData: Data("header".utf8),
        ) == nil)
    }

    @Test("the salt binds a session to its two peers")
    func saltBindsThePeers() throws {
        let dialer = try dialerIdentity()
        let acceptor = try acceptorIdentity()
        let salt = MizarNetTestCrypto.sessionSalt(
            localEndpointId: dialer.endpointId,
            remoteEndpointId: acceptor.endpointId,
        )
        // Sorted inside, so both sides derive the same salt.
        let mirrored = MizarNetTestCrypto.sessionSalt(
            localEndpointId: acceptor.endpointId,
            remoteEndpointId: dialer.endpointId,
        )
        #expect(salt == mirrored)
        // A third peer changes it, so a session's keys cannot be replayed
        // against another pairing.
        let other = try MizarNetIdentity.generate()
        let withOther = MizarNetTestCrypto.sessionSalt(
            localEndpointId: dialer.endpointId,
            remoteEndpointId: other.endpointId,
        )
        #expect(withOther != salt)
    }

    @Test("a seal covers the authenticated data and the packet number")
    func sealCoversEverything() throws {
        let keys = try agreement()
        let message = Data("a frame".utf8)
        let header = Data("header".utf8)
        let sealed = try MizarNetTestCrypto.seal(
            message,
            key: keys.dialerSeal,
            packetNumber: 7,
            authenticatedData: header,
        )

        // A rewritten header does not verify.
        #expect(MizarNetTestCrypto.open(
            sealed,
            key: keys.acceptorOpen,
            packetNumber: 7,
            authenticatedData: Data("head3r".utf8),
        ) == nil)
        // Neither does a different packet number — the nonce is the number.
        #expect(MizarNetTestCrypto.open(
            sealed,
            key: keys.acceptorOpen,
            packetNumber: 8,
            authenticatedData: header,
        ) == nil)
        // A flipped bit does not verify.
        var corrupted = sealed
        corrupted[0] ^= 0xFF
        #expect(MizarNetTestCrypto.open(
            corrupted,
            key: keys.acceptorOpen,
            packetNumber: 7,
            authenticatedData: header,
        ) == nil)
        // A truncated packet is not a packet.
        #expect(MizarNetTestCrypto.open(
            sealed.subdata(in: 0..<10),
            key: keys.acceptorOpen,
            packetNumber: 7,
            authenticatedData: header,
        ) == nil)
    }

    @Test("an empty message seals and opens")
    func emptyMessageRoundTrips() throws {
        let keys = try agreement()
        let header = Data("header".utf8)
        let sealed = try MizarNetTestCrypto.seal(
            Data(),
            key: keys.dialerSeal,
            packetNumber: 0,
            authenticatedData: header,
        )
        #expect(MizarNetTestCrypto.open(
            sealed,
            key: keys.acceptorOpen,
            packetNumber: 0,
            authenticatedData: header,
        ) == Data())
    }

    // MARK: - Committed known-answer fixture

    @Test("the kernel reproduces every crypto vector in the committed p2p fixture")
    func committedFixtureVectors() throws {
        let fixture = try Self.p2pFixture()
        let identity = try #require(fixture["identity"] as? [String: Any])
        let agreement = try #require(fixture["agreement"] as? [String: Any])
        let session = try #require(fixture["session"] as? [String: Any])
        let data = try #require(fixture["data"] as? [String: Any])

        // Identity derivation and signatures.
        let secret = try Self.hex(#require(identity["secretHex"] as? String))
        let derived = try MizarNetIdentity.derived(from: secret, purpose: .host)
        #expect(derived.endpointId == identity["endpointId"] as? String)
        #expect(derived.shortId == identity["shortId"] as? String)
        let message = try Self.hex(#require(identity["messageHex"] as? String))
        let signature = try Self.hex(#require(identity["signatureHex"] as? String))
        #expect(MizarNetIdentity.verify(
            signature: signature,
            message: message,
            endpointId: derived.endpointId,
        ))

        // X25519 public key and agreement.
        let localSecret = try Self.hex(#require(agreement["localSecretHex"] as? String))
        let expectedPublic = try Self.hex(#require(agreement["localPublicKeyHex"] as? String))
        let remotePublic = try Self.hex(#require(agreement["remotePublicKeyHex"] as? String))
        let expectedShared = try Self.hex(#require(agreement["sharedSecretHex"] as? String))
        #expect(try MizarNetTestCrypto.publicKey(from: localSecret) == expectedPublic)
        let shared = try #require(try MizarNetTestCrypto.sharedSecret(
            secret: localSecret,
            remotePublicKey: remotePublic,
        ))
        #expect(shared == expectedShared)

        // Session salt and both directional keys.
        let localEndpointId = try #require(session["localEndpointId"] as? String)
        let remoteEndpointId = try #require(session["remoteEndpointId"] as? String)
        let salt = try Self.hex(#require(session["saltHex"] as? String))
        #expect(MizarNetTestCrypto.sessionSalt(
            localEndpointId: localEndpointId,
            remoteEndpointId: remoteEndpointId,
        ) == salt)
        let sessionShared = try Self.hex(#require(session["sharedSecretHex"] as? String))
        let dialerKeys = try MizarNetTestCrypto.sessionKeyBytes(
            sharedSecret: sessionShared,
            salt: salt,
            localIsDialer: true,
        )
        let acceptorKeys = try MizarNetTestCrypto.sessionKeyBytes(
            sharedSecret: sessionShared,
            salt: salt,
            localIsDialer: false,
        )
        let dialerToAcceptor = try Self.hex(#require(session["dialerToAcceptorKeyHex"] as? String))
        let acceptorToDialer = try Self.hex(#require(session["acceptorToDialerKeyHex"] as? String))
        #expect(dialerKeys.seal == dialerToAcceptor)
        #expect(dialerKeys.open == acceptorToDialer)
        #expect(acceptorKeys.seal == acceptorToDialer)
        #expect(acceptorKeys.open == dialerToAcceptor)

        // AEAD known answer and open.
        let plaintext = try Self.hex(#require(data["plaintextHex"] as? String))
        let aad = try Self.hex(#require(data["authenticatedDataHex"] as? String))
        let expectedSealed = try Self.hex(#require(data["sealedHex"] as? String))
        let packetNumber = try #require(data["packetNumber"] as? UInt32)
        let sealed = try MizarNetTestCrypto.seal(
            plaintext,
            key: dialerToAcceptor,
            packetNumber: packetNumber,
            authenticatedData: aad,
        )
        #expect(sealed == expectedSealed)
        #expect(MizarNetTestCrypto.open(
            expectedSealed,
            key: dialerToAcceptor,
            packetNumber: packetNumber,
            authenticatedData: aad,
        ) == plaintext)
    }

    // MARK: - Independent CryptoKit cross-check

    @Test("X25519 and AEAD agree with CryptoKit")
    func crossCheckCryptoKit() throws {
        let localSecret = try MizarNetTestCrypto.randomSecret()
        let peerSecret = try MizarNetTestCrypto.randomSecret()
        let localKey = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: localSecret)
        let peerKey = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: peerSecret)

        let ffiPublic = try MizarNetTestCrypto.publicKey(from: localSecret)
        #expect(ffiPublic == localKey.publicKey.rawRepresentation)
        let ffiPeerPublic = try MizarNetTestCrypto.publicKey(from: peerSecret)
        #expect(ffiPeerPublic == peerKey.publicKey.rawRepresentation)

        let ffiShared = try #require(try MizarNetTestCrypto.sharedSecret(
            secret: localSecret,
            remotePublicKey: peerKey.publicKey.rawRepresentation,
        ))
        let cryptoKitShared = try localKey.sharedSecretFromKeyAgreement(with: peerKey.publicKey)
            .withUnsafeBytes { Data($0) }
        #expect(ffiShared == cryptoKitShared)

        let key = SymmetricKey(data: ffiShared)
        let nonce = try Self.nonce(packetNumber: 7)
        let plaintext = Data("hello mizar".utf8)
        let aad = Data("aad".utf8)

        let cryptoKitSealed = try ChaChaPoly.seal(
            plaintext,
            using: key,
            nonce: nonce,
            authenticating: aad,
        )
        let cryptoKitBytes = Data(cryptoKitSealed.ciphertext) + Data(cryptoKitSealed.tag)
        let ffiSealed = try MizarNetTestCrypto.seal(
            plaintext,
            key: ffiShared,
            packetNumber: 7,
            authenticatedData: aad,
        )
        #expect(ffiSealed == cryptoKitBytes)

        let box = try ChaChaPoly.SealedBox(
            nonce: nonce,
            ciphertext: ffiSealed.prefix(ffiSealed.count - 16),
            tag: ffiSealed.suffix(16),
        )
        #expect(try ChaChaPoly.open(box, using: key, authenticating: aad) == plaintext)
    }

    // MARK: - Fixture helpers

    private static func p2pFixture() throws -> [String: Any] {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // MizarKitTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // MizarKit
            .deletingLastPathComponent() // iOS
        let url = root.appendingPathComponent("protocol/fixtures/p2p/wire.json")
        let data = try Data(contentsOf: url)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private static func nonce(packetNumber: UInt32) throws -> ChaChaPoly.Nonce {
        var nonce = Data(count: 12)
        let bigEndian = packetNumber.bigEndian
        withUnsafeBytes(of: bigEndian) { bytes in
            nonce.replaceSubrange(8..<12, with: bytes)
        }
        return try ChaChaPoly.Nonce(data: nonce)
    }

    private static func hex(_ text: String) throws -> Data {
        guard text.count % 2 == 0 else {
            throw HexError.oddLength
        }
        var out = Data(capacity: text.count / 2)
        var index = text.startIndex
        while index < text.endIndex {
            let next = text.index(index, offsetBy: 2)
            guard let byte = UInt8(text[index..<next], radix: 16) else {
                throw HexError.invalidDigit
            }
            out.append(byte)
            index = next
        }
        return out
    }

    private enum HexError: Error {
        case oddLength
        case invalidDigit
    }
}

struct AgreementKeys {
    let dialerSeal: Data
    let dialerOpen: Data
    let acceptorSeal: Data
    let acceptorOpen: Data
}
