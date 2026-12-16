import Foundation

/// The home screen's one status (0.21, "the simpler panel"): a dot, one sentence, one line under it and at most one
/// button. Pure, so every combination of pause, switches, connection and work can be tested (MLXTests/HomeStatusTests).
/// The sentence is the only place the panel says what the Mac is doing.
struct HomeStatus: Equatable {
    enum Dot: Equatable { case forYou, network, idle }
    enum Button: Equatable { case pause, resume, startNow, update, none }
    enum Sentence: Equatable { case workingForYou, servingNetwork, resting, paused, gettingReady, offline, off }

    /// What the line under the sentence says. Kept as data so the view words it in the Mac's language.
    enum Line: Equatable {
        /// "Qwen3.8 27B · 58 tokens a second" (no speed while the first token is on its way)
        case ownerModel(name: String, tokPerSec: Int?)
        /// "Network check · 399 tokens a second", "Paid job · …"
        case networkJob(paid: Bool, tokPerSec: Int?)
        /// "Getting the network's model ready" while the check model downloads or the Mac is measured
        case networkPreparing
        case untilYouResume
        case fromYourIPhone
        case downloadingModel
        case offline
        case turnOn
        case connectAgent
        /// "Starts after 3 minutes away"
        case startsAfterAway(minutes: Int)
        case startsWhenPluggedIn
        case waitingForJob
        case coolingDown
        case outsideHours
        case lowPowerMode
        /// "Starts when you press Start Now" (start by hand: "Start after I'm away for" is Never)
        case startByHand
        /// "Add a wallet to serve the network"
        case addWallet
        /// "MLX Node 0.22 is ready to install"
        case update(version: String)
        case starting
    }

    var dot: Dot
    var sentence: Sentence
    var line: Line
    var button: Button

    /// Everything the status depends on, read from the app at one moment.
    struct Input: Equatable {
        var online = true
        /// The owner's agent was served in the last two minutes (`AppModel.workingForOwner`).
        var servingOwner = false
        var ownerModelName = ""
        var ownerTokPerSec: Int?
        /// The For you switch, and whether this Mac can have the model at all (16 GB or more).
        var forYouOn = true
        var modelFits = true
        var modelDownloading = false
        var modelReady = false
        /// Any program on this Mac has called the port with the key.
        var agentSeen = false
        /// The For the network switch.
        var networkOn = true
        /// Linked to a wallet (network work needs one).
        var linked = true
        /// `Limits.paused`: the owner (or the phone) paused; with "Never" it means not started.
        var paused = false
        var pausedFromPhone = false
        /// "Start after I'm away for: Never" (`Limits.manual`).
        var startByHand = false
        /// A network job runs (or its model loads, or the Mac is measured).
        var networkJob: NetworkJob?
        enum NetworkJob: Equatable { case check, paid, preparing }
        var networkTokPerSec: Int?
        /// The scheduler's English reason while it waits ("Starts after 3 min idle", "Waiting for power", "Ready", …).
        var waitingReason = ""
        var idleMinutes = 3
        /// A newer MLX Node to install.
        var updateVersion: String?
    }

    static func of(_ i: Input) -> HomeStatus {
        let forYouOn = i.forYouOn && i.modelFits
        var s: HomeStatus = {
            if i.servingOwner {
                return HomeStatus(dot: .forYou, sentence: .workingForYou, line: .ownerModel(name: i.ownerModelName, tokPerSec: i.ownerTokPerSec), button: .pause)
            }
            if i.paused && (!i.startByHand || i.pausedFromPhone) {
                return HomeStatus(dot: .idle, sentence: .paused, line: i.pausedFromPhone ? .fromYourIPhone : .untilYouResume, button: .resume)
            }
            if !forYouOn && !(i.networkOn && i.linked) {
                return HomeStatus(dot: .idle, sentence: .off, line: .turnOn, button: .none)
            }
            if !i.online {
                return HomeStatus(dot: .idle, sentence: .offline, line: .offline, button: .none)
            }
            if let job = i.networkJob, i.networkOn, i.linked {
                switch job {
                case .check: return HomeStatus(dot: .network, sentence: .servingNetwork, line: .networkJob(paid: false, tokPerSec: i.networkTokPerSec), button: .pause)
                case .paid: return HomeStatus(dot: .network, sentence: .servingNetwork, line: .networkJob(paid: true, tokPerSec: i.networkTokPerSec), button: .pause)
                case .preparing: return HomeStatus(dot: .network, sentence: .servingNetwork, line: .networkPreparing, button: .pause)
                }
            }
            if forYouOn && i.modelDownloading {
                return HomeStatus(dot: .idle, sentence: .gettingReady, line: .downloadingModel, button: .none)
            }
            return resting(i, forYouOn: forYouOn)
        }()
        // a new version takes the line's place (and the button) for as long as it shows
        if let v = i.updateVersion, s.sentence != .off {
            s.line = .update(version: v)
            s.button = .update
        }
        return s
    }

    private static func resting(_ i: Input, forYouOn: Bool) -> HomeStatus {
        let network = i.networkOn && i.linked
        // Start Now only means something when network work could start
        let start: Button = network ? .startNow : .none
        if forYouOn && i.modelReady && !i.agentSeen {
            return HomeStatus(dot: .idle, sentence: .resting, line: .connectAgent, button: start)
        }
        if !i.linked && i.networkOn {
            return HomeStatus(dot: .idle, sentence: .resting, line: .addWallet, button: .none)
        }
        guard network else {
            // For you on, the network switch off: resting until the agent calls
            return HomeStatus(dot: .idle, sentence: .resting, line: i.agentSeen ? .waitingForJob : .connectAgent, button: .none)
        }
        if i.startByHand && i.paused {
            return HomeStatus(dot: .idle, sentence: .resting, line: .startByHand, button: .startNow)
        }
        return HomeStatus(dot: .idle, sentence: .resting, line: reasonLine(i.waitingReason, idleMinutes: i.idleMinutes), button: start)
    }

    /// The scheduler's reason, in the panel's words.
    static func reasonLine(_ r: String, idleMinutes: Int) -> Line {
        if r.hasPrefix("Starts after ") || r == "You're back" { return .startsAfterAway(minutes: max(1, idleMinutes)) }
        switch r {
        case "Waiting for power", "Unplugged": return .startsWhenPluggedIn
        case "Letting your Mac cool down", "Cooling down": return .coolingDown
        case "Low Power Mode is on", "Low Power Mode": return .lowPowerMode
        case "Starting…", "Waiting for mlx.app": return .starting
        case "Offline": return .offline
        default: break
        }
        if r.hasPrefix("Outside your hours") { return .outsideHours }
        return .waitingForJob
    }
}
