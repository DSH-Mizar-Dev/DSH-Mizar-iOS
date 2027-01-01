//
//  MizarNetIdentity.swift
//  MizarKit
//
//  Who a MizarNet endpoint is.
//
//  A MizarNet endpoint is an Ed25519 key pair, and nothing else. There is no
//  account, no phone number, no third party who can say who an endpoint is:
//  the public key *is* the identity, the same way it is in WireGuard, in
//  iroh and in libp2p. That matters here because the whole point of the
//  direct path is that no server is in a position to authenticate the peers
//  to each other — the ticket names a key, and the QUIC handshake proves
//  possession of it.
//
//  The key is *derived*, not generated, when the secret already exists: the
//  desktop derives its endpoint key from the host secret that already backs
//  the pairing codes, and the phone derives its key from the device token the
//  pairing handed it. Possession of the secret therefore implies possession
//  of the endpoint key, which is exactly the trust the pairing already
//  established — one less credential for a user to lose.
//
//  Derivation is a plain SHA-256 over secret ‖ purpose ‖ 0x01. The inputs are
//  already 32 uniform bytes, so a full KDF buys nothing here; the purpose
//  string is what keeps the host key and a device key apart, and the counter
//  byte leaves room to re-derive with a different construction later without
//  disturbing existing keys.
//

import Foundation
import Security

/// What can go wrong while creating a MizarNet identity.
public enum MizarNetIdentityError: Error, Sendable, Equatable {
    /// The platform random source could not produce a seed.
    case randomGenerationFailed(Int32)
}

/// A MizarNet endpoint's key pair.
public struct MizarNetIdentity: Sendable, Equatable {
    /// The endpoint id: the raw 32-byte Ed25519 public key, base64url encoded.
    public let endpointId: String

    /// A short, human-readable form of ``endpointId``.
    public let shortId: String

    private let core: MizarNetIdentityCore

    private init(core: MizarNetIdentityCore) {
        self.core = core
        self.endpointId = core.endpointId()
        self.shortId = core.shortId()
    }

    public static func == (lhs: MizarNetIdentity, rhs: MizarNetIdentity) -> Bool {
        lhs.endpointId == rhs.endpointId && lhs.shortId == rhs.shortId
    }

    /// A fresh random identity, for a first run.
    public static func generate() throws -> MizarNetIdentity {
        var seed = Data(count: 32)
        let status = seed.withUnsafeMutableBytes { buffer in
            SecRandomCopyBytes(kSecRandomDefault, 32, buffer.baseAddress!)
        }
        guard status == errSecSuccess else {
            throw MizarNetIdentityError.randomGenerationFailed(status)
        }
        return MizarNetIdentity(core: try MizarNetIdentityCore.fromSeed(seed: seed))
    }

    /// The purpose a derived key serves.
    public enum Purpose: String, Sendable, CaseIterable {
        case host = "mizar-net/host/v1"
        case device = "mizar-net/device/v1"
    }

    /// Derive an identity deterministically from an existing secret.
    public static func derived(from secret: Data, purpose: Purpose) throws -> MizarNetIdentity {
        let name = purpose == .host ? "host" : "device"
        return MizarNetIdentity(core: try MizarNetIdentityCore.derived(
            secret: secret,
            purpose: name,
        ))
    }

    /// This phone's direct-path identity, derived from its device token.
    public static func device(forDeviceToken token: String) -> MizarNetIdentity {
        MizarNetIdentity(core: MizarNetIdentityCore.device(token: token))
    }

    /// The raw public key bytes.
    public var publicKey: Data {
        core.publicKey()
    }

    /// Sign a message with the endpoint key.
    public func sign(_ message: Data) throws -> Data {
        core.sign(message: message)
    }

    /// Build a punch engine bound to this identity without exposing its seed.
    func makeEngineCore(policy: MizarNetPathPolicy) throws -> PunchEngineCore {
        let info = PunchPolicyInfo(
            punchRounds: UInt32(clamping: policy.punchRounds),
            punchIntervalMs: Self.milliseconds(policy.punchInterval),
            streamChunkBytes: UInt32(clamping: policy.streamChunkBytes),
            keepaliveMs: Self.milliseconds(policy.keepaliveInterval),
            stunBudgetMs: Self.milliseconds(policy.stunBudget),
            acceptorPunchWindowMs: Self.milliseconds(policy.acceptorPunchWindow),
            punchAnswerGraceMs: Self.milliseconds(policy.punchAnswerGrace),
            candidateGraceMs: Self.milliseconds(policy.candidateGrace),
        )
        do {
            return try core.makeEngine(policy: info)
        } catch {
            throw MizarNetError.punchFailed(reason: "the punch engine could not be created")
        }
    }

    private static func milliseconds(_ duration: Duration) -> UInt64 {
        let seconds = max(0, duration.components.seconds)
        let attoseconds = max(0, duration.components.attoseconds)
        return UInt64(seconds) * 1_000
            + UInt64(attoseconds / 1_000_000_000_000_000)
    }

    /// Verify a signature against an endpoint id.
    public static func verify(signature: Data, message: Data, endpointId: String) -> Bool {
        CoreHandle().mizarNetIdentityVerify(
            signature: signature,
            message: message,
            endpointId: endpointId,
        )
    }
}
