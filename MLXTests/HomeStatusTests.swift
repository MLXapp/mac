import XCTest

/// 0.21: the home screen shows exactly one status, and the right one, for every combination that matters.
final class HomeStatusTests: XCTestCase {
    private func s(_ f: (inout HomeStatus.Input) -> Void) -> HomeStatus {
        var i = HomeStatus.Input()
        i.ownerModelName = "Qwen3 8B"
        f(&i)
        return HomeStatus.of(i)
    }

    func testWorkingForYouWinsOverEverything() {
        let x = s { $0.servingOwner = true; $0.ownerTokPerSec = 58; $0.networkJob = .check; $0.paused = true }
        XCTAssertEqual(x.sentence, .workingForYou)
        XCTAssertEqual(x.dot, .forYou)
        XCTAssertEqual(x.line, .ownerModel(name: "Qwen3 8B", tokPerSec: 58))
        XCTAssertEqual(x.button, .pause)
    }

    func testServingTheNetwork() {
        XCTAssertEqual(s { $0.networkJob = .check; $0.networkTokPerSec = 399 }, HomeStatus(dot: .network, sentence: .servingNetwork, line: .networkJob(paid: false, tokPerSec: 399), button: .pause))
        XCTAssertEqual(s { $0.networkJob = .paid }.line, .networkJob(paid: true, tokPerSec: nil))
        // no wallet or the switch off: a running job isn't shown as network work
        XCTAssertNotEqual(s { $0.networkJob = .check; $0.linked = false }.sentence, .servingNetwork)
        XCTAssertNotEqual(s { $0.networkJob = .check; $0.networkOn = false }.sentence, .servingNetwork)
    }

    func testPaused() {
        XCTAssertEqual(s { $0.paused = true }, HomeStatus(dot: .idle, sentence: .paused, line: .untilYouResume, button: .resume))
        XCTAssertEqual(s { $0.paused = true; $0.pausedFromPhone = true }.line, .fromYourIPhone)
        // "Never": paused means not started yet
        XCTAssertEqual(s { $0.paused = true; $0.startByHand = true }, HomeStatus(dot: .idle, sentence: .resting, line: .startByHand, button: .startNow))
        XCTAssertEqual(s { $0.paused = true; $0.startByHand = true; $0.pausedFromPhone = true }.sentence, .paused)
    }

    func testOffOfflineGettingReady() {
        XCTAssertEqual(s { $0.forYouOn = false; $0.networkOn = false }, HomeStatus(dot: .idle, sentence: .off, line: .turnOn, button: .none))
        XCTAssertEqual(s { $0.modelFits = false; $0.networkOn = false }.sentence, .off)
        XCTAssertEqual(s { $0.online = false }, HomeStatus(dot: .idle, sentence: .offline, line: .offline, button: .none))
        XCTAssertEqual(s { $0.modelDownloading = true }, HomeStatus(dot: .idle, sentence: .gettingReady, line: .downloadingModel, button: .none))
        // network work while the model downloads is shown as network work
        XCTAssertEqual(s { $0.modelDownloading = true; $0.networkJob = .check }.sentence, .servingNetwork)
    }

    func testResting() {
        XCTAssertEqual(s { $0.agentSeen = true; $0.modelReady = true; $0.waitingReason = "Starts after 3 min idle" },
                       HomeStatus(dot: .idle, sentence: .resting, line: .startsAfterAway(minutes: 3), button: .startNow))
        XCTAssertEqual(s { $0.modelReady = true; $0.agentSeen = false }.line, .connectAgent)
        XCTAssertEqual(s { $0.agentSeen = true; $0.waitingReason = "Waiting for power" }.line, .startsWhenPluggedIn)
        XCTAssertEqual(s { $0.agentSeen = true; $0.waitingReason = "Ready" }.line, .waitingForJob)
        XCTAssertEqual(s { $0.agentSeen = true; $0.waitingReason = "Outside your hours (22:00–07:00)" }.line, .outsideHours)
        // no wallet: nothing to start
        XCTAssertEqual(s { $0.agentSeen = true; $0.linked = false }, HomeStatus(dot: .idle, sentence: .resting, line: .addWallet, button: .none))
    }

    func testUpdateTakesTheLine() {
        let x = s { $0.servingOwner = true; $0.updateVersion = "0.22.0" }
        XCTAssertEqual(x.sentence, .workingForYou)
        XCTAssertEqual(x.line, .update(version: "0.22.0"))
        XCTAssertEqual(x.button, .update)
        XCTAssertEqual(s { $0.forYouOn = false; $0.networkOn = false; $0.updateVersion = "0.22.0" }.button, .none)
    }

    /// Every combination gives one status with a button that fits it.
    func testEveryCombinationHasOneStatus() {
        for bits in 0 ..< (1 << 10) {
            let x = s {
                $0.online = bits & 1 != 0
                $0.servingOwner = bits & 2 != 0
                $0.forYouOn = bits & 4 != 0
                $0.modelDownloading = bits & 8 != 0
                $0.networkOn = bits & 16 != 0
                $0.linked = bits & 32 != 0
                $0.paused = bits & 64 != 0
                $0.startByHand = bits & 128 != 0
                $0.networkJob = bits & 256 != 0 ? .check : nil
                $0.agentSeen = bits & 512 != 0
            }
            switch x.sentence {
            case .workingForYou, .servingNetwork: XCTAssertEqual(x.button, .pause)
            case .paused: XCTAssertEqual(x.button, .resume)
            case .off, .offline, .gettingReady: XCTAssertEqual(x.button, .none)
            case .resting: XCTAssertTrue([.startNow, .none].contains(x.button))
            }
        }
    }
}
