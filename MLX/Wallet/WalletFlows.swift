import AppKit
import SwiftUI

// Moving money in the wallet built into MLX Node (0.12): Send (MLX Network or Solana Network), Receive (a QR of the
// wallet's pay link, or a checkout from another network), Deposit (the checkout, native), Swap (buy or sell MLX on
// the spot market). Every send asks for Touch ID or the Mac's password.

// MARK: send

struct SendPage: View {
    @ObservedObject private var w = NativeWallet.shared
    enum Net: Hashable { case mlx, solana }
    @State private var net: Net = .mlx
    @State private var to = ""
    @State private var token = "MLX"
    @State private var amountText = ""
    @State private var busy = false
    @State private var error: String?
    @State private var done: Ledger.TxRecord?

    static let solanaFee: Decimal = 0.5 // WITHDRAW_FEE in lib/chain/ledger.ts
    static let solanaMin: Decimal = 10

    private var amount: Decimal? { Ledger.parse(amountText) }
    private var balance: Decimal { w.account?.balance(net == .solana ? "USDC" : token) ?? 0 }
    private var max: Decimal { net == .solana ? Swift.max(0, balance - Self.solanaFee) : balance }
    private var recipient: String {
        let t = to.trimmingCharacters(in: .whitespacesAndNewlines)
        return net == .solana ? t : MLXSign.walletName(t)
    }

    private var problem: String? {
        if net == .mlx {
            if !to.isEmpty && !MLXSign.isWalletName(recipient) { return String(localized: "Wallet names look like luca.mlx.") }
            if recipient == w.name { return String(localized: "That's this wallet.") }
        } else if !to.isEmpty && recipient.range(of: "^[1-9A-HJ-NP-Za-km-z]{32,44}$", options: .regularExpression) == nil {
            return String(localized: "That isn't a Solana address.")
        }
        guard let amount, !amountText.isEmpty else { return nil }
        if amount <= 0 { return String(localized: "Enter an amount.") }
        if net == .solana && amount < Self.solanaMin { return String(localized: "The smallest amount to Solana is \(WalletFmt.plain(Self.solanaMin, decimals: 2)) USDC.") }
        if amount > max { return net == .solana ? String(localized: "Up to \(WalletFmt.amount(max, token: "USDC")) USDC (0.50 USDC goes to the network fee).") : String(localized: "You have \(WalletFmt.amount(balance, token: token)) \(token).") }
        return nil
    }
    private var ready: Bool { problem == nil && amount != nil && (amount ?? 0) > 0 && !to.isEmpty && !busy }

    var body: some View {
        FitScroll {
            if let done {
                SentView(rec: done, title: net == .solana ? String(localized: "On its way to Solana") : String(localized: "Sent"),
                         detail: net == .solana ? String(localized: "USDC usually arrives within a few minutes.") : String(localized: "\(recipient) has it now.")) { self.done = nil; amountText = ""; to = "" }
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    Segments(options: [(Net.mlx, "MLX Network"), (Net.solana, "Solana Network")], value: $net)
                    WalletField(label: net == .mlx ? "To" : "Solana address", placeholder: net == .mlx ? "name.mlx" : "Address on Solana", text: $to, mono: net == .solana)
                    if net == .mlx {
                        Segments(options: tokens.map { ($0, $0) }, value: $token)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        WalletField(label: "Amount", placeholder: "0.00", text: $amountText, suffix: net == .solana ? "USDC" : token)
                        HStack {
                            Text("Available \(WalletFmt.amount(max, token: net == .solana ? "USDC" : token))").font(.callout).foregroundStyle(.secondary).monospacedDigit()
                            Spacer()
                            Button("Max") { amountText = WalletFmt.plain(max, decimals: 6) }.buttonStyle(.link).font(.callout).disabled(max <= 0)
                        }
                    }
                    if let p = problem { ErrorLine(text: p) }
                    if net == .solana {
                        FinePrint(text: "Sends USDC (SPL) to a Solana wallet address. Network fee 0.50 USDC on top. Never send to an exchange deposit address that needs a memo.")
                    } else {
                        FinePrint(text: "Instant and free between MLX wallets.")
                    }
                    if let error { ErrorLine(text: error) }
                    PrimaryButton(title: buttonTitle, disabled: !ready) { submit() }
                }
                .padding(.bottom, 4)
                .animation(.smooth(duration: 0.3), value: net)
                .animation(.smooth(duration: 0.3), value: problem)
            }
        }
        .onChange(of: net) { _, _ in error = nil }
    }

    private var tokens: [String] { (w.account?.usdt ?? 0) > 0 ? ["MLX", "USDC", "USDT"] : ["MLX", "USDC"] }

    private var buttonTitle: String {
        if busy { return String(localized: "Sending…") }
        guard let amount, amount > 0 else { return String(localized: "Send") }
        let t = net == .solana ? "USDC" : token
        return String(localized: "Send \(WalletFmt.amount(amount, token: t)) \(t)")
    }

    private func submit() {
        guard let amount, let units = Ledger.units(amount) else { return }
        busy = true
        error = nil
        Task {
            do {
                if net == .mlx {
                    var dest = recipient
                    // an address on MLX (64 hex): send to the wallet that holds it
                    if dest.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil { dest = try await Ledger.account(pk: dest).name }
                    done = try await w.send(["type": .string("transfer"), "to": .string(dest), "token": .string(token), "amount": .string(units)],
                                            reason: String(localized: "send \(WalletFmt.amount(amount, token: token)) \(token) to \(dest)", comment: "Touch ID prompt; completes the system's sentence “MLX Node is trying to …”"))
                } else {
                    done = try await w.send(["type": .string("withdraw"), "token": .string("USDC"), "amount": .string(units), "chain": .string("solana"), "address": .string(recipient)],
                                            reason: String(localized: "send \(WalletFmt.amount(amount, token: "USDC")) USDC to Solana", comment: "Touch ID prompt; completes the system's sentence “MLX Node is trying to …”"))
                }
            } catch {
                if !NativeWallet.cancelled(error) { self.error = error.localizedDescription }
            }
            busy = false
        }
    }
}

/// The check mark after a send, a swap or a seat, with the transaction on the explorer.
struct SentView: View {
    let rec: Ledger.TxRecord
    let title: String
    let detail: String
    var again: (() -> Void)? = nil
    @ObservedObject private var w = NativeWallet.shared
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 44)).foregroundStyle(.green).symbolEffect(.bounce, value: rec.hash)
            Text(title).font(.title3.weight(.semibold))
            Text(detail).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            BrowserLink(title: "View on the explorer", url: "\(Ledger.explorer)/tx/\(rec.hash)")
            PrimaryButton(title: "Done") { w.popToRoot() }
            if let again { Button("Another one", action: again).buttonStyle(.link).font(.callout) }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }
}

// MARK: receive

struct ReceivePage: View {
    @ObservedObject private var w = NativeWallet.shared
    enum Net: Hashable { case mlx, other }
    @State private var net: Net = .mlx

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Segments(options: [(Net.mlx, "MLX Network"), (Net.other, "Other network")], value: $net)
            if net == .mlx {
                VStack(spacing: 12) {
                    QRCode(text: "\(Ledger.web)/?pay=\(w.name ?? "")")
                    Text(w.name ?? "").font(.title3.weight(.semibold)).textSelection(.enabled)
                    FinePrint(text: "Anyone with an MLX wallet can send you MLX or USDC to this name, instantly and free. The QR opens their wallet with your name filled in.")
                        .multilineTextAlignment(.center)
                    HStack(spacing: 8) {
                        CopyButton(title: "Copy name", value: w.name ?? "")
                        if let a = w.mlxAddress { CopyButton(title: "Copy address", value: a) }
                    }
                }
                .frame(maxWidth: .infinity)
                .transition(.opacity)
            } else {
                DepositPage(verb: .receive).transition(.opacity)
            }
        }
        .animation(.smooth(duration: 0.3), value: net)
    }
}

// MARK: the not-a-US-person confirmation

/// Buying MLX and dedicated seats needs the wallet's confirmation that it isn't a US person (lib/compliance/us.ts);
/// from the United States they aren't offered at all.
struct AttestCard: View {
    enum What { case buyMLX, seat }
    let what: What
    @ObservedObject private var w = NativeWallet.shared
    @State private var ticked = false
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        WalletCard {
            VStack(alignment: .leading, spacing: 10) {
                if w.fromUS {
                    Label("Not available in the United States", systemImage: "globe.americas").font(.body.weight(.semibold))
                    FinePrint(text: "Buying MLX and dedicated seats isn't offered to US persons or from the United States. You can still mine, sell MLX, send and withdraw.")
                } else {
                    Text("One question first").font(.body.weight(.semibold))
                    Toggle(isOn: $ticked) {
                        Text(Ledger.attestText).font(.callout).fixedSize(horizontal: false, vertical: true)
                    }
                    .toggleStyle(.checkbox)
                    if let error { ErrorLine(text: error) }
                    Button {
                        busy = true
                        error = nil
                        Task {
                            do { try await w.attest() } catch { if !NativeWallet.cancelled(error) { self.error = error.localizedDescription } }
                            busy = false
                        }
                    } label: {
                        HStack(spacing: 6) {
                            if busy { ProgressView().controlSize(.small) }
                            Text(what == .buyMLX ? "Confirm to buy MLX" : "Confirm to get a dedicated seat")
                        }
                    }
                    .prominentStyle().tint(BrandMark.ink)
                    .disabled(!ticked || busy)
                    FinePrint(text: "Signed with your wallet and kept with the time and your country. See the Terms on mlx.app.")
                }
            }
        }
    }
}

// MARK: deposit

/// The checkout, native (Deposit, and Receive → Other network): pick the network and coin, the amount, and whether it
/// arrives as MLX or USDC; then send exactly the amount shown to the address shown before the timer runs out.
struct DepositPage: View {
    enum Verb { case deposit, receive }
    let verb: Verb
    @ObservedObject private var w = NativeWallet.shared
    @State private var info: Ledger.PayInfo?
    @State private var chain = "solana"
    @State private var coin = "USDC"
    @State private var amountText = "100"
    @State private var receive = "MLX"
    @State private var estimate: Decimal?
    @State private var invoice: Ledger.Invoice?
    @State private var busy = false
    @State private var error: String?

    private var network: Ledger.PayNetwork? { info?.networks.first { $0.chain == chain } }
    private var tokenInfo: Ledger.PayToken? { network?.tokens.first { $0.token == coin } }
    private var native: Bool { tokenInfo?.native ?? false }
    private var price: Double? { info?.prices?[coin] }
    private var amount: Decimal? { Ledger.parse(amountText) }
    /// The deposit's value in dollars (a native coin at today's price).
    private var usd: Double? {
        guard let a = amount else { return nil }
        let d = NSDecimalNumber(decimal: a).doubleValue
        return native ? price.map { d * $0 } : d
    }
    private var buyBlocked: Bool { receive == "MLX" && (w.fromUS || w.attested == false) }
    private var problem: String? {
        guard let info, let usd else { return amountText.isEmpty ? nil : String(localized: "Enter an amount.") }
        if usd < info.deposit.min { return String(localized: "The smallest deposit is \(WalletFmt.usd(info.deposit.min, digits: 0)).") }
        let max = native ? (info.deposit.nativeMax ?? info.deposit.max) : info.deposit.max
        if usd > max { return String(localized: "Up to \(WalletFmt.usd(max, digits: 0)) at a time.") }
        return nil
    }

    var body: some View {
        Group {
            if let invoice {
                InvoiceView(invoice: invoice, network: network?.name ?? invoice.chain) { self.invoice = nil }
            } else if let info {
                if !info.enabled {
                    FinePrint(text: "Deposits are paused for a moment. Try again soon.")
                } else {
                    form(info)
                }
            } else if let error {
                ErrorLine(text: error)
            } else {
                HStack { Spacer(); ProgressView().controlSize(.small); Spacer() }.padding(.vertical, 30)
            }
        }
        .task {
            do { info = try await Ledger.payInfo() } catch { self.error = error.localizedDescription }
            // never Touch ID or a passkey here (0.18.1): only what's known already
            await w.checkAttestedQuietly()
            if w.fromUS { receive = "USDC" }
        }
        .task(id: "\(amountText)|\(coin)|\(receive)|\(chain)|\(info != nil)") { await estimateMLX() }
    }

    @ViewBuilder private func form(_ info: Ledger.PayInfo) -> some View {
        FitScroll(max: verb == .receive ? 470 : 540) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Network").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Picker("", selection: $chain) {
                        ForEach(info.networks) { n in Text(n.name).tag(n.chain) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                if let n = network {
                    Segments(options: n.tokens.map { ($0.token, $0.label) }, value: $coin)
                }
                VStack(alignment: .leading, spacing: 6) {
                    WalletField(label: "Amount", placeholder: native ? "1" : "100", text: $amountText, suffix: native ? coin : (coin == "USDT" ? "USDT" : "USDC"))
                    HStack(spacing: 8) {
                        Button("½" as String) { step(0.5) }.borderedOrGlass()
                        Button("2×" as String) { step(2) }.borderedOrGlass()
                        Spacer()
                        if native, let usd, let price {
                            Text("≈ \(WalletFmt.usd(usd)) at \(WalletFmt.usd(price)) per \(coin)").font(.callout).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                }
                WalletCard {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("You receive").font(.callout).foregroundStyle(.secondary)
                            Spacer()
                            Picker("", selection: $receive) {
                                Text(verbatim: "MLX Token").tag("MLX")
                                Text("USDC (on MLX)").tag("USDC")
                            }
                            .labelsHidden().fixedSize()
                            .disabled(w.fromUS)
                        }
                        Text(receiveLine).font(.title3.weight(.semibold)).monospacedDigit().contentTransition(.numericText())
                        if receive == "MLX", let mk = w.market {
                            FinePrint(text: "Bought at the spot price, about \(WalletFmt.usd(mk.buyPrice, digits: 4)) per MLX; the fill may move a little with the size.")
                        } else {
                            FinePrint(text: "Credited 1:1 as USDC. No deposit fee.")
                        }
                    }
                }
                if buyBlocked { AttestCard(what: .buyMLX) }
                if let p = problem { ErrorLine(text: p) }
                if let error { ErrorLine(text: error) }
                PrimaryButton(title: busy ? String(localized: "Starting…") : startTitle, disabled: busy || problem != nil || amount == nil || buyBlocked) { start() }
                FinePrint(text: "The next screen shows the exact amount and the address. Send it from any wallet or exchange within \(info.ttlMin) minutes.")
            }
            .padding(.bottom, 4)
            .animation(.smooth(duration: 0.3), value: buyBlocked)
        }
        .onChange(of: chain) { _, _ in
            if network?.tokens.contains(where: { $0.token == coin }) != true { coin = network?.tokens.first?.token ?? "USDC" }
        }
        .onChange(of: coin) { old, new in convert(from: old, to: new) }
    }

    private var startTitle: String {
        guard let a = amount else { return verb == .receive ? String(localized: "Receive") : String(localized: "Deposit") }
        if native {
            let what = "\(WalletFmt.plain(a, decimals: 8)) \(coin)"
            return verb == .receive ? String(localized: "Receive \(what)") : String(localized: "Deposit \(what)")
        }
        let usd = WalletFmt.usd(NSDecimalNumber(decimal: a).doubleValue)
        return verb == .receive ? String(localized: "Receive \(usd) in \(coin)") : String(localized: "Deposit \(usd) in \(coin)")
    }

    private var receiveLine: String {
        if receive == "USDC" { return usd.map { "≈ " + WalletFmt.amount(Decimal($0), token: "USDC") + " USDC" } ?? "—" }
        return estimate.map { "≈ " + WalletFmt.mlx($0) + " MLX" } ?? "—"
    }

    private func step(_ f: Double) {
        guard let a = amount else { return }
        let next = NSDecimalNumber(decimal: a).doubleValue * f
        amountText = native ? WalletFmt.plain(Decimal(next), decimals: 6) : String(format: "%.0f", Swift.max(10, next.rounded()))
    }

    /// Switching between a stablecoin (dollars) and a native coin keeps the value.
    private func convert(from old: String, to new: String) {
        guard let info, let a = amount else { return }
        let wasNative = network?.tokens.first { $0.token == old }?.native ?? false
        let isNative = network?.tokens.first { $0.token == new }?.native ?? false
        guard wasNative != isNative else { return }
        let d = NSDecimalNumber(decimal: a).doubleValue
        if isNative, let p = info.prices?[new], p > 0 { amountText = WalletFmt.plain(Decimal(d / p), decimals: 6) }
        else if wasNative, let p = info.prices?[old] { amountText = String(format: "%.0f", (d * p).rounded()) }
    }

    private func estimateMLX() async {
        guard receive == "MLX", let usd, usd > 0 else { estimate = nil; return }
        try? await Task.sleep(for: .milliseconds(350))
        if Task.isCancelled { return }
        guard let units = Ledger.units(Decimal(usd)) else { return }
        // No account: the money isn't in the wallet yet, so a quote checked against
        // the wallet's balance would refuse it (that left "—" for every network).
        var next: Decimal?
        if let q = try? await Ledger.spotQuote(buy: true, units: units, account: nil), q.error == nil, q.outAmount > 0 {
            next = q.outAmount
        } else if let p = w.market?.buyPrice, p > 0 {
            next = Decimal(usd / p)
        }
        if Task.isCancelled { return }
        if let next { withAnimation(.smooth(duration: 0.3)) { estimate = next } }
    }

    private func start() {
        guard let name = w.name, let a = amount else { return }
        busy = true
        error = nil
        Task {
            do {
                invoice = try await Ledger.createDeposit(account: name, usd: native ? nil : a, coin: native ? a : nil, chain: chain, token: coin, receive: receive)
            } catch {
                // not confirmed yet, or from the US: the card says what to do (it asks for Touch ID only when confirming)
                if let f = error as? Ledger.Failure, f.code == "attest" || f.code == "us" {
                    w.noteRefusal(f.code)
                    if f.code == "us" { receive = "USDC" }
                } else {
                    self.error = error.localizedDescription
                }
            }
            busy = false
        }
    }
}

/// A checkout waiting to be paid: the exact amount, the address, a QR, the time left and its progress (polled).
struct InvoiceView: View {
    @State var invoice: Ledger.Invoice
    let network: String
    let restart: () -> Void
    @ObservedObject private var w = NativeWallet.shared

    var body: some View {
        FitScroll {
            VStack(alignment: .leading, spacing: 14) {
                switch invoice.status {
                case "paid":
                    VStack(spacing: 10) {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 44)).foregroundStyle(.green).symbolEffect(.bounce, value: invoice.status)
                        Text(invoice.node != nil ? "Seat #\(invoice.node!) is yours" : "Received").font(.title3.weight(.semibold))
                        Text(creditedLine).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        PrimaryButton(title: "Done") { w.popToRoot() }
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 10)
                case "expired":
                    VStack(alignment: .leading, spacing: 10) {
                        Text("This checkout ran out").font(.title3.weight(.semibold))
                        FinePrint(text: "If you already sent the coins, they're still yours: write to support@mlx.app with checkout \(invoice.id) and the transaction, and we'll credit it.")
                        PrimaryButton(title: "Start again", action: restart)
                    }
                default:
                    VStack(spacing: 12) {
                        QRCode(text: invoice.url ?? invoice.merchant, size: 150)
                        TimeLeft(until: invoice.expires)
                    }
                    .frame(maxWidth: .infinity)
                    WalletCard {
                        VStack(alignment: .leading, spacing: 10) {
                            row("Send exactly", "\(invoice.amount) \(invoice.token)", copy: invoice.amount)
                            Divider().opacity(0.4)
                            row("To", invoice.merchant, copy: invoice.merchant, mono: true)
                            Divider().opacity(0.4)
                            row("Network", network, copy: nil)
                        }
                    }
                    HStack(spacing: 8) {
                        if invoice.confirming == true {
                            ProgressView().controlSize(.small)
                            Text("Seen on \(network), confirming…").font(.callout)
                        } else {
                            ProgressView().controlSize(.small)
                            Text("Waiting for your payment").font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    FinePrint(text: "Send exactly this amount (it tells your payment apart). Less, or another coin, can't be matched by itself. Keep this page open or come back: it updates by itself.")
                    if let u = invoice.url, let url = URL(string: u), ["solana", "ethereum", "bitcoin"].contains(url.scheme ?? "") {
                        Button("Open in a wallet app") { NSWorkspace.shared.open(url) }.buttonStyle(.link).font(.callout)
                    }
                }
            }
            .padding(.bottom, 4)
            .animation(.smooth(duration: 0.35), value: invoice.status)
        }
        .task(id: invoice.id) {
            while !Task.isCancelled, invoice.status == "pending" {
                try? await Task.sleep(for: .seconds(4))
                if let next = try? await Ledger.invoice(invoice.id) { withAnimation(.smooth(duration: 0.3)) { invoice = next } }
            }
            if invoice.status == "paid" { await w.refresh() }
        }
    }

    private var creditedLine: String {
        if let m = invoice.mlx { return String(localized: "\(WalletFmt.mlx(Ledger.amount(m))) MLX is in your wallet.") }
        if let c = invoice.credited { return String(localized: "\(WalletFmt.amount(Ledger.amount(c), token: "USDC")) USDC is in your wallet.") }
        return String(localized: "It's in your wallet.")
    }

    private func row(_ label: LocalizedStringKey, _ value: String, copy: String?, mono: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.callout).foregroundStyle(.secondary)
                Text(value).font(mono ? .system(size: 12.5, design: .monospaced) : .body.weight(.semibold)).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            if let copy {
                Button { Clip.copy(copy); w.say(String(localized: "Copied")) } label: { Image(systemName: "doc.on.doc") }.buttonStyle(.borderless).help("Copy")
            }
        }
    }
}

/// "29:41 left", counting down.
struct TimeLeft: View {
    let until: Date
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let s = max(0, Int(until.timeIntervalSince(ctx.date)))
            (s > 0 ? Text("\(String(format: "%d:%02d", s / 60, s % 60)) left") : Text("Time's up")).font(.callout.weight(.medium)).monospacedDigit()
                .foregroundStyle(s < 120 ? .orange : .secondary)
        }
    }
}

// MARK: swap

struct SwapPage: View {
    let startBuy: Bool
    @ObservedObject private var w = NativeWallet.shared
    @State private var buy = true
    @State private var amountText = ""
    @State private var quote: Ledger.SpotQuote?
    @State private var quoting = false
    @State private var busy = false
    @State private var error: String?
    @State private var done: Ledger.TxRecord?

    private var tokenIn: String { buy ? "USDC" : "MLX" }
    private var balance: Decimal { w.account?.balance(tokenIn) ?? 0 }
    private var amount: Decimal? { Ledger.parse(amountText) }
    private var problem: String? {
        guard let a = amount, !amountText.isEmpty else { return nil }
        if a <= 0 { return String(localized: "Enter an amount.") }
        if a > balance { return String(localized: "You have \(WalletFmt.amount(balance, token: tokenIn)) \(tokenIn).") }
        if let e = quote?.error { return e }
        return nil
    }
    private var buyBlocked: Bool { buy && (w.fromUS || w.attested == false) }

    var body: some View {
        FitScroll {
            if let done {
                SentView(rec: done, title: buy ? String(localized: "Bought MLX") : String(localized: "Sold MLX"), detail: String(localized: "It's in your wallet now.")) { self.done = nil; amountText = "" }
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    Segments(options: [(true, "Buy MLX"), (false, "Sell MLX")], value: $buy)
                    VStack(alignment: .leading, spacing: 6) {
                        WalletField(label: "You pay", placeholder: "0.00", text: $amountText, suffix: tokenIn)
                        HStack {
                            Text("Available \(WalletFmt.amount(balance, token: tokenIn))").font(.callout).foregroundStyle(.secondary).monospacedDigit()
                            Spacer()
                            Button("Max") { amountText = WalletFmt.plain(balance, decimals: 6) }.buttonStyle(.link).font(.callout).disabled(balance <= 0)
                        }
                    }
                    WalletCard {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("You receive").font(.callout).foregroundStyle(.secondary)
                                Spacer()
                                if quoting { ProgressView().controlSize(.mini) }
                            }
                            Text(quote.map { "≈ " + WalletFmt.amount($0.outAmount, token: buy ? "MLX" : "USDC") + (buy ? " MLX" : " USDC") } ?? "—")
                                .font(.title3.weight(.semibold)).monospacedDigit().contentTransition(.numericText())
                            if let q = quote {
                                FinePrint(text: "\(WalletFmt.usd(q.price, digits: 4)) per MLX. If the price moves more than 0.5% before it's filled, nothing happens.")
                            }
                        }
                    }
                    if buyBlocked { AttestCard(what: .buyMLX) }
                    if let p = problem { ErrorLine(text: p) }
                    if let error { ErrorLine(text: error) }
                    PrimaryButton(title: busy ? "Swapping…" : (buy ? "Buy MLX" : "Sell MLX"), disabled: busy || quote == nil || problem != nil || buyBlocked) { submit() }
                    if (w.account?.usdc ?? 0) == 0 && buy {
                        Button("Deposit USDC first") { w.push(.deposit) }.buttonStyle(.link).font(.callout)
                    }
                }
                .padding(.bottom, 4)
                .animation(.smooth(duration: 0.3), value: buyBlocked)
            }
        }
        .onAppear { buy = startBuy }
        // opening Swap never asks for Touch ID (0.18.1): only the order does
        .task { if startBuy { await w.checkAttestedQuietly() } }
        .task(id: "\(buy)|\(amountText)") { await requote() }
    }

    private func requote() async {
        guard let a = amount, a > 0, let units = Ledger.units(a) else { quote = nil; return }
        try? await Task.sleep(for: .milliseconds(350))
        if Task.isCancelled { return }
        quoting = true
        defer { quoting = false }
        if let q = try? await Ledger.spotQuote(buy: buy, units: units, account: w.name) { withAnimation(.smooth(duration: 0.3)) { quote = q } }
    }

    private func submit() {
        guard let a = amount, let units = Ledger.units(a), let q = quote else { return }
        busy = true
        error = nil
        Task {
            do {
                done = try await w.send(["type": .string("swap"), "tokenIn": .string(tokenIn), "amountIn": .string(units), "minOut": .string(q.minOut)],
                                        reason: buy ? String(localized: "buy MLX with \(WalletFmt.amount(a, token: "USDC")) USDC", comment: "Touch ID prompt; completes the system's sentence “MLX Node is trying to …”")
                                            : String(localized: "sell \(WalletFmt.mlx(a)) MLX", comment: "Touch ID prompt; completes the system's sentence “MLX Node is trying to …”"))
            } catch {
                if let f = error as? Ledger.Failure, f.code == "attest" || f.code == "us" { w.noteRefusal(f.code) }
                else if !NativeWallet.cancelled(error) { self.error = error.localizedDescription }
            }
            busy = false
        }
    }
}
