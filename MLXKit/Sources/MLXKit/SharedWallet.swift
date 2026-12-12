import Foundation
import LocalAuthentication
import Security

/// The MLX wallet shared by our apps on this Mac (plan "MLX Node as the hub": sign in once, MLX Node and MLX Trader
/// both use it). One keychain item in the access group CCKXS9W488.app.mlx.wallet of the data protection keychain (no
/// keychain password prompts): the wallet's name as its account attribute, readable without unlocking, and the 32-byte
/// seed as its secret, released only after Touch ID or the Mac's password and never synced (this Mac only).
/// Both apps' Developer ID profiles allow keychain groups CCKXS9W488.*, so the entitlement needs no new profile.
public enum SharedWallet {
    public static let accessGroup = "CCKXS9W488.app.mlx.wallet"
    public static let service = "app.mlx.wallet"

    public struct Saved {
        public let name: String
        public let seed: Data
    }

    public enum Problem: LocalizedError {
        case nothingSaved, cancelled, unavailable(OSStatus)
        public var errorDescription: String? {
            switch self {
            case .nothingSaved: return "No MLX wallet is saved on this Mac yet."
            case .cancelled: return "Unlock was cancelled."
            case .unavailable(let s): return "The wallet saved on this Mac can't be read (\(s))."
            }
        }
    }

    private static func base(service: String = service) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccessGroup as String: accessGroup, kSecUseDataProtectionKeychain as String: true]
    }

    /// The saved wallet's name, without unlocking anything; nil when no wallet is shared on this Mac (or this build
    /// isn't signed with the shared keychain group).
    public static func name() -> String? {
        var q = base()
        q[kSecReturnAttributes as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        let ctx = LAContext()
        ctx.interactionNotAllowed = true
        q[kSecUseAuthenticationContext as String] = ctx
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let attrs = out as? [String: Any] else { return nil }
        return attrs[kSecAttrAccount as String] as? String
    }

    /// Save (or replace) the wallet on this Mac. Opening it later asks for Touch ID or the Mac's password.
    public static func save(name: String, seed: Data) throws {
        guard seed.count == 32 else { throw Problem.unavailable(errSecParam) }
        SecItemDelete(base() as CFDictionary)
        var status = errSecParam
        for accessible in [kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, kSecAttrAccessibleWhenUnlockedThisDeviceOnly] {
            guard let ac = SecAccessControlCreateWithFlags(nil, accessible, .userPresence, nil) else { continue }
            var q = base()
            q[kSecAttrAccount as String] = name
            q[kSecAttrLabel as String] = "MLX wallet"
            q[kSecValueData as String] = seed
            q[kSecAttrAccessControl as String] = ac
            q[kSecAttrSynchronizable as String] = false
            status = SecItemAdd(q as CFDictionary, nil)
            if status == errSecSuccess { return }
        }
        throw Problem.unavailable(status)
    }

    /// Open the wallet: Touch ID or the Mac's password (skipped when `context` was just used for that).
    public static func open(reason: String, context: LAContext? = nil) async throws -> Saved {
        let ctx = context ?? LAContext()
        ctx.localizedReason = reason
        ctx.localizedCancelTitle = "Cancel"
        var q = base()
        q[kSecReturnAttributes as String] = true
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        q[kSecUseAuthenticationContext as String] = ctx
        let query = q
        return try await withCheckedThrowingContinuation { k in
            DispatchQueue.global(qos: .userInitiated).async {
                var out: CFTypeRef?
                let status = SecItemCopyMatching(query as CFDictionary, &out)
                switch status {
                case errSecSuccess:
                    guard let attrs = out as? [String: Any], let seed = attrs[kSecValueData as String] as? Data, seed.count == 32,
                          let name = attrs[kSecAttrAccount as String] as? String else { return k.resume(throwing: Problem.unavailable(errSecDecode)) }
                    k.resume(returning: Saved(name: name, seed: seed))
                case errSecItemNotFound: k.resume(throwing: Problem.nothingSaved)
                case errSecUserCanceled, errSecAuthFailed: k.resume(throwing: Problem.cancelled)
                default: k.resume(throwing: Problem.unavailable(status))
                }
            }
        }
    }

    /// Forget the wallet on this Mac (every app that shares it signs out).
    public static func erase() { SecItemDelete(base() as CFDictionary) }

    /// For the apps' --selftest: can this build write, read and delete an item in the shared group? Uses its own
    /// service name and no access rule, so it never touches a real wallet or asks for anything.
    public static func selfTest() -> String? {
        let svc = service + ".selftest"
        var q = base(service: svc)
        SecItemDelete(q as CFDictionary)
        q[kSecAttrAccount as String] = "selftest"
        q[kSecValueData as String] = Data("ok".utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let add = SecItemAdd(q as CFDictionary, nil)
        guard add == errSecSuccess else { return "add \(add)" }
        var r = base(service: svc)
        r[kSecReturnData as String] = true
        var out: CFTypeRef?
        let read = SecItemCopyMatching(r as CFDictionary, &out)
        let del = SecItemDelete(base(service: svc) as CFDictionary)
        guard read == errSecSuccess, (out as? Data) == Data("ok".utf8) else { return "read \(read)" }
        return del == errSecSuccess ? nil : "delete \(del)"
    }
}
