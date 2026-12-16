import AppKit
import SwiftUI

// MLX Node 0.22.3 (the owner's canvas fixes, 15 Dec 2026; boards B22Home, B22Invite, D22*): the figures that count up live
// (F-1 mined today with six decimals, F-6 the invite share with five) and the wallet open on home (F-2, F-3, F-5).

/// A figure that counts once a second from mlx.app's last read and its pace, like the wallet's Locked MLX: only the
/// digits that change roll (0.6 s), never a step back for a small correction, still while not running. With Reduce
/// Motion the digits change without rolling.
struct LiveFigureText: View {
    let base: Double
    let rate: Double
    let at: Date
    let running: Bool
    let decimals: Int
    var font: Font = .system(size: 26, weight: .bold)
    var plus = true
    @State private var ratchet = LiveCount.Ratchet()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let t = text(ctx.date)
            Text(verbatim: t)
                .font(font)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .contentTransition(reduceMotion ? .identity : .numericText())
                .animation(reduceMotion ? nil : .smooth(duration: 0.6), value: t)
        }
    }

    private func text(_ now: Date) -> String {
        let v = LiveCount.value(base: base, rate: rate, at: at, now: now, running: running)
        return LiveCount.text(ratchet.shown(v, rate: running ? rate : 0, now: now), decimals: decimals, plus: plus)
    }
}

/// F-1: MLX mined today, six decimals, counting while the wallet mines, exactly like Locked MLX beside it: one read
/// (the wallet's mining read every 15 s: paid today + today's unpaid hours, and the pace) plus that pace for the
/// seconds since. Paused on this Mac, waiting or offline: six decimals standing still. (0.22.4: 0.22.3 added the
/// heartbeat's "paid today" to the mining read's "unpaid", two reads that arrive at different times, so for a few
/// minutes after each hour was paid the figure stood still while Locked MLX kept climbing.)
struct MinedTodayLive: View {
    @EnvironmentObject var m: AppModel
    @ObservedObject private var w = NativeWallet.shared
    /// This Mac is mining (the header's green dot); kept for the call sites, the wallet's own state decides.
    let mining: Bool
    var font: Font = .system(size: 26, weight: .bold)

    var body: some View {
        let mi = w.mining
        // an older mlx.app has no `today` in the mining read: fall back to the heartbeat's paid figure + unpaid hours
        let base = Double(mi?.today ?? "") ?? ((Double(m.earning?.today ?? "0") ?? 0) + (Double(mi?.pending ?? "0") ?? 0))
        let running = m.online && !m.limits.paused && mi?.state == "mining"
        LiveFigureText(base: base, rate: (mi?.rate ?? 0) * 1_000_000,
                       at: mi.map { Date(timeIntervalSince1970: $0.at / 1000) } ?? .now,
                       running: running, decimals: 6, font: font)
    }
}

/// F-6: the invite share today, five decimals, counting while the network mines (also while this Mac is paused);
/// standing still offline. From the invite read (60 s) or, before it arrives, the heartbeat.
struct InviteTodayLive: View {
    @EnvironmentObject var m: AppModel
    @ObservedObject private var w = NativeWallet.shared
    var font: Font = .system(size: 11)
    var plus = true

    var body: some View {
        let r = w.referrals
        let live = m.earning?.refLive
        let base = Double(r?.todayNow ?? live?.today ?? m.earning?.refToday ?? "0") ?? 0
        let rate = r?.rate ?? live?.rate ?? 0
        let at = (r?.at ?? live?.at).map { Date(timeIntervalSince1970: $0 / 1000) } ?? .now
        LiveFigureText(base: base, rate: rate, at: at, running: m.online, decimals: 5, font: font, plus: plus)
    }
}

/// F-6/F-7 on a row: one person's or one level's share today, counting at its own pace.
struct ShareTodayLive: View {
    @EnvironmentObject var m: AppModel
    let units: String
    var rate: Double = 0
    var at: Double?
    var font: Font = .system(size: 12)
    var body: some View {
        LiveFigureText(base: Double(units) ?? 0, rate: rate, at: at.map { Date(timeIntervalSince1970: $0 / 1000) } ?? .now,
                       running: m.online, decimals: 5, font: font)
    }
}

// MARK: the wallet on home

/// F-2/F-3: one list (the name row ending in "Wallet" and an arrow, MLX, Locked MLX live, USDC), the four tiles, Invite
/// Friends and Recent activity with "Open wallet.mlx.app" (F-5). Every row opens its page in the wallet.
struct WalletHomeBlock: View {
    @EnvironmentObject var m: AppModel
    @ObservedObject private var w = NativeWallet.shared

    var body: some View {
        let name = w.name ?? m.account ?? ""
        let a = w.account
        VStack(alignment: .leading, spacing: 10) {
            PanelList {
                Button { m.openWallet() } label: {
                    HStack(spacing: 10) {
                        WalletAvatar(name: name, size: 26)
                        Text(verbatim: name).font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 6)
                        Label("Wallet", systemImage: "wallet.bifold")
                            .labelStyle(.titleAndIcon)
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.hoverRow)
                .overlay(alignment: .bottom) { Divider().opacity(0.7) }
                PanelRow(Text(verbatim: "MLX").fontWeight(.semibold), chevron: true, action: { m.openWallet(page: .token("MLX")) }) {
                    Text(a.map { WalletFmt.mlx($0.mlx) } ?? "—").font(.system(size: 13, weight: .semibold)).monospacedDigit().contentTransition(.numericText())
                }
                PanelRow(Text("Locked MLX"), subtitle: WalletHome.lockedSubtitle(w), chevron: true, action: { m.openWallet(page: .locked) }) {
                    LiveLocked(font: .system(size: 13)).foregroundStyle(.secondary)
                }
                PanelRow(Text(verbatim: "USDC"), chevron: true, divider: (a?.usdt ?? 0) > 0, action: { m.openWallet(page: .token("USDC")) }) {
                    Text(a.map { WalletFmt.amount($0.usdc, token: "USDC") } ?? "—").font(.system(size: 13)).foregroundStyle(.secondary).monospacedDigit().contentTransition(.numericText())
                }
                if let a, a.usdt > 0 {
                    PanelRow(Text(verbatim: "USDT"), chevron: true, divider: false, action: { m.openWallet(page: .token("USDT")) }) {
                        Text(WalletFmt.amount(a.usdt, token: "USDT")).font(.system(size: 13)).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
            }
            HStack(spacing: 8) {
                ActionTile(title: "Top Up", icon: "arrow.down.to.line") { m.openWallet(page: .deposit) }
                ActionTile(title: "Swap", icon: "arrow.left.arrow.right") { m.openWallet(page: .swap(buy: true)) }
                ActionTile(title: "Send", icon: "arrow.up.right") { m.openWallet(page: .send) }
                ActionTile(title: "Receive", icon: "arrow.down.left") { m.openWallet(page: .receive) }
            }
            InviteHomeRow()
            HStack(alignment: .firstTextBaseline) {
                GroupLabel(Text("Recent activity"))
                Spacer(minLength: 6)
                OpenWebWallet().padding(.trailing, 14).padding(.bottom, -6)
            }
            PanelList {
                if w.activity.isEmpty {
                    PanelRow(Text(w.loaded ? "Nothing yet. Deposit, or ask someone to send you MLX or USDC." : "Loading…"), divider: false)
                } else {
                    ForEach(w.activity.prefix(2)) { t in WalletLine(t: t) }
                    PanelRow(Text("See All"), chevron: true, divider: false) { m.openWallet(page: .activity) }
                }
            }
        }
        .animation(.smooth(duration: 0.3), value: w.account)
        .animation(.smooth(duration: 0.3), value: w.activity.count)
    }
}

/// F-5: "Open wallet.mlx.app ↗" in small blue text; opens the web wallet in the default browser.
struct OpenWebWallet: View {
    @State private var hover = false
    var body: some View {
        Button {
            if let u = URL(string: Ledger.web) { NSWorkspace.shared.open(u) }
        } label: {
            HStack(spacing: 3) {
                Text("Open wallet.mlx.app")
                Image(systemName: "arrow.up.forward.square")
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Color.accentColor)
            .underline(hover)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(Text(verbatim: "wallet.mlx.app"))
    }
}
