import AppKit
import SwiftUI

/// The wallet, native in the panel (0.12; pages redrawn to the 0.21 boards in 0.21.2). One header (back, the page's
/// title, the wallet's name on its home page), the page, and a toast. Pages slide like the panel's own screens.
/// Wallet settings live only in Settings → Wallet (0.21).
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
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .id(pageKey)
                    .transition(.asymmetric(
                        insertion: .move(edge: w.forward ? .trailing : .leading).combined(with: .opacity),
                        removal: .move(edge: w.forward ? .leading : .trailing).combined(with: .opacity)))
            }
            .clipped()
        }
        .padding(16)
        .frame(width: PanelView.width, height: PanelSize.height, alignment: .top)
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
    }

    private var pageKey: String { page.map { "\($0)" } ?? (w.hasWallet ? "home" : "start") }

    private var title: String {
        guard let page else { return w.hasWallet ? (w.name ?? String(localized: "Wallet")) : "MLX Wallet" }
        switch page {
        case .token(let t): return t
        case .locked: return String(localized: "Locked MLX")
        case .activity: return String(localized: "Activity")
        case .seats: return String(localized: "Seats")
        case .seat(let id): return String(localized: "Seat #\(id)")
        case .buySeat(let t): return String(localized: "\(Seats.name(t)) seat")
        case .send: return String(localized: "Send")
        case .receive: return String(localized: "Receive")
        case .deposit: return String(localized: "Top Up")
        case .swap: return String(localized: "Swap")
        case .settings: return String(localized: "Wallet settings")
        case .phrase: return String(localized: "Your 24 words")
        case .macs: return String(localized: "Your Macs")
        case .invite: return String(localized: "Invite Friends")
        case .network: return String(localized: "Your Network")
        case .level(let l): return l == 1 ? String(localized: "Level 1 · People You Invited") : l == 2 ? String(localized: "Level 2 · Their Invites") : String(localized: "Level \(l)")
        case .person(let n): return n
        case .trading: return "USDC Trading Account"
        case .tradeMove(let moveIn): return moveIn ? String(localized: "Move In") : String(localized: "Move Out")
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            BackButton { w.back() }
            Text(w.step?.title ?? title).font(.system(size: 17, weight: .bold)).lineLimit(1)
                .contentTransition(.opacity)
                .animation(.smooth(duration: 0.3), value: w.step?.title)
            Spacer(minLength: 6)
            if page == nil, w.step == nil, w.hasWallet {
                PanelIconButton(icon: "gearshape", label: Text("Wallet settings")) {
                    UserDefaults.standard.set("wallet", forKey: "settings.tab.v2")
                    m.go(.settings)
                }
            }
        }
        .frame(minHeight: 32)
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
            case .settings:
                // 0.21: wallet settings live only in Settings → Wallet
                Color.clear.onAppear {
                    UserDefaults.standard.set("wallet", forKey: "settings.tab.v2")
                    m.go(.settings)
                }
            case .phrase: PhrasePage()
            case .macs: MacsPage()
            case .invite: InvitePage()
            case .network: YourNetworkPage()
            case .level(let l): NetworkLevelPage(level: l)
            case .person(let n): NetworkPersonPage(who: n)
            case .trading: TradingPage()
            case .tradeMove(let moveIn): TradeMovePage(moveIn: moveIn)
            }
        } else {
            WalletHome()
        }
    }
}

/// "luca.mlx ⧉": the wallet's name in a small capsule; a click copies it.
struct WalletNameChip: View {
    let name: String
    @ObservedObject private var w = NativeWallet.shared
    var body: some View {
        Button {
            Clip.copy(name)
            w.say(String(localized: "Name copied"))
        } label: {
            HStack(spacing: 5) {
                Text(verbatim: name).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
                Image(systemName: "doc.on.doc").font(.system(size: 10)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .frame(maxWidth: 190)
        }
        .buttonStyle(.hover(radius: 7))
        .help(Text("Copy name"))
    }
}

/// A wallet page: content that scrolls inside the panel's one height, and an optional footer pinned to the bottom.
struct WalletScroll<Content: View, Footer: View>: View {
    @ViewBuilder let content: () -> Content
    @ViewBuilder let footer: () -> Footer
    init(@ViewBuilder content: @escaping () -> Content, @ViewBuilder footer: @escaping () -> Footer = { EmptyView() }) {
        self.content = content
        self.footer = footer
    }
    var body: some View {
        VStack(spacing: 10) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) { content() }
                    .padding(.bottom, 4)
                    .scrollGutter()
            }
            .scrollerInMargin()
            footer()
        }
    }
}

/// Deposit · Swap · Send · Receive: an icon over a word on its own small card.
struct ActionTile: View {
    let title: LocalizedStringKey
    let icon: String
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.accentColor)
                Text(title).font(.system(size: 12)).foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity, minHeight: 58)
            .background(PanelCardFill.color, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            // under the cursor: the same rim and lift as the home screen's cards (0.21.2)
            .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.accentColor.opacity(hover ? 0.55 : 0), lineWidth: 1.5) }
            .shadow(color: .black.opacity(hover ? 0.12 : 0), radius: hover ? 6 : 0, y: hover ? 2 : 0)
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(PanelMotion.hover) { hover = h } }
    }
}

/// A small grey capsule button: Swap · Send · Receive on a token page, "See Full History on the Explorer".
struct SoftButton: View {
    let title: Text
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            title.font(.system(size: 12, weight: .medium)).padding(.horizontal, 12).padding(.vertical, 5)
                .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.hover(radius: 7))
    }
}

/// "Today", "Yesterday", "9 Dec".
enum DayText {
    static func of(_ d: Date, now: Date = Date()) -> String {
        let c = Calendar.current
        if c.isDate(d, inSameDayAs: now) { return String(localized: "Today") }
        if let y = c.date(byAdding: .day, value: -1, to: now), c.isDate(d, inSameDayAs: y) { return String(localized: "Yesterday") }
        return d.formatted(.dateTime.day().month(.abbreviated))
    }
}

/// How long the MLX this wallet mines stays locked: the shortest lock of its seats, 30 days on a free seat.
enum WalletLock {
    static let freeDays = 30
    @MainActor static func days(_ w: NativeWallet, earning: HelloReply.Earning?) -> Int? {
        if let d = w.companion?.nodes.compactMap(\.lockDays).min() { return d }
        if let t = earning?.seatTier, let d = w.offers.first(where: { $0.tier == t })?.lockDays { return d }
        if (w.account?.nodes ?? []).isEmpty, w.account != nil { return freeDays }
        return nil
    }
    @MainActor static func seatName(_ w: NativeWallet, earning: HelloReply.Earning?) -> String? {
        if let s = w.companion?.nodes.min(by: { ($0.lockDays ?? 99) < ($1.lockDays ?? 99) }) { return Seats.name(s.tier) }
        return earning?.seatTier.map { Seats.name($0) }
    }
}

// MARK: home

struct WalletHome: View {
    @EnvironmentObject var m: AppModel
    @ObservedObject private var w = NativeWallet.shared

    var body: some View {
        WalletScroll {
            if !w.thisMacLinked, w.loaded { LinkThisMacCard() }
            balances
            HStack(spacing: 8) {
                ActionTile(title: "Top Up", icon: "arrow.down.to.line") { w.push(.deposit) }
                ActionTile(title: "Swap", icon: "arrow.left.arrow.right") { w.push(.swap(buy: true)) }
                ActionTile(title: "Send", icon: "arrow.up.right") { w.push(.send) }
                ActionTile(title: "Receive", icon: "arrow.down.left") { w.push(.receive) }
            }
            PanelList {
                PanelRow(Text("Seats"), value: Text(seatValue), chevron: true) { w.push(.seats) }
                PanelRow(Text("Invite Friends"), value: inviteValue, chevron: true, divider: false) { w.push(.invite) }
            }
            if let e = w.loadError, w.account == nil { ErrorLine(text: e) }
            recent
        } footer: {
            MainnetPingLine().frame(maxWidth: .infinity)
        }
    }

    /// "95 people" in the wallet's network, all five levels.
    private var inviteValue: Text? {
        let n = (w.referrals?.levels ?? []).reduce(0, +)
        return n > 0 ? Text("\(n) people") : nil
    }

    private var seatValue: String {
        let n = w.account?.nodes ?? []
        if n.isEmpty { return w.account == nil ? "" : String(localized: "Free seat") }
        if let t = m.earning?.seatTier, let num = m.earning?.seatNumber { return "\(Seats.name(t)) #\(num)" + (n.count > 1 ? " +\(n.count - 1)" : "") }
        return n.count == 1 ? "#\(n[0])" : String(localized: "\(n.count) seats")
    }

    private var balances: some View {
        let a = w.account
        return PanelList {
            PanelIconRow(Text(verbatim: "MLX").fontWeight(.semibold), chevron: true, action: { w.push(.token("MLX")) }) {
                MlxTokenIcon(size: 24)
            } trailing: {
                Text(a.map { WalletFmt.mlx($0.mlx) } ?? "—").font(.system(size: 13, weight: .semibold)).monospacedDigit().contentTransition(.numericText())
            }
            PanelIconRow(Text("Locked MLX"), subtitle: Self.lockedSubtitle(w), chevron: true, action: { w.push(.locked) }) {
                MlxTokenIcon(size: 24, locked: true)
            } trailing: {
                LiveLocked(font: .system(size: 13)).foregroundStyle(.secondary)
            }
            PanelIconRow(Text(verbatim: "USDC"), chevron: true, divider: (a?.usdt ?? 0) > 0 || w.tradeStatus?.inTest == true, action: { w.push(.token("USDC")) }) {
                UsdcTokenIcon(size: 24)
            } trailing: {
                Text(a.map { WalletFmt.amount($0.usdc, token: "USDC") } ?? "—").font(.system(size: 13)).foregroundStyle(.secondary).monospacedDigit().contentTransition(.numericText())
            }
            if w.tradeStatus?.inTest == true {
                TradeHomeRow(divider: (a?.usdt ?? 0) > 0) { w.push(.trading) }
            }
            if let a, a.usdt > 0 {
                PanelIconRow(Text(verbatim: "USDT"), chevron: true, divider: false, action: { w.push(.token("USDT")) }) {
                    UsdtTokenIcon(size: 24)
                } trailing: {
                    Text(WalletFmt.amount(a.usdt, token: "USDT")).font(.system(size: 13)).foregroundStyle(.secondary).monospacedDigit()
                }
            }
        }
    }

    static func lockedSubtitle(_ w: NativeWallet) -> Text? {
        if let mi = w.mining, mi.state == "mining", mi.rate > 0 {
            return Text("Mining · +\(HelloReply.Earning.perHour(mi.rate * 86_400)) MLX/h")
        }
        if let next = w.account?.nextUnlock() { return Text("Next unlock \(next.date.formatted(.dateTime.day().month(.abbreviated)))") }
        return nil
    }

    @ViewBuilder private var recent: some View {
        GroupLabel(Text("Recent activity"))
        PanelList {
            if w.activity.isEmpty {
                PanelRow(Text(w.loaded ? "Nothing yet. Deposit, or ask someone to send you MLX or USDC." : "Loading…"), divider: false)
            } else {
                ForEach(w.activity.prefix(2)) { t in WalletLine(t: t) }
                PanelRow(Text("See All"), chevron: true, divider: false) { w.push(.activity) }
            }
        }
    }
}

/// One line of activity: icon, what happened, the day, the amount; opens the transaction on the explorer.
struct WalletLine: View {
    let t: Ledger.TxItem
    var withToken = true
    var divider = true
    @ObservedObject private var w = NativeWallet.shared
    var body: some View {
        let l = w.line(t)
        Button {
            if let u = URL(string: "\(Ledger.explorer)/tx/\(t.hash)") { NSWorkspace.shared.open(u) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: l.icon).font(.system(size: 12, weight: .medium)).foregroundStyle(l.failed ? Color.red : .secondary).frame(width: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(l.title).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
                    (l.failed ? Text("Didn't go through") : Text(DayText.of(t.date))).font(.system(size: 11)).foregroundStyle(l.failed ? Color.red : .secondary)
                }
                Spacer(minLength: 6)
                if let a = withToken ? l.amount : l.value {
                    Text(a).font(.system(size: 13, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                }
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.hoverRow)
        .overlay(alignment: .bottom) { if divider { Divider().opacity(0.7) } }
    }
}

/// "Mined on your Macs · Counting, locked for 10 days · +0.4123 MLX": today's mining, from the heartbeat (mined MLX
/// isn't one transaction a payout; it settles hourly into a lock for the day).
struct MinedTodayLine: View {
    @EnvironmentObject var m: AppModel
    @ObservedObject private var w = NativeWallet.shared
    var subtitle: Text? = nil
    var withToken = true
    var divider = true
    var body: some View {
        let today = m.earning.map { Ledger.amount($0.today) } ?? 0
        HStack(spacing: 10) {
            Image(systemName: "bolt").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text("Mined on your Macs").font(.system(size: 13))
                (subtitle ?? Text("Today")).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 6)
            Text(verbatim: "+" + WalletFmt.short(today, token: "MLX") + (withToken ? " MLX" : ""))
                .font(.system(size: 13, weight: .semibold)).monospacedDigit().contentTransition(.numericText())
        }
        .frame(minHeight: 44)
        .overlay(alignment: .bottom) { if divider { Divider().opacity(0.7) } }
    }
    @MainActor static func shows(_ m: AppModel) -> Bool { m.earning.map { Ledger.amount($0.today) > 0 } ?? false }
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

/// The wallet page's last line (0.22.5, F-17, board B22Wallet): "● MLX Mainnet · 24 ms", the dot green and blinking like
/// the Mining dot, the number the round trip of requests MLX Node already makes (`NetPing`) and rolling when it changes.
/// No answer: the dot red and still, "MLX Mainnet · no connection". Reduce Motion: no blink, no roll.
struct MainnetPingLine: View {
    @ObservedObject private var p = NetPing.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 6) {
            LiveDot(color: dotColor, blinks: !p.down && p.ms != nil, size: 7)
            Group {
                if p.down {
                    Text("MLX Mainnet · no connection")
                } else if let ms = p.ms {
                    HStack(spacing: 0) {
                        Text(verbatim: "MLX Mainnet · ")
                        Text(verbatim: "\(ms)").monospacedDigit()
                            .contentTransition(reduceMotion ? .identity : .numericText(value: Double(ms)))
                        Text(verbatim: " ms")
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: "MLX Mainnet · \(ms) ms"))
                } else {
                    Text(verbatim: "MLX Mainnet")
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: p.ms)
        .animation(.smooth(duration: 0.2), value: p.down)
    }

    private var dotColor: Color {
        if p.down { return .red }
        return p.ms == nil ? Color.gray.opacity(0.7) : .green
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
    @EnvironmentObject var m: AppModel
    @ObservedObject private var w = NativeWallet.shared

    private var balance: Decimal { w.account?.balance(token) ?? 0 }
    private var rows: [Ledger.TxItem] {
        w.activity.filter { t in
            (t.effects ?? []).contains { $0.token == token } || t.tx.body.token == token || t.tx.body.tokenIn == token
        }
    }

    var body: some View {
        WalletScroll {
            VStack(spacing: 6) {
                TokenIconView(token: token, size: 44)
                Text(WalletFmt.amount(balance, token: token)).font(.system(size: 30, weight: .bold)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.5).contentTransition(.numericText())
                Text("Available").font(.system(size: 13)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 4)
            HStack(spacing: 8) {
                if token != "MLX" { SoftButton(title: Text("Deposit")) { w.push(.deposit) } }
                SoftButton(title: Text("Swap")) { w.push(.swap(buy: token != "MLX")) }
                SoftButton(title: Text("Send")) { w.push(.send) }
                SoftButton(title: Text("Receive")) { w.push(.receive) }
            }
            .frame(maxWidth: .infinity)
            if token == "MLX" {
                PanelList {
                    PanelRow(Text("Locked"), chevron: true, action: { w.push(.locked) }) {
                        LiveLocked(font: .system(size: 13)).foregroundStyle(.secondary)
                    }
                    PanelRow(Text("Price"), value: Text(w.market.map { WalletFmt.usd($0.price, digits: 4) } ?? "—"), divider: false)
                }
            } else if token == "USDT" {
                FinePrint(text: "USDT on MLX is from before USDC became the network dollar. Swap or send it like USDC.")
            }
            GroupLabel(Text("Activity"))
            PanelList {
                let mined = token == "MLX" && MinedTodayLine.shows(m)
                if mined { MinedTodayLine(withToken: false, divider: !rows.isEmpty) }
                if rows.isEmpty, !mined {
                    PanelRow(Text("No \(token) activity yet."), divider: false)
                }
                ForEach(Array(rows.prefix(20).enumerated()), id: \.element.id) { i, t in
                    WalletLine(t: t, withToken: false, divider: i < min(rows.count, 20) - 1)
                }
            }
        } footer: {
            SoftButton(title: Text("See Full History on the Explorer")) {
                if let n = w.name, let u = URL(string: "\(Ledger.explorer)/account/\(n)") { NSWorkspace.shared.open(u) }
            }
        }
    }
}

// MARK: locked

struct LockedPage: View {
    @EnvironmentObject var m: AppModel
    @ObservedObject private var w = NativeWallet.shared
    @State private var allDates = false

    struct UnlockDay: Identifiable, Equatable { let day: Date; let amount: Decimal; var id: Date { day } }
    private var groups: [UnlockDay] {
        let cal = Calendar.current
        var by: [Date: Decimal] = [:]
        for l in w.account?.live() ?? [] { by[cal.startOfDay(for: l.date), default: 0] += l.mlx }
        return by.map { UnlockDay(day: $0.key, amount: $0.value) }.sorted { $0.day < $1.day }
    }

    var body: some View {
        let g = groups
        WalletScroll {
            VStack(spacing: 6) {
                MlxTokenIcon(size: 44, locked: true)
                LiveLocked(font: .system(size: 30, weight: .bold))
                if let next = g.first {
                    Text("Next unlock \(next.day.formatted(.dateTime.day().month(.abbreviated))) · \(WalletFmt.mlx(next.amount)) MLX")
                        .font(.system(size: 13)).foregroundStyle(.secondary).monospacedDigit()
                } else {
                    Text("Nothing locked yet").font(.system(size: 13)).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 4)
            if !g.isEmpty {
                PanelCard {
                    Text("By unlock date · next 10 days").font(.system(size: 11)).foregroundStyle(.secondary)
                    UnlockBars(days: Array(g.prefix(10)))
                        .frame(height: 44)
                }
                PanelList {
                    let shown = allDates ? g : Array(g.prefix(4))
                    ForEach(Array(shown.enumerated()), id: \.element.id) { i, d in
                        PanelRow(Text(d.day.formatted(.dateTime.day().month(.abbreviated))), divider: i < shown.count - 1 || g.count > 4, trailing: {
                            Text(WalletFmt.mlx(d.amount)).font(.system(size: 13)).foregroundStyle(.secondary).monospacedDigit()
                        })
                    }
                    if g.count > 4 {
                        PanelRow(allDates ? Text("Show Fewer Dates") : Text("See All Dates"), chevron: !allDates, divider: false) {
                            withAnimation(.smooth(duration: 0.35)) { allDates.toggle() }
                        }
                    }
                }
            } else {
                Text("Link this Mac and start MLX Node to mine.").font(.system(size: 13)).foregroundStyle(.secondary).frame(maxWidth: .infinity)
            }
        } footer: {
            if let line = lockLine {
                Text(line).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var lockLine: String? {
        guard let days = WalletLock.days(w, earning: m.earning) else { return nil }
        if (w.account?.nodes ?? []).isEmpty {
            return String(localized: "MLX you mine is locked for \(days) days from the day it was mined, because this wallet runs on a free seat. It unlocks by itself.")
        }
        let seat = WalletLock.seatName(w, earning: m.earning) ?? String(localized: "dedicated")
        return String(localized: "MLX you mine is locked for \(days) days from the day it was mined, because this wallet holds a \(seat) seat. It unlocks by itself.")
    }
}

/// Ten bars, one for each of the next unlock days, the first in the accent colour, the rest pale.
struct UnlockBars: View {
    let days: [LockedPage.UnlockDay]
    var body: some View {
        let top = days.map { NSDecimalNumber(decimal: $0.amount).doubleValue }.max() ?? 1
        GeometryReader { geo in
            HStack(alignment: .bottom, spacing: 7) {
                ForEach(Array(days.enumerated()), id: \.element.id) { i, d in
                    let v = NSDecimalNumber(decimal: d.amount).doubleValue
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(i == 0 ? Color.accentColor : Color.accentColor.opacity(0.22))
                        .frame(height: max(8, geo.size.height * CGFloat(top > 0 ? v / top : 0)))
                        .frame(maxWidth: .infinity)
                        .help(Text(verbatim: "\(d.day.formatted(.dateTime.day().month(.abbreviated))) · \(WalletFmt.mlx(d.amount)) MLX"))
                }
                ForEach(days.count..<10, id: \.self) { _ in Color.clear.frame(maxWidth: .infinity) }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("By unlock date"))
    }
}

// MARK: activity

struct ActivityPage: View {
    @EnvironmentObject var m: AppModel
    @ObservedObject private var w = NativeWallet.shared
    var body: some View {
        let today = w.activity.filter { Calendar.current.isDateInToday($0.date) }
        let earlier = w.activity.filter { !Calendar.current.isDateInToday($0.date) }
        let mined = MinedTodayLine.shows(m)
        WalletScroll {
            if w.activity.isEmpty, !mined {
                Text("Nothing yet.").font(.system(size: 13)).foregroundStyle(.secondary)
            }
            if mined || !today.isEmpty {
                GroupLabel(Text("Today"))
                PanelList {
                    if mined {
                        MinedTodayLine(subtitle: lockDays.map { Text("Counting, locked for \($0) days") } ?? Text("Counting"), divider: !today.isEmpty)
                    }
                    ForEach(Array(today.enumerated()), id: \.element.id) { i, t in WalletLine(t: t, divider: i < today.count - 1) }
                }
            }
            if !earlier.isEmpty {
                GroupLabel(Text("Earlier"))
                PanelList {
                    ForEach(Array(earlier.enumerated()), id: \.element.id) { i, t in WalletLine(t: t, divider: i < earlier.count - 1) }
                }
            }
        } footer: {
            SoftButton(title: Text("See Full History on the Explorer")) {
                if let n = w.name, let u = URL(string: "\(Ledger.explorer)/account/\(n)") { NSWorkspace.shared.open(u) }
            }
        }
    }
    private var lockDays: Int? { WalletLock.days(w, earning: m.earning) }
}

// MARK: invite

