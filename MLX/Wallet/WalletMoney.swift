import AppKit
import SwiftUI

// Receive, Deposit (the checkout), Swap, and the US pages in the 0.21 look (0.21.2, boards Receive and Swap): one
// page one job, form → review → done, the question about US persons asked once as its own page before buying.

// MARK: the US pages

/// "One question first": the not-a-US-person confirmation, asked once a wallet before buying MLX or a seat. The
/// statement shown and signed is us-v1's (lib/compliance/us.ts ATTEST_STATEMENT_V1), word for word.
struct AttestStep: View {
    let confirmed: () -> Void
    @ObservedObject private var w = NativeWallet.shared
    @State private var ticked = false
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        WalletScroll {
            PanelCard {
                Text("Are you a US person?").font(.system(size: 15, weight: .semibold))
                Text("Buying MLX and dedicated seats isn't offered to US persons or from the United States. Selling, sending, receiving and mining stay open to everyone.")
                    .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Toggle(isOn: $ticked) {
                    Text(Ledger.attestText).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                }
                .toggleStyle(.checkbox)
            }
            HStack(spacing: 4) {
                Text("Asked once per wallet.")
                Link("What counts as a US person", destination: URL(string: "https://mlx.app/terms#us-persons")!)
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            if let error { FormError(text: error) }
        } footer: {
            FormFooter(title: Text("Continue"), disabled: !ticked, busy: busy) {
                busy = true
                error = nil
                Task {
                    do {
                        try await w.attest()
                        confirmed()
                    } catch {
                        if !NativeWallet.cancelled(error) { self.error = error.localizedDescription }
                    }
                    busy = false
                }
            }
        }
    }
}

/// Buying from the United States: what isn't offered, and what is still open.
struct USBlockedView: View {
    var sell: (() -> Void)? = nil
    @ObservedObject private var w = NativeWallet.shared
    var body: some View {
        WalletScroll {
            VStack(spacing: 8) {
                Image(systemName: "info.circle").font(.system(size: 30)).foregroundStyle(.secondary)
                Text("Not available in the United States").font(.system(size: 17, weight: .semibold)).multilineTextAlignment(.center)
                Text("Buying MLX and dedicated seats isn't offered from here.").font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 30)
            PanelList {
                PanelRow(Text("Still open here"))
                CheckRow(text: Text("Sell MLX for USDC"), action: sell ?? { w.popToRoot(); w.push(.swap(buy: false)) })
                CheckRow(text: Text("Send and receive"), action: { w.popToRoot(); w.push(.send) })
                CheckRow(text: Text("Mine with this Mac"), divider: false)
            }
        } footer: {
            Text("Based on where this Mac is connecting from right now.").font(.system(size: 11)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// "✓ Sell MLX for USDC ›"
struct CheckRow: View {
    let text: Text
    var divider = true
    var action: (() -> Void)? = nil
    var body: some View {
        let row = HStack(spacing: 8) {
            Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(.green)
            text.font(.system(size: 13))
            Spacer()
            if action != nil { Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary) }
        }
        .frame(minHeight: 40)
        .contentShape(Rectangle())
        Group {
            if let action { Button(action: action) { row }.buttonStyle(.hoverRow) } else { row }
        }
        .overlay(alignment: .bottom) { if divider { Divider().opacity(0.7) } }
    }
}

/// Slides between a flow's steps the way the panel's pages slide.
struct StepSlide {
    static func transition(_ forward: Bool) -> AnyTransition {
        .asymmetric(insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                    removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity))
    }
}

// MARK: receive

struct ReceivePage: View {
    @ObservedObject private var w = NativeWallet.shared
    enum Net: Hashable { case mlx, other }
    @State private var net: Net = .mlx

    private var segments: some View {
        FormSegments(options: [(Net.mlx, Text("MLX Network")), (Net.other, Text("Another Network"))], value: $net)
    }

    var body: some View {
        Group {
            if net == .mlx {
                WalletScroll {
                    segments
                    VStack(spacing: 12) {
                        QRCode(text: "\(Ledger.web)/?pay=\(w.name ?? "")", size: 132)
                            .padding(8)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        // F-8 (0.22.3): the copy button sits beside the name
                        HStack(spacing: 6) {
                            Text(verbatim: w.name ?? "").font(.system(size: 17, weight: .semibold)).textSelection(.enabled)
                            Button {
                                Clip.copy(w.name ?? "")
                                w.say(String(localized: "Name copied"))
                            } label: {
                                Image(systemName: "doc.on.doc").font(.system(size: 13, weight: .medium)).foregroundStyle(Color.accentColor)
                                    .frame(width: 26, height: 26).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(Text("Copy Name"))
                            .accessibilityLabel(Text("Copy Name"))
                        }
                        if let a = w.mlxAddress {
                            SoftButton(title: Text("Copy Address")) { Clip.copy(a); w.say(String(localized: "Address copied")) }
                        }
                    }
                    .frame(maxWidth: .infinity)
                } footer: {
                    Text("Anyone on MLX can send MLX or USDC to this name. For coins from an exchange or another chain, choose Another Network.")
                        .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .transition(.opacity)
            } else {
                DepositPage(verb: .receive, top: AnyView(segments)).transition(.opacity)
            }
        }
        .animation(.smooth(duration: 0.3), value: net)
    }
}

// MARK: deposit

/// The checkout, native (Deposit, and Receive → Another Network): network, coin and amount, and whether it arrives as
/// USDC or MLX; then the exact amount and the address until it's paid, it runs out, or the payer pastes the
/// transaction ID.
struct DepositPage: View {
    enum Verb { case deposit, receive }
    let verb: Verb
    var top: AnyView? = nil
    @ObservedObject private var w = NativeWallet.shared
    enum Step: Equatable { case form, attest }
    @State private var step: Step = .form
    @State private var forward = true
    @State private var info: Ledger.PayInfo?
    @State private var chain = "solana"
    @State private var coin = "USDC"
    @State private var amountText = "100"
    @State private var receive = "USDC"
    @State private var estimate: Decimal?
    @State private var invoice: Ledger.Invoice?
    @State private var busy = false
    @State private var error: String?

    private var network: Ledger.PayNetwork? { info?.networks.first { $0.chain == chain } }
    private var tokenInfo: Ledger.PayToken? { network?.tokens.first { $0.token == coin } }
    private var native: Bool { tokenInfo?.native ?? false }
    private var price: Double? { info?.prices?[coin] }
    private var amount: Decimal? { Ledger.parse(amountText) }
    private var usd: Double? {
        guard let a = amount else { return nil }
        let d = NSDecimalNumber(decimal: a).doubleValue
        return native ? price.map { d * $0 } : d
    }
    private var amountError: String? {
        guard let info else { return nil }
        guard let usd, usd > 0 else { return amountText.isEmpty ? nil : String(localized: "Enter an amount, like 100.") }
        if usd < info.deposit.min { return String(localized: "The smallest deposit is \(WalletFmt.usd(info.deposit.min, digits: 0)). Enter that or more.") }
        let max = native ? (info.deposit.nativeMax ?? info.deposit.max) : info.deposit.max
        if usd > max { return String(localized: "Up to \(WalletFmt.usd(max, digits: 0)) at a time. Enter that or less.") }
        return nil
    }

    var body: some View {
        ZStack(alignment: .top) {
            if let invoice {
                InvoiceView(invoice: invoice, network: network?.name ?? invoice.chain, title: verb == .receive ? String(localized: "Receive") : String(localized: "Deposit")) {
                    forward = false
                    self.invoice = nil
                    w.step = nil
                }
                .transition(StepSlide.transition(forward))
            } else if step == .attest {
                AttestStep { forward = true; step = .form; start() }
                    .transition(StepSlide.transition(forward))
            } else if let info {
                if !info.enabled {
                    Text("Deposits are paused for a moment. Try again soon.").font(.system(size: 13)).foregroundStyle(.secondary)
                } else {
                    form(info).transition(StepSlide.transition(forward))
                }
            } else if let error {
                FormError(text: error)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    if let top { top }
                    HStack { Spacer(); ProgressView().controlSize(.small); Spacer() }.padding(.vertical, 30)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(PanelMotion.page, value: invoice?.id)
        .animation(PanelMotion.page, value: step)
        .onChange(of: step) { _, s in
            w.step = s == .attest ? .init(title: String(localized: "One question first"), back: { forward = false; step = .form }) : nil
        }
        .task {
            do { info = try await Ledger.payInfo() } catch { self.error = error.localizedDescription }
            // never Touch ID or a passkey here (0.18.1): only what's known already
            await w.checkAttestedQuietly()
            if w.fromUS { receive = "USDC" }
        }
        .task(id: "\(amountText)|\(coin)|\(receive)|\(chain)|\(info != nil)") { await estimateMLX() }
        .onDisappear { if w.step != nil { w.step = nil } }
    }

    @ViewBuilder private func form(_ info: Ledger.PayInfo) -> some View {
        WalletScroll {
            if let top { top }
            FormChoice(label: Text("Network"), value: network?.name ?? chain, options: info.networks.map(\.name)) { name in
                if let n = info.networks.first(where: { $0.name == name }) { chain = n.chain }
            }
            if let n = network {
                FormChoice(label: Text("Coin"), value: tokenInfo?.label ?? coin, options: n.tokens.map(\.label)) { label in
                    if let t = n.tokens.first(where: { $0.label == label }) { coin = t.token }
                }
            }
            FormField(Text("Amount"), placeholder: Text(verbatim: native ? "1" : "100"), text: $amountText, suffix: native ? coin : nil, error: amountError) {
                InlineChip(title: Text(verbatim: "½")) { step(0.5) }
                InlineChip(title: Text(verbatim: "2×")) { step(2) }
            }
            if native, let usd, let price, amountError == nil {
                Text("≈ \(WalletFmt.usd(usd)) at \(WalletFmt.usd(price)) per \(coin)").font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
            }
            PanelList {
                MenuField(options: w.fromUS ? ["USDC"] : ["MLX", "USDC"],
                          titles: w.fromUS ? [String(localized: "USDC (on MLX)")] : ["MLX", String(localized: "USDC (on MLX)")],
                          pick: { receive = $0 }) {
                    PanelRow(Text("You receive"), value: Text(receiveLine), chevron: !w.fromUS)
                }
                PanelRow(Text("MLX fee"), value: Text("None"), divider: false)
            }
            Text(note).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let error { FormError(text: error) }
        } footer: {
            FormFooter(title: Text("Continue"), disabled: amountError != nil || amount == nil, busy: busy) {
                if receive == "MLX", w.attested == false, !w.fromUS {
                    forward = true
                    step = .attest
                } else {
                    start()
                }
            }
        }
        .onChange(of: chain) { _, _ in
            if network?.tokens.contains(where: { $0.token == coin }) != true { coin = network?.tokens.first?.token ?? "USDC" }
        }
        .onChange(of: coin) { old, new in convert(from: old, to: new) }
    }

    private var note: String {
        if receive == "MLX", let mk = w.market {
            return String(localized: "Bought at today's spot price, about \(WalletFmt.usd(mk.buyPrice, digits: 4)) per MLX. The fill may move a little with the size.")
        }
        if native { return String(localized: "Credited as USDC at the coin's price when it arrives. You can also receive it as MLX.") }
        return String(localized: "USDC and USDT both arrive as USDC, one for one. You can also receive it as MLX at today's price.")
    }

    private var receiveLine: String {
        if receive == "USDC" { return usd.map { String(localized: "about \(WalletFmt.amount(Decimal($0), token: "USDC")) USDC") } ?? "—" }
        return estimate.map { String(localized: "about \(WalletFmt.amount($0, token: "USDC")) MLX") } ?? "—"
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
        // No account: the money isn't in the wallet yet, so a quote checked against the wallet's balance would refuse it.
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
                let inv = try await Ledger.createDeposit(account: name, usd: native ? nil : a, coin: native ? a : nil, chain: chain, token: coin, receive: receive)
                forward = true
                invoice = inv
            } catch {
                if let f = error as? Ledger.Failure, f.code == "attest" || f.code == "us" {
                    w.noteRefusal(f.code)
                    if f.code == "us" { receive = "USDC"; self.error = String(localized: "From the United States, deposits arrive as USDC. Continue to deposit USDC.") }
                    else { forward = true; step = .attest }
                } else {
                    self.error = error.localizedDescription
                }
            }
            busy = false
        }
    }
}

// MARK: the checkout

/// A checkout: waiting for the payment (the exact amount, the address in full, the time left), ran out, or arrived;
/// and "Paste Transaction ID…" for a payment the checkout didn't pick up by itself.
struct InvoiceView: View {
    @State var invoice: Ledger.Invoice
    let network: String
    var title: String = String(localized: "Deposit")
    let restart: () -> Void
    @ObservedObject private var w = NativeWallet.shared
    @State private var claiming = false
    @State private var forward = true

    var body: some View {
        ZStack(alignment: .top) {
            if claiming {
                ClaimStep(invoice: invoice, network: network) { forward = false; claiming = false }
                    .transition(StepSlide.transition(forward))
            } else {
                Group {
                    switch invoice.status {
                    case "paid": paid
                    case "expired": expired
                    default: waiting
                    }
                }
                .transition(StepSlide.transition(forward))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(PanelMotion.page, value: claiming)
        .animation(.smooth(duration: 0.35), value: invoice.status)
        .onAppear { sync() }
        .onChange(of: claiming) { _, _ in sync() }
        .task(id: invoice.id) {
            while !Task.isCancelled, invoice.status == "pending" {
                try? await Task.sleep(for: .seconds(4))
                if let next = try? await Ledger.invoice(invoice.id) { withAnimation(.smooth(duration: 0.3)) { invoice = next } }
            }
            if invoice.status == "paid" { await w.refresh() }
        }
    }

    private func sync() {
        w.step = claiming
            ? .init(title: String(localized: "Paste Transaction ID"), back: { forward = false; claiming = false })
            : .init(title: title, back: { restart() })
    }

    private var pasteButton: some View {
        SoftButton(title: Text("Paste Transaction ID…")) { forward = true; claiming = true }
    }

    private var waiting: some View {
        WalletScroll {
            ReviewHead(amount: "\(invoice.amount) \(invoice.token)", line: Text("Send exactly this amount on \(network)"))
            VStack(spacing: 10) {
                Text(verbatim: invoice.merchant)
                    .font(.system(size: 13, design: .monospaced))
                    .multilineTextAlignment(.center)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.14)))
                SoftButton(title: Text("Copy Address")) { Clip.copy(invoice.merchant); w.say(String(localized: "Address copied")) }
            }
            PanelList {
                HStack(spacing: 8) {
                    if invoice.confirming == true {
                        ProgressView().controlSize(.mini)
                        Text("Seen on \(network), confirming…").font(.system(size: 13))
                    } else {
                        Image(systemName: "clock").font(.system(size: 12)).foregroundStyle(.secondary)
                        Text("Waiting for your payment").font(.system(size: 13))
                    }
                    Spacer()
                    TimeLeft(until: invoice.expires)
                }
                .frame(minHeight: 40)
            }
            HStack(spacing: 8) {
                SoftButton(title: Text("Copy Amount")) { Clip.copy(invoice.amount); w.say(String(localized: "Amount copied")) }
                if let u = invoice.url, let url = URL(string: u), ["solana", "ethereum", "bitcoin"].contains(url.scheme ?? "") {
                    SoftButton(title: Text("Open in a Wallet App")) { NSWorkspace.shared.open(url) }
                }
            }
            .frame(maxWidth: .infinity)
        } footer: {
            VStack(spacing: 10) {
                Text("The exact amount is how MLX knows the payment is yours. Sent a different amount, or from an exchange? Paste the transaction ID and it is matched for you.")
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                pasteButton
            }
        }
    }

    private var lateHours: Int { invoice.chain == "bitcoin" ? 12 : 3 }

    private var expired: some View {
        WalletScroll {
            VStack(spacing: 8) {
                Image(systemName: "clock").font(.system(size: 30)).foregroundStyle(.secondary)
                Text("This checkout ran out").font(.system(size: 17, weight: .semibold))
                Text("Nothing arrived in time.").font(.system(size: 13)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 40)
            Text("If you already sent it, don't send it again. A payment that arrives within \(lateHours) hours is still credited. After that, write to support@mlx.app with checkout \(invoice.id).")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        } footer: {
            VStack(spacing: 10) {
                FormFooter(title: Text("Start Again"), action: restart)
                pasteButton
            }
        }
    }

    private var paidTitle: String {
        if let n = invoice.node { return String(localized: "Seat #\(n) is yours") }
        if let m = invoice.mlx { return "+\(WalletFmt.amount(Ledger.amount(m), token: "USDC")) MLX" }
        if let c = invoice.credited { return "+\(WalletFmt.amount(Ledger.amount(c), token: "USDC")) USDC" }
        return String(localized: "Received")
    }

    private var paid: some View {
        WalletScroll {
            DoneHead(title: paidTitle,
                     line: invoice.node != nil ? String(localized: "It starts mining at full speed on a Mac that can carry it, within the hour.") : String(localized: "In your wallet now"),
                     id: invoice.id)
        } footer: {
            VStack(spacing: 10) {
                FormFooter(title: Text("Done")) { w.popToRoot() }
                HStack(spacing: 8) {
                    if invoice.node == nil, invoice.mlx == nil, invoice.credited != nil, !w.fromUS {
                        SoftButton(title: Text("Swap to MLX")) { w.popToRoot(); w.push(.swap(buy: true)) }
                    }
                    if let tx = invoice.ledgerTx {
                        SoftButton(title: Text("View on the Explorer")) {
                            if let u = URL(string: "\(Ledger.explorer)/tx/\(tx)") { NSWorkspace.shared.open(u) }
                        }
                    }
                }
            }
        }
    }
}

/// "Paste Transaction ID": a transfer the checkout didn't pick up (an exchange that rounded the amount or took its fee
/// out of it). mlx.app reads it from the chain and credits this checkout's own wallet, or passes it to a person.
struct ClaimStep: View {
    let invoice: Ledger.Invoice
    let network: String
    let back: () -> Void
    @State private var tx = ""
    @State private var busy = false
    @State private var result: (ok: Bool, text: String)?

    var body: some View {
        WalletScroll {
            Text("Paste the transaction ID (TxID or hash) of the payment you sent on \(network) for this checkout.")
                .font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            FormField(Text("Transaction ID"), placeholder: Text("TxID or hash"), text: $tx, mono: true)
            if let r = result {
                if r.ok {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "checkmark.circle").foregroundStyle(.green)
                        Text(r.text).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    FormError(text: r.text)
                }
            }
        } footer: {
            if result?.ok == true {
                FormFooter(title: Text("Done"), action: back)
            } else {
                FormFooter(title: Text("Check"), disabled: tx.trimmingCharacters(in: .whitespaces).count < 20, busy: busy) { check() }
            }
        }
        .animation(.smooth(duration: 0.3), value: result?.text)
    }

    private func check() {
        busy = true
        result = nil
        Task {
            do {
                let r = try await Ledger.claim(invoice: invoice.id, tx: tx.trimmingCharacters(in: .whitespacesAndNewlines))
                let amount = [r.amount, r.token].compactMap { $0 }.joined(separator: " ")
                result = r.status == "credited"
                    ? (true, String(localized: "Found it: \(amount) arrived and is being credited to your wallet."))
                    : (true, String(localized: "Found it: \(amount) arrived. It doesn't match this checkout by itself, so a person checks it and credits it soon. Don't send it again."))
            } catch let f as Ledger.Failure {
                result = (false, Self.message(f.code, network: network) ?? (f.errorDescription ?? ""))
            } catch {
                result = (false, error.localizedDescription)
            }
            busy = false
        }
    }

    static func message(_ code: String?, network: String) -> String? {
        switch code {
        case "notFound": return String(localized: "There's no transfer to this checkout's address in that transaction. Check the ID and that it was sent on \(network).")
        case "used": return String(localized: "That transfer has already been credited.")
        case "mismatch": return String(localized: "That transfer doesn't fit this checkout (another coin, or sent at another time). Write to support@mlx.app with the ID.")
        case "retry": return String(localized: "The network couldn't be read just now. Try again in a minute.")
        case "busy": return String(localized: "Too many tries for this checkout. Try again in an hour, or write to support@mlx.app.")
        default: return nil
        }
    }
}

/// "28:14 left", counting down.
struct TimeLeft: View {
    let until: Date
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let s = max(0, Int(until.timeIntervalSince(ctx.date)))
            (s > 0 ? Text("\(String(format: "%d:%02d", s / 60, s % 60)) left") : Text("Time's up")).font(.system(size: 13)).monospacedDigit()
                .foregroundStyle(s < 120 ? .orange : .secondary)
        }
    }
}

// MARK: swap

struct SwapPage: View {
    let startBuy: Bool
    @ObservedObject private var w = NativeWallet.shared
    enum Step: Equatable { case form, attest, review, done(String) }
    @State private var step: Step = .form
    @State private var forward = true
    @State private var buy = true
    @State private var amountText = ""
    @State private var quote: Ledger.SpotQuote?
    @State private var quoting = false
    @State private var busy = false
    @State private var error: String?
    @State private var swapped: (paid: Decimal, got: Decimal, buy: Bool, at: Date)?

    private var tokenIn: String { buy ? "USDC" : "MLX" }
    private var tokenOut: String { buy ? "MLX" : "USDC" }
    private var balance: Decimal { w.account?.balance(tokenIn) ?? 0 }
    private var amount: Decimal? { Ledger.parse(amountText) }
    private var amountError: String? {
        guard !amountText.isEmpty else { return nil }
        guard let a = amount, a > 0 else { return String(localized: "Enter an amount, like 10.") }
        if a > balance { return String(localized: "You have \(WalletFmt.amount(balance, token: tokenIn)) \(tokenIn). Enter that or less.") }
        if let e = quote?.error { return e }
        return nil
    }

    var body: some View {
        ZStack(alignment: .top) {
            Group {
                if buy, w.fromUS, step == .form {
                    USBlockedView(sell: { buy = false; amountText = "" })
                } else {
                    switch step {
                    case .form: form
                    case .attest: AttestStep { go(.form, forward: false); submit() }
                    case .review: review
                    case .done(let hash): done(hash)
                    }
                }
            }
            .transition(StepSlide.transition(forward))
            .id(stepKey)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(PanelMotion.page, value: stepKey)
        .onChange(of: step) { _, s in sync(s) }
        .onAppear { buy = startBuy }
        // opening Swap never asks for Touch ID (0.18.1): only the order does
        .task { await w.checkAttestedQuietly() }
        .task(id: "\(buy)|\(amountText)") { await requote() }
        .onDisappear { if w.step != nil { w.step = nil } }
    }

    private var stepKey: String { buy && w.fromUS && step == .form ? "us" : "\(step)" }

    private func go(_ s: Step, forward f: Bool = true) {
        forward = f
        step = s
    }
    private func sync(_ s: Step) {
        switch s {
        case .form: w.step = nil
        case .attest: w.step = .init(title: String(localized: "One question first"), back: { go(.form, forward: false) })
        case .review: w.step = .init(title: String(localized: "Review"), back: { go(.form, forward: false) })
        case .done: w.step = .init(title: String(localized: "Swap"), back: { w.popToRoot() })
        }
    }

    private var outText: String { quote.map { WalletFmt.amount($0.outAmount, token: "USDC") } ?? "" }
    private var minText: String { quote.map { WalletFmt.amount(Ledger.amount($0.minOut), token: "USDC") } ?? "—" }
    private var priceText: String { quote.map { String(localized: "\(WalletFmt.usd($0.price, digits: 5)) per MLX") } ?? "—" }

    /// One screen (0.22, board N22Swap): Buy | Sell, the amount with 25/50/75/Max, "You get about …", the facts and
    /// the one button; Touch ID is the review.
    private var form: some View {
        WalletScroll {
            Picker("Swap", selection: Binding(get: { buy }, set: { v in withAnimation(.smooth(duration: 0.3)) { buy = v; amountText = ""; quote = nil; error = nil } })) {
                Text("Buy MLX").tag(true)
                Text("Sell MLX").tag(false)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            FormField(Text("You pay"), placeholder: Text(verbatim: "0.00"), text: $amountText, error: amountError) {
                Text(verbatim: tokenIn).font(.system(size: 12, weight: .semibold))
            }
            HStack(spacing: 6) {
                ForEach([25, 50, 75, 100], id: \.self) { pct in
                    Button {
                        let v = balance * Decimal(pct) / 100
                        let down = NSDecimalNumberHandler(roundingMode: .down, scale: buy ? 2 : 6, raiseOnExactness: false, raiseOnOverflow: false, raiseOnUnderflow: false, raiseOnDivideByZero: false)
                        amountText = NSDecimalNumber(decimal: v).rounding(accordingToBehavior: down).stringValue
                    } label: {
                        Text(verbatim: pct == 100 ? String(localized: "Max") : "\(pct)%").font(.system(size: 12, weight: .medium)).frame(maxWidth: .infinity, minHeight: 22)
                    }
                    .buttonStyle(.bordered)
                    .disabled(balance <= 0)
                }
            }
            VStack(spacing: 2) {
                Text("You get").font(.system(size: 11)).foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(outText.isEmpty ? "—" : String(localized: "about \(outText)")).font(.system(size: 24, weight: .bold)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.5).contentTransition(.numericText())
                    Text(verbatim: tokenOut).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                    if quoting { ProgressView().controlSize(.mini) }
                }
            }
            .frame(maxWidth: .infinity)
            FormFacts(rows: [
                (Text("Price"), priceText),
                (Text("At least"), quote == nil ? "—" : "\(minText) \(tokenOut)"),
                (Text("Available"), "\(WalletFmt.amount(balance, token: tokenIn)) \(tokenIn)"),
            ])
            if buy, (w.account?.usdc ?? 0) == 0, w.loaded {
                SoftButton(title: Text("Top Up First")) { w.push(.deposit) }
            }
            if let error { FormError(text: error) }
        } footer: {
            FormFooter(title: busy ? Text("Swapping…") : (buy ? Text("Buy MLX") : Text("Sell MLX")),
                       disabled: quote == nil || amountError != nil || quoting, busy: busy,
                       note: !buy ? Text("Touch ID confirms. Locked MLX can't be sold until it unlocks.")
                           : quote == nil ? Text("Touch ID confirms.")
                           : Text("Touch ID confirms. If the price moves so you would get less than \(minText) MLX, nothing is swapped.")) {
                error = nil
                if buy && w.attested == false { go(.attest) } else { submit() }
            }
        }
    }

    private var review: some View {
        WalletScroll {
            ReviewHead(amount: String(localized: "about \(outText) \(tokenOut)"),
                       line: Text("for \(WalletFmt.amount(amount ?? 0, token: buy ? "USDC" : "MLX")) \(tokenIn)"))
            FormFacts(rows: [
                (Text("Price"), priceText),
                (Text("At least"), "\(minText) \(tokenOut)"),
                (Text("Fee"), String(localized: "None")),
            ])
            Text("If the price moves so you would get less than \(minText) \(tokenOut), nothing is swapped.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let error { FormError(text: error) }
        } footer: {
            FormFooter(title: busy ? Text("Swapping…") : (buy ? Text("Buy MLX") : Text("Sell MLX")), busy: busy,
                       note: Text("Touch ID or your Mac's password confirms.")) { submit() }
        }
    }

    private func done(_ hash: String) -> some View {
        WalletScroll {
            if let s = swapped {
                DoneHead(title: s.buy ? String(localized: "Bought \(WalletFmt.amount(s.got, token: "USDC")) MLX") : String(localized: "Sold for \(WalletFmt.amount(s.got, token: "USDC")) USDC"),
                         line: String(localized: "In your wallet now · \(Ago.text(s.at))"), id: hash)
            }
        } footer: {
            DoneFooter(hash: hash, done: { w.popToRoot() })
        }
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
                let before = w.account?.balance(tokenOut) ?? 0
                let rec = try await w.send(["type": .string("swap"), "tokenIn": .string(tokenIn), "amountIn": .string(units), "minOut": .string(q.minOut)],
                                           reason: buy ? String(localized: "buy about \(outText) MLX for \(WalletFmt.amount(a, token: "USDC")) USDC", comment: "Touch ID prompt; completes the system's sentence “MLX Node wants to …”")
                                               : String(localized: "sell \(WalletFmt.mlx(a)) MLX for about \(outText) USDC", comment: "Touch ID prompt; completes the system's sentence “MLX Node wants to …”"))
                let after = w.account?.balance(tokenOut) ?? 0
                swapped = (a, after > before ? after - before : q.outAmount, buy, Date())
                go(.done(rec.hash))
            } catch {
                if let f = error as? Ledger.Failure, f.code == "attest" || f.code == "us" {
                    w.noteRefusal(f.code)
                    go(f.code == "attest" ? .attest : .form, forward: f.code == "attest")
                } else if !NativeWallet.cancelled(error) {
                    self.error = error.localizedDescription
                }
            }
            busy = false
        }
    }
}
