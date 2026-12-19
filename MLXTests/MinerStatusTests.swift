import XCTest

/// 0.22: the home header says Mining (green, blinking) only while the Mac mines, and the one button is right.
final class MinerStatusTests: XCTestCase {
    private func s(_ f: (inout MinerStatus.Input) -> Void) -> MinerStatus {
        var i = MinerStatus.Input()
        i.model = "Qwen2.5 0.5B"
        i.waitingReason = "Ready"
        f(&i)
        return MinerStatus.of(i)
    }

    func testNoWalletIsNotMiningYet() {
        XCTAssertEqual(s { $0.linked = false; $0.job = .check }, MinerStatus(word: .notMiningYet, button: .none, line: .noWallet))
    }

    func testMiningAJob() {
        XCTAssertEqual(s { $0.job = .check }, MinerStatus(word: .mining, button: .pause, line: .job(paid: false, short: false, model: "Qwen2.5 0.5B")))
        XCTAssertEqual(s { $0.job = .check; $0.freeSeat = true }.line, .job(paid: false, short: true, model: "Qwen2.5 0.5B"))
        XCTAssertEqual(s { $0.job = .paid; $0.freeSeat = true }.line, .job(paid: true, short: false, model: "Qwen2.5 0.5B"))
        XCTAssertEqual(s { $0.job = .preparing }.line, .preparing)
        XCTAssertTrue(s { $0.job = .check }.mining)
    }

    func testBetweenJobsStaysMining() {
        // the gap between two jobs, and a free seat's wait for its next one, never blink the header
        XCTAssertEqual(s { _ in }.word, .mining)
        XCTAssertEqual(s { $0.waitingReason = "Waiting for the next job" }.word, .mining)
        XCTAssertEqual(s { $0.waitingReason = "Free seat: next job soon" }.button, .pause)
    }

    func testPausedHasStart() {
        XCTAssertEqual(s { $0.paused = true; $0.job = .check }, MinerStatus(word: .paused, button: .start, line: .youPaused))
        XCTAssertEqual(s { $0.networkOn = false }.word, .paused)
        XCTAssertEqual(s { $0.paused = true; $0.pausedFromPhone = true }.line, .fromYourIPhone)
        XCTAssertFalse(s { $0.paused = true }.mining)
    }

    func testOffline() {
        XCTAssertEqual(s { $0.online = false; $0.job = .check }, MinerStatus(word: .offline, button: .none, line: .offline))
        XCTAssertEqual(s { $0.waitingReason = "Offline" }.word, .offline)
        // paused wins over offline: Start stays the one button
        XCTAssertEqual(s { $0.online = false; $0.paused = true }.button, .start)
    }

    func testWaitingOnALimitHasStartAnyway() {
        XCTAssertEqual(s { $0.waitingReason = "Waiting for power" }, MinerStatus(word: .waiting, button: .startAnyway, line: .onBattery))
        XCTAssertEqual(s { $0.waitingReason = "Starts after 3 min idle"; $0.idleMinutes = 3 }.line, .untilYouAway(minutes: 3))
        XCTAssertEqual(s { $0.waitingReason = "Letting your Mac cool down" }.line, .coolingDown)
        XCTAssertEqual(s { $0.waitingReason = "Outside your hours (22:00–07:00)" }.line, .outsideHours)
        XCTAssertEqual(s { $0.waitingReason = "Low Power Mode is on" }.line, .lowPowerMode)
    }

    func testOwnModelWaitsWithoutButton() {
        XCTAssertEqual(s { $0.servingOwner = true }, MinerStatus(word: .waiting, button: .none, line: .ownModel))
        // a network job running still shows as mining
        XCTAssertEqual(s { $0.servingOwner = true; $0.job = .check }.word, .mining)
    }

    func testShortModel() {
        XCTAssertEqual(MinerStatus.shortModel("Qwen2.5 0.5B · 4-bit"), "Qwen2.5 0.5B")
        XCTAssertNil(MinerStatus.shortModel(""))
    }

    /// 0.22.5 (F-16): the line under the header on Waiting, and Change only for the owner's own limits.
    func testWaitReasonUnderTheHeader() {
        let battery = s { $0.waitingReason = "Waiting for power" }
        XCTAssertEqual(battery.word, .waiting)
        XCTAssertEqual(WaitReason.of(battery.line), .onBattery)
        XCTAssertEqual(WaitReason.of(s { $0.waitingReason = "Starts after 3 min idle"; $0.idleMinutes = 3 }.line), .away(minutes: 3))
        XCTAssertEqual(WaitReason.of(s { $0.waitingReason = "Letting your Mac cool down" }.line), .warm)
        XCTAssertEqual(WaitReason.of(s { $0.waitingReason = "Low Power Mode is on" }.line), .lowPower)
        XCTAssertEqual(WaitReason.of(s { $0.waitingReason = "Outside your hours (22:00–07:00)" }.line), .outsideHours)
        XCTAssertTrue(WaitReason.onBattery.changeOnThisMac)
        XCTAssertTrue(WaitReason.away(minutes: 3).changeOnThisMac)
        XCTAssertFalse(WaitReason.outsideHours.changeOnThisMac)
        XCTAssertFalse(WaitReason.warm.changeOnThisMac)
        XCTAssertFalse(WaitReason.lowPower.changeOnThisMac)
        // Paused and Offline keep saying why in the card
        XCTAssertNil(WaitReason.of(s { $0.paused = true }.line))
        XCTAssertNil(WaitReason.of(s { $0.online = false }.line))
        XCTAssertNil(WaitReason.of(s { $0.job = .check }.line))
    }

    /// 0.22.5 (F-17): the wallet page's round trip is the request less what mlx.app held on purpose.
    func testNetPingTrip() {
        XCTAssertEqual(NetPing.trip(total: 24.4, held: 0), 24)
        XCTAssertEqual(NetPing.trip(total: 3_250, held: 3_200), 50)
        XCTAssertEqual(NetPing.trip(total: 100, held: 400), 1)
        XCTAssertNil(NetPing.trip(total: .nan, held: 0))
        XCTAssertNil(NetPing.trip(total: 40_000, held: 0))
        XCTAssertTrue(NetPing.isNoAnswer(URLError(.notConnectedToInternet)))
        XCTAssertTrue(NetPing.isNoAnswer(URLError(.timedOut)))
        XCTAssertFalse(NetPing.isNoAnswer(URLError(.cancelled)))
        XCTAssertFalse(NetPing.isNoAnswer(CancellationError()))
    }
}
