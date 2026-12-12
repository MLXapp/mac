import CryptoKit
import Foundation

/// Commit-then-open (MLX Node 0.10, docs/COMMIT-OPEN-0.10.md in the mlx.app repo). While a job runs, the model
/// records three rows of every layer at every decode step: the layer's input `x`, `h` after attention and `o`
/// after the MLP, in the model's own dtype (float16 for Qwen2.5-0.5B 4-bit). One Merkle root over all of them goes
/// with the result; mlx.app then names one step and layer (`open`), and the Mac sends those rows with their path.
/// mlx.app recomputes that layer's MLP from the public weights. The Mac can't know which slice will be asked
/// before it commits, so it has to run the model. Pure; checked against mlx.app's own vectors in CommitTests.
enum Commit {
    static let version = 1
    private static let domain = Data("mlx-co-v1".utf8)

    /// SHA-256("mlx-co-v1" ‖ u8 l ‖ u32be j ‖ x ‖ h ‖ o)
    static func leaf(l: Int, j: Int, x: Data, h: Data, o: Data) -> Data {
        var d = domain
        d.append(UInt8(truncatingIfNeeded: l))
        var be = UInt32(truncatingIfNeeded: j).bigEndian
        withUnsafeBytes(of: &be) { d.append(contentsOf: $0) }
        d.append(x)
        d.append(h)
        d.append(o)
        return Data(SHA256.hash(data: d))
    }

    private static func node(_ a: Data, _ b: Data) -> Data {
        var d = Data([1])
        d.append(a)
        d.append(b)
        return Data(SHA256.hash(data: d))
    }

    /// Pairs hashed level by level; an odd last node goes up as it is.
    static func root(_ leaves: [Data]) -> Data {
        guard !leaves.isEmpty else { return Data(SHA256.hash(data: Data())) }
        var level = leaves
        while level.count > 1 { level = up(level) }
        return level[0]
    }

    /// The sibling hashes from leaf `index` to the root.
    static func path(_ leaves: [Data], index: Int) -> [Data] {
        var out: [Data] = []
        var level = leaves
        var i = index
        while level.count > 1 {
            let sib = i ^ 1
            if sib < level.count { out.append(level[sib]) }
            level = up(level)
            i >>= 1
        }
        return out
    }

    private static func up(_ level: [Data]) -> [Data] {
        stride(from: 0, to: level.count, by: 2).map { k in k + 1 < level.count ? node(level[k], level[k + 1]) : level[k] }
    }

    /// Leaves are ordered by step, then layer: index = (j − 1) · layers + l.
    static func index(j: Int, l: Int, layers: Int) -> Int { (j - 1) * layers + l }
}

/// The rows of one job: rows[(j − 1) · layers + l] = x ‖ h ‖ o (each `hidden` values of the model's dtype).
struct Committed: Sendable {
    let layers: Int
    let steps: Int
    let dtype: String
    let rowBytes: Int
    let rows: [Data]
    let leaves: [Data]
    let root: Data

    init?(layers: Int, steps: Int, dtype: String, rows: [Data]) {
        guard layers > 0, steps > 0, rows.count == layers * steps, let first = rows.first, first.count % 3 == 0 else { return nil }
        self.layers = layers
        self.steps = steps
        self.dtype = dtype
        self.rowBytes = first.count / 3
        self.rows = rows
        var leaves: [Data] = []
        leaves.reserveCapacity(rows.count)
        for (k, r) in rows.enumerated() {
            let n = r.count / 3
            leaves.append(Commit.leaf(l: k % layers, j: k / layers + 1, x: r.prefix(n), h: r.dropFirst(n).prefix(n), o: r.suffix(n)))
        }
        self.leaves = leaves
        self.root = Commit.root(leaves)
    }

    /// The opening for step j, layer l: the three rows (base64) and the path (hex), or nil when out of range.
    func open(j: Int, l: Int) -> (x: String, h: String, o: String, path: [String])? {
        guard j >= 1, j <= steps, l >= 0, l < layers else { return nil }
        let k = Commit.index(j: j, l: l, layers: layers)
        let r = rows[k]
        let n = r.count / 3
        return (Data(r.prefix(n)).base64EncodedString(), Data(r.dropFirst(n).prefix(n)).base64EncodedString(), Data(r.suffix(n)).base64EncodedString(),
                Commit.path(leaves, index: k).map { $0.hex })
    }
}
