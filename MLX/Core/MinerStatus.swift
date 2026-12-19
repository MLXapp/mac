import Foundation

/// The home screen's header (0.22, "the miner"): one word with its dot, the one button, and the line on the Mining
/// activity card. Pure, so every combination of wallet, pause, connection, limits and work can be tested
/// (MLXTests/MinerStatusTests). Board N22Home: green blinking dot while mining, grey otherwise.
struct MinerStatus: Equatable {
    enum Word: Equatable { case mining, paused, waiting, offline, notMiningYet }
    enum Button: Equatable { case pause, start, startAnyway, none }

    /// What the Mining activity card says at its right: the job kind, or why the Mac isn't mining.
    enum Line: Equatable {
        /// "Check job · Qwen2.5 0.5B", "Paid job · Qwen2.5 0.5B", "Check job · short" (a free seat's short jobs)
        case job(paid: Bool, short: Bool, model: String?)
        /// "Getting the model ready" (the check model downloads, or the Mac is measured)
        case preparing
        case youPaused
        case fromYourIPhone
        case onBattery
        case untilYouAway(minutes: Int)
        case coolingDown
        case outsideHours
        case lowPowerMode
        case ownModel
        case offline
        case noWallet
    }

    var word: Word
    var button: Button
    var line: Line

    /// The dot blinks green only while mining.
    var mining: Bool { word == .mining }

    struct Input: Equatable {
        var linked = true
        var online = true
        /// `Limits.paused`, or the network switch off (0.21 Macs that turned it off).
        var paused = false
        var networkOn = true
        var pausedFromPhone = false
        /// The owner's own local model answered in the last two minutes (kept for Macs that had it, 0.22 hides it).
        var servingOwner = false
        var job: Job?
        enum Job: Equatable { case check, paid, preparing }
        /// A free seat: its jobs are the short edition.
        var freeSeat = false
        /// "Qwen2.5 0.5B" (without " · 4-bit").
        var model: String?
        /// The scheduler's English reason while it waits ("Ready", "Waiting for power", "Starts after 3 min idle", …).
        var waitingReason = ""
        var idleMinutes = 0
    }

    static func of(_ i: Input) -> MinerStatus {
        guard i.linked else { return MinerStatus(word: .notMiningYet, button: .none, line: .noWallet) }
        if i.paused || !i.networkOn {
            return MinerStatus(word: .paused, button: .start, line: i.pausedFromPhone ? .fromYourIPhone : .youPaused)
        }
        if !i.online { return MinerStatus(word: .offline, button: .none, line: .offline) }
        if let job = i.job {
            switch job {
            case .check: return MinerStatus(word: .mining, button: .pause, line: .job(paid: false, short: i.freeSeat, model: i.model))
            case .paid: return MinerStatus(word: .mining, button: .pause, line: .job(paid: true, short: false, model: i.model))
            case .preparing: return MinerStatus(word: .mining, button: .pause, line: .preparing)
            }
        }
        if i.servingOwner { return MinerStatus(word: .waiting, button: .none, line: .ownModel) }
        if let limit = limitLine(i.waitingReason, idleMinutes: i.idleMinutes) {
            return MinerStatus(word: .waiting, button: .startAnyway, line: limit)
        }
        if i.waitingReason == "Offline" { return MinerStatus(word: .offline, button: .none, line: .offline) }
        // between two jobs, or waiting for a free seat's next one: still mining (the card keeps the last job's line)
        return MinerStatus(word: .mining, button: .pause, line: .job(paid: false, short: i.freeSeat, model: i.model))
    }

    /// A limit the owner set holds the Mac back (Start Anyway overrides it until the next pause).
    static func limitLine(_ r: String, idleMinutes: Int) -> Line? {
        if r.hasPrefix("Starts after ") || r == "You're back" { return .untilYouAway(minutes: max(1, idleMinutes)) }
        switch r {
        case "Waiting for power", "Unplugged": return .onBattery
        case "Letting your Mac cool down", "Cooling down": return .coolingDown
        case "Low Power Mode is on", "Low Power Mode": return .lowPowerMode
        default: break
        }
        if r.hasPrefix("Outside your hours") { return .outsideHours }
        return nil
    }

    /// "Qwen2.5 0.5B · 4-bit" → "Qwen2.5 0.5B".
    static func shortModel(_ s: String?) -> String? {
        guard let s, !s.isEmpty else { return nil }
        return s.components(separatedBy: " · ").first
    }
}

/// Why the Mac waits, as the line under the header says it: the reason (ink), what ends the wait (grey), and whether the
/// owner set the limit (then a blue Change opens This Mac). Board B22Home, fourth panel.
enum WaitReason: Equatable {
    case onBattery, away(minutes: Int), warm, lowPower, outsideHours

    static func of(_ l: MinerStatus.Line) -> WaitReason? {
        switch l {
        case .onBattery: return .onBattery
        case .untilYouAway(let n): return .away(minutes: n)
        case .coolingDown: return .warm
        case .lowPowerMode: return .lowPower
        case .outsideHours: return .outsideHours
        default: return nil
        }
    }

    /// A limit the owner set that This Mac can change (plugged in, pause while used): the line gets a blue Change.
    /// The hours are a limit too, but This Mac has no row for them (they are set from the iPhone app), so Change would
    /// open a page that can't change them: no Change there until This Mac has an hours row.
    var changeOnThisMac: Bool {
        switch self {
        case .onBattery, .away: return true
        case .outsideHours, .warm, .lowPower: return false
        }
    }
}
