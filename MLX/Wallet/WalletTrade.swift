import AppKit
import SwiftUI

/// Pictogrammers `mdi:finance` glyph (viewBox 0 0 24 24), matching the web wallet's TradeIcon.
struct FinanceIconShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 24
        let ox = rect.midX - 12 * s
        let oy = rect.midY - 12 * s
        let p = CGMutablePath()
        let subpaths: [[(CGFloat, CGFloat)]] = [
            [(6, 16.5), (3, 19.44), (3, 11), (6, 11)],
            [(11, 14.66), (9.43, 13.32), (8, 14.64), (8, 7), (11, 7)],
            [(16, 13), (13, 16), (13, 3), (16, 3)],
            [(18.81, 12.81), (17, 11), (22, 11), (22, 16), (20.21, 14.21), (13, 21.36), (9.53, 18.34), (5.75, 22), (3, 22), (9.47, 15.66), (13, 18.64)]
        ]
        for pts in subpaths {
            for (i, (x, y)) in pts.enumerated() {
                let pt = CGPoint(x: ox + x * s, y: oy + y * s)
                i == 0 ? p.move(to: pt) : p.addLine(to: pt)
            }
            p.closeSubpath()
        }
        return Path(p)
    }
}

/// Blue circle with the `mdi:finance` glyph matching the web wallet's TradeIcon.
struct TradeBadgeIcon: View {
    var size: CGFloat = 24
    var body: some View {
        Circle()
            .fill(LinearGradient(colors: [Color(red: 0.24, green: 0.61, blue: 1.0), Color(red: 0.04, green: 0.42, blue: 1.0)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: size, height: size)
            .overlay(
                FinanceIconShape()
                    .fill(.white)
                    .frame(width: size * 0.56, height: size * 0.56)
            )
            .accessibilityHidden(true)
    }
}

/// The row under USDC on HomeWallet & WalletHome (only visible while `inTest == true`).
struct TradeHomeRow: View {
    @ObservedObject private var w = NativeWallet.shared
    var divider = true
    let action: () -> Void

    var body: some View {
        let opened = w.tradeOpened
        let right = opened ? (w.hlAccount.map { WalletFmt.usd($0.value) } ?? "—") : String(localized: "Set Up")
        Button(action: action) {
            HStack(spacing: 10) {
                TradeBadgeIcon(size: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: "USDC Trading Account").font(.system(size: 13)).foregroundStyle(.primary)
                    Text("Your self-custodial trading account").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 6)
                Text(verbatim: right)
                    .font(.system(size: 13, weight: opened ? .regular : .semibold))
                    .foregroundStyle(opened ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.accentColor))
                    .monospacedDigit()
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
            }
            .frame(minHeight: 42)
            .contentShape(Rectangle())
        }
        .buttonStyle(.hoverRow)
        .overlay(alignment: .bottom) { if divider { Divider().opacity(0.7) } }
    }
}

/// First-time onboarding or live account overview with Move In / Move Out / Open trade.mlx.app.
struct TradingPage: View {
    @ObservedObject private var w = NativeWallet.shared
    @State private var busy = false
    @State private var error: String?

    private func short(_ a: String) -> String {
        guard a.count > 12 else { return a }
        return "\(a.prefix(6))…\(a.suffix(4))"
    }

    var body: some View {
        let st = w.tradeStatus
        let viewOnly = st?.mode != "trade"
        if !w.tradeOpened {
            WalletScroll {
                VStack(spacing: 10) {
                    TradeBadgeIcon(size: 46)
                    Text("Your self-custodial trading account, put your USDC to work.")
                        .font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 8)
                PanelList {
                    PanelRow(Text("Opened by the same 24 words as \(w.name ?? "your wallet")"))
                    PanelRow(Text("MLX never holds it and can't move it"))
                    PanelRow(Text("Works in any EVM wallet, on Arbitrum too"), divider: false)
                }
                if viewOnly {
                    PanelCard {
                        Text(verbatim: st?.reason ?? String(localized: "Trading isn't offered here."))
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                } else {
                    Text("I am not a US person, and trading is available where I live.")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(maxWidth: .infinity, alignment: .center)
                }
                if let error { FormError(text: error) }
                Text("Perpetual futures are high-risk: with leverage you can lose your whole margin. Not available to US persons or in restricted regions.")
                    .font(.system(size: 11)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            } footer: {
                if !viewOnly {
                    FormFooter(title: Text("Open My Trading Account"), busy: busy) {
                        busy = true
                        error = nil
                        Task {
                            do {
                                _ = try await w.openTradingAccount()
                                w.say(String(localized: "Your trading account is open"))
                            } catch {
                                if !NativeWallet.cancelled(error) { self.error = error.localizedDescription }
                            }
                            busy = false
                        }
                    }
                }
            }
            .task { await w.refreshTrade() }
        } else {
            let hl = w.hlAccount
            let addr = w.tradingAddress ?? ""
            let walletUsdc = w.account?.usdc ?? 0
            WalletScroll {
                HStack(spacing: 12) {
                    TradeBadgeIcon(size: 38)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: hl.map { WalletFmt.usd($0.value) } ?? "—")
                            .font(.system(size: 24, weight: .bold)).monospacedDigit()
                        Text("Your self-custodial trading account").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                PanelList {
                    PanelRow(Text("Available"), value: Text(verbatim: hl.map { WalletFmt.usd($0.withdrawable) } ?? "—"))
                    PanelRow(Text("In positions"), value: Text(verbatim: hl.map { WalletFmt.usd($0.used) } ?? "—"))
                    PanelRow(Text("Unrealized P&L"), value: Text(verbatim: hl.map { ($0.unrealizedPnl > 0 ? "+" : "") + WalletFmt.usd($0.unrealizedPnl) } ?? "—"))
                    Button {
                        if !addr.isEmpty {
                            Clip.copy(addr)
                            w.say(String(localized: "Address copied"))
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Text("Trading account address").font(.system(size: 13))
                            Spacer()
                            Text(verbatim: addr.isEmpty ? "—" : short(addr)).font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
                            if !addr.isEmpty { Image(systemName: "doc.on.doc").font(.system(size: 11)).foregroundStyle(.secondary) }
                        }
                        .frame(minHeight: 40)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.hoverRow)
                }
                if !viewOnly {
                    VStack(spacing: 8) {
                        SoftButton(title: Text("Move USDC to Trading Account")) { w.push(.tradeMove(moveIn: true)) }
                        SoftButton(title: Text("Move to MLX Wallet")) { w.push(.tradeMove(moveIn: false)) }
                            .disabled((hl?.withdrawable ?? 0) < 1)
                    }
                    if walletUsdc < 10 && (hl?.value ?? 0) < 10 {
                        PanelCard {
                            Text("Need USDC on MLX Network? Top up first, then move it straight into your trading account.")
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                            SoftButton(title: Text("Top Up MLX Wallet with USDC")) { w.push(.deposit) }
                        }
                    }
                } else {
                    PanelCard {
                        Text(verbatim: st?.reason ?? String(localized: "Trading isn't offered here."))
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }
                Text("Perpetual futures are high-risk: with leverage you can lose your whole margin. Not available to US persons or in restricted regions.")
                    .font(.system(size: 11)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            } footer: {
                FormFooter(title: Text("Open trade.mlx.app ↗")) {
                    if let u = URL(string: Ledger.trade) { NSWorkspace.shared.open(u) }
                }
            }
            .task { await w.refreshTrade() }
        }
    }
}

/// Move USDC In (MLX Wallet -> Hyperliquid, with Top Up CTA if low) or Out (Hyperliquid -> MLX Wallet).
struct TradeMovePage: View {
    @State var moveIn: Bool
    @ObservedObject private var w = NativeWallet.shared
    @State private var amountText = ""
    @State private var busy = false
    @State private var error: String?
    @State private var done: (amount: Decimal, hash: String?)?

    private var walletUsdc: Decimal { w.account?.usdc ?? 0 }
    private var minIn: Decimal { w.tradeStatus?.limits?.minUsd ?? 10 }
    private var maxIn: Decimal {
        let cap = w.tradeStatus?.limits?.maxUsd ?? 2000
        let bridge = w.tradeStatus?.treasury?.reachable == true ? (w.tradeStatus?.treasury?.payableAmount ?? cap) : cap
        return max(0, min(walletUsdc, cap, bridge))
    }
    private var hlOutMax: Decimal { Decimal(max(0, w.hlAccount?.withdrawable ?? 0)) }
    private var amount: Decimal? { Ledger.parse(amountText) }

    private var amountErr: String? {
        guard let a = amount else { return amountText.isEmpty ? nil : String(localized: "Enter an amount.") }
        if moveIn {
            if a < minIn { return String(localized: "The smallest move is $\(NSDecimalNumber(decimal: minIn).intValue).") }
            let cap = w.tradeStatus?.limits?.maxUsd ?? 2000
            if a > cap { return String(localized: "Up to $\(NSDecimalNumber(decimal: cap).intValue) per move.") }
            if a > walletUsdc { return String(localized: "You have \(WalletFmt.amount(walletUsdc, token: "USDC")) USDC in your MLX Wallet.") }
            let bridge = w.tradeStatus?.treasury?.reachable == true ? (w.tradeStatus?.treasury?.payableAmount ?? cap) : cap
            if a > bridge { return String(localized: "Up to $\(WalletFmt.plain(bridge, decimals: 2)) available on the bridge right now.") }
        } else {
            if a < 1 { return String(localized: "The smallest move back is $1.") }
            if a > hlOutMax { return String(localized: "Available to move out: $\(WalletFmt.plain(hlOutMax, decimals: 2)).") }
        }
        return nil
    }

    var body: some View {
        if let done {
            WalletScroll {
                DoneHead(
                    title: "$\(WalletFmt.plain(done.amount, decimals: 2)) USDC",
                    line: moveIn ? String(localized: "Arrives in your trading account in about a minute.")
                        : String(localized: "Credited to \(w.name ?? "your wallet") in about a minute."),
                    id: done.hash ?? "hl-move"
                )
            } footer: {
                DoneFooter(hash: done.hash) { w.pop() }
            }
        } else {
            WalletScroll {
                FormSegments(options: [(true, Text("Move In")), (false, Text("Move Out"))], value: $moveIn)
                    .onChange(of: moveIn) { _, _ in amountText = ""; error = nil }
                if moveIn {
                    PanelList {
                        PanelRow(Text("\(w.name ?? "Wallet") USDC"), value: Text(verbatim: "\(WalletFmt.amount(walletUsdc, token: "USDC")) USDC"))
                        if let tr = w.tradeStatus?.treasury {
                            PanelRow(Text("Bridge capacity"), value: Text(verbatim: "$\(WalletFmt.plain(tr.payableAmount, decimals: 2)) USDC"), divider: false)
                        }
                    }
                    if walletUsdc < minIn {
                        PanelCard {
                            Text("Need USDC on MLX Network?").font(.system(size: 13, weight: .semibold))
                            Text("Top up your MLX Wallet with USDC, USDT, SOL, ETH, or BTC first, then move it here in one tap.")
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                            SoftButton(title: Text("Top Up MLX Wallet with USDC")) { w.push(.deposit) }
                        }
                    } else if (w.tradeStatus?.treasury?.reachable == true) && (w.tradeStatus?.treasury?.payableAmount ?? 0) < minIn {
                        PanelCard {
                            Text("The MLX Wallet bridge can pay up to $\(WalletFmt.plain(w.tradeStatus?.treasury?.payableAmount ?? 0, decimals: 2)) right now. You can also send Arbitrum USDC directly to your 0x trading address.")
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                            if let addr = w.tradingAddress {
                                SoftButton(title: Text("Copy Trading Address")) { Clip.copy(addr); w.say(String(localized: "Address copied")) }
                            }
                        }
                    } else {
                        FormField(Text("Amount"), placeholder: Text(verbatim: "100"), text: $amountText, suffix: "USDC", error: amountErr) {
                            InlineChip(title: Text("Max")) { amountText = WalletFmt.plain(maxIn, decimals: 2) }
                        }
                        HStack(spacing: 6) {
                            ForEach([25, 50, 100], id: \.self) { v in
                                if Decimal(v) <= maxIn { SoftButton(title: Text(verbatim: "$\(v)")) { amountText = "\(v)" } }
                            }
                        }
                        Text("Free · arrives in about a minute.").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                } else {
                    PanelList {
                        PanelRow(Text("Available in trading account"), value: Text(verbatim: "$\(WalletFmt.plain(hlOutMax, decimals: 2)) USDC"))
                        PanelRow(Text("To MLX Wallet"), value: Text(verbatim: w.name ?? ""), divider: false)
                    }
                    FormField(Text("Amount"), placeholder: Text(verbatim: "50"), text: $amountText, suffix: "USDC", error: amountErr) {
                        InlineChip(title: Text("Max")) { amountText = WalletFmt.plain(hlOutMax, decimals: 2) }
                    }
                    Text("Free · credited to your MLX Wallet in about a minute.").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                if let error { FormError(text: error) }
            } footer: {
                if !moveIn || (walletUsdc >= minIn && ((w.tradeStatus?.treasury?.reachable != true) || (w.tradeStatus?.treasury?.payableAmount ?? 0) >= minIn)) {
                    FormFooter(title: Text(moveIn ? "Move In" : "Move Out"), disabled: amount == nil || amountErr != nil, busy: busy) {
                        guard let a = amount else { return }
                        busy = true
                        error = nil
                        Task {
                            do {
                                if moveIn {
                                    let rec = try await w.moveToTrading(amount: a)
                                    done = (a, rec.hash)
                                } else {
                                    try await w.moveFromTrading(amount: a)
                                    done = (a, nil)
                                }
                            } catch {
                                if !NativeWallet.cancelled(error) { self.error = error.localizedDescription }
                            }
                            busy = false
                        }
                    }
                }
            }
            .task { await w.refreshTrade() }
        }
    }
}
