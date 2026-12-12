import Foundation

// Canonical JSON (`Canon`) comes from MLXKit (0.12).

enum Signing {
    /// An open link request: the owner approves it from whichever wallet they sign in to.
    static let anyWallet = "*"

    /// What a device signs to ask to be linked to a wallet (lib/chain/device.ts `linkMessage`).
    static func linkMessage(chain: String, account: String, device: String, name: String, chip: String, memoryGB: Int, os: String, ts: Int) -> String {
        Canon.object([
            "type": .string("mlx-device-link"), "chain": .string(chain), "account": .string(account), "device": .string(device),
            "name": .string(name), "chip": .string(chip), "memoryGB": .int(memoryGB), "os": .string(os), "ts": .int(ts),
        ]).json
    }

    /// What a device signs for each API request (lib/worker/core.ts `deviceRequestMessage`).
    static func requestMessage(chain: String, device: String, method: String, path: String, body: Data, ts: Int) -> String {
        Canon.object([
            "type": .string("mlx-device-request"), "chain": .string(chain), "device": .string(device),
            "method": .string(method.uppercased()), "path": .string(path), "body": .string(sha256Hex(body)), "ts": .int(ts),
        ]).json
    }

    /// The server cleans names this way; send them already clean so the signature still matches.
    static func clean(_ s: String, max: Int) -> String {
        let noControl = String(String.UnicodeScalarView(s.unicodeScalars.filter { $0.value >= 0x20 }))
        let trimmed = noControl.trimmingCharacters(in: .whitespacesAndNewlines)
        // JavaScript slices by UTF-16 code units
        let u = Array(trimmed.utf16)
        if u.count <= max { return trimmed }
        var cut = String(decoding: u[0..<max], as: UTF16.self)
        while cut.utf16.count > max || cut.unicodeScalars.last == "\u{FFFD}" { cut = String(cut.dropLast()) }
        return cut
    }

    static func isWalletName(_ s: String) -> Bool {
        s.range(of: "^[a-z0-9-]{2,32}\\.mlx$", options: .regularExpression) != nil
    }

    /// "luca" → "luca.mlx"; trims and lowercases.
    static func walletName(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !s.isEmpty && !s.hasSuffix(".mlx") { s += ".mlx" }
        return s
    }
}
