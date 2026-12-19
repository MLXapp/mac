import Foundation

/// EIP-191 (`bind_evm`) and EIP-712 (`usdSend`) signatures shared by MLX Node for the USDC Trading Account.
public enum HyperliquidSign {
    private static let zero = "0x0000000000000000000000000000000000000000"
    public static let signatureChainHex = "0x66eee"
    public static let signatureChainId: UInt64 = 0x66eee

    /// EIP-191 personal_sign digest (matches `lib/chain/evm.ts` `personalDigest`).
    public static func personalDigest(_ message: String) -> Data {
        let m = Data(message.utf8)
        return Keccak.hash256(Data("\u{19}Ethereum Signed Message:\n\(m.count)".utf8) + m)
    }

    /// Exact message signed for ledger `bind_evm` (`lib/chain/evm.ts` `bindEvmMessage`).
    public static func bindEvmMessage(account: String, chain: String, address: String, ts: Int64) -> String {
        "MLX wallet \(account) on \(chain) trades with \(address.lowercased()).\nTime: \(ts)"
    }

    /// Sign a `bind_evm` ownership proof with the wallet's `m/44'/60'/0'/0/0` key.
    public static func bindEvmProof(account: String, chain: String, ts: Int64, key: EVMKey) throws -> (address: String, sig: String) {
        let digest = personalDigest(bindEvmMessage(account: account, chain: chain, address: key.address, ts: ts))
        let sig = try key.sign(digest: digest)
        return (key.address, sig.hex)
    }

    // MARK: EIP-712 (Hyperliquid usdSend)

    private static func hashString(_ s: String) -> Data { Keccak.hash256(Data(s.utf8)) }
    private static func encodeAddress(_ a: String) -> Data { Bytes.pad(Data(hex: a.lowercased()) ?? Data(), to: 32) }
    private static func encodeUint(_ u: UInt64) -> Data { Bytes.pad(Bytes.be64(u), to: 32) }

    private static func hashStruct(signature: String, fields: [Data]) -> Data {
        var d = hashString(signature)
        for f in fields { d.append(f) }
        return Keccak.hash256(d)
    }

    private static func usdSendDigest(destination: String, amount: String, time: UInt64, mainnet: Bool) -> Data {
        let domain = hashStruct(
            signature: "EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)",
            fields: [hashString("HyperliquidSignTransaction"), hashString("1"), encodeUint(signatureChainId), encodeAddress(zero)]
        )
        let msg = hashStruct(
            signature: "HyperliquidTransaction:UsdSend(string hyperliquidChain,string destination,string amount,uint64 time)",
            fields: [
                hashString(mainnet ? "Mainnet" : "Testnet"),
                hashString(destination.lowercased()),
                hashString(amount),
                encodeUint(time)
            ]
        )
        return Keccak.hash256(Data([0x19, 0x01]) + domain + msg)
    }

    /// JSON body for `POST https://api.hyperliquid.xyz/exchange` (`usdSend`), byte-compatible with `lib/chain/evm.ts` `hlUsdSend`.
    public static func usdSendPayload(destination: String, amount: String, time: UInt64, key: EVMKey, mainnet: Bool = true) throws -> Data {
        let dest = destination.lowercased()
        let chainName = mainnet ? "Mainnet" : "Testnet"
        let sig = try key.sign(digest: usdSendDigest(destination: dest, amount: amount, time: time, mainnet: mainnet))
        let payload: [String: Any] = [
            "action": [
                "type": "usdSend",
                "signatureChainId": signatureChainHex,
                "hyperliquidChain": chainName,
                "destination": dest,
                "amount": amount,
                "time": time
            ],
            "nonce": time,
            "signature": [
                "r": sig.r.hex0x,
                "s": sig.s.hex0x,
                "v": sig.v
            ]
        ]
        return try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
    }
}
