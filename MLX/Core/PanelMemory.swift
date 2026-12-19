import Foundation

/// Where the panel was (0.14.3): the screen, where the wallet's back button leads, and the wallet's own pages. Closing
/// the panel keeps it as it is; quitting saves it, and the next launch opens the panel where it was left. Plain strings
/// so it stays readable across versions (an id this version doesn't know is dropped, never a crash).
struct PanelMemory: Codable, Equatable {
    var screen: String
    var walletReturn: String
    var wallet: [String]
    /// How many wallet pages were opened from elsewhere (`NativeWallet.entry`, 0.18.1); nil in what older versions saved.
    var entry: Int? = nil

    static let key = "panel.memory.v1"

    /// Screens that make sense to come back to. Connecting a wallet and the invite code are steps in a flow, not places.
    static let screens: Set<String> = ["home", "settings", "feedback", "wallet", "upgrade", "apps", "inbox"]

    /// Wallet pages that are kept. The 24 words always ask again, so that page is never reopened by itself.
    static func keeps(page: String) -> Bool {
        let kind = page.split(separator: ":", maxSplits: 1).first.map(String.init) ?? page
        return ["token", "locked", "activity", "seats", "seat", "buySeat", "send", "receive", "deposit", "swap", "trading", "tradeMove", "settings", "macs", "invite"].contains(kind)
    }

    /// What is saved: unknown screens become home, pages that aren't kept end the wallet's path there.
    func cleaned() -> PanelMemory {
        let s = Self.screens.contains(screen) ? screen : "home"
        let back = Self.screens.contains(walletReturn) && walletReturn != "wallet" ? walletReturn : "home"
        var pages: [String] = []
        for p in wallet {
            guard Self.keeps(page: p) else { break }
            pages.append(p)
        }
        let kept = s == "wallet" ? pages : []
        return PanelMemory(screen: s, walletReturn: back, wallet: kept, entry: entry.map { min(max(0, $0), kept.count) })
    }

    func save(to d: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(cleaned()) { d.set(data, forKey: Self.key) }
    }

    static func load(from d: UserDefaults = .standard) -> PanelMemory? {
        guard let data = d.data(forKey: key), let m = try? JSONDecoder().decode(PanelMemory.self, from: data) else { return nil }
        return m.cleaned()
    }
}
