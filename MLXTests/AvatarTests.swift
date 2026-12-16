import XCTest

/// The wallet pictures are the explorer's (fix list F-9): for every name, the Swift port writes exactly the SVG
/// that mlx.app's lib/avatar.ts writes. Vectors: mac/MLXTests/avatar-vectors.json, made from the site's own code
/// (`avatarSvg(name)` for 16 names covering all four styles; regenerate after any change to lib/avatar.ts).
final class AvatarTests: XCTestCase {
    func testSameSvgAsTheSite() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("avatar-vectors.json")
        let rows = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [[String]]
        XCTAssertEqual(rows.count, 16)
        var styles = Set<String>()
        for r in rows {
            XCTAssertEqual(Avatar.svg(r[0]), r[1], "picture for \(r[0])")
            styles.insert(Avatar.picture(r[0]).style.rawValue)
        }
        XCTAssertEqual(styles.count, 4, "the vectors cover every style")
    }

    func testNameFormsGiveOnePicture() {
        XCTAssertEqual(Avatar.svg("luca.mlx"), Avatar.svg("luca"))
        XCTAssertEqual(Avatar.svg(" Luca.MLX "), Avatar.svg("luca"))
    }
}
