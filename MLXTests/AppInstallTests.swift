import XCTest

/// MLX Node installs and updates the other MLX apps (0.11): who may be installed, and where.
final class AppInstallTests: XCTestCase {
    func testRequirementOnlyForOurApps() {
        XCTAssertNotNil(UpdateKit.catalogRequirement(bundleID: "app.mlx.trade"))
        XCTAssertNotNil(UpdateKit.catalogRequirement(bundleID: "app.mlx.studio"))
        XCTAssertNil(UpdateKit.catalogRequirement(bundleID: "app.mlx.mac"), "MLX Node updates itself another way")
        XCTAssertNil(UpdateKit.catalogRequirement(bundleID: "app.mlx.trade.helper"), "never a helper inside an app")
        XCTAssertNil(UpdateKit.catalogRequirement(bundleID: "com.apple.Safari"))
        XCTAssertNil(UpdateKit.catalogRequirement(bundleID: "app.mlx.trade\" or anchor apple"), "no quotes into the requirement")
        let r = UpdateKit.catalogRequirement(bundleID: "app.mlx.trade")!
        XCTAssertTrue(r.contains(#"identifier "app.mlx.trade""#))
        XCTAssertTrue(r.contains(#"certificate leaf[subject.OU] = "CCKXS9W488""#))
        XCTAssertTrue(r.contains("1.2.840.113635.100.6.1.13"), "Developer ID Application only")
    }

    private let home = "/Users/luca"

    func testFreshGoesToApplications() {
        let p = UpdateKit.appInstallPlan(version: "0.1.35", fileName: "MLX Trader.app", home: home, found: [], writable: { _ in true })
        XCTAssertEqual(p, .init(kind: .fresh, path: "/Applications/MLX Trader.app", previous: nil))
        let q = UpdateKit.appInstallPlan(version: "0.1.35", fileName: "MLX Trader.app", home: home, found: [], writable: { $0 != "/Applications" })
        XCTAssertEqual(q.path, "/Users/luca/Applications/MLX Trader.app")
    }

    func testNeverDowngradesAndKeepsTheName() {
        let found = [(path: "/Applications/MLX Trade.app", version: "0.1.24")]
        XCTAssertEqual(UpdateKit.appInstallPlan(version: "0.1.24", fileName: "MLX Trader.app", home: home, found: found, writable: { _ in true }).kind, .open)
        XCTAssertEqual(UpdateKit.appInstallPlan(version: "0.1.20", fileName: "MLX Trader.app", home: home, found: found, writable: { _ in true }).kind, .open)
        let up = UpdateKit.appInstallPlan(version: "0.1.35", fileName: "MLX Trader.app", home: home, found: found, writable: { _ in true })
        XCTAssertEqual(up, .init(kind: .replace, path: "/Applications/MLX Trade.app", previous: "0.1.24"), "replaced where it is (the app renames itself)")
    }

    func testNewestCopyDecides() {
        let found = [(path: "/Applications/MLX Harness.app", version: "0.5.5"), (path: "/Users/luca/Applications/MLX Harness.app", version: "0.5.6")]
        XCTAssertEqual(UpdateKit.appInstallPlan(version: "0.5.6", fileName: "MLX Harness.app", home: home, found: found, writable: { _ in true }).kind, .open)
        let up = UpdateKit.appInstallPlan(version: "0.5.7", fileName: "MLX Harness.app", home: home, found: found, writable: { _ in true })
        XCTAssertEqual(up.path, "/Users/luca/Applications/MLX Harness.app")
    }

    func testOlderCopyInAFolderThatCantBeWritten() {
        let found = [(path: "/Applications/MLX Harness.app", version: "0.5.5")]
        let p = UpdateKit.appInstallPlan(version: "0.5.6", fileName: "MLX Harness.app", home: home, found: found, writable: { $0 != "/Applications" })
        XCTAssertEqual(p, .init(kind: .fresh, path: "/Users/luca/Applications/MLX Harness.app", previous: "0.5.5"))
    }

    /// 0.19 has no store window: the old store and install links just open the panel, and never install anything.
    func testInstallLinksOpenThePanel() {
        for link in ["mlx://install?app=harness", "mlx://apps", "mlx://store", "mlx://store?app=lm-studio", "mlx://install?app=../../x", "mlx://open"] {
            XCTAssertEqual(LinkCommand.parse(URL(string: link)!), .show, link)
        }
    }
}
