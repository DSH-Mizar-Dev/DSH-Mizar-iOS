//
//  MizarNetTestCrypto.swift
//  MizarKitTests
//
//  Test-only helpers around the kernel crypto FFI.
//
//  These are deliberately testing helpers, not production code: every
//  derivation, agreement and AEAD operation runs in Mizar-Core. Errors are
//  thrown instead of collapsed to empty data so a failing FFI call can never
//  look like a successful empty result.
//

import Foundation
import Security
@testable import MizarKit

enum MizarNetTestCryptoError: Error, Sendable {
    case randomnessFailed(OSStatus)
    case randomSecretMissing
}

enum MizarNetTestCrypto {
    private static let core = CoreHandle()

    /// A fresh random X25519 secret.
    static func randomSecret() throws -> Data {
        var secret = Data(count: 32)
        let status = secret.withUnsafeMutableBytes { buffer in
            SecRandomCopyBytes(kSecRandomDefault, 32, buffer.baseAddress!)
        }
        guard status == errSecSuccess else {
            throw MizarNetTestCryptoError.randomnessFailed(status)
        }
        return secret
    }

    /// The X25519 public key for a secret.
    static func publicKey(from secret: Data) throws -> Data {
        try core.mizarNetX25519Public(secret: secret)
    }

    /// The X25519 shared secret for a local secret and a remote public key.
    static func sharedSecret(secret: Data, remotePublicKey: Data) throws -> Data? {
        try core.mizarNetX25519Shared(secret: secret, publicKey: remotePublicKey)
    }

    /// The salt that binds a session to its two peers.
    static func sessionSalt(localEndpointId: String, remoteEndpointId: String) -> Data {
        core.mizarNetSessionSalt(
            localEndpointId: localEndpointId,
            remoteEndpointId: remoteEndpointId,
        )
    }

    /// The two session keys, from raw bytes.
    static func sessionKeyBytes(
        sharedSecret: Data,
        salt: Data,
        localIsDialer: Bool,
    ) throws -> (seal: Data, open: Data) {
        let keys = try core.mizarNetSessionKeys(
            sharedSecret: sharedSecret,
            salt: salt,
            localIsDialer: localIsDialer,
        )
        return (keys.seal, keys.open)
    }

    /// Seal one packet's payload.
    static func seal(
        _ plaintext: Data,
        key: Data,
        packetNumber: UInt32,
        authenticatedData: Data,
    ) throws -> Data {
        try core.mizarNetSealData(
            key: key,
            packetNumber: packetNumber,
            authenticatedData: authenticatedData,
            plaintext: plaintext,
        )
    }

    /// Open one packet's payload; a bad tag returns `nil`.
    static func open(
        _ sealed: Data,
        key: Data,
        packetNumber: UInt32,
        authenticatedData: Data,
    ) -> Data? {
        core.mizarNetOpenData(
            key: key,
            packetNumber: packetNumber,
            authenticatedData: authenticatedData,
            sealed: sealed,
        )
    }
}
