import CryptoKit
import Foundation
import LocalAuthentication

/// Secrets on disk sealed with a key that lives in this Mac's Secure Enclave and only works after Touch ID or the
/// Mac's password. The file holds the enclave key's opaque blob (useless on any other Mac), a one-time public key and
/// the AES-GCM box; nothing goes to the keychain. MLX Trader's vault has used this format since 0.1.0 (salt
/// "mlx-trade-vault-v1"); each app keeps its own file and salt.
public struct SealedVault<Secrets: Codable> {
    public let url: URL
    public let salt: Data

    public init(url: URL, salt: String) {
        self.url = url
        self.salt = Data(salt.utf8)
    }

    private struct File: Codable {
        var enclaveKey: Data
        var ephemeral: Data
        var box: Data
        var protected: Bool // Touch ID / password required by the enclave key itself
    }

    public var exists: Bool { FileManager.default.fileExists(atPath: url.path) }

    private static func access() -> SecAccessControl? {
        SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, .userPresence], nil)
    }

    private func key(_ shared: SharedSecret) -> SymmetricKey {
        shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt, sharedInfo: Data(), outputByteCount: 32)
    }

    /// Seal the secrets with a new enclave key (Touch ID or password to open). Falls back to an enclave key without its
    /// own access rule (then `open` asks for Touch ID itself) on a Mac where that can't be made.
    public func save(_ s: Secrets, context: LAContext? = nil) throws {
        let data = try JSONEncoder().encode(s)
        var protected = true
        let enclave: SecureEnclave.P256.KeyAgreement.PrivateKey
        if let ac = Self.access(), let k = try? SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: ac, authenticationContext: context) {
            enclave = k
        } else {
            enclave = try SecureEnclave.P256.KeyAgreement.PrivateKey()
            protected = false
        }
        let eph = P256.KeyAgreement.PrivateKey()
        let box = try AES.GCM.seal(data, using: key(try enclave.sharedSecretFromKeyAgreement(with: eph.publicKey)))
        guard let combined = box.combined else { throw VaultProblem.broken }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let f = File(enclaveKey: enclave.dataRepresentation, ephemeral: eph.publicKey.rawRepresentation, box: combined, protected: protected)
        try JSONEncoder().encode(f).write(to: url, options: [.atomic])
    }

    /// Open the secrets: Touch ID or the Mac's password, once.
    public func open(reason: String) async throws -> (Secrets, LAContext) {
        guard let raw = try? Data(contentsOf: url), let f = try? JSONDecoder().decode(File.self, from: raw) else { throw VaultProblem.noFile }
        let ctx = LAContext()
        ctx.localizedCancelTitle = "Cancel"
        do {
            let ok = try await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
            guard ok else { throw VaultProblem.cancelled }
        } catch let e as LAError where e.code == .userCancel || e.code == .appCancel || e.code == .systemCancel {
            throw VaultProblem.cancelled
        }
        let enclave = try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: f.enclaveKey, authenticationContext: ctx)
        let eph = try P256.KeyAgreement.PublicKey(rawRepresentation: f.ephemeral)
        guard let plain = try? AES.GCM.open(AES.GCM.SealedBox(combined: f.box), using: key(try enclave.sharedSecretFromKeyAgreement(with: eph))) else {
            throw VaultProblem.broken
        }
        return (try JSONDecoder().decode(Secrets.self, from: plain), ctx)
    }

    public func erase() { try? FileManager.default.removeItem(at: url) }
}

public enum VaultProblem: LocalizedError {
    case noFile, cancelled, broken
    public var errorDescription: String? {
        switch self {
        case .noFile: return "Nothing is saved on this Mac yet."
        case .cancelled: return "Unlock was cancelled."
        case .broken: return "The saved keys can't be opened on this Mac. Sign in again with your recovery phrase."
        }
    }
}
