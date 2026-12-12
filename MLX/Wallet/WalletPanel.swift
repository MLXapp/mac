import AppKit
import SwiftUI

/// The wallet, native in the panel (0.12, replacing the web wallet that ran in a WKWebView). One header (back, the
/// page's title, Settings on the home page), the page, and a toast. Pages slide like the panel's own screens.
struct WalletPanel: View {
    static let width: CGFloat = PanelView.width
    @EnvironmentObject var m: AppModel
    @ObservedObject private var w = NativeWallet.shared

    private var page: NativeWallet.Page? { w.path.last }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            ZStack(alignment: .top) {
                content
                    .id(pageKey)
                    .transition(.asymmetric(
                        insertion: .move(edge: w.forward ? .trailing : .leading).combined(with: .opacity),
                        removal: .move(edge: w.forward ? .leading : .trailing).combined(with: .opacity)))
            }
            .clipped()
        }
        .padding(16)
        .overlay(alignment: .bottom) {
            if let t = w.toast {
                HStack(spacing: 6) {
                    Image(systemName: t.bad ? "exclamationmark.triangle.fill" : "checkmark.circle.fill").foregroundStyle(t.bad ? .orange : .green)
                    Text(t.text).font(.callout.weight(.medium)).lineLimit(3)
                }
                .padding(.horizontal, 14).padding(.vertical, 9)
                .glassCapsule()
                .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
                .padding(.bottom, 12)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .id(t.id)
            }
        }
        .onAppear { w.start() }
        .onDisappear { w.stop() }
    }

    private var pageKey: String { page.map { "\($0)" } ?? (w.hasWallet ? "home" : "start") }

    private var title: String {
        guard let page else { return w.hasWallet ? String(localized: "Wallet") : "MLX Wallet" }
        switch page {
        case .token(let t): return t
        case .locked: return String(localized: "Locked MLX")
        case .activity: return String(localized: "Activity")
        case .seats: return String(localized: "Seats")
        case .seat(let id): return String(localized: "Seat #\(id)")
        case .buySeat(let t): return String(localized: "\(Seats.name(t)) seat")
        case .send: return String(localized: "Send")
        case .receive: return String(localized: "Receive")
        case .deposit: return String(localized: "Deposit")
        case .swap: return String(localized: "Swap")
        case .settings: return String(localized: "Wallet settings")
        case .phrase: return String(localized: "Your 24 words")
        case .macs: return String(localized: "Your Macs")
        case .invite: return String(localized: "Invite friends")
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Button {
                w.back()
            } label: {
                Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold)).frame(width: 26, height: 26).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .keyboardShortcut(.cancelAction)
            Text(title).font(.title3.weight(.semibold)).lineLimit(1)
            Spacer()
            if page == nil, w.hasWallet {
                Button { w.push(.settings) } label: {
                    Image(systemName: "gearshape").font(.system(size: 14, weight: .medium)).frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Wallet settings")
            }
        }
    }

    @ViewBuilder private var content: some View {
        if !w.hasWallet {
            WalletStart()
        } else if let page {
            switch page {
            case .token(let t): TokenPage(token: t)
            case .locked: LockedPage()
            case .activity: ActivityPage()
            case .seats: SeatsPage()
            case .seat(let id): SeatPage(id: id)
            case .buySeat(let t): BuySeatPage(tier: t)
            case .send: SendPage()
            case .receive: ReceivePage()
            case .deposit: DepositPage(verb: .deposit)
            case .swap(let buy): SwapPage(startBuy: buy)
            case .settings: WalletSettingsPage()
            case .phrase: PhrasePage()
            case .macs: MacsPage()
            case .invite: InvitePage()
            }
        } else {
            WalletHome()
        }
    }
}

// MARK: home

struct WalletHome: View {
    @EnvironmentObject var m: AppModel
    @ObservedObject private var w = NativeWallet.shared

    var body: some View {
        FitScroll {
            VStack(alignment: .leading, spacing: 14) {
                accountChip
                if !w.thisMacLinked, w.loaded { LinkThisMacCard() }
                balances
                HStack(spacing: 4) {
                    ActionButton(title: "Deposit", icon: "arrow.down.to.line") { w.push(.deposit) }
                    ActionButton(title: "Swap", icon: "arrow.left.arrow.right") { w.push(.swap(buy: true)) }
                    ActionButton(title: "Send", icon: "arrow.up.right") { w.push(.send) }
                    ActionButton(title: "Receive", icon: "arrow.down.left") { w.push(.receive) }
                }
                seatsRow
                recent
                if let e = w.loadError, w.account == nil { ErrorLine(text: e) }
                HStack {
                    NetworkLine()
                    Spacer()
                    BrowserLink(title: "Open in browser", url: Ledger.web)
                }
            }
            .padding(.bottom, 4)
        }
    }

    private var accountChip: some View {
        HStack(spacing: 10) {
            WalletAvatar(name: w.name ?? "?", size: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(w.name ?? "").font(.headline).lineLimit(1).truncationMode(.middle)
                Text(w.thisMacLinked ? "This Mac works for this wallet" : "On this Mac").font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Menu {
                Button("Copy name") { Clip.copy(w.name ?? ""); w.say(String(localized: "Name copied")) }
                if let a = w.mlxAddress { Button("Copy address on MLX") { Clip.copy(a); w.say(String(localized: "Address copied")) } }
                Divider()
                Button("View on the explorer") { if let n = w.name, let u = URL(string: "\(Ledger.explorer)/account/\(n)") { NSWorkspace.shared.open(u) } }
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 16))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }

    private var balances: some View {
        WalletCard(padding: 4) {
            let a = w.account
            WalletRow(action: { w.push(.token("MLX")) }) {
                TokenGlyph(token: "MLX", size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: "MLX").font(.body.weight(.semibold))
                    Text(w.market.map { WalletFmt.usd($0.price, digits: 4) } ?? " ").font(.callout).foregroundStyle(.secondary).monospacedDigit()
                }
            } trailing: {
                Text(a.map { WalletFmt.mlx($0.mlx) } ?? "—").font(.body.weight(.medium)).monospacedDigit().contentTransition(.numericText())
            }
            WalletRow(action: { w.push(.locked) }) {
                TokenGlyph(token: "LOCKED", size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Locked MLX").font(.body.weight(.semibold))
                    MiningLine()
                }
            } trailing: {
                LiveLocked(font: .body.weight(.medium))
            }
            WalletRow(action: { w.push(.token("USDC")) }) {
                TokenGlyph(token: "USDC", size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: "USDC").font(.body.weight(.semibold))
                    Text("US dollar coin").font(.callout).foregroundStyle(.secondary)
                }
            } trailing: {
                Text(a.map { WalletFmt.amount($0.usdc, token: "USDC") } ?? "—").font(.body.weight(.medium)).monospacedDigit().contentTransition(.numericText())
            }
            if let a, a.usdt > 0 {
                WalletRow(action: { w.push(.token("USDT")) }) {
                    TokenGlyph(token: "USDT", size: 34)
                    Text(verbatim: "USDT").font(.body.weight(.semibold))
                } trailing: {
                    Text(WalletFmt.amount(a.usdt, token: "USDT")).font(.body.weight(.medium)).monospacedDigit()
                }
            }
        }
    }

    private var seatsRow: some View {
        let n = w.account?.nodes?.count ?? 0
        return WalletCard(padding: 4) {
            WalletRow(action: { w.push(.seats) }) {
                SeatGlyph(tier: m.earning?.seatTier ?? (n > 0 ? "S" : "N"), size: 34).saturation(n > 0 ? 1 : 0.2)
                VStack(alignment: .leading, spacing: 1) {
                    Text(n == 0 ? "Free seat" : "\(n) dedicated seats").font(.body.weight(.semibold))
                    Text(n == 0 ? "Get a dedicated seat to mine at full speed" : "Mines at full speed on your Macs").font(.callout).foregroundStyle(.secondary)
                }
            } trailing: { EmptyView() }
            WalletRow(action: { w.push(.invite) }) {
                Image(systemName: "person.2.fill").font(.system(size: 15, weight: .semibold)).foregroundStyle(.green)
                    .frame(width: 34, height: 34).background(Color.green.opacity(0.14), in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text("Invite friends").font(.body.weight(.semibold))
                    Text(InvitePage.subtitle(w.referrals?.tier ?? m.earning?.refTier)).font(.callout).foregroundStyle(.secondary)
                }
            } trailing: { EmptyView() }
        }
    }

    private var recent: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Recent activity").font(.headline)
                Spacer()
                if w.activity.count > 5 { Button("See all") { w.push(.activity) }.buttonStyle(.link).font(.callout) }
            }
            if w.activity.isEmpty {
                Text(w.loaded ? "Nothing yet. Deposit, or ask someone to send you MLX or USDC." : "Loading…").font(.callout).foregroundStyle(.secondary).padding(.vertical, 6)
            } else {
                VStack(spacing: 0) { ForEach(w.activity.prefix(5)) { t in ActivityRow(t: t) } }
            }
        }
    }
}

/// "Link this Mac to luca.mlx": the wallet on this Mac isn't the one this Mac works for.
struct LinkThisMacCard: View {
    @EnvironmentObject var m: AppModel
    @ObservedObject private var w = NativeWallet.shared
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        WalletCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "laptopcomputer").foregroundStyle(BrandMark.orange)
                    Text(m.account == nil ? "Link this Mac to start mining" : "This Mac works for \(m.account ?? "")").font(.body.weight(.semibold))
                }
                FinePrint(text: m.account == nil
                          ? "MLX Node mines for the wallet this Mac is linked to. Link it to \(w.name ?? String(localized: "your wallet")) with Touch ID."
                          : "Mined MLX goes to \(m.account ?? String(localized: "that wallet")). Link this Mac to \(w.name ?? String(localized: "this wallet")) to mine for it instead.")
                if let error { ErrorLine(text: error) }
                Button {
                    busy = true
                    error = nil
                    Task {
                        do { try await w.linkThisMac(); w.say(String(localized: "This Mac now works for \(w.name ?? String(localized: "your wallet"))")) } catch {
                            if !NativeWallet.cancelled(error) { self.error = error.localizedDescription }
                        }
                        busy = false
                    }
                } label: {
                    HStack(spacing: 6) {
                        if busy { ProgressView().controlSize(.small) }
                        Text("Link this Mac")
                    }
                }
                .prominentStyle()
                .tint(BrandMark.ink)
                .disabled(busy)
            }
        }
        .animation(.smooth(duration: 0.3), value: error)
    }
}

/// "● MLX Mainnet" — green while mlx.app answers.
struct NetworkLine: View {
    @ObservedObject private var w = NativeWallet.shared
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(w.loadError == nil ? Color.green : Color.red).frame(width: 7, height: 7)
            Text("MLX Mainnet").font(.callout).foregroundStyle(.secondary)
        }
    }
}

/// "Mining · +0.83/h" with a pulsing dot while a Mac works; "Paused" or the next unlock otherwise.
struct MiningLine: View {
    @ObservedObject private var w = NativeWallet.shared
    @State private var pulse = false
    var body: some View {
        Group {
            if let mi = w.mining, mi.state == "mining", mi.rate > 0 {
                HStack(spacing: 5) {
                    Circle().fill(Color.green).frame(width: 6, height: 6).opacity(pulse ? 0.35 : 1)
                        .animation(.easeInOut(duration: 1).repeatForever(autoreverses: true), value: pulse)
                        .onAppear { pulse = true }
                    Text("Mining · +\(String(format: mi.rate * 3600 < 0.1 ? "%.4f" : "%.2f", mi.rate * 3600))/h").monospacedDigit()
                }
            } else if w.mining?.state == "paused" {
                Text("Paused")
            } else if let next = w.account?.nextUnlock() {
                Text("Next unlock \(next.date.formatted(date: .abbreviated, time: .omitted))")
            } else {
                Text("Mined MLX unlocks over time")
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
    }
}

/// Locked MLX, counting up live while the wallet's Macs mine (locked + not yet settled + rate × seconds).
struct LiveLocked: View {
    @ObservedObject private var w = NativeWallet.shared
    var font: Font = .body
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            Text(text(at: ctx.date)).font(font).monospacedDigit().contentTransition(.numericText()).animation(.smooth(duration: 0.6), value: text(at: ctx.date))
        }
    }
    func value(at now: Date) -> Decimal? {
        guard let a = w.account else { return nil }
        guard let mi = w.mining else { return a.locked(at: now) }
        let since = max(0, now.timeIntervalSince1970 - mi.at / 1000)
        let grow = mi.state == "mining" ? Decimal(mi.rate * min(since, 600)) : 0
        return mi.lockedMLX + mi.pendingMLX + grow
    }
    func text(at now: Date) -> String { value(at: now).map { WalletFmt.mlx($0) } ?? "—" }
}

// MARK: token page

struct TokenPage: View {
    let token: String
    @ObservedObject private var w = NativeWallet.shared

    private var balance: Decimal { w.account?.balance(token) ?? 0 }
    private var rows: [Ledger.TxItem] {
        w.activity.filter { t in
            (t.effects ?? []).contains { $0.token == token } || t.tx.body.token == token || t.tx.body.tokenIn == token
        }
    }

    var body: some View {
        FitScroll {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    TokenGlyph(token: token, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        BigFigure(text: WalletFmt.amount(balance, token: token), unit: token)
                        if token == "MLX", let mk = w.market {
                            HStack(spacing: 6) {
                                Text(WalletFmt.usd(mk.price, digits: 4)).monospacedDigit()
                                if let d1 = mk.change?.d1 {
                                    Text(String(format: "%@%.2f%%", d1 >= 0 ? "+" : "−", abs(d1 * 100))).foregroundStyle(d1 >= 0 ? .green : .red).monospacedDigit()
                                    Text("today").foregroundStyle(.tertiary)
                                }
                            }
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        } else if token == "USDT" {
                            FinePrint(text: "USDT on MLX is from before USDC became the network dollar. Swap or send it like USDC.")
                        }
                    }
                }
                HStack(spacing: 4) {
                    if token != "MLX" { ActionButton(title: "Deposit", icon: "arrow.down.to.line") { w.push(.deposit) } }
                    ActionButton(title: token == "MLX" ? "Swap" : "Buy MLX", icon: "arrow.left.arrow.right") { w.push(.swap(buy: token != "MLX")) }
                    ActionButton(title: "Send", icon: "arrow.up.right") { w.push(.send) }
                    ActionButton(title: "Receive", icon: "arrow.down.left") { w.push(.receive) }
                }
                if token == "MLX" {
                    WalletCard(padding: 4) {
                        WalletRow(action: { w.push(.locked) }) {
                            TokenGlyph(token: "LOCKED", size: 28)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Locked MLX").font(.body.weight(.semibold))
                                MiningLine()
                            }
                        } trailing: { LiveLocked() }
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Activity").font(.headline)
                    if rows.isEmpty {
                        Text("No \(token) activity yet.").font(.callout).foregroundStyle(.secondary)
                    } else {
                        VStack(spacing: 0) { ForEach(rows.prefix(20)) { ActivityRow(t: $0) } }
                    }
                }
                HStack {
                    Spacer()
                    BrowserLink(title: "Open in browser", url: "\(Ledger.web)/?asset=\(token.lowercased())")
                }
            }
            .padding(.bottom, 4)
        }
    }
}

// MARK: locked

struct LockedPage: View {
    @ObservedObject private var w = NativeWallet.shared

    private struct UnlockDay: Identifiable { let day: Date; let amount: Decimal; let kinds: Set<String>; var id: Date { day } }
    private var groups: [UnlockDay] {
        let cal = Calendar.current
        var by: [Date: (Decimal, Set<String>)] = [:]
        for l in w.account?.live() ?? [] {
            let d = cal.startOfDay(for: l.date)
            var x = by[d] ?? (0, [])
            x.0 += l.mlx
            x.1.insert(l.kind)
            by[d] = x
        }
        return by.map { UnlockDay(day: $0.key, amount: $0.value.0, kinds: $0.value.1) }.sorted { $0.day < $1.day }
    }

    var body: some View {
        FitScroll {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    LiveLocked(font: .system(size: 30, weight: .semibold, design: .rounded))
                    MiningLine()
                }
                FinePrint(text: "MLX your Macs mine is locked for a while from the day it's earned, then joins your MLX by itself. Seats bought before 20 Oct 2026 also locked their up-front reward.")
                if let next = w.account?.nextUnlock() {
                    WalletCard {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Next unlock").font(.callout).foregroundStyle(.secondary)
                                Text(next.date.formatted(date: .long, time: .omitted)).font(.body.weight(.semibold))
                            }
                            Spacer()
                            Text(WalletFmt.mlx(next.mlx)).monospacedDigit().font(.body.weight(.medium))
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("By unlock date").font(.headline)
                    if groups.isEmpty {
                        Text("Nothing locked yet. Link this Mac and start MLX Node to mine.").font(.callout).foregroundStyle(.secondary)
                    }
                    VStack(spacing: 0) {
                        ForEach(groups) { g in
                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(g.day.formatted(date: .abbreviated, time: .omitted)).font(.body)
                                    Text(g.kinds.contains("compute") ? "Mined on your Macs" : g.kinds.contains("referral") && !g.kinds.contains("node") ? "Referral bonus" : g.kinds.contains("vest") ? "Vesting" : "Seat reward")
                                        .font(.callout).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(WalletFmt.mlx(g.amount)).monospacedDigit()
                            }
                            .padding(.vertical, 7).padding(.horizontal, 8)
                            Divider().opacity(0.4)
                        }
                    }
                }
            }
            .padding(.bottom, 4)
        }
    }
}

// MARK: activity

struct ActivityPage: View {
    @ObservedObject private var w = NativeWallet.shared
    var body: some View {
        FitScroll {
            VStack(alignment: .leading, spacing: 8) {
                if w.activity.isEmpty { Text("Nothing yet.").font(.callout).foregroundStyle(.secondary) }
                VStack(spacing: 0) { ForEach(w.activity) { ActivityRow(t: $0) } }
                HStack {
                    Spacer()
                    BrowserLink(title: "Full history on the explorer", url: "\(Ledger.explorer)/account/\(w.name ?? "")")
                }
            }
            .padding(.bottom, 4)
        }
    }
}

/// One line of activity; opens the transaction on the explorer in the browser.
struct ActivityRow: View {
    let t: Ledger.TxItem
    @ObservedObject private var w = NativeWallet.shared
    var body: some View {
        let l = w.line(t)
        WalletRow(action: { if let u = URL(string: "\(Ledger.explorer)/tx/\(t.hash)") { NSWorkspace.shared.open(u) } }) {
            Image(systemName: l.icon)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 30, height: 30)
                .background(Circle().fill(Color.primary.opacity(0.07)))
                .foregroundStyle(l.failed ? .red : .primary)
            VStack(alignment: .leading, spacing: 1) {
                Text(l.title).font(.body).lineLimit(1).truncationMode(.middle)
                (l.failed ? Text("Didn't go through") : Text(t.date.formatted(.relative(presentation: .named)))).font(.callout).foregroundStyle(l.failed ? .red : .secondary)
            }
        } trailing: {
            if let a = l.amount {
                Text(a).font(.callout.weight(.medium)).monospacedDigit().foregroundStyle(l.positive ? .green : .primary).lineLimit(1).minimumScaleFactor(0.7)
            }
        }
    }
}

// MARK: invite

/// Mining referrals (0.15, mlx.app 29 Oct 2026): the wallet's invite link and QR, the wallets it brought in by level,
/// and the bonus the network adds when they mine. Same rules as the web wallet's Invite card (lib/compute/referrals.ts).
struct InvitePage: View {
    @EnvironmentObject var m: AppModel
    @ObservedObject private var w = NativeWallet.shared

    private var link: String { "\(Ledger.web)/?ref=\(w.name ?? "")" }
    private var rates: [String] { Ledger.Referrals.rates(w.referrals?.tier ?? m.earning?.refTier) }

    /// "20% of what they mine, plus 5% and 1% further down"
    static func subtitle(_ tier: String?) -> String {
        let r = Ledger.Referrals.rates(tier)
        return String(localized: "Earn \(r[0]) of what they mine, plus \(r[1]) and \(r[2]) further down")
    }

    var body: some View {
        FitScroll {
            VStack(alignment: .leading, spacing: 14) {
                VStack(spacing: 12) {
                    QRCode(text: link)
                    Text(verbatim: link.replacingOccurrences(of: "https://", with: "")).font(.callout.monospaced()).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
                    HStack(spacing: 8) {
                        CopyButton(title: "Copy link", value: link)
                        if let tier = w.referrals?.tier, tier != "normal" {
                            Text(verbatim: tier == "kol" ? "KOL" : "Strategic KOL").font(.caption.weight(.semibold))
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Color.orange.opacity(0.16), in: Capsule())
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                FinePrint(text: "When people you invite mine MLX, the network adds a bonus for you: \(rates[0]) of what they mine, \(rates[1]) one level down, \(rates[2]) two levels down. Nothing is taken from them, and it unlocks with their MLX.")
                WalletCard {
                    VStack(spacing: 10) {
                        HStack(alignment: .top) {
                            stat(w.referrals.map { "\($0.level(0))" }, "Invited")
                            stat(w.referrals.map { "\($0.level(1))" }, "Level 2")
                            stat(w.referrals.map { "\($0.level(2))" }, "Level 3")
                        }
                        Divider().opacity(0.4)
                        HStack {
                            Text("Bonus today").font(.callout).foregroundStyle(.secondary)
                            Spacer()
                            Text(WalletFmt.mlx(Ledger.amount(w.referrals?.today ?? m.earning?.refToday))).monospacedDigit().contentTransition(.numericText())
                        }
                        HStack {
                            Text("Bonus locked").font(.callout).foregroundStyle(.secondary)
                            Spacer()
                            Text(WalletFmt.mlx(Ledger.amount(w.referrals?.locked ?? m.earning?.refLocked))).monospacedDigit().contentTransition(.numericText())
                        }
                    }
                }
                FinePrint(text: "Bonuses are paid while one of your own Macs has run MLX Node in the last 7 days, on a different network from theirs.")
                if let by = w.referrals?.invitedBy {
                    Text("Invited by \(by)").font(.callout).foregroundStyle(.secondary)
                }
            }
            .padding(.bottom, 4)
            .animation(.smooth(duration: 0.3), value: w.referrals)
        }
        .task {
            while !Task.isCancelled {
                await w.refreshReferrals()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    private func stat(_ value: String?, _ label: LocalizedStringKey) -> some View {
        VStack(spacing: 2) {
            Text(verbatim: value ?? "–").font(.system(size: 17, weight: .semibold, design: .rounded)).monospacedDigit().contentTransition(.numericText())
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}
