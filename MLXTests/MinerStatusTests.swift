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
}
