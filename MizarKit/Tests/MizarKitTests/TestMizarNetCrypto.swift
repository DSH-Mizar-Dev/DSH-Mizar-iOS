//
//  MizarNetCrypto.swift
//  MizarKit
//
//  The handshake arithmetic and per-packet seal run in Mizar-Core.
//
//  Swift keeps only the platform seams: `SecRandomCopyBytes` produces a
//  fresh 32-byte X25519 secret, and every derivation, agreement and AEAD
//  uses the kernel implementation shared with the desktop and Android.
//

import Foundation
import Security
@testable import MizarKit

enum MizarNetCrypto {
    private static let core = CoreHandle()

    /// A fresh random X25519 secret.
    static func randomSecret() -> Data {
        var secret = Data(count: 32)
        _ = secret.withUnsafeMutableBytes { buffer in
            SecRandomCopyBytes(kSecRandomDefault, 32, buffer.baseAddress!)
        }
        return secret
    }

    /// The X25519 public key for a secret.
    static func publicKey(from secret: Data) -> Data {
        (try? core.mizarNetX25519Public(secret: secret)) ?? Data()
    }

    /// The X25519 shared secret for a local secret and a remote public key.
    static func sharedSecret(secret: Data, remotePublicKey: Data) -> Data? {
        try? core.mizarNetX25519Shared(secret: secret, publicKey: remotePublicKey)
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
    ) -> (seal: Data, open: Data) {
        guard let keys = try? core.mizarNetSessionKeys(
            sharedSecret: sharedSecret,
            salt: salt,
            localIsDialer: localIsDialer,
        ) else {
            return (Data(), Data())
        }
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
    ) throws -> Data? {
        core.mizarNetOpenData(
            key: key,
            packetNumber: packetNumber,
            authenticatedData: authenticatedData,
            sealed: sealed,
        )
    }
}
