import AppKit
import SwiftUI

// Dedicated seats in the wallet built into MLX Node (0.12, plan phase 4): the wallet's seats, buying one (from the
// wallet's balance or with crypto), a seat's page, and giving a seat to another wallet (`transfer_seat`, freely
// transferable, 28 Oct 2026).

struct SeatsPage: View {
    @EnvironmentObject var m: AppModel
    @ObservedObject private var w = NativeWallet.shared

    private var owned: [Int] { (w.account?.nodes ?? []).sorted() }
    @State private var records: [Int: Ledger.SeatRecord] = [:]
    private var offers: [HelloReply.Earning.Offer] { m.earning?.offers ?? [] }

    var body: some View {
        FitScroll {
            VStack(alignment: .leading, spacing: 14) {
                statusCard
                if !owned.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Your seats").font(.headline)
                        WalletCard(padding: 4) {
                            ForEach(owned, id: \.self) { id in
                                let s = w.companion?.nodes.first { $0.id == id }
                                let tier = s?.tier ?? records[id]?.tier
                                WalletRow(action: { w.push(.seat(id)) }) {
                                    SeatGlyph(tier: tier ?? "S", size: 30)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text("\(s?.name ?? tier.map { Seats.name($0) } ?? String(localized: "Dedicated")) seat #\(id)").font(.body.weight(.semibold))
                                        // locked wallet: the seat's full rate from the public seat list; unlocked: what it mines now and on which Mac
                                        if let s { Text(seatLine(s)).font(.callout).foregroundStyle(.secondary).lineLimit(1) } else if let r = tier.flatMap({ t in w.offers.first(where: { $0.tier == t })?.perHour }) {
                                            Text(WalletFmt.rate(r)).font(.callout).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                                        }
                                    }
                                } trailing: { EmptyView() }
                            }
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(owned.isEmpty ? "Get a dedicated seat" : "Add a seat").font(.headline)
                    FinePrint(text: "A dedicated seat gets AI jobs back to back and mines at its full rate on a Mac that can carry it. Mined MLX unlocks after a few days.")
                    if offers.isEmpty {
                        ForEach(w.offers) { o in offerRow(tier: o.tier, name: o.name, price: o.price, rate: o.perHour, times: nil, reduced: nil) }
                    } else {
                        ForEach(offers) { o in
                            let perDay = NSDecimalNumber(decimal: Ledger.amount(o.perDay)).doubleValue
                            offerRow(tier: o.tier, name: o.name, price: o.price, rate: perDay / 24, times: o.times, reduced: o.reduced ? o.earnsAs : nil)
                        }
                    }
                }
                HStack {
                    Spacer()
                    BrowserLink(title: "Compare every seat", url: "https://mlx.app/nodes#seats")
                }
            }
            .padding(.bottom, 4)
        }
        // Opening Seats never asks for Touch ID or a passkey (31 Oct 2026: only giving a seat away should): seat
        // names and rates come from the public seat records; what each mines on which Mac shows once the wallet is
        // unlocked for something else.
        .task(id: owned) {
            for id in owned where records[id] == nil {
                if let r = try? await Ledger.seat(id) { records[id] = r }
            }
        }
    }

    private var statusCard: some View {
        WalletCard {
            HStack(spacing: 10) {
                Circle().fill(owned.isEmpty ? Color.orange : Color.green).frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 2) {
                    Text(owned.isEmpty ? "Free seat · Throttled" : "Dedicated seat · Full speed").font(.body.weight(.semibold))
                    Text(owned.isEmpty ? "AI jobs come now and then. Up to 1 MLX a day." : "AI jobs non-stop on the Macs that carry your seats.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func seatLine(_ s: Ledger.Companion.Seat) -> String {
        var parts: [String] = []
        if let r = s.carriedPerHour ?? s.perHour { parts.append(WalletFmt.rate(r)) }
        if let by = s.carriedBy, let mac = w.companion?.macs.first(where: { $0.pk == by }) { parts.append(String(localized: "on \(mac.name)")) } else if s.carriedBy == nil { parts.append(String(localized: "waiting for a Mac")) }
        return parts.joined(separator: " · ")
    }

    private func offerRow(tier: String, name: String, price: Double, rate: Double, times: Double?, reduced: String?) -> some View {
        WalletRow(action: { w.push(.buySeat(tier)) }) {
            SeatGlyph(tier: tier, size: 30)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(name).font(.body.weight(.semibold))
                    if tier == m.earning?.best { Tag(text: "Best for this Mac", color: .green) }
                }
                Text(reduced.map { String(localized: "Earns as \($0) on this Mac") }
                     ?? times.map { String(localized: "\(WalletFmt.rate(rate)) · \(String(format: "%.0f×", $0)) a free seat") }
                     ?? WalletFmt.rate(rate))
                    .font(.callout).foregroundStyle(reduced == nil ? Color.secondary : Color.orange).lineLimit(1)
            }
        } trailing: {
            Text(WalletFmt.usd(price, digits: 0)).font(.body.weight(.medium)).monospacedDigit()
        }
    }
}

// MARK: buying

struct BuySeatPage: View {
    let tier: String
    @EnvironmentObject var m: AppModel
    @ObservedObject private var w = NativeWallet.shared
    enum Pay: Hashable { case wallet, crypto }
    @State private var pay: Pay = .wallet
    @State private var info: Ledger.PayInfo?
    @State private var chain = "solana"
    @State private var coin = "USDC"
    @State private var invoice: Ledger.Invoice?
    @State private var busy = false
    @State private var error: String?
    @State private var done: Ledger.TxRecord?

    private var offer: HelloReply.Earning.Offer? { m.earning?.offers?.first { $0.tier == tier } }
    private var listed: Ledger.SeatOffer? { w.offers.first { $0.tier == tier } }
    private var price: Double { offer?.price ?? listed?.price ?? 0 }
    private var name: String { offer?.name ?? listed?.name ?? Seats.name(tier) }
    private var rate: Double {
        if let o = offer { return NSDecimalNumber(decimal: Ledger.amount(o.perDay)).doubleValue / 24 }
        return listed?.perHour ?? 0
    }

    /// What the wallet can put towards it: USDC, then USDT, then unlocked MLX at today's sell price.
    private var funds: (usdc: Double, usdt: Double, mlx: Double) {
        let a = w.account
        func d(_ x: Decimal?) -> Double { NSDecimalNumber(decimal: x ?? 0).doubleValue }
        return (d(a?.usdc), d(a?.usdt), d(a?.mlx))
    }
    private var mlxNeeded: Double {
        let rest = price - funds.usdc - funds.usdt
        guard rest > 0, let sell = w.market?.sellPrice, sell > 0 else { return 0 }
        return rest / sell
    }
    private var walletCovers: Bool { price > 0 && funds.usdc + funds.usdt + funds.mlx * (w.market?.sellPrice ?? 0) >= price }
    private var blocked: Bool { w.fromUS || w.attested == false }

    var body: some View {
        FitScroll {
            if let done {
                SentView(rec: done, title: String(localized: "\(name) seat #\(minted(done) ?? 0) is yours"), detail: String(localized: "It starts mining at full speed on a Mac that can carry it, within the hour."))
            } else if let invoice {
                InvoiceView(invoice: invoice, network: info?.networks.first { $0.chain == invoice.chain }?.name ?? invoice.chain) { self.invoice = nil }
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        SeatGlyph(tier: tier, size: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(name) seat").font(.title3.weight(.semibold))
                            Text("\(WalletFmt.usd(price, digits: 0)) · \(WalletFmt.rate(rate)) on this Mac").font(.callout).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                    if let o = offer, o.reduced {
                        WalletCard {
                            FinePrint(text: "This Mac carries it as \(o.earnsAs ?? String(localized: "a smaller seat")). It mines at its full rate on a Mac with a bigger chip linked to your wallet.")
                        }
                    }
                    WalletCard {
                        VStack(alignment: .leading, spacing: 6) {
                            line("AI jobs", String(localized: "Non-stop"))
                            line("Mined MLX unlocks after", String(localized: "\(offer?.lockDays ?? listed?.lockDays ?? 10) days"))
                            line("Up-front reward", String(localized: "None; it mines over time"))
                            line("Transfer", String(localized: "You can give it to another wallet"))
                        }
                    }
                    if blocked {
                        AttestCard(what: .seat)
                    } else {
                        if walletCovers { Segments(options: [(Pay.wallet, "Wallet balance"), (Pay.crypto, "Crypto")], value: $pay) }
                        if pay == .wallet && walletCovers {
                            FinePrint(text: payPlan)
                        } else if let info {
                            HStack {
                                Text("Network").font(.callout).foregroundStyle(.secondary)
                                Spacer()
                                Picker("", selection: $chain) { ForEach(info.networks) { n in Text(n.name).tag(n.chain) } }.labelsHidden().fixedSize()
                            }
                            if let n = info.networks.first(where: { $0.chain == chain }) {
                                Segments(options: n.tokens.map { ($0.token, $0.label) }, value: $coin)
                            }
                        }
                        if let error { ErrorLine(text: error) }
                        PrimaryButton(title: busy ? String(localized: "One moment…") : buttonTitle, disabled: busy || price <= 0) { buy() }
                    }
                    FinePrint(text: "Seats set your share of mining; paid AI jobs are planned. MLX can lose value. Read the Risks on mlx.app before buying.")
                }
                .padding(.bottom, 4)
                .animation(.smooth(duration: 0.3), value: pay)
            }
        }
        .task {
            // opening a page never asks for Touch ID (0.18.1): the confirmation card shows if mlx.app asks for it
            await w.checkAttestedQuietly()
            info = try? await Ledger.payInfo()
            if !walletCovers { pay = .crypto }
        }
        .onChange(of: chain) { _, _ in
            if let n = info?.networks.first(where: { $0.chain == chain }), !n.tokens.contains(where: { $0.token == coin }) { coin = n.tokens.first?.token ?? "USDC" }
        }
    }

    private var buttonTitle: String {
        pay == .wallet && walletCovers ? String(localized: "Get \(name) seat · \(WalletFmt.usd(price, digits: 0))") : String(localized: "Pay \(WalletFmt.usd(price, digits: 0)) in \(coin)")
    }

    private var payPlan: String {
        let usd = min(price, funds.usdc + funds.usdt)
        let dollars = WalletFmt.usd(usd)
        let mlx = WalletFmt.mlx(Decimal(mlxNeeded))
        switch (usd > 0, mlxNeeded > 0) {
        case (true, true): return String(localized: "Paid from your wallet: \(dollars) from your USDC and about \(mlx) MLX sold at today's price.")
        case (true, false): return String(localized: "Paid from your wallet: \(dollars) from your USDC.")
        case (false, true): return String(localized: "Paid from your wallet: about \(mlx) MLX sold at today's price.")
        case (false, false): return String(localized: "Paid from your wallet.")
        }
    }

    private func line(_ k: LocalizedStringKey, _ v: String) -> some View {
        HStack { Text(k).font(.callout).foregroundStyle(.secondary); Spacer(); Text(v).font(.callout.weight(.medium)) }
    }

    private func minted(_ rec: Ledger.TxRecord) -> Int? { rec.effects?.first { $0.kind == "mint_node" }?.node }

    private func buy() {
        guard let wallet = w.name else { return }
        busy = true
        error = nil
        Task {
            do {
                if pay == .wallet && walletCovers {
                    var body: [String: Canon] = ["type": .string("buy_node"), "tier": .string(tier), "device": Ledger.device, "pay": .string("WALLET")]
                    if mlxNeeded > 0 {
                        // the most MLX the ledger may sell for it: today's estimate plus 3% (the ledger sells only what it needs)
                        let cap = min(funds.mlx, mlxNeeded * 1.03)
                        if let u = Ledger.units(Decimal(cap)) { body["maxMlx"] = .string(u) }
                    }
                    done = try await w.send(body, reason: String(localized: "get a \(name) seat for \(WalletFmt.usd(price, digits: 0))", comment: "Touch ID prompt; completes the system's sentence “MLX Node is trying to …”"))
                } else {
                    invoice = try await Ledger.createSeatCheckout(account: wallet, tier: tier, chain: chain, token: coin)
                }
            } catch {
                if let f = error as? Ledger.Failure, f.code == "attest" || f.code == "us" { w.noteRefusal(f.code) }
                else if !NativeWallet.cancelled(error) { self.error = error.localizedDescription }
            }
            busy = false
        }
    }
}

// MARK: one seat

struct SeatPage: View {
    let id: Int
    @ObservedObject private var w = NativeWallet.shared
    @State private var record: Ledger.SeatRecord?
    @State private var giving = false
    @State private var to = ""
    @State private var busy = false
    @State private var error: String?
    @State private var done: Ledger.TxRecord?

    private var seat: Ledger.Companion.Seat? { w.companion?.nodes.first { $0.id == id } }
    private var tier: String { seat?.tier ?? record?.tier ?? "S" }
    private var recipient: String { MLXSign.walletName(to) }
    private var toProblem: String? {
        if to.isEmpty { return nil }
        if !MLXSign.isWalletName(recipient) { return String(localized: "Wallet names look like luca.mlx.") }
        if recipient == w.name { return String(localized: "That's this wallet.") }
        return nil
    }

    var body: some View {
        FitScroll {
            if let done {
                SentView(rec: done, title: String(localized: "Seat #\(id) is \(recipient)'s now"), detail: String(localized: "It mines for \(recipient) from the next hour. MLX this wallet already mined stays here."))
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        SeatGlyph(tier: tier, size: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(Seats.name(tier)) seat #\(id)").font(.title3.weight(.semibold))
                            if let r = seat?.carriedPerHour ?? seat?.perHour { Text(WalletFmt.rate(r)).font(.callout).foregroundStyle(.secondary).monospacedDigit() }
                        }
                    }
                    WalletCard {
                        VStack(alignment: .leading, spacing: 6) {
                            if let by = seat?.carriedBy {
                                info("Carried by", w.companion?.macs.first { $0.pk == by }?.name ?? String(localized: "one of your Macs"))
                            } else if seat != nil {
                                info("Carried by", String(localized: "No Mac yet: start MLX Node on a linked Mac"))
                            }
                            if let d = seat?.lockDays { info("Mined MLX unlocks after", String(localized: "\(d) days")) }
                            if let ts = record?.ts { info("Since", Date(timeIntervalSince1970: ts / 1000).formatted(date: .abbreviated, time: .omitted)) }
                        }
                    }
                    HStack(spacing: 8) {
                        CopyButton(title: "Copy link", value: "\(Ledger.explorer)/node/\(id)")
                        Spacer()
                        BrowserLink(title: "View on the explorer", url: "\(Ledger.explorer)/node/\(id)")
                    }
                    Divider()
                    if giving {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Give this seat to another wallet").font(.headline)
                            WalletField(label: "To", placeholder: "name.mlx", text: $to)
                            if let p = toProblem { ErrorLine(text: p) }
                            FinePrint(text: "Seat #\(id) moves to \(to.isEmpty ? String(localized: "that wallet") : recipient) for good and mines for it from then on. MLX already mined stays in this wallet. The other wallet must have confirmed it isn't a US person.")
                            if let error { ErrorLine(text: error) }
                            HStack {
                                Button("Cancel") { withAnimation(.smooth(duration: 0.3)) { giving = false; error = nil } }
                                Spacer()
                                Button {
                                    give()
                                } label: {
                                    HStack(spacing: 6) {
                                        if busy { ProgressView().controlSize(.small) }
                                        Text("Give seat #\(id)")
                                    }
                                }
                                .prominentStyle().tint(BrandMark.ink)
                                .disabled(busy || to.isEmpty || toProblem != nil)
                            }
                        }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    } else {
                        Button { withAnimation(.smooth(duration: 0.3)) { giving = true } } label: { Label("Give to another wallet", systemImage: "arrow.right.circle") }
                            .borderedOrGlass()
                    }
                }
                .padding(.bottom, 4)
            }
        }
        .task { record = try? await Ledger.seat(id) }
    }

    private func info(_ k: LocalizedStringKey, _ v: String) -> some View {
        HStack(alignment: .top) { Text(k).font(.callout).foregroundStyle(.secondary); Spacer(); Text(v).font(.callout.weight(.medium)).multilineTextAlignment(.trailing) }
    }

    private func give() {
        busy = true
        error = nil
        Task {
            do {
                _ = try await Ledger.account(name: recipient)
                done = try await w.send(["type": .string("transfer_seat"), "id": .int(id), "to": .string(recipient)], reason: String(localized: "give seat #\(id) to \(recipient)", comment: "Touch ID prompt; completes the system's sentence “MLX Node is trying to …”"))
            } catch {
                if !NativeWallet.cancelled(error) {
                    if let f = error as? Ledger.Failure, case .server(let msg) = f, msg == "Account not found" { self.error = String(localized: "No wallet is called \(recipient).") } else { self.error = error.localizedDescription }
                }
            }
            busy = false
        }
    }
}
