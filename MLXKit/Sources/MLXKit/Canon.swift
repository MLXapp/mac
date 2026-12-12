import CryptoKit
import Foundation

/// The JSON mlx.app signs and verifies (lib/chain/crypto.ts `canonical`): object keys sorted by UTF-16 code units, no
/// spaces, strings escaped exactly like JavaScript's JSON.stringify.
public indirect enum Canon: Equatable {
    case string(String)
    case int(Int64)
    case bool(Bool)
    case null
    case object([String: Canon])
    case array([Canon])

    public static func int(_ v: Int) -> Canon { .int(Int64(v)) }

    public var json: String {
        switch self {
        case .string(let s): return Canon.quote(s)
        case .int(let i): return String(i)
        case .bool(let b): return b ? "true" : "false"
        case .null: return "null"
        case .array(let a): return "[" + a.map(\.json).joined(separator: ",") + "]"
        case .object(let o):
            let keys = o.keys.sorted { Array($0.utf16).lexicographicallyPrecedes(Array($1.utf16)) }
            return "{" + keys.map { Canon.quote($0) + ":" + o[$0]!.json }.joined(separator: ",") + "}"
        }
    }

    /// A string as JSON.stringify writes it.
    public static func quote(_ s: String) -> String {
        var out = "\""
        for u in s.unicodeScalars {
            switch u {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if u.value < 0x20 { out += String(format: "\\u%04x", u.value) } else { out.unicodeScalars.append(u) }
            }
        }
        return out + "\""
    }
}

/// Signing for the MLX ledger and mlx.app's signed requests, from the wallet's Ed25519 key.
public enum MLXSign {
    public static func sha256Hex(_ text: String) -> String { Bytes.sha256(Data(text.utf8)).hex }

    /// A transaction ready for POST /api/tx (lib/chain/types.ts txHash: sha256 of the canonical JSON without `sig`,
    /// Ed25519 over the 32-byte hash). `json` is the request body, `{"tx": …}`.
    public static func transaction(chain: String, from: String, nonce: Int, ts: Int64, key: Curve25519.Signing.PrivateKey,
                                   body: [String: Canon]) throws -> (hash: String, json: String) {
        var tx: [String: Canon] = ["chain": .string(chain), "from": .string(from), "nonce": .int(Int64(nonce)), "ts": .int(ts),
                                   "pk": .string(key.publicKey.rawRepresentation.hex), "body": .object(body)]
        let hash = Bytes.sha256(Data(Canon.object(tx).json.utf8))
        tx["sig"] = .string(try key.signature(for: hash).hex)
        return (hash.hex, "{\"tx\":" + Canon.object(tx).json + "}")
    }

    /// What a signed request is for (lib/distributor/sign.ts requestAction): method, path without the query, body hash.
    public static func requestAction(method: String, path: String, body: String) -> String {
        let pathname = path.split(separator: "?", maxSplits: 1).first.map(String.init) ?? path
        return "\(method.uppercased()) \(pathname) \(sha256Hex(body))"
    }

    /// The hash a wallet signs for the x-mlx-auth header (lib/distributor/sign.ts distributorHash).
    public static func requestHash(chain: String, account: String, action: String, ts: Int64) -> Data {
        Bytes.sha256(Data(Canon.object(["type": .string("mlx-distributor"), "chain": .string(chain), "account": .string(account),
                                        "action": .string(action), "ts": .int(ts)]).json.utf8))
    }

    /// The x-mlx-auth header value "<account>|<ts>|<sig>" for one request.
    public static func authHeader(method: String, path: String, body: String, account: String, chain: String,
                                  key: Curve25519.Signing.PrivateKey, ts: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) throws -> String {
        let hash = requestHash(chain: chain, account: account, action: requestAction(method: method, path: path, body: body), ts: ts)
        return "\(account)|\(ts)|\(try key.signature(for: hash).hex)"
    }

    /// "luca" → "luca.mlx"; trims and lowercases.
    public static func walletName(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !s.isEmpty && !s.hasSuffix(".mlx") { s += ".mlx" }
        return s
    }

    /// The ledger's rule for names (lib/chain/types.ts NAME_RE).
    public static func isWalletName(_ s: String) -> Bool {
        s.range(of: "^[a-z0-9](?:[a-z0-9-]{0,30}[a-z0-9])?\\.mlx$", options: .regularExpression) != nil
    }
}
