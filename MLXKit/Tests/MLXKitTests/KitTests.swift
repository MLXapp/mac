import CryptoKit
import XCTest
@testable import MLXKit

/// MLXKit against mlx.app's TypeScript (lib/chain/crypto.ts, lib/distributor/sign.ts, lib/chain/evm.ts) and the
/// libraries other wallets use (ethers 6.13.5, @solana/web3.js 1.98.0 + ed25519-hd-key 1.3.0, @solana/spl-token), so
/// every app that shares this package derives the same keys and signs what the server checks.
final class KitTests: XCTestCase {
    let seed7 = Data(hex: "0707070707070707070707070707070707070707070707070707070707070707")!

    func testWordList() {
        XCTAssertEqual(RecoveryPhrase.words.count, 2048)
        XCTAssertEqual(RecoveryPhrase.words.first, "abandon")
        XCTAssertEqual(RecoveryPhrase.words.last, "zoo")
        XCTAssertEqual(RecoveryPhrase.suggestions("zo"), ["zone", "zoo"])
    }

    func testPhraseRoundTrip() throws {
        let words = RecoveryPhrase.phrase(from: seed7)
        XCTAssertEqual(words.joined(separator: " "), "alpha deal scrub asthma idea logic bright thought alpha deal scrub asthma idea logic bright thought alpha deal scrub asthma idea logic bright truly")
        XCTAssertEqual(try RecoveryPhrase.seed(from: words.joined(separator: " ")), seed7)
        XCTAssertThrowsError(try RecoveryPhrase.seed(from: Array(words.dropLast()).joined(separator: " ")))
        var bad = words; bad[23] = "zoo"
        XCTAssertThrowsError(try RecoveryPhrase.seed(from: bad.joined(separator: " ")))
    }

    func testMlxKeyMatchesMlxApp() throws {
        // lib/chain/crypto.ts seedToSecret + publicKeyOf for 32 × 0x07
        XCTAssertEqual(try WalletKeys(seed: seed7).mlxPublicKey, "42f495f4b6862c3394921241f5419ffc4f4eca4e4e5a845249447068d35fb4b1")
    }

    func testStandardKeys() throws {
        let s0 = try WalletKeys(seed: seed7)
        XCTAssertEqual(HD.bip39Seed(entropy: s0.seed).hex, "ebc263234e1cabe47b4fbdaddc354ea21e11d4832ee301a45a3f77a35057a4f2b8469f6d848109c3cd7822cb93e4b59fa2739e589a49e13b6a2e13d5f41060dd")
        XCTAssertEqual(s0.trading.address, "0x29458c602e3db4fc3b54ec2bbee26dbe64c7779f")
        XCTAssertEqual(s0.auto.address, "0xa639149df423f9a4a549e9b9929ee22727128990")
        XCTAssertEqual(s0.solanaAddress, "8zzKEAB4VqnUchbsmAor9QzyVWVQFanQGJYQw8UQPh1j")
        let s2 = try WalletKeys(seed: Data(hex: "ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff")!)
        XCTAssertEqual(s2.trading.address, "0x1959f5f4979c5cd87d5cb75c678c770515cb5e0e")
        XCTAssertEqual(s2.solanaAddress, "4wX8yu9YmSe4mv9ZPtTeoF9pe6Ji4ScjuJEffS3sCKZ4")
        let known = try RecoveryPhrase.seed(from: Array(repeating: "abandon", count: 23).joined(separator: " ") + " art")
        XCTAssertEqual(try WalletKeys(seed: known).trading.address, "0xf278cf59f82edcf871d630f28ecc8056f25c1cdb")
    }

    func testLegacyKeys() throws {
        let k0 = try WalletKeys(seed: seed7)
        XCTAssertEqual(k0.legacyTrading.raw.hex, "244c736ddaf7cb6f17c7fad7b60a0567fb9b1384afa0a81e7c246c584c2e0401")
        XCTAssertEqual(k0.legacyTrading.address, "0xa935fd85c1211a4f5d0da5a35d66fa91aab47f66")
        XCTAssertEqual(k0.legacyAuto.address, "0x79ed62935a6524f0c0a78a94f06cd271da3b49f5")
    }

    func testEvmSigning() throws {
        let key = try EVMKey(privateKey: Data(hex: "0x0123456789012345678901234567890123456789012345678901234567890123")!)
        XCTAssertEqual(key.address, "0x14791697260e4c9a71f18484c9f997b308e59325")
        XCTAssertEqual(Keccak.hash256(Data("abc".utf8)).hex, "4e03657aea45a94fc7d47ba826c8d667c0d1e6e33a64a036ec44f58fa12d6c45")
        let d = Keccak.hash256(Data("mlx".utf8))
        XCTAssertEqual(EVMKey.recover(digest: d, signature: try key.sign(digest: d)), key.address)
    }

    func testSolana() throws {
        XCTAssertEqual(SolanaAddress.usdcAccount(owner: "8zzKEAB4VqnUchbsmAor9QzyVWVQFanQGJYQw8UQPh1j"), "AFPjFSbZ8Yw953pCd1At2G8xxPRJK3otGvxvafMNUfbk")
        XCTAssertEqual(SolanaAddress.usdcAccount(owner: "AeWxrwqF51Ln4xzNZeccR1J4WiaNAkG9rj6XcsHTJTgJ"), "6h9rbi6TuwtViEvYR7JSUFA6GLKo4MGNTNpqL4yMgePW")
        XCTAssertTrue(Ed25519Point.isOnCurve(try WalletKeys(seed: seed7).solana.publicKey.rawRepresentation))
        XCTAssertFalse(SolanaAddress.isValid("0x14791697260e4c9a71f18484c9f997b308e59325"))
    }

    func testCanonicalMatchesJavaScript() {
        // lib/chain/crypto.ts canonical({ b: "é\n\"x", a: [1, true, null, { z: 1, Z: 2, é: 3, e: 4 }] })
        let v = Canon.object(["b": .string("é\n\"x"), "a": .array([.int(1), .bool(true), .null, .object(["z": .int(1), "Z": .int(2), "é": .int(3), "e": .int(4)])])])
        XCTAssertEqual(v.json, "{\"a\":[1,true,null,{\"Z\":2,\"e\":4,\"z\":1,\"é\":3}],\"b\":\"é\\n\\\"x\"}")
    }

    /// The same transactions MLX Trader's tests check (mlx.app vectors): hash, and mlx.app's signature verifies.
    func testTransactionHash() throws {
        let k = try WalletKeys(seed: seed7)
        let bind = try MLXSign.transaction(chain: "mlx-1", from: "alex.mlx", nonce: 5, ts: 1_761_400_000_123, key: k.mlx, body: [
            "type": .string("bind_evm"), "address": .string(k.legacyTrading.address), "ts": .int(1_761_400_000_000),
            "sig": .string("0x07e0aed5a3b895fe891f2ef2d0805ccd1c943307825efb6a07a55d7f904086e237385e2232c59e143fa9daec607fcd9be01cb1c58abb8b025dab810093f73a8e1c"),
        ])
        XCTAssertEqual(bind.hash, "0c7e9612d9ac20dc46922c8f4965f98e25315bf2b89e58e9ef299de18026839c")
        XCTAssertTrue(k.mlx.publicKey.isValidSignature(Data(hex: "471c8f4504d55ecd5dca23f04cd64941616b56627909e13c701563e7a54513aac6578a4a32a0349bc851304066f7dfda0c0e5eae1d0cc41d8d6c3a4a6b403b05")!, for: Data(hex: bind.hash)!))
        XCTAssertTrue(bind.json.hasPrefix("{\"tx\":{\"body\":"))
        let w = try MLXSign.transaction(chain: "mlx-1", from: "alex.mlx", nonce: 6, ts: 1_761_400_000_999, key: k.mlx, body: [
            "type": .string("withdraw"), "token": .string("USDC"), "amount": .string("25000000"), "chain": .string("hyperliquid"), "address": .string(k.legacyTrading.address),
        ])
        XCTAssertEqual(w.hash, "7763589c4dd9aed54fd60e7c643218262de71af54b85bac016ec313cb282a093")
    }

    /// x-mlx-auth (lib/distributor/sign.ts): requestAction + distributorHash for luca.mlx on mlx-1.
    func testSignedRequest() throws {
        let body = Canon.object(["notUS": .bool(true), "statement": .string("us-v1")]).json
        let action = MLXSign.requestAction(method: "post", path: "/api/attest?x=1", body: body)
        XCTAssertEqual(action, "POST /api/attest 4504773232a32086cc0d26b0a61ce30d57af8b486eede4ac2f40a563aaae9791")
        let hash = MLXSign.requestHash(chain: "mlx-1", account: "luca.mlx", action: action, ts: 1_761_400_000_000)
        XCTAssertEqual(hash.hex, "5e8470da434489666ebfd7e0ab90167a360e3fcf4e15bdae4d88822b9e6492e6")
        let k = try WalletKeys(seed: seed7)
        XCTAssertTrue(k.mlx.publicKey.isValidSignature(Data(hex: "939542f76a7fa90ed07fcaaa52c787e61818c2d686b8a039f521ba5d935274517f90c71f655a79a4e8c8daa08a76d5b7a0aac4b2e220654d9704f30652a44b0b")!, for: hash))
        let header = try MLXSign.authHeader(method: "POST", path: "/api/attest", body: body, account: "luca.mlx", chain: "mlx-1", key: k.mlx, ts: 1_761_400_000_000)
        let parts = header.split(separator: "|").map(String.init)
        XCTAssertEqual(parts.count, 3)
        XCTAssertEqual(parts[0], "luca.mlx")
        XCTAssertTrue(k.mlx.publicKey.isValidSignature(Data(hex: parts[2])!, for: hash))
    }

    func testWalletNames() {
        XCTAssertEqual(MLXSign.walletName("  Luca "), "luca.mlx")
        XCTAssertEqual(MLXSign.walletName("luca.mlx"), "luca.mlx")
        XCTAssertTrue(MLXSign.isWalletName("luca.mlx"))
        XCTAssertTrue(MLXSign.isWalletName("a.mlx"))
        XCTAssertFalse(MLXSign.isWalletName("-luca.mlx"))
        XCTAssertFalse(MLXSign.isWalletName("luca-.mlx"))
        XCTAssertFalse(MLXSign.isWalletName("Luca.mlx"))
    }

    /// The vault's file format is MLX Trader's (it must keep opening vaults saved by 0.1.x). Sealing needs the Secure
    /// Enclave, which CI's virtual Macs don't have, so this only checks the missing-file path there.
    func testVaultWithoutFile() async {
        struct S: Codable { var seed: Data }
        let v = SealedVault<S>(url: FileManager.default.temporaryDirectory.appendingPathComponent("mlxkit-none-\(UUID().uuidString).json"), salt: "mlx-test-v1")
        XCTAssertFalse(v.exists)
        do { _ = try await v.open(reason: "test"); XCTFail("opened nothing") } catch { XCTAssertTrue(error is VaultProblem) }
    }

    func testHyperliquidBindAndUsdSendMatchesMlxApp() throws {
        let key = try EVMKey(privateKey: Data(hex: "0x0123456789012345678901234567890123456789012345678901234567890123")!)
        let ts: Int64 = 1_761_400_000_000
        let msg = HyperliquidSign.bindEvmMessage(account: "luca.mlx", chain: "mlx-1", address: key.address, ts: ts)
        let digest = HyperliquidSign.personalDigest(msg)
        let proof = try HyperliquidSign.bindEvmProof(account: "luca.mlx", chain: "mlx-1", ts: ts, key: key)
        XCTAssertEqual(proof.address, key.address)
        let sigData = Data(hex: proof.sig)!
        XCTAssertEqual(sigData.count, 65)
        let recovered = EVMKey.recover(digest: digest, signature: EVMSignature(r: sigData.prefix(32), s: sigData.dropFirst(32).prefix(32), v: Int(sigData[64])))
        XCTAssertEqual(recovered, key.address)

        let payload = try HyperliquidSign.usdSendPayload(
            destination: "0xcd144676f8587b522616f74fb9b01ac4daf5f879",
            amount: "25",
            time: 1_761_500_000_000,
            key: key,
            mainnet: true
        )
        let obj = try JSONSerialization.jsonObject(with: payload) as? [String: Any]
        let action = obj?["action"] as? [String: Any]
        let sig = obj?["signature"] as? [String: Any]
        XCTAssertEqual(action?["type"] as? String, "usdSend")
        XCTAssertEqual(action?["signatureChainId"] as? String, "0x66eee")
        XCTAssertEqual(sig?["r"] as? String, "0x132eb18a521e88533a86fbdb580609d085b03dc16b679656e9d6ad4a6df273e0")
        XCTAssertEqual(sig?["s"] as? String, "0x022951f7157254b5906f34739284867e86a06b2e3a03f258356de26c71337638")
        XCTAssertEqual(sig?["v"] as? Int, 27)
    }
}
