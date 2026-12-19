import AppKit
import SwiftUI

// Invites (0.22, board N22Invite): Invite Friends (three figures, the link, the people you invited, Your Network),
// Your Network (five levels) and one level (who they are and who brought them). Counts come from the public
// /api/referrals/<name>; who they are comes from the wallet-signed network list, so only with the wallet open.

/// "95 · in your network", "50 · mining now", "+0.12000 · MLX today" (five decimals, counting live: F-6).
private struct InviteFigures: View {
    let people: Int
    let mining: Int
    var body: some View {
        PanelCard {
            HStack(alignment: .top, spacing: 8) {
                PanelFigure(value: people.formatted(), caption: Text("in your network"))
                PanelFigure(value: mining.formatted(), caption: Text("mining now"))
                VStack(alignment: .leading, spacing: 2) {
                    InviteTodayLive(font: .system(size: 22, weight: .bold))
                    Text("MLX today").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// "Your invite link · wallet.mlx.app/?ref=luca [Copy]".
private struct InviteLinkCard: View {
    @ObservedObject private var w = NativeWallet.shared
    static func link(_ name: String?) -> String { "\(Ledger.web)/?ref=\((name ?? "").replacingOccurrences(of: ".mlx", with: ""))" }
    var body: some View {
        let link = Self.link(w.name)
        PanelCard(spacing: 6) {
            Text("Your invite link").font(.system(size: 11)).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Text(verbatim: link.replacingOccurrences(of: "https://", with: "")).font(.system(size: 13, design: .monospaced))
                    .textSelection(.enabled).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 6)
                SoftButton(title: Text("Copy")) { Clip.copy(link); w.say(String(localized: "Link copied")) }
            }
            if let tier = w.referrals?.tier, tier != "normal" {
                Text(verbatim: tier == "kol" ? "KOL" : "Strategic KOL").font(.system(size: 11, weight: .semibold)).foregroundStyle(.orange)
            }
        }
    }
}

/// A person in the network: avatar, name, a dot (green mining now, grey otherwise), status and, on a level page, who
/// invited them; at the right your share from them (a tag such as "20%") and what it gave you today (F-7). The row
/// opens the person's page.
struct NetworkPersonRow: View {
    let p: Ledger.NetworkPage.Person
    var showInviter = false
    var share: Double = 0
    var divider = true
    @ObservedObject private var w = NativeWallet.shared

    var body: some View {
        Button { w.push(.person(p.name)) } label: {
            HStack(spacing: 10) {
                WalletAvatar(name: p.name, size: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: p.name).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    HStack(spacing: 5) {
                        Circle().fill(p.state == "mining" ? Color.green : Color.gray.opacity(0.6)).frame(width: 6, height: 6)
                        Text(status).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 6)
                if share > 0 { ShareTag(share: share) }
                if salesUsdc > 0 {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(verbatim: MinedToday.five(p.today)).font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                        Text(verbatim: "+\(WalletFmt.amount(salesUsdc, token: "USDC")) USDC").font(.system(size: 10)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                    }
                } else {
                    Text(verbatim: MinedToday.five(p.today)).font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                }
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.hoverRow)
        .overlay(alignment: .bottom) { if divider { Divider().opacity(0.7) } }
        .accessibilityElement(children: .combine)
    }

    private var salesUsdc: Decimal {
        if p.salesAmount > 0 { return p.salesAmount }
        return w.referrals?.sales?.personAmount(p.name) ?? 0
    }

    private var status: String {
        let s: String
        switch p.state {
        case "mining": s = String(localized: "Mining now")
        case "no-mac": s = String(localized: "No Mac linked yet")
        default:
            if let d = p.lastMined, d > 0 {
                let days = max(1, Int(Date().timeIntervalSince(Date(timeIntervalSince1970: d / 1000)) / 86_400))
                s = days == 1 ? String(localized: "Last mined yesterday") : String(localized: "Last mined \(days) days ago")
            } else {
                s = String(localized: "Not mining")
            }
        }
        return showInviter ? s + " · " + String(localized: "invited by \(p.invitedBy)") : s
    }
}

/// "20%": the share a person or a level pays you, as a small tag.
struct ShareTag: View {
    let share: Double
    var body: some View {
        Text(verbatim: Ledger.Referrals.percent(share))
            .font(.system(size: 11, weight: .semibold)).monospacedDigit()
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Color.accentColor.opacity(0.12), in: Capsule())
    }
}

/// "Unlock to see who they are": the names come from a signed request.
private struct UnlockForNames: View {
    @ObservedObject private var w = NativeWallet.shared
    let onOpen: () -> Void
    init(onOpen: @escaping () -> Void) { self.onOpen = onOpen }
    var body: some View {
        PanelList {
            PanelRow(Text("Show Who They Are"), subtitle: Text("Touch ID opens your wallet"), chevron: true, divider: false) {
                Task { if await w.unlock() { onOpen() } }
            }
        }
    }
}

/// "Confirm to receive": shown when USDC earned from purchases is waiting on the wallet's not-a-US-person confirmation (rule 8).
private struct ConfirmToReceiveCard: View {
    let sales: Ledger.Referrals.Sales
    let fromUS: Bool
    let confirm: () -> Void

    private var detail: String {
        let amt = WalletFmt.amount(sales.confirmAmount, token: "USDC")
        if let until = sales.confirmDate {
            let day = until.formatted(date: .abbreviated, time: .omitted)
            return String(localized: "USDC from purchases is paid only to wallets that have confirmed they aren't a US person. \(amt) USDC is waiting; unconfirmed, it passes up on \(day).")
        }
        return String(localized: "USDC from purchases is paid only to wallets that have confirmed they aren't a US person. \(amt) USDC is waiting.")
    }

    var body: some View {
        PanelCard(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(.orange)
                Text("Confirm to receive").font(.system(size: 13, weight: .semibold))
            }
            Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if fromUS {
                Text("You're connecting from the United States, where this isn't offered.")
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                SoftButton(title: Text("Confirm to receive"), action: confirm)
            }
        }
    }
}

struct InvitePage: View {
    @EnvironmentObject var m: AppModel
    @ObservedObject private var w = NativeWallet.shared
    @State private var invited: Ledger.NetworkPage?
    @State private var confirming = false

    private var salesLiveNow: Bool { Ledger.salesLive() || w.referrals?.sales != nil }
    /// Normal-tier copy names purchases too; KOL and strategic tiers keep mining-only level copy (rule 7).
    private var salesCopy: Bool { salesLiveNow && (w.referrals?.tier == nil || w.referrals?.tier == "normal") }

    var body: some View {
        ZStack(alignment: .top) {
            if confirming {
                AttestStep {
                    confirming = false
                    w.step = nil
                    Task { await w.refreshReferrals() }
                }
                .transition(StepSlide.transition(true))
            } else {
                main.transition(StepSlide.transition(false))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(PanelMotion.page, value: confirming)
        .onChange(of: confirming) { _, on in
            w.step = on ? .init(title: String(localized: "One question first"), back: { confirming = false }) : nil
        }
        .onDisappear { if w.step != nil { w.step = nil } }
        .task {
            await w.checkAttestedQuietly()
            await load()
        }
    }

    private var main: some View {
        let r = w.referrals
        let people = r?.people ?? 0
        let salesData = salesLiveNow ? r?.sales : nil
        return WalletScroll {
            if r != nil, people == 0 {
                nobody
            } else {
                InviteFigures(people: people, mining: r?.miningNow ?? 0)
                if let s = salesData, s.totalAmount > 0 || s.pendingAmount > 0 {
                    PanelList {
                        PanelRow(Text("Paid from purchases"), value: Text(verbatim: "\(WalletFmt.amount(s.releasedAmount, token: "USDC")) USDC"), divider: s.pendingAmount > 0)
                        if s.pendingAmount > 0 {
                            PanelRow(Text("Pending from purchases"), value: Text(verbatim: "\(WalletFmt.amount(s.pendingAmount, token: "USDC")) USDC"), divider: false)
                        }
                    }
                }
                if let s = salesData, s.needsConfirm, w.attested != true {
                    ConfirmToReceiveCard(sales: s, fromUS: w.fromUS) { confirming = true }
                }
                InviteLinkCard()
                GroupLabel(inviteGroupLabel)
                if let invited {
                    PanelList {
                        if invited.rows.isEmpty {
                            PanelRow(Text("Nobody yet"), divider: false)
                        } else {
                            ForEach(invited.rows.prefix(3)) { p in
                                NetworkPersonRow(p: p, share: share(1))
                            }
                            PanelRow(Text("See All \(invited.people)"), chevron: true, divider: false) { w.push(.level(1)) }
                        }
                    }
                } else if !w.keysAvailable {
                    UnlockForNames { Task { await load() } }
                }
                PanelList {
                    PanelRow(Text("Your Network"), value: Text("Five levels · \(people) people"), chevron: true, divider: false) { w.push(.network) }
                }
            }
        } footer: {
            VStack(spacing: 8) {
                MainButton(title: Text("Copy Invite Link")) { Clip.copy(InviteLinkCard.link(w.name)); w.say(String(localized: "Link copied")) }
                Text(footerText)
                    .font(.system(size: 11)).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
        }
        .animation(.smooth(duration: 0.3), value: w.referrals)
        .animation(.smooth(duration: 0.3), value: invited)
    }

    private var inviteGroupLabel: Text {
        let r1 = rate(1)
        if r1.isEmpty { return Text("People you invited") }
        if salesCopy { return Text("People you invited · \(r1) of purchases & mining") }
        return Text("People you invited · you get \(r1) of what each mines")
    }

    private var footerText: String {
        if salesCopy {
            return String(localized: "When people you invited buy MLX or a seat, you get 20% of what they pay, in USDC. From the people they invite you get 10%, then 5%, 2% and 1%. When their Macs work, you get the same shares of what they mine, in MLX. You earn while a Mac of your own is working.")
        }
        if salesLiveNow {
            return String(localized: "You get a share of the MLX your network mines from the community pool, and of their purchases in USDC. You earn while a Mac of your own is working.")
        }
        return String(localized: "You get a share of the MLX your network mines. It comes from the community pool, not from them.")
    }

    @ViewBuilder private var nobody: some View {
        VStack(spacing: 8) {
            Image(systemName: "gift").font(.system(size: 30)).foregroundStyle(.secondary)
            Text("Invite your first friend").font(.system(size: 17, weight: .semibold))
            Text(salesCopy
                 ? String(localized: "MLX is invite-only, so your link is how a friend gets in. When they buy MLX or a seat, you get \(rate(1)) of what they pay, in USDC, and the same share of what they mine, in MLX. From the people they bring you get a share too, \(levels) levels deep. You earn while a Mac of your own is working.")
                 : String(localized: "MLX is invite-only, so your link is how a friend gets in. You get \(rate(1)) of the MLX they mine, and a share from the people they bring, \(levels) levels deep."))
                .font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 24)
        InviteLinkCard()
    }

    private var levels: Int { w.referrals?.paidLevels ?? 5 }
    private func share(_ level: Int) -> Double { w.referrals?.network?.first { $0.level == level }?.rate ?? 0 }
    private func rate(_ level: Int) -> String {
        if let l = w.referrals?.network?.first(where: { $0.level == level }), l.rate > 0 { return Ledger.Referrals.percent(l.rate) }
        let r = Ledger.Referrals.rates(w.referrals?.tier ?? m.earning?.refTier)
        return level <= r.count ? r[level - 1] : ""
    }

    private func load() async {
        await w.refreshReferrals()
        if let p = await w.networkLevel(1) { invited = p }
    }
}

/// Your Network: one row per level (people · mining · share, today's MLX + purchases USDC), then today, all time, still locked, and purchases summary.
struct YourNetworkPage: View {
    @ObservedObject private var w = NativeWallet.shared
    @State private var confirming = false

    private var salesLiveNow: Bool { Ledger.salesLive() || w.referrals?.sales != nil }
    private var salesCopy: Bool { salesLiveNow && (w.referrals?.tier == nil || w.referrals?.tier == "normal") }

    var body: some View {
        ZStack(alignment: .top) {
            if confirming {
                AttestStep {
                    confirming = false
                    w.step = nil
                    Task { await w.refreshReferrals() }
                }
                .transition(StepSlide.transition(true))
            } else {
                main.transition(StepSlide.transition(false))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(PanelMotion.page, value: confirming)
        .onChange(of: confirming) { _, on in
            w.step = on ? .init(title: String(localized: "One question first"), back: { confirming = false }) : nil
        }
        .onDisappear { if w.step != nil { w.step = nil } }
        .task {
            await w.checkAttestedQuietly()
            await w.refreshReferrals()
        }
    }

    private var main: some View {
        let r = w.referrals
        let salesData = salesLiveNow ? r?.sales : nil
        return WalletScroll {
            PanelList {
                let rows = r?.network ?? (r?.levels ?? []).enumerated().map { Ledger.Referrals.Level(level: $0.offset + 1, people: $0.element, mining: 0, rate: 0, today: "0", todayLive: nil) }
                ForEach(Array(rows.enumerated()), id: \.element.id) { i, l in
                    Button { w.push(.level(l.level)) } label: {
                        HStack(spacing: 10) {
                            Text(verbatim: "\(l.level)").font(.system(size: 12, weight: .bold))
                                .frame(width: 22, height: 22).background(Circle().fill(Color.primary.opacity(0.08)))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(title(l.level)).font(.system(size: 13))
                                Text(line(l, sales: salesData)).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 6)
                            if l.rate > 0 { ShareTag(share: l.rate) }
                            Text(verbatim: MinedToday.five(l.now)).font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit()
                            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.hoverRow)
                    .overlay(alignment: .bottom) { if i < rows.count - 1 { Divider().opacity(0.7) } }
                }
            }
            PanelList {
                PanelRow(Text("You got today"), trailing: {
                    HStack(spacing: 4) {
                        InviteTodayLive(font: .system(size: 13))
                        Text(verbatim: "MLX")
                    }
                    .foregroundStyle(.secondary)
                })
                PanelRow(Text("All time"), value: Text(verbatim: "\(WalletFmt.short(Ledger.amount(r?.earned), token: "MLX")) MLX"))
                PanelRow(Text("Still locked"), value: Text(verbatim: "\(WalletFmt.short(Ledger.amount(r?.locked), token: "MLX")) MLX"), divider: salesData != nil)
                if let s = salesData {
                    PanelRow(Text("Paid from purchases"), value: Text(verbatim: "\(WalletFmt.amount(s.releasedAmount, token: "USDC")) USDC"))
                    PanelRow(Text("Pending from purchases"), value: Text(verbatim: "\(WalletFmt.amount(s.pendingAmount, token: "USDC")) USDC"), divider: false)
                }
            }
            if let s = salesData, s.needsConfirm, w.attested != true {
                ConfirmToReceiveCard(sales: s, fromUS: w.fromUS) { confirming = true }
            }
        } footer: {
            Text(salesCopy
                 ? String(localized: "A share of what each level pays for MLX or seats, in USDC, and of what it mines, in MLX. You earn while a Mac of your own is working (active in the last \(Ledger.earnMacDays) days).")
                 : String(localized: "A share of what each level mines, paid from the community pool and locked like mined MLX. You earn while a Mac of your own is working."))
                .font(.system(size: 11)).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func title(_ level: Int) -> String {
        switch level {
        case 1: return String(localized: "People you invited")
        case 2: return String(localized: "Their invites")
        default: return String(localized: "Level \(level)")
        }
    }

    private func line(_ l: Ledger.Referrals.Level, sales: Ledger.Referrals.Sales?) -> String {
        var base = String(localized: "\(l.people) people · \(l.mining) mining")
        if let u = sales?.levelAmount(l.level), u > 0 {
            base += " · +\(WalletFmt.amount(u, token: "USDC")) USDC"
        }
        return l.rate > 0 ? base : base + " · " + String(localized: "not paid yet")
    }
}

/// One level: its people, each with status, who invited them and what they gave today.
struct NetworkLevelPage: View {
    let level: Int
    @ObservedObject private var w = NativeWallet.shared
    @State private var page: Ledger.NetworkPage?
    init(level: Int) { self.level = level }

    var body: some View {
        let l = w.referrals?.network?.first { $0.level == level }
        WalletScroll {
            PanelCard {
                HStack(alignment: .top, spacing: 8) {
                    PanelFigure(value: (l?.people ?? page?.people ?? 0).formatted(), caption: Text("people"))
                    PanelFigure(value: (l?.mining ?? 0).formatted(), caption: Text("mining now"))
                    PanelFigure(value: MinedToday.five(l?.now), caption: Text("MLX today"))
                }
            }
            if let page {
                PanelList {
                    if page.rows.isEmpty {
                        PanelRow(Text("Nobody at this level yet"), divider: false)
                    } else {
                        ForEach(Array(page.rows.enumerated()), id: \.element.id) { i, p in
                            NetworkPersonRow(p: p, showInviter: level > 1, share: l?.rate ?? 0, divider: i < page.rows.count - 1)
                        }
                    }
                }
                if page.people > page.rows.count {
                    Text("The \(page.rows.count) who gave you the most today, of \(page.people).").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            } else if !w.keysAvailable {
                UnlockForNames { Task { page = await w.networkLevel(level) } }
            }
        } footer: {
            Group {
                if let l, l.rate > 0 {
                    let salesLive = Ledger.salesLive() || w.referrals?.sales != nil
                    let salesCopy = salesLive && (w.referrals?.tier == nil || w.referrals?.tier == "normal")
                    if salesCopy {
                        Text("You get \(Ledger.Referrals.percent(l.rate)) of what this level pays for MLX or seats, in USDC, and of what it mines, in MLX. You earn while a Mac of your own is working.")
                    } else {
                        Text("You get \(Ledger.Referrals.percent(l.rate)) of what this level mines. You earn while a Mac of your own is working.")
                    }
                } else {
                    Text("This level isn't paid yet.")
                }
            }
            .font(.system(size: 11)).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity)
        }
        .animation(.smooth(duration: 0.3), value: page)
        .task { page = await w.networkLevel(level) }
    }
}

/// One person in your network (F-7, board B22Invite "One person"): who they are and when they joined, your share from
/// them, what it gave you today (live) and all time, what they mined today, their seat, their Macs (how many, how many
/// mining; never a name or a place) and the people they invited; Send MLX and See on the Explorer.
struct NetworkPersonPage: View {
    let who: String
    @ObservedObject private var w = NativeWallet.shared
    @State private var p: Ledger.Person?
    @State private var failed = false
    init(who: String) { self.who = who }

    var body: some View {
        WalletScroll {
            VStack(spacing: 6) {
                WalletAvatar(name: who, size: 56)
                Text(verbatim: who).font(.system(size: 17, weight: .bold)).lineLimit(1).truncationMode(.middle)
                if let p { Text(statusLine(p)).font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center) }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
            if let p {
                PanelCard {
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: p.share > 0 ? Ledger.Referrals.percent(p.share) : "—").font(.system(size: 22, weight: .bold)).foregroundStyle(Color.accentColor)
                            Text("your share").font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            ShareTodayLive(units: p.today, rate: p.rate, at: p.at, font: .system(size: 22, weight: .bold))
                            Text("MLX today").font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        PanelFigure(value: LiveCount.text(Double(p.allTime) ?? 0, decimals: 5, plus: false), caption: Text("MLX all time"))
                    }
                }
                PanelList {
                    let personSalesStr = p.salesUsdc ?? w.referrals?.sales?.people?[who]
                    let showSalesRow = (Ledger.salesLive() || w.referrals?.sales != nil || p.salesUsdc != nil) && personSalesStr != nil
                    PanelRow(Text("They mined today"), value: Text(verbatim: "\(LiveCount.text(Double(p.minedToday) ?? 0, decimals: 5, plus: false)) MLX"))
                    PanelRow(Text("Seat"), value: seatText(p))
                    PanelRow(Text("Macs"), value: macsText(p))
                    if p.invited > 0, p.level < 5 {
                        PanelRow(Text("People they invited"), value: Text("\(p.invited) · in your level \(p.level + 1)"), chevron: true, divider: showSalesRow) { w.push(.level(p.level + 1)) }
                    } else {
                        PanelRow(Text("People they invited"), value: Text(verbatim: "\(p.invited)"), divider: showSalesRow)
                    }
                    if showSalesRow, let s = personSalesStr {
                        PanelRow(Text("From purchases"), value: Text(verbatim: "\(WalletFmt.amount(Ledger.amount(s), token: "USDC")) USDC"), divider: false)
                    }
                }
            } else if !w.keysAvailable {
                UnlockForNames { Task { await load() } }
            } else if failed {
                ErrorLine(text: String(localized: "Couldn't load this person. Try again in a moment."))
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.vertical, 20)
            }
            PanelList {
                PanelRow(Text("Send MLX"), chevron: true) { w.sendTo = who; w.push(.send) }
                PanelRow(Text("See on the Explorer"), external: true, divider: false) {
                    if let u = URL(string: "\(Ledger.explorer)/account/\(who)") { NSWorkspace.shared.open(u) }
                }
            }
        } footer: {
            Group {
                if let p, p.share > 0 {
                    let salesLive = Ledger.salesLive() || w.referrals?.sales != nil || p.salesUsdc != nil
                    let salesCopy = salesLive && (w.referrals?.tier == nil || w.referrals?.tier == "normal")
                    if salesCopy {
                        Text("You get \(Ledger.Referrals.percent(p.share)) of what \(who) pays for MLX or a seat, in USDC, and of what they mine, in MLX. You earn while a Mac of your own is working.")
                    } else {
                        Text("You get \(Ledger.Referrals.percent(p.share)) of what \(who) mines. It comes from the community pool, not from them. You earn while a Mac of your own is working.")
                    }
                } else {
                    Text("This level isn't paid yet.")
                }
            }
            .font(.system(size: 11)).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
        }
        .animation(.smooth(duration: 0.3), value: p)
        .task { await load() }
    }

    private func load() async {
        if let r = await w.networkPerson(who) { p = r; failed = false } else if w.keysAvailable { failed = true }
    }

    private func statusLine(_ p: Ledger.Person) -> String {
        let state: String
        switch p.state {
        case "mining": state = String(localized: "Mining now")
        case "no-mac": state = String(localized: "No Mac linked yet")
        default: state = String(localized: "Not mining")
        }
        let day = Date(timeIntervalSince1970: p.joined / 1000).formatted(.dateTime.day().month(.abbreviated))
        if p.level == 1 { return state + " · " + String(localized: "you invited them on \(day)") }
        return state + " · " + String(localized: "joined on \(day), invited by \(p.invitedBy ?? "—")")
    }

    private func seatText(_ p: Ledger.Person) -> Text {
        guard let s = p.seat else { return Text("Free seat") }
        return Text(verbatim: "\(s.name) #\(s.id)" + (p.seats > 1 ? " +\(p.seats - 1)" : ""))
    }

    private func macsText(_ p: Ledger.Person) -> Text {
        if p.macs == 0 { return Text("None linked") }
        if p.macsMining == p.macs { return Text("\(p.macs) mining") }
        return p.macsMining > 0 ? Text("\(p.macs) · \(p.macsMining) mining") : Text("\(p.macs)")
    }
}
