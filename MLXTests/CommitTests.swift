import XCTest

/// Commit-then-open's Swift side against vectors made by mlx.app's verifier (lib/compute/open.ts).
final class CommitTests: XCTestCase {
    private func row(_ seed: Int) -> Data { Data((0 ..< 8).map { UInt8(truncatingIfNeeded: seed * 31 + $0 * 7) }) }

    func testVectors() {
        XCTAssertEqual(row(10).hex, "363d444b52596067")
        var leaves: [Data] = []
        for j in 1 ... 2 { for l in 0 ..< 3 { leaves.append(Commit.leaf(l: l, j: j, x: row(j * 10 + l), h: row(j * 10 + l + 100), o: row(j * 10 + l + 200))) } }
        XCTAssertEqual(leaves[0].hex, "0f638e61e927740767d18afec30163d3b3b742c5ea01ff3eaef129d058eae664")
        XCTAssertEqual(Commit.root(leaves).hex, "c976c704055415c31bee1e80dde132ee3bb399d36bbb05b1561e51ef5410ff77")
        XCTAssertEqual(Commit.path(leaves, index: 3).map(\.hex), [
            "1c135d3106123affd59f1e2d043f9d239df8c49d3eb71f933e7f7c51883109af",
            "eda0f48377c68796fe5dfcaeb56fff4142904f80af1147835140d8d9dc14dad2",
            "6b2f12c00b09f65aafe480be8d309cbe688b8c0852c782372a62534156e5b6b5"
        ])
    }

    func testCommittedOpens() throws {
        var rows: [Data] = []
        for j in 1 ... 2 { for l in 0 ..< 3 { rows.append(row(j * 10 + l) + row(j * 10 + l + 100) + row(j * 10 + l + 200)) } }
        let c = try XCTUnwrap(Committed(layers: 3, steps: 2, dtype: "f16", rows: rows))
        XCTAssertEqual(c.root.hex, "c976c704055415c31bee1e80dde132ee3bb399d36bbb05b1561e51ef5410ff77")
        let o = try XCTUnwrap(c.open(j: 2, l: 0))
        XCTAssertEqual(Data(base64Encoded: o.x), row(20))
        XCTAssertEqual(o.path.count, 3)
        XCTAssertNil(c.open(j: 3, l: 0))
        XCTAssertNil(c.open(j: 1, l: 3))
        XCTAssertNil(Committed(layers: 3, steps: 2, dtype: "f16", rows: Array(rows.prefix(5))))
    }
}
