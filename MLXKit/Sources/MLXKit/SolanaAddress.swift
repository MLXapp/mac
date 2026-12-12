import CryptoKit
import Foundation

/// Solana addresses for USDC withdrawals by Circle CCTP (26 Oct 2026). CCTP mints into a *token account*, so a
/// withdrawal to a Solana wallet goes to that wallet's associated token account for USDC (Circle's forwarder creates it
/// when it doesn't exist). Computed here, on the Mac, so where money goes never depends on a server.
/// The same derivation as lib/solana/ata.ts; vectors from @solana/spl-token in MLXTradeTests.
public enum SolanaAddress {
    public static let usdcMint = "EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v"
    public static let tokenProgram = "TokenkegQfeZyiNwAJbNbGKPFXCWuBvf9Ss623VQ5DA"
    public static let ataProgram = "ATokenGPvbdGVxr1b2hvZbsiqW5xWH25efTNsLJA8knL"

    /// A base58 string that decodes to 32 bytes (what a Solana wallet address is).
    public static func isValid(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (32...44).contains(t.count), let b = Base58.decode(t) else { return false }
        return b.count == 32
    }

    /// Solana's findProgramAddress: the first bump from 255 down whose SHA-256 is not an ed25519 point.
    public static func programAddress(seeds: [Data], program: String) -> String? {
        guard let pid = Base58.decode(program) else { return nil }
        for bump in stride(from: 255, through: 0, by: -1) {
            var buf = Data()
            for s in seeds { buf.append(s) }
            buf.append(UInt8(bump))
            buf.append(pid)
            buf.append(Data("ProgramDerivedAddress".utf8))
            let h = Data(SHA256.hash(data: buf))
            if !Ed25519Point.isOnCurve(h) { return Base58.encode(h) }
        }
        return nil
    }

    /// A wallet's associated token account for USDC.
    public static func usdcAccount(owner: String) -> String? {
        guard let o = Base58.decode(owner), o.count == 32, let t = Base58.decode(tokenProgram), let m = Base58.decode(usdcMint) else { return nil }
        return programAddress(seeds: [o, t, m], program: ataProgram)
    }

    /// Circle's createATA forwarding hook: "cctp-forward" padded to 24 bytes, 0x01, the 32-byte owner.
    public static func createAtaHook(owner: String) -> Data? {
        guard let o = Base58.decode(owner), o.count == 32 else { return nil }
        var magic = Data("cctp-forward".utf8)
        magic.append(Data(count: 24 - magic.count))
        return magic + Data([1]) + o
    }
}

/// Is a 32-byte string a valid compressed ed25519 point? (RFC 8032 decoding, strict like noble's fromHex: y must be
/// below p, and x = 0 with the sign bit set is rejected.) Field arithmetic mod p = 2^255 − 19 on four 64-bit limbs.
public enum Ed25519Point {
    typealias F = [UInt64] // little-endian limbs, always reduced below p

    static let p: F = [0xffff_ffff_ffff_ffed, 0xffff_ffff_ffff_ffff, 0xffff_ffff_ffff_ffff, 0x7fff_ffff_ffff_ffff]
    static let d: F = [0x75eb_4dca_1359_78a3, 0x0070_0a4d_4141_d8ab, 0x8cc7_4079_7779_e898, 0x5203_6cee_2b6f_fe73]
    static let one: F = [1, 0, 0, 0]
    static let pMinus2: F = [0xffff_ffff_ffff_ffeb, 0xffff_ffff_ffff_ffff, 0xffff_ffff_ffff_ffff, 0x7fff_ffff_ffff_ffff]
    static let halfPMinus1: F = [0xffff_ffff_ffff_fff6, 0xffff_ffff_ffff_ffff, 0xffff_ffff_ffff_ffff, 0x3fff_ffff_ffff_ffff]

    public static func isOnCurve(_ bytes: Data) -> Bool {
        guard bytes.count == 32 else { return false }
        var b = [UInt8](bytes)
        let sign = b[31] >> 7
        b[31] &= 0x7f
        var y: F = [0, 0, 0, 0]
        for i in 0..<32 { y[i / 8] |= UInt64(b[i]) << UInt64(8 * (i % 8)) }
        if geq(y, p) { return false }
        let y2 = mul(y, y)
        let u = sub(y2, one)
        let v = add(mul(d, y2), one)
        let w = mul(u, pow(v, pMinus2)) // x² = u / v
        if isZero(w) { return sign == 0 }
        return pow(w, halfPMinus1) == one // a square mod p (Euler's criterion)
    }

    static func isZero(_ a: F) -> Bool { a.allSatisfy { $0 == 0 } }

    static func geq(_ a: F, _ b: F) -> Bool {
        for i in stride(from: 3, through: 0, by: -1) where a[i] != b[i] { return a[i] > b[i] }
        return true
    }

    static func rawSub(_ a: F, _ b: F) -> (F, Bool) {
        var r: F = [0, 0, 0, 0]
        var borrow = false
        for i in 0..<4 {
            let (s1, o1) = a[i].subtractingReportingOverflow(b[i])
            let (s2, o2) = s1.subtractingReportingOverflow(borrow ? 1 : 0)
            r[i] = s2
            borrow = o1 || o2
        }
        return (r, borrow)
    }

    static func add(_ a: F, _ b: F) -> F {
        var r: F = [0, 0, 0, 0]
        var carry = false
        for i in 0..<4 {
            let (s1, o1) = a[i].addingReportingOverflow(b[i])
            let (s2, o2) = s1.addingReportingOverflow(carry ? 1 : 0)
            r[i] = s2
            carry = o1 || o2
        }
        if carry || geq(r, p) { r = rawSub(r, p).0 }
        return r
    }

    static func sub(_ a: F, _ b: F) -> F {
        let (r, borrow) = rawSub(a, b)
        if !borrow { return r }
        // r is a − b + 2^256; adding p and dropping the carry past 2^256 leaves a − b + p, already below p
        var out: F = [0, 0, 0, 0]
        var carry = false
        for i in 0..<4 {
            let (s1, o1) = r[i].addingReportingOverflow(p[i])
            let (s2, o2) = s1.addingReportingOverflow(carry ? 1 : 0)
            out[i] = s2
            carry = o1 || o2
        }
        return out
    }

    static func mul(_ a: F, _ b: F) -> F {
        var t = [UInt64](repeating: 0, count: 8)
        for i in 0..<4 {
            var carry: UInt64 = 0
            for j in 0..<4 {
                let (h, l) = a[i].multipliedFullWidth(by: b[j])
                let (s1, o1) = t[i + j].addingReportingOverflow(l)
                let (s2, o2) = s1.addingReportingOverflow(carry)
                t[i + j] = s2
                carry = h &+ (o1 ? 1 : 0) &+ (o2 ? 1 : 0)
            }
            t[i + 4] = carry
        }
        // 2^256 ≡ 38 (mod p): fold the high half onto the low half
        var r: F = Array(t[0..<4])
        var c: UInt64 = 0
        for i in 0..<4 {
            let (h, l) = t[i + 4].multipliedFullWidth(by: 38)
            let (s1, o1) = r[i].addingReportingOverflow(l)
            let (s2, o2) = s1.addingReportingOverflow(c)
            r[i] = s2
            c = h &+ (o1 ? 1 : 0) &+ (o2 ? 1 : 0)
        }
        // c is small: fold it once more (c · 38 < 2^64)
        var extra = c &* 38
        var i = 0
        while extra > 0 && i < 4 {
            let (s, o) = r[i].addingReportingOverflow(extra)
            r[i] = s
            extra = o ? 1 : 0
            i += 1
        }
        if extra > 0 { r = add(r, [38, 0, 0, 0]) } // wrapped past 2^256 once more: ≡ +38
        while geq(r, p) { r = rawSub(r, p).0 }
        return r
    }

    static func pow(_ base: F, _ exp: F) -> F {
        var result = one
        for i in stride(from: 3, through: 0, by: -1) {
            for bit in stride(from: 63, through: 0, by: -1) {
                result = mul(result, result)
                if (exp[i] >> UInt64(bit)) & 1 == 1 { result = mul(result, base) }
            }
        }
        return result
    }
}
