import Combine
import Foundation

// The panel's place as plain strings (PanelMemory), for the screens and wallet pages of this version.

extension AppModel.Screen {
    var memoryID: String {
        switch self {
        case .home: return "home"
        case .settings: return "settings"
        case .feedback: return "feedback"
        case .connect: return "connect"
        case .invite: return "invite"
        case .wallet: return "wallet"
        case .upgrade: return "upgrade"
        case .inbox: return "inbox"
        case .forYou: return "forYou"
        case .network: return "network"
        case .limits: return "limits"
        case .connectAgent: return "connectAgent"
        }
    }

    init?(memoryID: String) {
        switch memoryID {
        case "home": self = .home
        case "settings": self = .settings
        case "feedback": self = .feedback
        case "wallet": self = .wallet
        case "upgrade": self = .upgrade
        case "inbox": self = .inbox
        case "forYou": self = .forYou
        case "network": self = .network
        case "limits": self = .limits
        default: return nil
        }
    }
}

extension NativeWallet.Page {
    var memoryID: String {
        switch self {
        case .token(let t): return "token:\(t)"
        case .locked: return "locked"
        case .activity: return "activity"
        case .seats: return "seats"
        case .seat(let id): return "seat:\(id)"
        case .buySeat(let t): return "buySeat:\(t)"
        case .send: return "send"
        case .receive: return "receive"
        case .deposit: return "deposit"
        case .swap(let buy): return buy ? "swap:buy" : "swap:sell"
        case .trading: return "trading"
        case .tradeMove(let moveIn): return moveIn ? "tradeMove:in" : "tradeMove:out"
        case .settings: return "settings"
        case .phrase: return "phrase"
        case .macs: return "macs"
        case .invite: return "invite"
        case .network: return "network"
        case .level(let l): return "level:\(l)"
        case .person(let n): return "person:\(n)"
        }
    }

    init?(memoryID: String) {
        let parts = memoryID.split(separator: ":", maxSplits: 1).map(String.init)
        let arg = parts.count > 1 ? parts[1] : ""
        switch parts.first ?? "" {
        case "token" where !arg.isEmpty: self = .token(arg)
        case "locked": self = .locked
        case "activity": self = .activity
        case "seats": self = .seats
        case "seat": guard let id = Int(arg) else { return nil }; self = .seat(id)
        case "buySeat" where !arg.isEmpty: self = .buySeat(arg)
        case "send": self = .send
        case "receive": self = .receive
        case "deposit": self = .deposit
        case "swap": self = .swap(buy: arg != "sell")
        case "trading": self = .trading
        case "tradeMove": self = .tradeMove(moveIn: arg != "out")
        case "settings": self = .settings
        case "macs": self = .macs
        case "invite": self = .invite
        case "network": self = .network
        case "level": guard let l = Int(arg), (1...5).contains(l) else { return nil }; self = .level(l)
        case "person" where arg.hasSuffix(".mlx") && arg.count <= 40: self = .person(arg)
        default: return nil
        }
    }
}

extension AppModel {
    /// Saves the panel's place whenever the screen or the wallet's pages change (a fifth of a second after the last
    /// change), so a quit or a restart opens the panel where it was.
    func rememberPanelPlace() -> AnyCancellable {
        Publishers.CombineLatest4($screen, $walletReturn, NativeWallet.shared.$path, NativeWallet.shared.$entry)
            .dropFirst()
            .debounce(for: .milliseconds(200), scheduler: RunLoop.main)
            .sink { s, back, path, entry in
                PanelMemory(screen: s.memoryID, walletReturn: back.memoryID, wallet: path.map(\.memoryID), entry: entry).save()
            }
    }
}
