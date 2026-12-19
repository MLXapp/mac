import AppKit
import SwiftUI

// Dedicated seats in the wallet built into MLX Node (0.12; the 0.21 look in 0.21.2, board Seats): one list of the
// wallet's seats and the five tiers with the rate on this Mac, buying one (crypto or the wallet's balance), a seat's
// page, and giving a seat to another wallet (`transfer_seat`), which ends in an alert because it can't be undone.
// No dollar value is ever shown beside what a seat mines (28 Oct 2026).

struct SeatsPage: View {
    @EnvironmentObject var m: AppModel
    @ObservedObject private var w = NativeWallet.shared

    private var owned: [Int] { (w.account?.nodes ?? []).sorted() }
    @State private var records: [Int: Ledger.SeatRecord] = [:]
    private var offers: [HelloReply.Earning.Offer] { m.earning?.offers ?? [] }

    var body: some View {
        WalletScroll {
            if !owned.isEmpty {
                GroupLabel(Text("Your seats"))
                PanelList {
                    ForEach(Array(owned.enumerated()), id: \.element) { i, id in
                        let s = w.companion?.nodes.first { $0.id == id }
                        let tier = s?.tier ?? records[id]?.tier
                        SeatLine(tier: tier,
                                 title: Text("\(tier.map { Seats.name($0) } ?? String(localized: "Dedicated")) seat #\(id)"),
                                 subtitle: s.map { Text(carried($0)) },
                                 value: rate(s, tier: tier).map { WalletFmt.rate($0) },
                                 divider: i < owned.count - 1) { w.push(.seat(id)) }
                    }
                }
            }
            if owned.isEmpty, let e = m.earning {
                PanelCard(spacing: 2) {
                    Text("You're on a free seat").font(.system(size: 13, weight: .semibold))
                    Text("Mines up to \(e.freeDay.map { HelloReply.Earning.rate($0) } ?? "~0.0417 MLX/h"). Jobs come now and then.")
                        .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            GroupLabel(Text("Dedicated seats for this \(SystemInfo.productName) (\(SystemInfo.chip))"))
            PanelList {
                if offers.isEmpty {
                    ForEach(Array(w.offers.enumerated()), id: \.element.id) { i, o in
                        SeatLine(tier: o.tier, title: Text(verbatim: o.name),
                                 subtitle: Text("Mines up to \(WalletFmt.rate(o.perHour))"),
                                 value: WalletFmt.usd(o.price, digits: 0),
                                 divider: i < w.offers.count - 1) { w.push(.buySeat(o.tier)) }
                    }
                } else {
                    ForEach(Array(offers.enumerated()), id: \.element.id) { i, o in
                        let perHour = NSDecimalNumber(decimal: Ledger.amount(o.perDay)).doubleValue / 24
                        let best = o.tier == m.earning?.best
                        SeatLine(tier: o.tier, title: Text(verbatim: o.name), best: best,
                                 tooBig: o.reduced && !best,
                                 subtitle: o.reduced && !best && o.earnsAs != nil ? Text("Mines as a \(o.earnsAs ?? "") seat on this Mac") : Text("Mines up to \(WalletFmt.rate(perHour))"),
                                 value: WalletFmt.usd(o.price, digits: 0),
                                 divider: i < offers.count - 1) { w.push(.buySeat(o.tier)) }
                    }
                }
            }
        } footer: {
            Text(footnote).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        // Opening Seats never asks for Touch ID or a passkey (31 Oct 2026): names and rates come from the public seat
        // records; which Mac carries each shows once the wallet is unlocked for something else.
        .task(id: owned) {
            for id in owned where records[id] == nil {
                if let r = try? await Ledger.seat(id) { records[id] = r }
            }
        }
    }

    private var footnote: String {
        if Ledger.salesLive() {
            return String(localized: "A seat gives your Mac a higher mining rate and jobs non-stop. It is not a stake and pays nothing up front. Half of what you pay for a seat goes to the people who brought you to MLX. The other half goes to the network's treasury.")
        }
        return String(localized: "A seat gives your Mac a higher mining rate and jobs non-stop. It is not a stake and pays nothing up front.")
    }

    private var footnoteOld: String {
        let chip = SystemInfo.chip
        if let r = offers.first(where: { $0.reduced }), let top = offers.last, top.reduced, let earns = top.earnsAs {
            _ = r
            return String(localized: "A seat sets how much this Mac can mine. Rates are for this Mac, an \(chip): an \(top.name) seat mines as \(earns) here. “Unlocks after” is how long the MLX it mines stays locked.")
        }
        return String(localized: "A seat sets how much this Mac can mine. Rates are for this Mac, an \(chip). “Unlocks after” is how long the MLX it mines stays locked.")
    }

    private func rate(_ s: Ledger.Companion.Seat?, tier: String?) -> Double? {
        if let s, let r = s.carriedPerHour ?? s.perHour { return r }
        return tier.flatMap { t in w.offers.first(where: { $0.tier == t })?.perHour }
    }

    private func carried(_ s: Ledger.Companion.Seat) -> String {
        guard let by = s.carriedBy else { return String(localized: "Waiting for a Mac") }
        if by == AppModel.shared.deviceID { return String(localized: "Carried by this Mac · full speed") }
        let mac = w.companion?.macs.first { $0.pk == by }
        return String(localized: "Carried by \(mac?.model ?? mac?.chip ?? String(localized: "another Mac")) · full speed")
    }
}

/// A small tinted capsule beside a seat's name.
struct SeatBadge: View {
    let text: Text
    let color: Color
    var body: some View {
        text.font(.system(size: 10, weight: .semibold)).foregroundStyle(color)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(color.opacity(0.14), in: Capsule())
    }
}

/// One row of the seats list: the seat's glyph, its name (with "Best for this Mac"), a line under it, the value, ›.
struct SeatLine: View {
    let tier: String?
    let title: Text
    var best = false
    /// "Too big": a bigger seat than this Mac carries in full.
    var tooBig = false
    var subtitle: Text?
    var value: String?
    var divider = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "square.stack.3d.up").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.accentColor).frame(width: 16)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        title.font(.system(size: 13, weight: .semibold))
                        if best { SeatBadge(text: Text("Best for this Mac"), color: .accentColor) }
                        if tooBig { SeatBadge(text: Text("Too big"), color: .orange) }
                    }
                    if let subtitle { subtitle.font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer(minLength: 6)
                if let value { Text(verbatim: value).font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1) }
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.hoverRow)
        .overlay(alignment: .bottom) { if divider { Divider().opacity(0.7) } }
    }
}

// MARK: buying

struct BuySeatPage: View {
    let tier: String
    @EnvironmentObject var m: AppModel
    @ObservedObject private var w = NativeWallet.shared
    enum Pay: Hashable { case crypto, wallet }
    enum Step: Equatable { case form, attest, review, done(String) }
    @State private var step: Step = .form
    @State private var forward = true
    // 0.22 (board N22Seats, plan B-28 §3): a seat is paid from the wallet; when it holds too little, Top Up first
    @State private var pay: Pay = .wallet
    @State private var info: Ledger.PayInfo?
    @State private var chain = "solana"
    @State private var coin = "USDC"
    @State private var seatQuote: Ledger.SeatQuote?
    @State private var invoice: Ledger.Invoice?
    @State private var busy = false
    @State private var error: String?
    @State private var minted: Int?

    private var offer: HelloReply.Earning.Offer? { m.earning?.offers?.first { $0.tier == tier } }
    private var listed: Ledger.SeatOffer? { w.offers.first { $0.tier == tier } }
    private var price: Double { offer?.price ?? listed?.price ?? 0 }
    private var name: String { offer?.name ?? listed?.name ?? Seats.name(tier) }
    private var rate: Double {
        if let o = offer { return NSDecimalNumber(decimal: Ledger.amount(o.perDay)).doubleValue / 24 }
        return listed?.perHour ?? 0
    }
    private var lockDays: Int { offer?.lockDays ?? listed?.lockDays ?? 10 }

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
    private var network: Ledger.PayNetwork? { info?.networks.first { $0.chain == chain } }

    var body: some View {
        ZStack(alignment: .top) {
            Group {
                if let invoice {
                    InvoiceView(invoice: invoice, network: network?.name ?? invoice.chain, title: String(localized: "\(name) seat")) {
                        forward = false
                        self.invoice = nil
                        w.step = nil
                    }
                } else if w.fromUS {
                    USBlockedView()
                } else {
                    switch step {
                    case .form: form
                    case .attest: AttestStep { forward = true; continueAfterQuestion() }
                    case .review: review
                    case .done(let hash): done(hash)
                    }
                }
            }
            .transition(StepSlide.transition(forward))
            .id(key)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(PanelMotion.page, value: key)
        .onChange(of: step) { _, s in sync(s) }
        .task {
            // opening a page never asks for Touch ID (0.18.1)
            await w.checkAttestedQuietly()
            info = try? await Ledger.payInfo()
        }
        .task(id: "\(tier)|\(w.name ?? "")|\(w.account?.nonce ?? 0)") {
            guard let wallet = w.name else { seatQuote = nil; return }
            seatQuote = try? await Ledger.seatQuote(tier: tier, account: wallet)
        }
        .onChange(of: chain) { _, _ in
            if let n = network, !n.tokens.contains(where: { $0.token == coin }) { coin = n.tokens.first?.token ?? "USDC" }
        }
        .onDisappear { if w.step != nil { w.step = nil } }
    }

    private var key: String { invoice != nil ? "invoice" : w.fromUS ? "us" : "\(step)" }

    private func go(_ s: Step, forward f: Bool = true) {
        forward = f
        step = s
    }
    private func sync(_ s: Step) {
        switch s {
        case .form: w.step = nil
        case .attest: w.step = .init(title: String(localized: "One question first"), back: { go(.form, forward: false) })
        case .review: w.step = .init(title: String(localized: "Review"), back: { go(.form, forward: false) })
        case .done: w.step = .init(title: String(localized: "\(name) seat"), back: { w.popToRoot() })
        }
    }

    private var form: some View {
        WalletScroll {
            ReviewHead(amount: WalletFmt.rate(rate), line: offer?.reduced == true
                       ? Text("on this Mac; at full speed on a Mac with a bigger chip")
                       : Text("on this Mac, at full speed"))
            FormFacts(rows: [
                (Text("Price"), WalletFmt.usd(price, digits: 0)),
                (Text("Mined MLX unlocks after"), String(localized: "\(lockDays) days")),
                (Text("Jobs"), String(localized: "Non-stop")),
            ])
            PanelList {
                PanelRow(Text("In your wallet"), subtitle: Text(holdingsLine), value: Text(verbatim: WalletFmt.usd(walletValue, digits: 2)), divider: !walletCovers)
                if !walletCovers {
                    PanelRow(Text("Still needed"), divider: false, trailing: {
                        Text(verbatim: WalletFmt.usd(Swift.max(0, price - walletValue), digits: 2)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                    })
                }
            }
            if let split = seatSplitNote { split }
            Text("Seats set your share of mining; paid AI jobs are planned. MLX can lose value. Read the Risks on mlx.app before buying.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let error { FormError(text: error) }
        } footer: {
            if walletCovers {
                FormFooter(title: Text("Get \(name) Seat · \(WalletFmt.usd(price, digits: 0))"), disabled: price <= 0, busy: busy) {
                    error = nil
                    if w.attested == false { go(.attest) } else { continueAfterQuestion() }
                }
            } else {
                FormFooter(title: Text("Top Up to Get This Seat"), disabled: price <= 0,
                           note: Text("With enough in your wallet the button reads Get \(name) Seat · \(WalletFmt.usd(price, digits: 0)).")) {
                    w.push(.deposit)
                }
            }
        }
    }

    private func choiceRow(_ label: Text, value: String, options: [String], divider: Bool = true, pick: @escaping (String) -> Void) -> some View {
        MenuField(options: options, pick: pick) {
            PanelRow(label, value: Text(verbatim: value), chevron: options.count > 1, divider: divider)
        }
    }

    /// USDC, USDT and unlocked MLX at today's sell price, in dollars.
    private var walletValue: Double { funds.usdc + funds.usdt + funds.mlx * (w.market?.sellPrice ?? 0) }
    private var holdingsLine: String {
        String(localized: "\(WalletFmt.amount(Decimal(funds.usdc + funds.usdt), token: "USDC")) USDC and \(WalletFmt.mlx(w.account?.mlx ?? 0)) MLX at today's price")
    }

    private var walletNote: String {
        if walletCovers { return payPlan }
        return String(localized: "Wallet Balance pays with the USDC and MLX in this wallet. It holds less than \(WalletFmt.usd(price, digits: 0)) today.")
    }

    /// Both halves before paying for a seat (B-36 L1-9): crypto checkout splits all of the price; a wallet-paid seat
    /// splits only the fresh USDC part reported by `/api/market/quote?side=seat`.
    private var seatSplitNote: SeatSplitNote? {
        guard price > 0 else { return nil }
        let seatLabel = String(localized: "\(name) seat")
        let live = Ledger.salesLive() || seatQuote?.sales == true
        if pay == .crypto {
            guard live else { return nil }
            let half = Decimal(price / 2)
            return SeatSplitNote(seat: seatLabel, pay: Decimal(price), toNetwork: half, buys: half)
        }
        if let q = seatQuote, q.hasSalesSplit {
            return SeatSplitNote(seat: seatLabel, pay: q.payAmount, toNetwork: q.toNetworkAmount, buys: q.buysAmount)
        }
        if !walletCovers, walletValue <= 0, live {
            let half = Decimal(price / 2)
            return SeatSplitNote(seat: seatLabel, pay: Decimal(price), toNetwork: half, buys: half)
        }
        return nil
    }

    private func continueAfterQuestion() {
        if pay == .wallet { go(.review) } else { startCheckout() }
    }

    private var review: some View {
        WalletScroll {
            ReviewHead(amount: String(localized: "\(name) seat"), line: Text(verbatim: WalletFmt.usd(price, digits: 0)))
            FormFacts(rows: [
                (Text("Mines"), String(localized: "\(WalletFmt.rate(rate)) on this Mac")),
                (Text("Mined MLX unlocks after"), String(localized: "\(lockDays) days")),
                (Text("Paid from"), String(localized: "This wallet")),
            ])
            if let split = seatSplitNote { split }
            Text(payPlan).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let error { FormError(text: error) }
        } footer: {
            FormFooter(title: busy ? Text("One moment…") : Text("Get \(name) Seat"), busy: busy, note: Text("Touch ID or your Mac's password confirms.")) { buyFromWallet() }
        }
    }

    private func done(_ hash: String) -> some View {
        WalletScroll {
            DoneHead(title: String(localized: "\(name) seat #\(minted ?? 0) is yours"),
                     line: String(localized: "It starts mining at full speed on a Mac that can carry it, within the hour."), id: hash)
        } footer: {
            DoneFooter(hash: hash, done: { w.popToRoot() })
        }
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

    private func refused(_ error: Error) {
        if let f = error as? Ledger.Failure, f.code == "attest" || f.code == "us" {
            w.noteRefusal(f.code)
            if f.code == "attest" { go(.attest) }
        } else if !NativeWallet.cancelled(error) {
            self.error = error.localizedDescription
        }
    }

    private func startCheckout() {
        guard let wallet = w.name else { return }
        busy = true
        error = nil
        Task {
            do {
                let inv = try await Ledger.createSeatCheckout(account: wallet, tier: tier, chain: chain, token: coin)
                forward = true
                invoice = inv
            } catch { refused(error) }
            busy = false
        }
    }

    private func buyFromWallet() {
        busy = true
        error = nil
        Task {
            do {
                var body: [String: Canon] = ["type": .string("buy_node"), "tier": .string(tier), "device": Ledger.device, "pay": .string("WALLET")]
                if mlxNeeded > 0 {
                    // the most MLX the ledger may sell for it: today's estimate plus 3% (the ledger sells only what it needs)
                    let cap = min(funds.mlx, mlxNeeded * 1.03)
                    if let u = Ledger.units(Decimal(cap)) { body["maxMlx"] = .string(u) }
                }
                let rec = try await w.send(body, reason: String(localized: "get a \(name) seat for \(WalletFmt.usd(price, digits: 0))", comment: "Touch ID prompt; completes the system's sentence “MLX Node is trying to …”"))
                minted = rec.effects?.first { $0.kind == "mint_node" }?.node
                go(.done(rec.hash))
            } catch { refused(error) }
            busy = false
        }
    }
}

// MARK: one seat

struct SeatPage: View {
    let id: Int
    @EnvironmentObject var m: AppModel
    @ObservedObject private var w = NativeWallet.shared
    enum Step: Equatable { case seat, give, done(String) }
    @State private var step: Step = .seat
    @State private var forward = true
    @State private var record: Ledger.SeatRecord?
    @State private var to = ""
    @State private var exists: Bool?
    @State private var asking = false
    @State private var busy = false
    @State private var error: String?

    private var seat: Ledger.Companion.Seat? { w.companion?.nodes.first { $0.id == id } }
    private var tier: String { seat?.tier ?? record?.tier ?? "S" }
    private var recipient: String { MLXSign.walletName(to) }
    private var toError: String? {
        if to.isEmpty { return nil }
        if !MLXSign.isWalletName(recipient) { return String(localized: "Wallet names look like luca.mlx.") }
        if recipient == w.name { return String(localized: "That's this wallet. Give it to another name.") }
        if exists == false { return String(localized: "No wallet has that name. Check the spelling.") }
        return nil
    }
    private var link: String { "\(Ledger.explorer)/node/\(id)" }

    var body: some View {
        ZStack(alignment: .top) {
            Group {
                switch step {
                case .seat: page
                case .give: give
                case .done(let hash): done(hash)
                }
            }
            .transition(StepSlide.transition(forward))
            .id("\(step)")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(PanelMotion.page, value: step)
        .onChange(of: step) { _, s in
            switch s {
            case .seat: w.step = nil
            case .give: w.step = .init(title: String(localized: "Give seat #\(id)"), back: { forward = false; step = .seat })
            case .done: w.step = .init(title: String(localized: "Give seat #\(id)"), back: { w.popToRoot() })
            }
        }
        .task { record = try? await Ledger.seat(id) }
        .task(id: recipient) {
            exists = nil
            guard MLXSign.isWalletName(recipient), recipient != w.name else { return }
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            if let free = try? await Ledger.nameFree(recipient), !Task.isCancelled { exists = !free }
        }
        .onDisappear { if w.step != nil { w.step = nil } }
        .alert(Text("Give seat #\(id) to \(recipient)?"), isPresented: $asking) {
            Button("Cancel", role: .cancel) {}
            Button("Give Seat", role: .destructive) { send() }
        } message: {
            Text("You can't undo this. Only \(recipient) can give it back.")
        }
    }

    private var carriedLine: Text {
        guard let s = seat else { return Text(verbatim: Seats.name(tier)) }
        guard let by = s.carriedBy else { return Text("Waiting for a Mac") }
        if by == AppModel.shared.deviceID { return Text("Carried by this Mac · full speed") }
        let mac = w.companion?.macs.first { $0.pk == by }
        return Text("Carried by \(mac?.model ?? mac?.chip ?? String(localized: "another Mac")) · full speed")
    }

    private var page: some View {
        WalletScroll {
            let r = seat?.carriedPerHour ?? seat?.perHour ?? w.offers.first { $0.tier == tier }?.perHour
            ReviewHead(amount: r.map { WalletFmt.rate($0) } ?? "—", line: carriedLine)
            PanelList {
                if (w.account?.nodes ?? []).count == 1, let e = m.earning {
                    PanelRow(Text("Mined today"), value: Text(verbatim: "\(WalletFmt.short(Ledger.amount(e.today), token: "MLX")) MLX"))
                }
                if let d = seat?.lockDays ?? w.offers.first(where: { $0.tier == tier })?.lockDays {
                    PanelRow(Text("Mined MLX unlocks after"), value: Text("\(d) days"))
                }
                PanelRow(Text("Bought"), value: Text(verbatim: record?.ts.map { Date(timeIntervalSince1970: $0 / 1000).formatted(date: .abbreviated, time: .omitted) } ?? "—"), divider: false)
            }
            PanelList {
                PanelRow(Text("View on the Explorer"), external: true) { if let u = URL(string: link) { NSWorkspace.shared.open(u) } }
                PanelRow(Text("Copy Link"), action: { Clip.copy(link); w.say(String(localized: "Link copied")) }) {
                    Image(systemName: "doc.on.doc").font(.system(size: 11)).foregroundStyle(.tertiary)
                }
                PanelRow(Text("Give This Seat to Another Wallet…"), chevron: true, divider: false) { forward = true; step = .give }
            }
        }
    }

    private var give: some View {
        WalletScroll {
            FormField(Text("To"), placeholder: Text("name.mlx"), text: $to, error: toError)
            if exists == true, toError == nil {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold))
                    Text("Found \(recipient)").font(.system(size: 11))
                }
                .foregroundStyle(.green)
            }
            Text("The seat mines for \(to.isEmpty ? String(localized: "that wallet") : recipient) from the next hour. MLX you already mined stays in your wallet, locked until its date. The other wallet must have confirmed it isn't a US person.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let error { FormError(text: error) }
        } footer: {
            FormFooter(title: Text("Give Seat #\(id)"), disabled: exists != true || toError != nil, busy: busy) { asking = true }
        }
    }

    private func done(_ hash: String) -> some View {
        WalletScroll {
            DoneHead(title: String(localized: "Seat #\(id) is \(recipient)'s now"),
                     line: String(localized: "It mines for \(recipient) from the next hour. MLX this wallet already mined stays here."), id: hash)
        } footer: {
            DoneFooter(hash: hash, done: { w.popToRoot() })
        }
    }

    private func send() {
        busy = true
        error = nil
        Task {
            do {
                let rec = try await w.send(["type": .string("transfer_seat"), "id": .int(id), "to": .string(recipient)],
                                           reason: String(localized: "give seat #\(id) to \(recipient)", comment: "Touch ID prompt; completes the system's sentence “MLX Node is trying to …”"))
                forward = true
                step = .done(rec.hash)
            } catch {
                if !NativeWallet.cancelled(error) { self.error = error.localizedDescription }
            }
            busy = false
        }
    }
}
