import Foundation
import P256K
import Security

// This file imports only P256K (its Digest/SHA256 names clash with CryptoKit's).

/// A secp256k1 key that signs Ethereum-style digests (keccak256, computed by the caller and never hashed again).
/// Signatures are RFC 6979 and low-S, so they equal the official Hyperliquid SDK's and ethers' byte for byte.
public struct EVMKey {
    private let key: P256K.Recovery.PrivateKey
    public let address: String // lowercase 0x…

    public init(privateKey raw: Data) throws {
        guard raw.count == 32 else { throw EVMKeyError.badKey }
        key = try P256K.Recovery.PrivateKey(dataRepresentation: raw, format: .uncompressed)
        let pub = key.publicKey.dataRepresentation // 0x04 ‖ X ‖ Y
        address = "0x" + Keccak.hash256(pub.dropFirst()).suffix(20).hex
    }

    public var raw: Data { key.dataRepresentation }

    public func sign(digest: Data) throws -> EVMSignature {
        guard digest.count == 32 else { throw EVMKeyError.badDigest }
        let sig = key.signature(for: HashDigest([UInt8](digest)))
        let c = sig.compactRepresentation
        return EVMSignature(r: Data(c.signature.prefix(32)), s: Data(c.signature.suffix(32)), v: 27 + Int(c.recoveryId))
    }

    /// The 33-byte compressed public key of a private key (BIP-32 needs it for non-hardened children).
    public static func compressedPublicKey(_ raw: Data) throws -> Data {
        try P256K.Signing.PrivateKey(dataRepresentation: raw, format: .compressed).publicKey.dataRepresentation
    }

    /// A fresh random key (agent wallets).
    public static func random() throws -> EVMKey {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, 32, &bytes) == errSecSuccess else { throw EVMKeyError.badKey }
        return try EVMKey(privateKey: Data(bytes))
    }

    /// The address that signed `digest` (only for signatures this app made: the 0.24.0 library aborts on bad input).
    public static func recover(digest: Data, signature: EVMSignature) -> String? {
        guard digest.count == 32, signature.r.count == 32, signature.s.count == 32, (27...28).contains(signature.v) else { return nil }
        guard let sig = try? P256K.Recovery.ECDSASignature(compactRepresentation: signature.r + signature.s, recoveryId: Int32(signature.v - 27)) else { return nil }
        let pub = P256K.Recovery.PublicKey(HashDigest([UInt8](digest)), signature: sig, format: .uncompressed)
        return "0x" + Keccak.hash256(pub.dataRepresentation.dropFirst()).suffix(20).hex
    }
}

/// A 65-byte Ethereum signature.
public struct EVMSignature: Equatable {
    public let r: Data // 32 bytes
    public let s: Data // 32 bytes
    public let v: Int // 27 or 28

    public init(r: Data, s: Data, v: Int) {
        self.r = r
        self.s = s
        self.v = v
    }

    public var hex: String { "0x" + r.hex + s.hex + String(format: "%02x", v) }
}

public enum EVMKeyError: LocalizedError {
    case badKey, badDigest
    public var errorDescription: String? { self == .badKey ? "That key can't be used." : "Nothing to sign." }
}
