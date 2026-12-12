import AppKit
import CryptoKit
import LocalAuthentication
import Security
import SwiftUI

/// The MLX wallet, native in MLX Node (0.12; plan "MLX Node as the hub", phases 2–4, 28 Oct 2026: "the entire
/// wallet native in MLX Node"). The wallet's seed lives once on this Mac in the shared keychain item (MLXKit
/// `SharedWallet`, also used by MLX Trader): its name is readable without unlocking, so balances, activity and live
/// mining show at once from public data; signing needs Touch ID or the Mac's password, asked again for every action
/// that moves money or shows the 24 words. Signed reads (seats, Macs, the US confirmation) use the keys kept in memory
/// after the first unlock, until the Mac sleeps or locks its screen.
@MainActor
final class NativeWallet: ObservableObject {
    static let shared = NativeWallet()

    /// Pages inside the wallet, pushed and popped with a slide.
    enum Page: Hashable {
        case token(String), locked, activity, seats, seat(Int), buySeat(String), send, receive, deposit, swap(buy: Bool), settings, phrase, macs, invite
    }

    @Published private(set) var name: String? = NativeWallet.savedName()
    @Published private(set) var unlocked = false
    /// When the open session ends (nil while locked). Each use moves it on by the chosen length.
    @Published private(set) var unlockedUntil: Date?
    /// How long the wallet stays open after Touch ID, the 24 words or a passkey (0 = ask every time). Default 10 minutes.
    @Published var sessionMinutes: Int = NativeWallet.loadSessionMinutes() {
        didSet {
            UserDefaults.standard.set(sessionMinutes, forKey: Self.sessionKey)
            if sessionMinutes == 0 { SessionStore.clear(); unlockedUntil = nil } else if keys != nil { extendSession() }
        }
    }
    @Published private(set) var account: Ledger.Account?
    @Published private(set) var activity: [Ledger.TxItem] = []
    @Published private(set) var mining: Ledger.Mining?
    /// Mining referrals (0.15): who this wallet invited, by level, and the bonus.
    @Published private(set) var referrals: Ledger.Referrals?
    @Published private(set) var market: Ledger.Token?
    @Published private(set) var companion: Ledger.Companion?
    @Published private(set) var offers: [Ledger.SeatOffer] = []
    /// nil until known; the not-a-US-person confirmation (needed to buy MLX or a seat).
    @Published private(set) var attested: Bool?
    @Published private(set) var fromUS = false
    @Published private(set) var loaded = false
    @Published private(set) var loadError: String?
    @Published var path: [Page] = []
    /// How many of `path`'s pages were opened from outside the wallet (0.18.1): 0 when the wallet's home was opened,
    /// 1 when a page was opened straight from elsewhere (Seats from the panel's home, a seat to buy from Upgrade, Wallet
    /// settings from Settings…). Back from those leaves the wallet for the screen that opened them.
    @Published var entry = 0
    @Published private(set) var forward = true
    /// A Touch ID, password or passkey prompt is up: the panel stays open under it.
    @Published private(set) var authActive = false
    /// A short line at the bottom of the wallet ("Sent", "Copied"…).
    @Published var toast: Toast?
    /// A Mac switch the owner flipped, until the Mac shows it (pk → on).
    @Published private(set) var pendingMac: [String: Bool] = [:]

    struct Toast: Equatable { let text: String; let bad: Bool; let id = UUID() }

    private var keys: WalletKeys?
    private(set) var chain = "mlx-1"
    private var loops: [Task<Void, Never>] = []
    private var observers: [NSObjectProtocol] = []

    private init() {
        // a session left open (by time, not by the app running) comes back after MLX Node restarts or updates
        if let s = SessionStore.load(), s.until > Date(), sessionMinutes > 0, let k = try? WalletKeys(seed: s.seed) {
            keys = k
            unlocked = true
            unlockedUntil = s.until
            if name == nil { name = s.name }
        } else {
            SessionStore.clear()
        }
        // the session ends on time, checked every 15 s
        expiry = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                await MainActor.run { self?.expireIfDue() }
            }
        }
    }

    // MARK: the session

    static let sessionKey = "wallet.session.minutes"
    private static let nameKey = "wallet.name.v1"
    /// The choices in Wallet settings: every time, 5, 10, 30, 60 minutes, 4, 8, 24 hours, 7 and 30 days.
    static let sessionChoices = [0, 5, 10, 30, 60, 240, 480, 1440, 10_080, 43_200]
    private var expiry: Task<Void, Never>?

    private static func loadSessionMinutes() -> Int {
        guard UserDefaults.standard.object(forKey: sessionKey) != nil else { return 10 }
        let v = UserDefaults.standard.integer(forKey: sessionKey)
        return sessionChoices.contains(v) ? v : 10
    }

    /// The wallet's name on this Mac: the shared keychain item's (readable without unlocking), else the one MLX Node
    /// remembered when the wallet was opened here.
    static func savedName() -> String? { SharedWallet.name() ?? UserDefaults.standard.string(forKey: nameKey) }
    private func remember(_ n: String?) {
        if let n { UserDefaults.standard.set(n, forKey: Self.nameKey) } else { UserDefaults.standard.removeObject(forKey: Self.nameKey) }
    }

    /// The session is open: signing needs no new Touch ID.
    var sessionOpen: Bool { keys != nil && sessionMinutes > 0 && (unlockedUntil ?? .distantPast) > Date() }

    /// Open (or move on) the session from now, and keep it across restarts until it ends.
    private func extendSession(seed: Data? = nil) {
        guard sessionMinutes > 0, let n = name else { return }
        let until = Date().addingTimeInterval(TimeInterval(sessionMinutes * 60))
        unlockedUntil = until
        if let seed { sessionSeed = seed }
        if let s = sessionSeed { SessionStore.save(seed: s, name: n, until: until) }
    }
    private var sessionSeed: Data?

    private func expireIfDue() {
        if keys != nil, sessionMinutes > 0, let u = unlockedUntil, u <= Date() { lock() }
    }

    var hasWallet: Bool { name != nil }
    var keysAvailable: Bool { keys != nil }
    var mlxAddress: String? { account?.pk ?? keys?.mlxPublicKey }

    // MARK: navigation

    func push(_ p: Page) {
        forward = true
        withAnimation(.smooth(duration: 0.36)) { path.append(p) }
    }
    func pop() {
        forward = false
        withAnimation(.smooth(duration: 0.36)) { _ = path.popLast() }
    }
    /// The back button: one page back inside the wallet, or out to the screen that opened this page.
    func back() {
        if path.count <= entry || path.isEmpty {
            AppModel.shared.go(AppModel.shared.walletReturn, remember: false)
        } else {
            pop()
        }
    }
    /// Done after a flow: back to the page the wallet was opened on (its home, or the page opened from elsewhere); from
    /// that page itself, out to the screen that opened it.
    func popToRoot() {
        if entry > 0 && path.count <= entry {
            AppModel.shared.go(AppModel.shared.walletReturn, remember: false)
            return
        }
        forward = false
        withAnimation(.smooth(duration: 0.36)) { path = Array(path.prefix(entry)) }
    }
    func show(_ p: Page?) {
        forward = true
        path = p.map { [$0] } ?? []
        entry = p == nil ? 0 : 1
    }

    func say(_ text: String, bad: Bool = false) {
        withAnimation(.smooth(duration: 0.3)) { toast = Toast(text: text, bad: bad) }
        let t = toast
        Task {
            try? await Task.sleep(for: .seconds(bad ? 5 : 2.6))
            if toast == t { withAnimation(.smooth(duration: 0.3)) { toast = nil } }
        }
    }

    // MARK: life

    /// The wallet page is on screen: refresh now and keep refreshing while it is.
    func start() {
        if let n = Self.savedName() { name = n }
        guard loops.isEmpty else { Task { await refresh() }; return }
        loops = [
            Task { [weak self] in
                while !Task.isCancelled {
                    await self?.refresh()
                    try? await Task.sleep(for: .seconds(20))
                }
            },
            Task { [weak self] in
                while !Task.isCancelled {
                    await self?.refreshMining()
                    try? await Task.sleep(for: .seconds(15))
                }
            },
        ]
    }

    func stop() {
        loops.forEach { $0.cancel() }
        loops = []
    }

    func refresh() async {
        if chain == "mlx-1" { chain = await Ledger.chain() }
        async let tok = try? Ledger.token()
        async let off = try? Ledger.seatOffers()
        if let t = await tok { market = t }
        if let o = await off, !o.isEmpty { offers = o }
        guard let name else { loaded = true; return }
        do {
            let (a, txs) = try await Ledger.activity(name: name, count: 40)
            withAnimation(.smooth(duration: 0.3)) {
                account = a
                activity = txs
                loaded = true
                loadError = nil
            }
        } catch {
            loadError = error.localizedDescription
            loaded = true
        }
        if let keys { await refreshSigned(keys: keys, name: name) }
    }

    func refreshMining() async {
        guard let name, let m = try? await Ledger.mining(name: name) else { return }
        mining = m
    }

    /// The Invite page's figures (public; recounted by mlx.app every 10 minutes).
    func refreshReferrals() async {
        guard let name, let r = try? await Ledger.referrals(name: name) else { return }
        withAnimation(.smooth(duration: 0.3)) { referrals = r }
    }

    private func refreshSigned(keys: WalletKeys, name: String) async {
        async let c = try? Ledger.companion(account: name, chain: chain, key: keys.mlx)
        async let a = try? Ledger.attestStatus(account: name, chain: chain, key: keys.mlx)
        if let comp = await c {
            withAnimation(.smooth(duration: 0.3)) {
                companion = comp
                for (pk, on) in pendingMac where comp.macs.first(where: { $0.pk == pk })?.running == on { pendingMac[pk] = nil }
            }
        }
        if let r = await a {
            attested = r.attested ?? false
            fromUS = r.us ?? false
        }
    }

    // MARK: unlock and authorize

    /// Open the wallet's keys for signed reads (Touch ID or the Mac's password once; kept until the Mac sleeps or locks).
    @discardableResult
    func unlock() async -> Bool {
        if keys != nil { return true }
        guard let k = try? await authorize(String(localized: "open your MLX wallet", comment: "Touch ID prompt; completes the system's sentence “MLX Node is trying to …”")) else { return false }
        keys = k
        unlocked = true
        if let name { await refreshSigned(keys: k, name: name) }
        return true
    }

    /// Lock now: the next action asks for Touch ID (or the Mac's password) again.
    func lock() {
        keys = nil
        sessionSeed = nil
        unlocked = false
        unlockedUntil = nil
        companion = nil
        SessionStore.clear()
    }

    /// The wallet's keys for something that signs: from the open session (and moves it on), else after Touch ID or
    /// the Mac's password, which opens a new session for the chosen length. With "Every time" it always asks.
    func authorize(_ reason: String) async throws -> WalletKeys {
        if sessionOpen, let k = keys {
            extendSession()
            return k
        }
        authActive = true
        defer { authActive = false }
        let saved: SharedWallet.Saved
        do { saved = try await SharedWallet.open(reason: reason) } catch let SharedWallet.Problem.nothingSaved {
            // the wallet was removed from this Mac (in MLX Trader): forget it here too
            forget()
            throw SharedWallet.Problem.nothingSaved
        }
        let k = try WalletKeys(seed: saved.seed)
        if name != saved.name { name = saved.name }
        remember(saved.name)
        keys = k
        unlocked = true
        extendSession(seed: saved.seed)
        return k
    }

    /// The 24 words, after Touch ID.
    func phrase() async throws -> [String] {
        authActive = true
        defer { authActive = false }
        let saved = try await SharedWallet.open(reason: String(localized: "show your 24 words", comment: "Touch ID prompt; completes the system's sentence “MLX Node is trying to …”"))
        return RecoveryPhrase.phrase(from: saved.seed)
    }

    // MARK: create, restore, forget

    static func newSeed() throws -> Data {
        var d = Data(count: 32)
        let ok = d.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) } == errSecSuccess
        guard ok else { throw Ledger.Failure.server(String(localized: "This Mac couldn't make a new key. Try again.")) }
        return d
    }

    /// The wallet named by an mlx://invite link, until a wallet is created on this Mac.
    private nonisolated static let inviterKey = "wallet.pendingInviter"
    nonisolated static func pendingInviter() -> String? { UserDefaults.standard.string(forKey: inviterKey) }
    nonisolated static func setPendingInviter(_ ref: String) { UserDefaults.standard.set(MLXSign.walletName(ref), forKey: inviterKey) }
    nonisolated static func clearPendingInviter() { UserDefaults.standard.removeObject(forKey: inviterKey) }

    /// Open `name` on the ledger with a new seed, keep it on this Mac and link this Mac to it. `referrer` is the wallet
    /// that invited it (fixed for good; the ledger ignores one that doesn't exist).
    func create(name full: String, seed: Data, referrer: String? = nil) async throws {
        let k = try WalletKeys(seed: seed)
        chain = await Ledger.chain()
        var body: [String: Canon] = ["type": .string("create_account")]
        if let r = referrer, MLXSign.isWalletName(r), r != full { body["referrer"] = .string(r) }
        _ = try await Ledger.sendTx(body, from: full, nonce: 0, chain: chain, key: k.mlx)
        try keep(name: full, seed: seed, keys: k)
        await afterSignIn(created: true)
    }

    /// The wallet behind these 24 words (or this passkey): find its name on the ledger and keep it on this Mac.
    func restore(seed: Data) async throws {
        let k = try WalletKeys(seed: seed)
        let a: Ledger.Account
        do { a = try await Ledger.account(pk: k.mlxPublicKey) } catch {
            throw Ledger.Failure.server(String(localized: "No MLX wallet uses these words yet. Check them, or create a new wallet."))
        }
        try keep(name: a.name, seed: seed, keys: k)
        await afterSignIn(created: false)
    }

    func restoreWithPasskey() async throws {
        authActive = true
        defer { authActive = false }
        let seed = try await Passkey.readSeed()
        try await restore(seed: seed)
    }

    func savePasskey() async {
        guard let name else { return }
        do {
            authActive = true
            defer { authActive = false }
            let saved = try await SharedWallet.open(reason: String(localized: "save a passkey for \(name)", comment: "Touch ID prompt; completes the system's sentence “MLX Node is trying to …”"))
            try await Passkey.create(seed: saved.seed, name: name)
            say(String(localized: "Passkey saved"))
        } catch {
            if !NativeWallet.cancelled(error) { say(error.localizedDescription, bad: true) }
        }
    }

    /// A new wallet's passkey (0.18.4: creating a wallet is a name, the invite and this one prompt). Same shape as
    /// wallet.mlx.app's: user id = the seed, so it opens the wallet here, on the web and on iPhone.
    func savePasskey(seed: Data, name: String) async throws {
        authActive = true
        defer { authActive = false }
        try await Passkey.create(seed: seed, name: name)
    }

    /// The user closed a Touch ID, password or passkey prompt: nothing to say about it.
    static func cancelled(_ error: Error) -> Bool {
        if Passkey.cancelled(error) { return true }
        if let p = error as? SharedWallet.Problem, case .cancelled = p { return true }
        if let e = error as? LAError, e.code == .userCancel || e.code == .appCancel || e.code == .systemCancel { return true }
        return false
    }

    private func keep(name full: String, seed: Data, keys k: WalletKeys) throws {
        do { try SharedWallet.save(name: full, seed: seed) } catch {
            throw Ledger.Failure.server(String(localized: "This Mac couldn't keep the wallet in its keychain (\(error.localizedDescription)). Your 24 words still open it on wallet.mlx.app."))
        }
        name = full
        remember(full)
        keys = k
        unlocked = true
        extendSession(seed: seed)
        account = nil
        activity = []
        companion = nil
        attested = nil
        loaded = false
    }

    private func afterSignIn(created: Bool) async {
        path = []
        await refresh()
        // a Mac that works for no wallet yet joins this one right away
        let m = AppModel.shared
        if m.account == nil { try? await linkThisMac() }
        say(created ? String(localized: "\(name ?? String(localized: "Your wallet")) is ready") : String(localized: "Signed in to \(name ?? String(localized: "your wallet"))"))
    }

    /// Take the wallet off this Mac (every MLX app that shares it signs out). The wallet itself stays on the ledger.
    func forget() {
        SharedWallet.erase()
        lock()
        remember(nil)
        stop()
        name = nil
        account = nil
        activity = []
        mining = nil
        referrals = nil
        attested = nil
        path = []
    }

    // MARK: this Mac

    var thisMacLinked: Bool { name != nil && AppModel.shared.account == name }

    /// Link this Mac to the wallet: this Mac signs the request with its own key, the wallet signs `bind_device`.
    func linkThisMac() async throws {
        guard let name else { throw Ledger.Failure.server(String(localized: "Open your wallet first.")) }
        var known = account
        if known == nil { known = try? await Ledger.account(name: name) }
        guard let a = known else { throw Ledger.Failure.server(String(localized: "mlx.app didn't answer. Try again in a moment.")) }
        let k = try await authorize(String(localized: "link this Mac to \(name)", comment: "Touch ID prompt; completes the system's sentence “MLX Node is trying to …”"))
        let body = try AppModel.shared.bindBody(account: name, chain: chain)
        _ = try await Ledger.sendTx(body, from: name, nonce: a.nonce + 1, chain: chain, key: k.mlx)
        await AppModel.shared.didLinkNatively(name)
        await refresh()
    }

    func setMac(_ pk: String, on: Bool) async {
        guard let name else { return }
        do {
            let k: WalletKeys
            if let have = keys, sessionMinutes == 0 { k = have } else { k = try await authorize(String(localized: "pause or resume a Mac", comment: "Touch ID prompt; completes the system's sentence “MLX Node is trying to …”")) }
            withAnimation(.smooth(duration: 0.3)) { pendingMac[pk] = on }
            try await Ledger.macCommand(on ? "resume" : "pause", device: pk, account: name, chain: chain, key: k.mlx)
            try? await Task.sleep(for: .seconds(8))
            await refresh()
        } catch {
            pendingMac[pk] = nil
            say(error.localizedDescription, bad: true)
        }
    }

    // MARK: sending

    /// Sign and send one transaction from this wallet after Touch ID; refreshes after.
    @discardableResult
    func send(_ body: [String: Canon], reason: String) async throws -> Ledger.TxRecord {
        guard let name else { throw Ledger.Failure.server(String(localized: "Open your wallet first.")) }
        let k = try await authorize(reason)
        let a = try await Ledger.account(name: name)
        let rec = try await Ledger.sendTx(body, from: name, nonce: a.nonce + 1, chain: chain, key: k.mlx)
        Task { await refresh() }
        return rec
    }

    /// The not-a-US-person confirmation, signed by the wallet.
    func attest() async throws {
        guard let name else { return }
        let k = try await authorize(String(localized: "confirm you're not a US person", comment: "Touch ID prompt; completes the system's sentence “MLX Node is trying to …”"))
        let r = try await Ledger.attest(account: name, chain: chain, key: k.mlx)
        attested = r.attested ?? true
    }

    /// The confirmation status, only if the wallet is already open (0.18.1, Deposit and Receive never ask for
    /// Touch ID or a passkey). Unknown otherwise: mlx.app answers "attest" if a purchase needs it, and the card asks then.
    func checkAttestedQuietly() async {
        guard attested == nil, let name, let keys else { return }
        if let r = try? await Ledger.attestStatus(account: name, chain: chain, key: keys.mlx) {
            attested = r.attested ?? false
            fromUS = r.us ?? false
        }
    }

    /// mlx.app refused a purchase: not confirmed yet ("attest"), or from the United States ("us").
    func noteRefusal(_ code: String?) {
        switch code {
        case "attest": withAnimation(.smooth(duration: 0.3)) { attested = false }
        case "us": withAnimation(.smooth(duration: 0.3)) { fromUS = true }
        default: break
        }
    }

    /// Make sure the confirmation status is known (unlocks if needed).
    func checkAttested() async {
        guard attested == nil, let name else { return }
        guard await unlock(), let keys else { return }
        if let r = try? await Ledger.attestStatus(account: name, chain: chain, key: keys.mlx) {
            attested = r.attested ?? false
            fromUS = r.us ?? false
        }
    }

    // MARK: words

    /// One activity row for this wallet: what happened and the net amount it moved here.
    struct Line {
        let icon: String
        let title: String
        let amount: String?
        let positive: Bool
        let failed: Bool
    }

    func line(_ t: Ledger.TxItem) -> Line {
        let me = name ?? ""
        var net: [String: Decimal] = [:]
        for e in t.effects ?? [] where e.kind == "transfer" {
            guard let token = e.token else { continue }
            let a = Ledger.amount(e.amount)
            if e.to == me { net[token, default: 0] += a }
            if e.from == me { net[token, default: 0] -= a }
        }
        let main = net.filter { $0.value != 0 }.max { abs(($0.value as NSDecimalNumber).doubleValue) < abs(($1.value as NSDecimalNumber).doubleValue) }
        let amount = main.map { ($0.value > 0 ? "+" : "−") + WalletFmt.amount(abs($0.value), token: $0.key) + " " + $0.key }
        let positive = (main?.value ?? 0) > 0
        let b = t.tx.body
        let mine = t.tx.from == me
        let failed = t.status == "failed"
        func L(_ icon: String, _ title: String, _ pos: Bool? = nil) -> Line { Line(icon: icon, title: title, amount: failed ? nil : amount, positive: pos ?? positive, failed: failed) }
        let someone = String(localized: "a wallet")
        switch b.type {
        case "create_account": return L("sparkles", String(localized: "Wallet created"))
        case "transfer": return mine ? L("arrow.up.right", String(localized: "Sent to \(b.to ?? someone)"), false) : L("arrow.down.left", String(localized: "Received from \(t.tx.from)"), true)
        case "deposit": return L("arrow.down.to.line", b.receive == "MLX" ? String(localized: "Deposit, bought MLX") : String(localized: "Deposit"), true)
        case "withdraw":
            return b.chain == "hyperliquid" ? L("arrow.right.circle", String(localized: "To your trading account"), false) : L("arrow.up.to.line", String(localized: "Sent to Solana"), false)
        case "withdraw_settle": return L("checkmark.circle", String(localized: "Sent on its way"))
        case "swap": return L("arrow.left.arrow.right", b.tokenIn == "MLX" ? String(localized: "Sold MLX") : String(localized: "Bought MLX"))
        case "buy_node", "mint_node", "grant_node": return L("square.stack.3d.up", String(localized: "Dedicated seat"))
        case "transfer_seat": return mine ? L("square.stack.3d.up", String(localized: "Sent seat #\(b.id ?? 0) to \(b.to ?? someone)")) : L("square.stack.3d.up", String(localized: "Received seat #\(b.id ?? 0) from \(t.tx.from)"))
        case "bind_evm": return L("link", String(localized: "Trading account linked"))
        case "bind_device": return L("laptopcomputer", String(localized: "Mac linked"))
        case "unbind_device": return L("laptopcomputer.slash", String(localized: "Mac unlinked"))
        case "commission": return L("person.2", String(localized: "Commission"), true)
        case "adjust": return L("slider.horizontal.3", String(localized: "Balance adjustment"))
        case "compute_reward": return L("bolt", String(localized: "Mined on your Macs"), true)
        case "api_fund": return L("server.rack", String(localized: "Compute API credit"), false)
        case "api_refund": return L("server.rack", String(localized: "Compute API refund"), true)
        default: return L("circle", b.type.replacingOccurrences(of: "_", with: " ").capitalized)
        }
    }
}

/// Amounts the way the web wallet writes them: MLX always with 6 decimals, dollars with 2 (more only when small).
enum WalletFmt {
    private static func f(_ minF: Int, _ maxF: Int) -> NumberFormatter {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.numberStyle = .decimal
        f.groupingSeparator = ","
        f.usesGroupingSeparator = true
        f.decimalSeparator = "."
        f.minimumFractionDigits = minF
        f.maximumFractionDigits = maxF
        f.roundingMode = .down
        return f
    }
    private static let mlxF = f(6, 6)
    private static let usdF = f(2, 2)
    private static let smallF = f(2, 6)

    static func amount(_ d: Decimal, token: String) -> String {
        let n = NSDecimalNumber(decimal: d)
        if token == "MLX" { return mlxF.string(from: n) ?? "\(d)" }
        return (d != 0 && abs(n.doubleValue) < 0.01 ? smallF : usdF).string(from: n) ?? "\(d)"
    }
    static func mlx(_ d: Decimal) -> String { amount(d, token: "MLX") }
    static func usd(_ x: Double, digits: Int = 2) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.numberStyle = .decimal
        f.groupingSeparator = ","
        f.minimumFractionDigits = digits
        f.maximumFractionDigits = digits
        return "$" + (f.string(from: NSNumber(value: x)) ?? String(format: "%.\(digits)f", x))
    }
    /// "~0.83 MLX/h" (lib/format.ts fmtRate: 4 decimals below 0.1, else 2).
    static func rate(_ perHour: Double) -> String { "~" + String(format: perHour < 0.1 ? "%.4f" : "%.2f", perHour) + " MLX/h" }
    /// The user's text for an amount field, with no more than `decimals` places.
    static func plain(_ d: Decimal, decimals: Int) -> String {
        var x = d, r = Decimal()
        NSDecimalRound(&r, &x, decimals, .down)
        return NSDecimalNumber(decimal: r).stringValue
    }
}

/// The open wallet session, kept across MLX Node restarts and updates until it ends: the seed and its end time in one
/// keychain item of MLX Node's own (data protection keychain, this Mac only, readable only by MLX Node while the Mac
/// is unlocked). Deleted when the session ends, on Lock now, and when the wallet is removed from this Mac.
enum SessionStore {
    private static let service = "app.mlx.mac.wallet-session"
    struct Session { let seed: Data; let name: String; let until: Date }

    private static func base() -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecUseDataProtectionKeychain as String: true]
    }

    static func save(seed: Data, name: String, until: Date) {
        clear()
        var q = base()
        q[kSecAttrAccount as String] = name
        q[kSecAttrLabel as String] = "MLX Node wallet session"
        q[kSecAttrComment as String] = String(Int(until.timeIntervalSince1970))
        q[kSecValueData as String] = seed
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        q[kSecAttrSynchronizable as String] = false
        SecItemAdd(q as CFDictionary, nil)
    }

    static func load() -> Session? {
        var q = base()
        q[kSecReturnAttributes as String] = true
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let a = out as? [String: Any],
              let seed = a[kSecValueData as String] as? Data, seed.count == 32,
              let name = a[kSecAttrAccount as String] as? String,
              let t = (a[kSecAttrComment as String] as? String).flatMap(Double.init) else { return nil }
        return Session(seed: seed, name: name, until: Date(timeIntervalSince1970: t))
    }

    static func clear() { SecItemDelete(base() as CFDictionary) }
}
