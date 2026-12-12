import CommonCrypto
import CryptoKit
import Foundation

/// Every key the MLX apps use comes from the MLX wallet's 24-word recovery phrase:
/// - the MLX wallet key (Ed25519, HKDF over the phrase's entropy, as mlx.app): signs ledger transactions
/// - the trading account (secp256k1, BIP-44 m/44'/60'/0'/0/0): the Hyperliquid **main** account. Since keys v2
///   (26 Oct 2026) it is the standard Ethereum derivation, so the same 24 words open it in MetaMask and Rabby
/// - the auto account (m/44'/60'/0'/0/1, the second MetaMask account): only plans, follows and the copilot trade there
/// - the Solana address (SLIP-10 m/44'/501'/0'/0', Phantom's default): the user's own address for USDC deposits
/// The keys before v2 (HKDF "evm-secp256k1-key" / "-auto") are kept as `legacy*` only to move funds off them once.
/// The seed never leaves this Mac; orders are signed by agent keys (see Agents) so the account keys are rarely needed.
public struct WalletKeys {
    public let seed: Data // the phrase's 32-byte entropy (what mlx.app calls the seed)
    public let mlx: Curve25519.Signing.PrivateKey
    public let trading: EVMKey
    public let auto: EVMKey
    public let solana: Curve25519.Signing.PrivateKey
    public let legacyTrading: EVMKey
    public let legacyAuto: EVMKey

    /// secp256k1's group order n
    public static let order = Data(hex: "fffffffffffffffffffffffffffffffebaaedce6af48a03bbfd25e8cd0364141")!

    public static let mainPath: [UInt32] = [44 | HD.hardened, 60 | HD.hardened, 0 | HD.hardened, 0, 0]
    public static let autoPath: [UInt32] = [44 | HD.hardened, 60 | HD.hardened, 0 | HD.hardened, 0, 1]
    public static let solanaPath: [UInt32] = [44 | HD.hardened, 501 | HD.hardened, 0 | HD.hardened, 0 | HD.hardened]

    public init(seed: Data) throws {
        self.seed = seed
        mlx = try Curve25519.Signing.PrivateKey(rawRepresentation: Self.hkdf(seed, info: "ed25519-signing-key", count: 32))
        let bip39 = HD.bip39Seed(entropy: seed)
        trading = try EVMKey(privateKey: HD.secp256k1(seed: bip39, path: Self.mainPath))
        auto = try EVMKey(privateKey: HD.secp256k1(seed: bip39, path: Self.autoPath))
        solana = try Curve25519.Signing.PrivateKey(rawRepresentation: HD.ed25519(seed: bip39, path: Self.solanaPath))
        legacyTrading = try EVMKey(privateKey: Self.evmKey(seed: seed, info: "evm-secp256k1-key"))
        legacyAuto = try EVMKey(privateKey: Self.evmKey(seed: seed, info: "evm-secp256k1-auto"))
    }

    public var mlxPublicKey: String { mlx.publicKey.rawRepresentation.hex }
    /// The Solana address (base58 of the Ed25519 public key), the same as Phantom shows for this phrase.
    public var solanaAddress: String { Base58.encode(solana.publicKey.rawRepresentation) }

    public static func hkdf(_ seed: Data, info: String, count: Int) -> Data {
        let k = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: seed), salt: Data("mlx-wallet-v1".utf8), info: Data(info.utf8), outputByteCount: count)
        return k.withUnsafeBytes { Data($0) }
    }

    /// HKDF → 48 bytes → mapped onto the curve's scalar field without bias (noble's mapHashToField). Keys before v2.
    public static func evmKey(seed: Data, info: String) -> Data {
        BigNum.mapToField(hkdf(seed, info: info, count: 48), order: order)
    }
}

/// Standard hierarchical keys from the phrase: BIP-39 seed, BIP-32 (secp256k1) and SLIP-10 (Ed25519). Checked
/// against ethers and Solana's web3.js + ed25519-hd-key (MLXTradeTests).
public enum HD {
    public static let hardened: UInt32 = 0x8000_0000

    /// PBKDF2-HMAC-SHA512(phrase, "mnemonic", 2048) → 64 bytes, no passphrase (what every wallet does by default).
    public static func bip39Seed(entropy: Data) -> Data {
        let phrase = RecoveryPhrase.phrase(from: entropy).joined(separator: " ")
        let password = Array(phrase.utf8).map { Int8(bitPattern: $0) }
        let salt = Array("mnemonic".utf8)
        var out = [UInt8](repeating: 0, count: 64)
        _ = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), password, password.count, salt, salt.count,
                                 CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA512), 2048, &out, out.count)
        return Data(out)
    }

    private static func hmac(_ key: Data, _ data: Data) -> Data {
        Data(HMAC<SHA512>.authenticationCode(for: data, using: SymmetricKey(data: key)))
    }

    private static func be32(_ v: UInt32) -> Data { Data([UInt8(v >> 24), UInt8((v >> 16) & 0xff), UInt8((v >> 8) & 0xff), UInt8(v & 0xff)]) }

    /// BIP-32 private key at `path` (master key "Bitcoin seed").
    public static func secp256k1(seed: Data, path: [UInt32]) throws -> Data {
        var i = hmac(Data("Bitcoin seed".utf8), seed)
        var key = i.prefix(32), chain = i.suffix(32)
        guard BigNum.lessThan(key, WalletKeys.order) else { throw EVMKeyError.badKey }
        for index in path {
            let data = index >= hardened ? Data([0]) + key + be32(index) : try EVMKey.compressedPublicKey(Data(key)) + be32(index)
            i = hmac(Data(chain), data)
            let il = i.prefix(32)
            guard BigNum.lessThan(il, WalletKeys.order) else { throw EVMKeyError.badKey } // 1 in 2^127: never in practice
            key = BigNum.addMod(Data(il), Data(key), WalletKeys.order)
            chain = i.suffix(32)
        }
        return Data(key)
    }

    /// SLIP-10 Ed25519 private key at a fully hardened `path` (master key "ed25519 seed").
    public static func ed25519(seed: Data, path: [UInt32]) -> Data {
        var i = hmac(Data("ed25519 seed".utf8), seed)
        var key = i.prefix(32), chain = i.suffix(32)
        for index in path {
            i = hmac(Data(chain), Data([0]) + key + be32(index | hardened))
            key = i.prefix(32)
            chain = i.suffix(32)
        }
        return Data(key)
    }
}

/// The 24-word recovery phrase (BIP-39, English) → the 32-byte wallet seed (its entropy).
public enum RecoveryPhrase {
    public enum Problem: LocalizedError {
        case words, unknown(String), checksum
        public var errorDescription: String? {
            switch self {
            case .words: return "Use the 24-word recovery phrase from your MLX wallet."
            case .unknown(let w): return "\u{201C}\(w)\u{201D} isn't a recovery phrase word. Check the spelling."
            case .checksum: return "That recovery phrase isn't valid. Check the words and their order."
            }
        }
    }

    public static let words: [String] = {
        // MLXKit's own resource bundle first, then the app's (older builds kept the list there)
        for bundle in [Bundle.module, Bundle.main] + Bundle.allBundles {
            if let url = bundle.url(forResource: "bip39-english", withExtension: "txt"),
               let text = try? String(contentsOf: url, encoding: .utf8) {
                let list = text.split(separator: "\n").map { String($0).trimmingCharacters(in: .whitespaces) }
                if list.count == 2048 { return list }
            }
        }
        return []
    }()

    private static var index: [String: Int] { Dictionary(uniqueKeysWithValues: words.enumerated().map { ($1, $0) }) }

    public static func seed(from phrase: String) throws -> Data {
        let list = phrase.lowercased().split(whereSeparator: { $0.isWhitespace || $0 == "," }).map { String($0) }
        guard list.count == 24 else { throw Problem.words }
        let idx = index
        var bits: [Bool] = []
        for w in list {
            guard let i = idx[w] else { throw Problem.unknown(w) }
            for b in (0..<11).reversed() { bits.append((i >> b) & 1 == 1) }
        }
        var entropy = Data(count: 32)
        for byte in 0..<32 {
            var v: UInt8 = 0
            for b in 0..<8 where bits[byte * 8 + b] { v |= 1 << (7 - b) }
            entropy[byte] = v
        }
        var check: UInt8 = 0
        for b in 0..<8 where bits[256 + b] { check |= 1 << (7 - b) }
        guard Data(SHA256.hash(data: entropy)).first == check else { throw Problem.checksum }
        return entropy
    }

    /// The 24 words for a 32-byte seed (entropy + its 8-bit SHA-256 checksum, 11 bits a word).
    public static func phrase(from entropy: Data) -> [String] {
        var bits: [Bool] = []
        for byte in entropy { for b in (0..<8).reversed() { bits.append((byte >> UInt8(b)) & 1 == 1) } }
        let check = Data(SHA256.hash(data: entropy)).first ?? 0
        for b in (0..<(entropy.count / 4)).reversed() { bits.append((check >> UInt8(8 - entropy.count / 4 + b)) & 1 == 1) }
        let list = words
        return stride(from: 0, to: bits.count, by: 11).map { start in
            var v = 0
            for b in 0..<11 where bits[start + b] { v |= 1 << (10 - b) }
            return list.indices.contains(v) ? list[v] : ""
        }
    }

    /// Words that start with what's typed (the sign-in field's suggestions).
    public static func suggestions(_ prefix: String) -> [String] {
        guard prefix.count >= 2 else { return [] }
        return Array(words.lazy.filter { $0.hasPrefix(prefix) }.prefix(4))
    }
}
