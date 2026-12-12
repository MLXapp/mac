import CryptoKit
import Foundation

/// This Mac's identity on MLX Network: a P-256 key made in the Secure Enclave, so it can sign but
/// never leave the Mac. What's stored is only the Enclave's encrypted handle, which is useless on any
/// other Mac, so it lives in the app's own sandbox folder: no Keychain, so macOS never asks for the
/// login password. Macs without a Secure Enclave (virtual machines) use a software key, and say so.
final class DeviceKey: @unchecked Sendable {
    enum Kind: String { case secureEnclave = "Secure Enclave", software = "Software" }

    let kind: Kind
    private let se: SecureEnclave.P256.Signing.PrivateKey?
    private let sw: P256.Signing.PrivateKey?

    /// Compressed public key, lowercase hex (66 chars, starts 02 or 03).
    var publicKeyHex: String {
        let pub = se?.publicKey ?? sw!.publicKey
        return pub.compressedRepresentation.hex
    }

    /// ECDSA P-256 over SHA-256 of `message`, raw r||s as lowercase hex (128 chars).
    func sign(_ message: String) throws -> String {
        let data = Data(message.utf8)
        if let se { return try se.signature(for: data).rawRepresentation.hex }
        return try sw!.signature(for: data).rawRepresentation.hex
    }

    init(secureEnclave: SecureEnclave.P256.Signing.PrivateKey) {
        kind = .secureEnclave
        se = secureEnclave
        sw = nil
    }

    init(software: P256.Signing.PrivateKey) {
        kind = .software
        se = nil
        sw = software
    }

    // MARK: storage (Application Support in the sandbox container, owner-only)

    /// Why the key couldn't be opened or saved, in words the setup screen can show.
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// The key for this Mac, made on first use. A key file that exists but can't be read is an error (never silently
    /// replaced: that would unlink the Mac from its wallet); a Secure Enclave handle this Mac can't open (the folder
    /// came from another Mac) is set aside and a new key is made.
    static func loadOrCreate() throws -> DeviceKey {
        if let blob = try read("secure-enclave") {
            if let k = try? SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: blob) {
                return DeviceKey(secureEnclave: k)
            }
            setAside("secure-enclave")
        }
        if let raw = try read("software"), let k = try? P256.Signing.PrivateKey(rawRepresentation: raw) {
            return DeviceKey(software: k)
        }
        if SecureEnclave.isAvailable, let k = try? SecureEnclave.P256.Signing.PrivateKey() {
            try write("secure-enclave", k.dataRepresentation)
            return DeviceKey(secureEnclave: k)
        }
        let k = P256.Signing.PrivateKey()
        try write("software", k.rawRepresentation)
        return DeviceKey(software: k)
    }

    private static func folder() throws -> URL {
        // "MLX" is a folder name, not the app's name: renaming it (or the bundle id) would make a new device key and
        // unlink the Mac from its wallet, so it stays "MLX" whatever the app is called
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MLX", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch {
            throw Failure(message: String(localized: "MLX Node can't create its folder in Application Support (\(error.localizedDescription)). Restart your Mac and open MLX Node again."))
        }
        return dir
    }

    private static func fileURL(_ name: String) throws -> URL {
        try folder().appendingPathComponent("device-\(name).key")
    }

    /// The file's bytes, nil when there's no such file; a file that is there but can't be read throws.
    private static func read(_ name: String) throws -> Data? {
        let url = try fileURL(name)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            return try Data(contentsOf: url)
        } catch {
            throw Failure(message: String(localized: "MLX Node can't read this Mac's device key (\(error.localizedDescription)). Restart your Mac and open MLX Node again."))
        }
    }

    /// Keeps a key file this Mac can't use next to the others (never deleted), so a new one can take its place.
    private static func setAside(_ name: String) {
        guard let url = try? fileURL(name) else { return }
        let stamp = Int(Date().timeIntervalSince1970)
        try? FileManager.default.moveItem(at: url, to: url.deletingLastPathComponent().appendingPathComponent("device-\(name).unusable-\(stamp).key"))
    }

    private static func write(_ name: String, _ data: Data) throws {
        let url = try fileURL(name)
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtection])
        } catch {
            // volumes without data protection refuse the option: the folder is the app's own sandbox either way
            do {
                try data.write(to: url, options: [.atomic])
            } catch {
                throw Failure(message: String(localized: "MLX Node can't save this Mac's device key (\(error.localizedDescription)). Restart your Mac and open MLX Node again."))
            }
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
