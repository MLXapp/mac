import CryptoKit
import Foundation

// Hex, Keccak-256 and the little big-number arithmetic the keys need. Pure, so the tests use the same code.

public extension Data {
    init?(hex: String) {
        var s = Substring(hex)
        if s.hasPrefix("0x") || s.hasPrefix("0X") { s = s.dropFirst(2) }
        guard s.count % 2 == 0 else { return nil }
        var out = Data(capacity: s.count / 2)
        var i = s.startIndex
        while i < s.endIndex {
            let j = s.index(i, offsetBy: 2)
            guard let b = UInt8(s[i..<j], radix: 16) else { return nil }
            out.append(b)
            i = j
        }
        self = out
    }

    var hex: String { map { String(format: "%02x", $0) }.joined() }
    var hex0x: String { "0x" + hex }
}

public enum Bytes {
    public static func be64(_ v: UInt64) -> Data {
        var out = Data(count: 8)
        for i in 0..<8 { out[i] = UInt8((v >> (56 - 8 * UInt64(i))) & 0xff) }
        return out
    }

    /// `n` bytes, big-endian, left-padded with zeros.
    public static func pad(_ d: Data, to n: Int) -> Data {
        if d.count >= n { return d.suffix(n) }
        return Data(count: n - d.count) + d
    }

    public static func sha256(_ d: Data) -> Data { Data(SHA256.hash(data: d)) }
}

// MARK: - Keccak-256 (the pre-standard SHA-3 Ethereum uses: padding 0x01, not 0x06)

public enum Keccak {
    private static let rc: [UInt64] = [
        0x0000000000000001, 0x0000000000008082, 0x800000000000808A, 0x8000000080008000,
        0x000000000000808B, 0x0000000080000001, 0x8000000080008081, 0x8000000000008009,
        0x000000000000008A, 0x0000000000000088, 0x0000000080008009, 0x000000008000000A,
        0x000000008000808B, 0x800000000000008B, 0x8000000000008089, 0x8000000000008003,
        0x8000000000008002, 0x8000000000000080, 0x000000000000800A, 0x800000008000000A,
        0x8000000080008081, 0x8000000000008080, 0x0000000080000001, 0x8000000080008008,
    ]
    private static let rotations: [Int] = [
        0, 1, 62, 28, 27,
        36, 44, 6, 55, 20,
        3, 10, 43, 25, 39,
        41, 45, 15, 21, 8,
        18, 2, 61, 56, 14,
    ]

    @inline(__always) private static func rotl(_ x: UInt64, _ n: Int) -> UInt64 { n == 0 ? x : (x << UInt64(n)) | (x >> UInt64(64 - n)) }

    private static func permute(_ a: inout [UInt64]) {
        var c = [UInt64](repeating: 0, count: 5)
        var b = [UInt64](repeating: 0, count: 25)
        for round in 0..<24 {
            for x in 0..<5 { c[x] = a[x] ^ a[x + 5] ^ a[x + 10] ^ a[x + 15] ^ a[x + 20] }
            for x in 0..<5 {
                let d = c[(x + 4) % 5] ^ rotl(c[(x + 1) % 5], 1)
                for y in 0..<5 { a[x + 5 * y] ^= d }
            }
            for x in 0..<5 {
                for y in 0..<5 {
                    b[y + 5 * ((2 * x + 3 * y) % 5)] = rotl(a[x + 5 * y], rotations[x + 5 * y])
                }
            }
            for x in 0..<5 {
                for y in 0..<5 {
                    a[x + 5 * y] = b[x + 5 * y] ^ (~b[(x + 1) % 5 + 5 * y] & b[(x + 2) % 5 + 5 * y])
                }
            }
            a[0] ^= rc[round]
        }
    }

    public static func hash256(_ input: Data) -> Data {
        let rate = 136
        var state = [UInt64](repeating: 0, count: 25)
        var msg = [UInt8](input)
        msg.append(0x01)
        while msg.count % rate != 0 { msg.append(0) }
        msg[msg.count - 1] |= 0x80
        var off = 0
        while off < msg.count {
            for i in 0..<(rate / 8) {
                var lane: UInt64 = 0
                for k in 0..<8 { lane |= UInt64(msg[off + i * 8 + k]) << UInt64(8 * k) }
                state[i] ^= lane
            }
            permute(&state)
            off += rate
        }
        var out = Data(capacity: 32)
        for i in 0..<4 {
            for k in 0..<8 { out.append(UInt8((state[i] >> UInt64(8 * k)) & 0xff)) }
        }
        return out
    }
}

// MARK: - Big numbers (only what the key derivation needs: a 384-bit value reduced mod a 256-bit one)

public enum BigNum {
    /// limbs: little-endian UInt32
    private static func limbs(_ d: Data) -> [UInt32] {
        let bytes = [UInt8](d)
        var out = [UInt32](repeating: 0, count: (bytes.count + 3) / 4)
        for (i, b) in bytes.reversed().enumerated() { out[i / 4] |= UInt32(b) << UInt32(8 * (i % 4)) }
        return out
    }

    private static func compare(_ a: [UInt32], _ b: [UInt32]) -> Int {
        let n = max(a.count, b.count)
        for i in stride(from: n - 1, through: 0, by: -1) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x < y ? -1 : 1 }
        }
        return 0
    }

    private static func subtract(_ a: inout [UInt32], _ b: [UInt32]) {
        var borrow: Int64 = 0
        for i in 0..<a.count {
            var v = Int64(a[i]) - (i < b.count ? Int64(b[i]) : 0) - borrow
            if v < 0 { v += 1 << 32; borrow = 1 } else { borrow = 0 }
            a[i] = UInt32(v)
        }
    }

    private static func shiftLeft1(_ a: inout [UInt32], bit: UInt32) {
        var carry = bit
        for i in 0..<a.count {
            let next = a[i] >> 31
            a[i] = (a[i] << 1) | carry
            carry = next
        }
    }

    private static func addSmall(_ a: inout [UInt32], _ v: UInt32) {
        var carry = UInt64(v)
        for i in 0..<a.count where carry > 0 {
            let s = UInt64(a[i]) + carry
            a[i] = UInt32(s & 0xffff_ffff)
            carry = s >> 32
        }
    }

    private static func toData(_ a: [UInt32], bytes n: Int) -> Data {
        var out = Data(count: n)
        for i in 0..<n {
            let limb = i / 4
            let v = limb < a.count ? UInt8((a[limb] >> UInt32(8 * (i % 4))) & 0xff) : 0
            out[n - 1 - i] = v
        }
        return out
    }

    /// a < m (both big-endian)
    public static func lessThan(_ a: Data, _ m: Data) -> Bool { compare(limbs(a), limbs(m)) < 0 }

    /// (a + b) mod m for a, b < m, as 32 big-endian bytes (BIP-32 child keys).
    public static func addMod(_ a: Data, _ b: Data, _ m: Data) -> Data {
        var x = limbs(Bytes.pad(a, to: 32)), y = limbs(Bytes.pad(b, to: 32))
        x.append(0); y.append(0)
        var carry: UInt64 = 0
        for i in 0..<x.count {
            let s = UInt64(x[i]) + UInt64(y[i]) + carry
            x[i] = UInt32(s & 0xffff_ffff)
            carry = s >> 32
        }
        let mod = limbs(m)
        if compare(x, mod) >= 0 { subtract(&x, mod) }
        return toData(x, bytes: 32)
    }

    /// (x mod (m − 1)) + 1, as 32 big-endian bytes: noble's mapHashToField, so the key is the same as mlx.app's.
    public static func mapToField(_ x: Data, order m: Data) -> Data {
        var mod = limbs(m)
        // m − 1
        var i = 0
        while i < mod.count {
            if mod[i] > 0 { mod[i] -= 1; break }
            mod[i] = 0xffff_ffff
            i += 1
        }
        var r = [UInt32](repeating: 0, count: mod.count + 1)
        for byte in [UInt8](x) {
            for b in stride(from: 7, through: 0, by: -1) {
                shiftLeft1(&r, bit: UInt32((byte >> UInt8(b)) & 1))
                if compare(r, mod) >= 0 { subtract(&r, mod) }
            }
        }
        addSmall(&r, 1)
        return toData(r, bytes: 32)
    }
}

// MARK: - Base58 (Solana addresses)

public enum Base58 {
    private static let alphabet = Array("123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz")

    public static func encode(_ data: Data) -> String {
        var digits: [UInt8] = []
        for byte in data {
            var carry = Int(byte)
            for i in 0..<digits.count {
                carry += Int(digits[i]) << 8
                digits[i] = UInt8(carry % 58)
                carry /= 58
            }
            while carry > 0 { digits.append(UInt8(carry % 58)); carry /= 58 }
        }
        let zeros = data.prefix { $0 == 0 }.count
        return String(repeating: "1", count: zeros) + String(digits.reversed().map { alphabet[Int($0)] })
    }

    public static func decode(_ s: String) -> Data? {
        var bytes: [UInt8] = []
        for ch in s {
            guard let v = alphabet.firstIndex(of: ch) else { return nil }
            var carry = v
            for i in 0..<bytes.count {
                carry += Int(bytes[i]) * 58
                bytes[i] = UInt8(carry & 0xff)
                carry >>= 8
            }
            while carry > 0 { bytes.append(UInt8(carry & 0xff)); carry >>= 8 }
        }
        let zeros = s.prefix { $0 == "1" }.count
        return Data(repeating: 0, count: zeros) + Data(bytes.reversed())
    }
}
