import XCTest

/// The panel opens where it was left (0.14.3).
final class PanelMemoryTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let name = "panel-memory-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    func testRoundTrip() {
        let d = defaults()
        PanelMemory(screen: "wallet", walletReturn: "apps", wallet: ["seats", "seat:12"]).save(to: d)
        XCTAssertEqual(PanelMemory.load(from: d), PanelMemory(screen: "wallet", walletReturn: "apps", wallet: ["seats", "seat:12"]))
    }

    func testNothingSaved() {
        XCTAssertNil(PanelMemory.load(from: defaults()))
    }

    func testFlowsAreNotPlaces() {
        XCTAssertEqual(PanelMemory(screen: "connect", walletReturn: "home", wallet: []).cleaned().screen, "home")
        XCTAssertEqual(PanelMemory(screen: "invite", walletReturn: "home", wallet: []).cleaned().screen, "home")
        XCTAssertEqual(PanelMemory(screen: "somethingNew", walletReturn: "home", wallet: []).cleaned().screen, "home")
        XCTAssertEqual(PanelMemory(screen: "settings", walletReturn: "home", wallet: []).cleaned().screen, "settings")
    }

    func testTheWordsAreNeverReopened() {
        let m = PanelMemory(screen: "wallet", walletReturn: "home", wallet: ["settings", "phrase"]).cleaned()
        XCTAssertEqual(m.wallet, ["settings"])
        // an unknown page ends the path there, so nothing after it opens on top of the wrong page
        XCTAssertEqual(PanelMemory(screen: "wallet", walletReturn: "home", wallet: ["future", "seats"]).cleaned().wallet, [])
    }

    func testInvitePageIsKept() {
        XCTAssertEqual(PanelMemory(screen: "wallet", walletReturn: "home", wallet: ["invite"]).cleaned().wallet, ["invite"])
    }

    func testWalletPagesOnlyOnTheWallet() {
        XCTAssertEqual(PanelMemory(screen: "apps", walletReturn: "home", wallet: ["seats"]).cleaned().wallet, [])
        XCTAssertEqual(PanelMemory(screen: "wallet", walletReturn: "wallet", wallet: []).cleaned().walletReturn, "home")
    }

    /// 0.18.1: how many wallet pages were opened from elsewhere is kept (Back from Seats opened on the home page goes home).
    func testEntry() {
        let d = UserDefaults(suiteName: "panel-memory-entry-test")!
        d.removePersistentDomain(forName: "panel-memory-entry-test")
        PanelMemory(screen: "wallet", walletReturn: "home", wallet: ["seats", "seat:3"], entry: 1).save(to: d)
        XCTAssertEqual(PanelMemory.load(from: d)?.entry, 1)
        XCTAssertEqual(PanelMemory(screen: "wallet", walletReturn: "home", wallet: ["seats"], entry: 4).cleaned().entry, 1)
        XCTAssertEqual(PanelMemory(screen: "home", walletReturn: "home", wallet: ["seats"], entry: 1).cleaned().entry, 0)
        XCTAssertNil(PanelMemory(screen: "wallet", walletReturn: "home", wallet: []).cleaned().entry)
    }
}
