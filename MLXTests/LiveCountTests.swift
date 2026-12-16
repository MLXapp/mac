import XCTest

final class LiveCountTests: XCTestCase {
    func testCountsUpWhileRunningAndStopsAtTheCap() {
        let at = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(LiveCount.value(base: 100, rate: 2, at: at, now: at.addingTimeInterval(10), running: true), 120)
        XCTAssertEqual(LiveCount.value(base: 100, rate: 2, at: at, now: at.addingTimeInterval(10_000), running: true), 1300)
        XCTAssertEqual(LiveCount.value(base: 100, rate: 2, at: at, now: at.addingTimeInterval(10), running: false), 100)
        XCTAssertEqual(LiveCount.value(base: 100, rate: 2, at: at, now: at.addingTimeInterval(-5), running: true), 100)
    }

    func testText() {
        XCTAssertEqual(LiveCount.text(412_318, decimals: 6), "+0.412318")
        XCTAssertEqual(LiveCount.text(120_000, decimals: 5), "+0.12000")
        XCTAssertEqual(LiveCount.text(1_234_500_000, decimals: 6), "+1,234.500000")
        XCTAssertEqual(LiveCount.text(16_679, decimals: 5), "+0.01667")
        XCTAssertEqual(LiveCount.text(0, decimals: 5), "0")
    }

    func testRatchetHoldsADipAndStartsOverEachDay() {
        let r = LiveCount.Ratchet(hold: 180)
        let t = Date(timeIntervalSince1970: 86_400 * 20_000 + 3_600)
        XCTAssertEqual(r.shown(1000, now: t), 1000)
        XCTAssertEqual(r.shown(400, now: t.addingTimeInterval(1)), 1000) // an hour being paid: held
        XCTAssertEqual(r.shown(1010, now: t.addingTimeInterval(20)), 1010) // back up
        XCTAssertEqual(r.shown(500, now: t.addingTimeInterval(21)), 1010)
        XCTAssertEqual(r.shown(500, now: t.addingTimeInterval(202)), 500) // stayed lower: a real correction
        XCTAssertEqual(r.shown(3, now: t.addingTimeInterval(86_400)), 3) // a new day
    }

    func testRatchetKeepsClimbingThroughADipWhileRunning() {
        let r = LiveCount.Ratchet(hold: 180)
        let t = Date(timeIntervalSince1970: 86_400 * 20_000 + 3_600)
        XCTAssertEqual(r.shown(1000, rate: 10, now: t), 1000)
        // a new read lands a little under what was shown: it never stands still, it climbs at half pace
        XCTAssertEqual(r.shown(990, rate: 10, now: t.addingTimeInterval(1)), 1005)
        XCTAssertEqual(r.shown(1000, rate: 10, now: t.addingTimeInterval(2)), 1010)
        // the reading catches up and takes over
        XCTAssertEqual(r.shown(1020, rate: 10, now: t.addingTimeInterval(3)), 1020)
    }
}
