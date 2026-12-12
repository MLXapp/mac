import XCTest

/// What comes from outside MLX Node (mlx.app replies, commands from the phone, links and copies from the wallet page)
/// is made safe before the app acts on it (security review, 26 Oct 2026).
final class SafeNumberTests: XCTestCase {
    func testClampsBeforeConverting() {
        XCTAssertEqual(Safe.int(1e300, in: 0...60), 60)
        XCTAssertEqual(Safe.int(-1e300, in: 0...60), 0)
        XCTAssertEqual(Safe.int(.infinity, in: 20...75), 75)
        XCTAssertEqual(Safe.int(-.infinity, in: 20...75), 20)
        XCTAssertNil(Safe.int(.nan, in: 0...60))
        XCTAssertNil(Safe.int(nil, in: 0...60))
        XCTAssertEqual(Safe.int(7.6, in: 0...60), 8)
        XCTAssertEqual(Safe.int(7.4, in: 0...60), 7)
        XCTAssertEqual(Safe.int(30, in: 0...60), 30)
        // the whole Int range: values past Int.max (which Int(_:) would trap on) stop at the ends
        XCTAssertEqual(Safe.int(1e19, in: Int.min...Int.max), Int.max)
        XCTAssertEqual(Safe.int(-1e19, in: Int.min...Int.max), Int.min)
        XCTAssertEqual(Safe.int(9.2e18, in: Int.min...Int.max), 9_200_000_000_000_000_000)
    }

    func testCount() {
        XCTAssertEqual(Safe.count(1e30), Int.max)
        XCTAssertEqual(Safe.count(-5), 0)
        XCTAssertEqual(Safe.count(.nan), 0)
        XCTAssertEqual(Safe.count(41_666.6), 41_667)
    }
}

final class RemoteLimitsTests: XCTestCase {
    private struct Reply: Decodable { let commands: LenientList<RemoteCommand> }

    private func decode(_ json: String) throws -> [RemoteCommand] {
        try JSONDecoder().decode(Reply.self, from: Data(json.utf8)).commands.items
    }

    func testHugeAndWrongNumbersNeverTrap() throws {
        let cmds = try decode(#"{"commands":[{"id":"a","action":"limits","limits":{"idleMinutes":1e300,"memoryPct":"5","hoursFrom":-3,"hoursTo":25.4,"onlyOnAC":"yes","maxThermal":3,"paused":true}}]}"#)
        XCTAssertEqual(cmds.count, 1)
        let r = try XCTUnwrap(cmds.first?.limits)
        XCTAssertEqual(r.idleMinutes, 1e300)
        XCTAssertEqual(r.memoryPct, 5)
        XCTAssertNil(r.onlyOnAC)
        XCTAssertNil(r.maxThermal)
        let l = r.applied(to: Limits())
        XCTAssertEqual(l.idleMinutes, 60)
        XCTAssertEqual(l.memoryPct, 20)
        XCTAssertEqual(l.hoursFrom, 0)
        XCTAssertEqual(l.hoursTo, 0)  // 24 is midnight, the same as 0
        XCTAssertEqual(l.onlyOnAC, Limits().onlyOnAC)
        XCTAssertEqual(l.maxThermal, "fair")
        XCTAssertTrue(l.paused)
    }

    func testGoodLimitsApply() {
        let r = RemoteLimits(idleMinutes: 5, memoryPct: 60, hoursFrom: 22, hoursTo: 7, onlyOnAC: false, maxThermal: "serious", paused: false)
        var base = Limits()
        base.paused = true
        let l = r.applied(to: base)
        XCTAssertEqual(l.idleMinutes, 5)
        XCTAssertEqual(l.memoryPct, 60)
        XCTAssertEqual(l.hoursFrom, 22)
        XCTAssertEqual(l.hoursTo, 7)
        XCTAssertFalse(l.onlyOnAC)
        XCTAssertEqual(l.maxThermal, "serious")
        XCTAssertFalse(l.paused)
    }

    func testUnknownThermalAndMissingFieldsKeepTheMacsOwn() {
        var base = Limits()
        base.maxThermal = "serious"
        base.memoryPct = 40
        let l = RemoteLimits(maxThermal: "critical").applied(to: base)
        XCTAssertEqual(l.maxThermal, "serious")
        XCTAssertEqual(l.memoryPct, 40)
    }

    func testOneBadCommandDoesNotHideTheOthers() throws {
        let cmds = try decode(#"{"commands":[{"id":"a","action":"limits","limits":{"idleMinutes":"x"}},5,{"action":"pause"},{"id":"b","action":"pause"},"text",{"id":"c","action":"limits","limits":"nope"},null]}"#)
        XCTAssertEqual(cmds.map(\.id), ["a", "b", "c"])
        XCTAssertNil(cmds[0].limits?.idleMinutes)
        XCTAssertNil(cmds[2].limits)
    }
}

final class LinkPolicyTests: XCTestCase {
    private func outside(_ s: String) -> Bool { LinkPolicy.opensOutside(URL(string: s)!) }

    func testOnlyWebMailAndPaymentLinksLeaveThePanel() {
        XCTAssertTrue(outside("https://github.com/MLXapp"))
        XCTAssertTrue(outside("HTTPS://Example.com/x"))
        XCTAssertTrue(outside("http://example.com"))
        XCTAssertTrue(outside("mailto:support@mlx.app"))
        // the checkout's "Open in wallet" (lib/pay): the wallet app asks before paying
        XCTAssertTrue(outside("solana:7xKX?amount=25&spl-token=EPjF"))
        XCTAssertTrue(outside("ethereum:0xabc@1/transfer?address=0xdef&uint256=1"))
        XCTAssertTrue(outside("bitcoin:bc1qxyz?amount=0.001"))

        XCTAssertFalse(outside("file:///Applications/Calculator.app"))
        XCTAssertFalse(outside("file:///Users/luca/Downloads/x.command"))
        XCTAssertFalse(outside("mlx://yield?by=harness&minutes=60"))
        XCTAssertFalse(outside("x-apple.systempreferences:com.apple.preference.security"))
        XCTAssertFalse(outside("smb://evil.example/share"))
        XCTAssertFalse(outside("vnc://evil.example"))
        XCTAssertFalse(outside("javascript:alert(1)"))
        XCTAssertFalse(outside("data:text/html,hi"))
        XCTAssertFalse(outside("ssh://evil.example"))
        XCTAssertFalse(outside("https:///no-host"))
    }

    private func page(_ s: String, _ local: String? = nil) -> Bool { LinkPolicy.isMLXPage(URL(string: s)!, localHost: local) }

    func testMLXPages() {
        XCTAssertTrue(page("https://wallet.mlx.app/?view=settings"))
        XCTAssertTrue(page("https://mlx.app/download"))
        XCTAssertTrue(page("https://WALLET.MLX.APP/"))
        XCTAssertTrue(page("blob:https://wallet.mlx.app/6f1c7d6e-1111-2222-3333-444455556666"))
        XCTAssertTrue(page("http://localhost:3031/wallet", "localhost"))

        XCTAssertFalse(page("http://mlx.app/"))
        XCTAssertFalse(page("https://evilmlx.app/"))
        XCTAssertFalse(page("https://mlx.app.evil.example/"))
        XCTAssertFalse(page("blob:https://evil.example/6f1c7d6e"))
        XCTAssertFalse(page("blob:blob:https://wallet.mlx.app/x"))
        XCTAssertFalse(page("http://localhost:3031/wallet"))
        XCTAssertFalse(page("file:///Users/luca/x.csv"))
        XCTAssertFalse(page("data:text/csv,a,b"))
    }
}

final class SecretTests: XCTestCase {
    func testRecoveryPhrases() {
        let w24 = Array(repeating: "abandon", count: 23) + ["art"]
        XCTAssertTrue(Secret.looksLikeRecoveryPhrase(w24.joined(separator: " ")))
        XCTAssertTrue(Secret.looksLikeRecoveryPhrase("legal winner thank year wave sausage worth useful legal winner thank yellow"))
        XCTAssertTrue(Secret.looksLikeRecoveryPhrase(w24.joined(separator: "\n")))
        XCTAssertFalse(Secret.looksLikeRecoveryPhrase(Array(w24.prefix(13)).joined(separator: " ")))
        XCTAssertFalse(Secret.looksLikeRecoveryPhrase("Legal winner thank year wave sausage worth useful legal winner thank yellow"))
        XCTAssertFalse(Secret.looksLikeRecoveryPhrase("https://wallet.mlx.app/?ref=luca"))
        XCTAssertFalse(Secret.looksLikeRecoveryPhrase("luca.mlx"))
        XCTAssertFalse(Secret.looksLikeRecoveryPhrase(""))
    }
}

final class RelinkTests: XCTestCase {
    func testDecide() {
        XCTAssertEqual(Relink.decide(reported: "luca.mlx", known: "luca.mlx", connecting: false), .same)
        XCTAssertEqual(Relink.decide(reported: "luca.mlx", known: "", connecting: false), .record)
        XCTAssertEqual(Relink.decide(reported: "thief.mlx", known: "luca.mlx", connecting: false), .notice)
        // a connect started on this Mac records its own wallet when it finishes
        XCTAssertEqual(Relink.decide(reported: "anna.mlx", known: "luca.mlx", connecting: true), .leave)
        XCTAssertEqual(Relink.decide(reported: nil, known: "luca.mlx", connecting: false), .leave)
        XCTAssertEqual(Relink.decide(reported: "", known: "luca.mlx", connecting: false), .leave)
    }

    func testSavedUntilCleared() throws {
        let d = try XCTUnwrap(UserDefaults(suiteName: "app.mlx.mac.tests.relink"))
        Relink.clear(d)
        XCTAssertNil(Relink.load(d))
        let n = Relink(account: "thief.mlx", at: Date(timeIntervalSince1970: 1_793_000_000))
        n.save(d)
        XCTAssertEqual(Relink.load(d), n)
        Relink.clear(d)
        XCTAssertNil(Relink.load(d))
    }
}
