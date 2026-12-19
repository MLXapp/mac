import CryptoKit
import Foundation

/// mlx.app for the wallet built into MLX Node (0.12, plan "MLX Node as the hub", phases 2–4): public reads (account,
/// activity, live mining, prices, seats), signed reads (the companion API MLX.app on iPhone uses, x-mlx-auth) and the
/// ledger transactions the wallet sends, hashed and signed exactly like the web wallet (MLXKit `MLXSign`). Every
/// amount on the wire is a string of 6-decimal units.
enum Ledger {
    static var base = URL(string: "https://mlx.app")!
    static let explorer = "https://explorer.mlx.app"
    static let web = "https://wallet.mlx.app"
    static let trade = "https://trade.mlx.app"
    static let hlTreasury = "0xcd144676f8587b522616f74fb9b01ac4daf5f879"
    private static let hlApi = URL(string: "https://api.hyperliquid.xyz")!
    /// Direct sales cutover (B-36, lib/chain/curve.ts SALES_V1_LIVE = Date.UTC(2026, 11, 16, 15, 0) = 16 Dec 2026 15:00 UTC).
    static let salesV1Live = Date(timeIntervalSince1970: 1_797_433_200)
    /// True once the direct sales cutover has passed.
    static func salesLive(at now: Date = Date()) -> Bool { now >= salesV1Live }
    /// Days a wallet's own Mac must have worked to earn from its network (lib/chain/curve.ts REF_ACTIVE_DAYS).
    static let earnMacDays = 7

    enum Failure: LocalizedError {
        case server(String), status(Int)
        /// mlx.app said no with a reason code: "us" (451, from the United States), "attest" (428, not confirmed yet).
        case refused(String, code: String)
        var errorDescription: String? {
            switch self {
            case .server(let m), .refused(let m, _): return m
            case .status(let s): return String(localized: "mlx.app didn't answer (\(s)). Try again in a moment.")
            }
        }
        var code: String? { if case .refused(_, let c) = self { return c }; return nil }
    }

    // MARK: units

    /// "1234567" (6-decimal units) → 1.234567
    static func amount(_ units: String?) -> Decimal { (units.flatMap { Decimal(string: $0) } ?? 0) / 1_000_000 }
    /// 1.2345678 → "1234567" (rounded down), nil for anything not a positive amount.
    static func units(_ amount: Decimal) -> String? {
        guard amount > 0 else { return nil }
        var x = amount * 1_000_000, r = Decimal()
        NSDecimalRound(&r, &x, 0, .down)
        guard r > 0 else { return nil }
        return NSDecimalNumber(decimal: r).stringValue
    }
    /// What the user typed ("1,234.5", "0,5") as an amount; nil when it isn't one.
    static func parse(_ text: String) -> Decimal? {
        let t = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: text.contains(".") ? "" : ".")
            .replacingOccurrences(of: " ", with: "")
        guard !t.isEmpty, t.range(of: #"^\d*\.?\d*$"#, options: .regularExpression) != nil, let d = Decimal(string: t, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        return d
    }

    // MARK: wire types

    struct Lock: Decodable, Hashable {
        let amount: String
        let until: Double // ms
        let kind: String
        let node: Int?
        var mlx: Decimal { Ledger.amount(amount) }
        var date: Date { Date(timeIntervalSince1970: until / 1000) }
    }

    struct Device: Decodable, Hashable { let pk: String; let name: String?; let chip: String? }

    struct Account: Decodable, Equatable {
        let name: String
        let pk: String?
        let nonce: Int
        let bal: [String: String]?
        let locks: [Lock]?
        let nodes: [Int]?
        let devices: [Device]?
        let evm: String?
        let created: Double?

        func balance(_ token: String) -> Decimal { Ledger.amount(bal?[token]) }
        var usdc: Decimal { balance("USDC") }
        var usdt: Decimal { balance("USDT") }
        /// Unlocked MLX.
        var mlx: Decimal { balance("MLX") }
        func locked(at now: Date = Date()) -> Decimal { live(now).reduce(0) { $0 + $1.mlx } }
        func live(_ now: Date = Date()) -> [Lock] { (locks ?? []).filter { $0.date > now } }
        func nextUnlock(after now: Date = Date()) -> Lock? { live(now).min { $0.until < $1.until } }
        static func == (a: Account, b: Account) -> Bool { a.name == b.name && a.nonce == b.nonce && a.bal == b.bal && a.locks?.count == b.locks?.count && a.nodes == b.nodes }
    }

    struct TxItem: Decodable, Identifiable, Equatable {
        struct Inner: Decodable { let from: String; let ts: Double; let body: Body }
        struct Body: Decodable {
            let type: String
            let to: String?
            let token: String?
            let amount: String?
            let chain: String?
            let address: String?
            let tokenIn: String?
            let amountIn: String?
            let tier: String?
            let id: Int?
            let receive: String?
        }
        struct Effect: Decodable { let kind: String; let token: String?; let from: String?; let to: String?; let amount: String?; let note: String?; let node: Int? }
        let hash: String
        let status: String
        let error: String?
        let tx: Inner
        let effects: [Effect]?
        var id: String { hash }
        var date: Date { Date(timeIntervalSince1970: tx.ts / 1000) }
        static func == (a: TxItem, b: TxItem) -> Bool { a.hash == b.hash && a.status == b.status }
    }

    struct TxRecord: Decodable {
        let hash: String
        let status: String
        let error: String?
        let effects: [TxItem.Effect]?
    }

    /// A wallet's mining referrals (GET /api/referrals/<name>, 29 Oct 2026): tier, wallets invited per level, bonus
    /// settled today and still locked (base units).
    struct Referrals: Decodable, Equatable {
        let tier: String?
        let invitedBy: String?
        let levels: [Int]?
        let today: String?
        let locked: String?
        let earned: String?
        let live: Bool?
        /// Epoch 0: one of the first wallets, with no upstream.
        let epoch0: Bool?
        /// Your Network (mlx.app 15 Dec 2026): per level, people, mining now, the share it pays (percent; 0 = not paid
        /// yet) and what it gave today (base units). Five levels; levels 4 and 5 pay once the ledger's cutover is live.
        let network: [Level]?
        let paidLevels: Int?
        /// The share as it runs (mlx.app 15 Dec 2026, F-6): today settled + this hour so far (base units), its pace now
        /// (base units a second) and when it was read (ms).
        let todayLive: String?
        let rate: Double?
        let at: Double?
        /// Aggregate USDC earned from purchases in this wallet's network (B-36 direct sales cutover, GET /api/referrals/<name>).
        let sales: Sales?
        struct Sales: Decodable, Equatable {
            struct LevelAmount: Decodable, Equatable {
                let level: Int
                let amount: String
                var usdc: Decimal { Ledger.amount(amount) }
            }
            let total: String
            let released: String
            let held: String
            let waiting: String
            let confirm: String
            let confirmUntil: Double?
            let byLevel: [LevelAmount]?
            let people: [String: String]?
            let usConfirmed: Bool?

            var totalAmount: Decimal { Ledger.amount(total) }
            var releasedAmount: Decimal { Ledger.amount(released) }
            var heldAmount: Decimal { Ledger.amount(held) }
            var waitingAmount: Decimal { Ledger.amount(waiting) }
            var confirmAmount: Decimal { Ledger.amount(confirm) }
            var pendingAmount: Decimal { heldAmount + waitingAmount + confirmAmount }
            var confirmDate: Date? { confirmUntil.map { Date(timeIntervalSince1970: $0 / 1000) } }
            var needsConfirm: Bool { confirmAmount > 0 && usConfirmed != true }
            func levelAmount(_ level: Int) -> Decimal { byLevel?.first(where: { $0.level == level })?.usdc ?? 0 }
            func personAmount(_ name: String) -> Decimal { Ledger.amount(people?[name]) }
        }
        struct Level: Decodable, Equatable, Identifiable {
            let level: Int
            let people: Int
            let mining: Int
            let rate: Double
            let today: String
            let todayLive: String?
            var id: Int { level }
            /// Today with this hour's running share (falls back to the settled figure from an older mlx.app).
            var now: String { todayLive ?? today }
        }
        /// Today with this hour's running share.
        var todayNow: String? { todayLive ?? today }
        /// Everyone in the network, all levels.
        var people: Int { network.map { $0.reduce(0) { $0 + $1.people } } ?? (levels ?? []).reduce(0, +) }
        /// Mining now, all levels (0 from an older mlx.app).
        var miningNow: Int { (network ?? []).reduce(0) { $0 + $1.mining } }
        /// "20%", "10%", "0.8%".
        static func percent(_ v: Double) -> String {
            let f = NumberFormatter()
            f.numberStyle = .percent
            f.maximumFractionDigits = 1
            return f.string(from: NSNumber(value: v / 100)) ?? "\(v)%"
        }

        /// Level shares for this tier, as shown ("20%", "4%", "0.8%"): the same table as lib/chain/curve.ts REF_BPS.
        var rates: [String] { Self.rates(tier) }
        static func rates(_ tier: String?) -> [String] {
            let bps: [Int]
            // Five levels from 15 Dec 2026 12:00 UTC (REFERRALS_V3_AT); the network rows carry the live table when known.
            switch tier { case "kol": bps = [2500, 1000, 500, 200, 100]; case "strategic": bps = [3000, 1000, 500, 200, 100]; default: bps = [2000, 1000, 500, 200, 100] }
            return bps.map { b in
                let f = NumberFormatter()
                f.numberStyle = .percent
                f.maximumFractionDigits = 1
                return f.string(from: NSNumber(value: Double(b) / 10_000)) ?? "\(Double(b) / 100)%"
            }
        }
        func level(_ i: Int) -> Int { (levels ?? []).count > i ? levels![i] : 0 }
    }

    struct Mining: Decodable, Equatable {
        let at: Double
        let locked: String
        let pending: String
        let rate: Double // MLX a second while a Mac works
        let state: String // mining | paused | waiting | idle
        /// MLX mined today (UTC), base units: paid today + this day's unpaid hours, read in one go (mlx.app 15 Dec 2026).
        let today: String?
        var pendingMLX: Decimal { Ledger.amount(pending) }
        var lockedMLX: Decimal { Ledger.amount(locked) }
    }

    /// The token's market (GET /api/token): curve price, spot buy and sell prices, change.
    struct Token: Decodable, Equatable {
        struct Change: Decodable, Equatable { let d1: Double?; let d7: Double? }
        let price: Double
        let buyPrice: Double
        let sellPrice: Double
        let change: Change?
    }

    /// The wallet's seats and Macs (signed GET /api/companion/me), what MLX.app on iPhone sees.
    struct Companion: Decodable, Equatable {
        struct Seat: Decodable, Identifiable, Equatable {
            let id: Int
            let tier: String
            let name: String
            let perHour: Double?
            let lockDays: Int?
            let carriedBy: String?
            let carriedPerHour: Double?
            let latest: Bool?
        }
        struct Mac: Decodable, Identifiable, Equatable {
            struct Today: Decodable, Equatable { let jobs: Double?; let tokens: Double? }
            let pk: String
            let name: String
            let model: String?
            let chip: String
            let memoryGB: Double?
            let online: Bool
            let state: String
            let reason: String?
            let tps: Double?
            let today: Today?
            let perHour: Double?
            var id: String { pk }
            var running: Bool { online && state != "paused" && state != "off" }
        }
        let nodes: [Seat]
        let macs: [Mac]
    }

    /// A spot quote (GET /api/market/quote, the ledger's own maths): `out`/`minOut` in units, `error` when it'd refuse.
    /// From the direct sales cutover (B-36 L1-2) a buy also carries `pay`, `toNetwork`, `buys`, `mlx`, `counted` (6-decimal units).
    struct SpotQuote: Decodable, Equatable {
        let side: String
        let tokenIn: String
        let tokenOut: String
        let amountIn: String
        let out: String
        let minOut: String
        let price: Double
        let error: String?
        let pay: String?
        let toNetwork: String?
        let buys: String?
        let mlx: String?
        let counted: String?
        var outAmount: Decimal { Ledger.amount(out) }
        var payAmount: Decimal { Ledger.amount(pay ?? amountIn) }
        var toNetworkAmount: Decimal { Ledger.amount(toNetwork) }
        var buysAmount: Decimal { Ledger.amount(buys) }
        var countedAmount: Decimal { Ledger.amount(counted) }
        var hasSalesSplit: Bool { toNetworkAmount > 0 }
    }

    /// A wallet-paid seat split quote (GET /api/market/quote?side=seat&tier=...&account=..., B-36 L1-2):
    /// how much of the seat price is new money and splits between the network and the treasury (6-decimal units).
    struct SeatQuote: Decodable, Equatable {
        struct Plan: Decodable, Equatable {
            let usdc: String
            let usdt: String
            let mlx: String
            let mlxUsd: String
        }
        let tier: String
        let pay: String
        let toNetwork: String
        let buys: String
        let counted: String
        let plan: Plan?
        let sales: Bool?
        let error: String?
        var payAmount: Decimal { Ledger.amount(pay) }
        var toNetworkAmount: Decimal { Ledger.amount(toNetwork) }
        var buysAmount: Decimal { Ledger.amount(buys) }
        var countedAmount: Decimal { Ledger.amount(counted) }
        var hasSalesSplit: Bool { toNetworkAmount > 0 }
    }

    /// The seats on sale (GET /api/curve now.seats).
    struct SeatOffer: Decodable, Identifiable, Equatable {
        let tier: String
        let name: String
        let price: Double
        let perDay: Double
        let perHour: Double
        let lockDays: Int?
        var id: String { tier }
    }

    struct SeatRecord: Decodable, Equatable {
        let id: Int
        let owner: String
        let tier: String
        let ts: Double?
        let status: String?
    }

    // MARK: deposits (the checkout: app/api/pay)

    struct PayToken: Decodable, Hashable { let token: String; let label: String; let native: Bool; let decimals: Int? }
    struct PayNetwork: Decodable, Hashable, Identifiable { let chain: String; let name: String; let merchant: String; let tokens: [PayToken]; var id: String { chain } }
    struct PayInfo: Decodable, Equatable {
        struct Limits: Decodable, Equatable { let min: Double; let max: Double; let nativeMax: Double? }
        let enabled: Bool
        let ttlMin: Int
        let deposit: Limits
        let prices: [String: Double]?
        let networks: [PayNetwork]
    }
    struct Invoice: Decodable, Equatable {
        let id: String
        let chain: String
        let token: String
        let merchant: String
        let amount: String // exactly what to send, in the coin
        let usd: Double
        let url: String?
        let expiresAt: Double
        let status: String // pending, paid, expired
        let confirming: Bool?
        let credited: String?
        let receive: String?
        let mlx: String?
        let node: Int?
        /// The ledger transaction that credited it, once paid.
        let ledgerTx: String?
        var expires: Date { Date(timeIntervalSince1970: expiresAt / 1000) }
    }

    /// `us`: this request came from the United States (buying MLX and seats isn't offered there).
    struct AttestReply: Decodable { let attested: Bool?; let us: Bool? }

    // MARK: USDC Trading Account (trade.mlx.app / Hyperliquid)

    struct TradeStatus: Decodable, Equatable {
        struct Treasury: Decodable, Equatable {
            let address: String
            let reachable: Bool
            let payableNow: String?
            var payableAmount: Decimal { payableNow.flatMap { Decimal(string: $0) } ?? 0 }
        }
        struct Limits: Decodable, Equatable {
            let moveInMin: String?
            let moveInMax: String?
            var minUsd: Decimal { moveInMin.flatMap { Decimal(string: $0) } ?? 10 }
            var maxUsd: Decimal { moveInMax.flatMap { Decimal(string: $0) } ?? 2000 }
        }
        let pages: Bool?
        let open: Bool
        let inTest: Bool
        let mode: String // trade | view | blocked
        let reason: String?
        let linked: String?
        let treasury: Treasury?
        let limits: Limits?
    }

    struct HLPosition: Decodable, Equatable {
        let coin: String
        let szi: String
        let unrealizedPnl: String
    }

    struct HLAccount: Equatable {
        let value: Double
        let withdrawable: Double
        let used: Double
        let unrealizedPnl: Double
    }

    // MARK: transport

    private struct ErrorBody: Decodable { let error: String?; let code: String? }

    static func get<T: Decodable>(_ path: String, as: T.Type = T.self) async throws -> T {
        var req = URLRequest(url: URL(string: base.absoluteString + path)!)
        req.timeoutInterval = 20
        req.cachePolicy = .reloadIgnoringLocalCacheData
        return try await send(req)
    }

    static func send<T: Decodable>(_ req: URLRequest, as: T.Type = T.self) async throws -> T {
        var req = req
        req.setValue("MLXNode/\(SystemInfo.appVersion)", forHTTPHeaderField: "x-mlx-client")
        let sent = ContinuousClock.now
        let data: Data, res: URLResponse
        do {
            (data, res) = try await URLSession.shared.data(for: req)
        } catch {
            if NetPing.isNoAnswer(error) { NetPing.noAnswerAsync() }
            throw error
        }
        // mlx.app's own pages answer at once, so the wallet's reads are round trips for its last line too (F-17)
        if req.url?.host == base.host { NetPing.answeredAsync(since: sent) }
        let status = (res as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            if let e = try? JSONDecoder().decode(ErrorBody.self, from: data), let m = e.error {
                if let c = e.code, !c.isEmpty { throw Failure.refused(m, code: c) }
                if status == 451 { throw Failure.refused(m, code: "us") }
                throw Failure.server(m)
            }
            throw Failure.status(status)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private static func post<T: Decodable>(_ path: String, json: Data, as: T.Type = T.self) async throws -> T {
        var req = URLRequest(url: URL(string: base.absoluteString + path)!)
        req.httpMethod = "POST"
        req.timeoutInterval = 30
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.httpBody = json
        return try await send(req)
    }

    // MARK: reads

    private struct AccountReply: Decodable { let account: Account; let txs: [TxItem]? }
    private struct Stats: Decodable { let chain: String? }

    static func account(name: String) async throws -> Account { try await get("/api/account/\(name)", as: AccountReply.self).account }
    static func account(pk: String) async throws -> Account { try await get("/api/key/\(pk)", as: AccountReply.self).account }
    static func activity(name: String, count: Int = 40) async throws -> (Account, [TxItem]) {
        let r = try await get("/api/account/\(name)?txs=\(count)", as: AccountReply.self)
        return (r.account, r.txs ?? [])
    }
    static func mining(name: String) async throws -> Mining { try await get("/api/account/\(name)/mining") }
    static func referrals(name: String) async throws -> Referrals { try await get("/api/referrals/\(name)") }

    /// One level of the wallet's network (wallet-signed: only the wallet itself may read it).
    struct NetworkPage: Decodable, Equatable {
        struct Person: Decodable, Equatable, Identifiable {
            let name: String
            let invitedBy: String
            let joined: Double
            let state: String
            let lastMined: Double?
            let today: String
            let salesUsdc: String?
            var id: String { name }
            var salesAmount: Decimal { Ledger.amount(salesUsdc) }
        }
        let level: Int
        let people: Int
        let rows: [Person]
        let next: Int?
    }
    static func network(account: String, level: Int, chain: String, key: Curve25519.Signing.PrivateKey) async throws -> NetworkPage {
        try await signed("GET", "/api/referrals/\(account)/network?level=\(level)", body: nil, account: account, chain: chain, key: key)
    }

    /// One person in the wallet's network (F-7, wallet-signed): the share their mining pays and what it gave today
    /// (live) and all time, what they mined today, their seat, Macs and invites. Base units.
    struct Person: Decodable, Equatable {
        struct Seat: Decodable, Equatable { let id: Int; let tier: String; let name: String }
        let name: String
        let level: Int
        let share: Double
        let invitedBy: String?
        let joined: Double
        let state: String
        let lastMined: Double?
        let today: String
        let allTime: String
        let rate: Double
        let minedToday: String
        let seat: Seat?
        let seats: Int
        let macs: Int
        let macsMining: Int
        let invited: Int
        let at: Double
        let salesUsdc: String?
        var salesAmount: Decimal { Ledger.amount(salesUsdc) }
    }
    static func person(account: String, who: String, chain: String, key: Curve25519.Signing.PrivateKey) async throws -> Person {
        let q = who.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: ".-_"))) ?? who
        return try await signed("GET", "/api/referrals/\(account)/person?who=\(q)", body: nil, account: account, chain: chain, key: key)
    }
    static func token() async throws -> Token { try await get("/api/token") }
    static func chain() async -> String { (try? await get("/api/stats", as: Stats.self).chain) ?? "mlx-1" }

    static func seatOffers() async throws -> [SeatOffer] {
        struct Now: Decodable { let seats: [SeatOffer] }
        struct R: Decodable { let now: Now }
        return try await get("/api/curve", as: R.self).now.seats
    }
    static func seat(_ id: Int) async throws -> SeatRecord {
        struct R: Decodable { let node: SeatRecord }
        return try await get("/api/node/\(id)", as: R.self).node
    }

    /// Is this wallet name free? (404 for a name nobody has)
    static func nameFree(_ name: String) async throws -> Bool {
        var req = URLRequest(url: URL(string: base.absoluteString + "/api/account/\(name)")!)
        req.timeoutInterval = 15
        let (_, res) = try await URLSession.shared.data(for: req)
        switch (res as? HTTPURLResponse)?.statusCode ?? 0 {
        case 404: return true
        case 200: return false
        case let s: throw Failure.status(s)
        }
    }

    static func spotQuote(buy: Bool, units: String, account: String?) async throws -> SpotQuote {
        var path = "/api/market/quote?side=\(buy ? "buy" : "sell")&amount=\(units)"
        if let account { path += "&account=\(account)" }
        return try await get(path)
    }

    static func seatQuote(tier: String, account: String) async throws -> SeatQuote {
        let t = tier.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? tier
        let a = account.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? account
        return try await get("/api/market/quote?side=seat&tier=\(t)&account=\(a)")
    }

    // MARK: signed reads and requests (x-mlx-auth)

    static func signed<T: Decodable>(_ method: String, _ path: String, body: [String: Canon]?, account: String, chain: String,
                                     key: Curve25519.Signing.PrivateKey, as: T.Type = T.self) async throws -> T {
        let text = body.map { Canon.object($0).json } ?? ""
        let header = try MLXSign.authHeader(method: method, path: path, body: text, account: account, chain: chain, key: key)
        var req = URLRequest(url: URL(string: base.absoluteString + path)!)
        req.httpMethod = method
        req.timeoutInterval = 20
        req.setValue(header, forHTTPHeaderField: "x-mlx-auth")
        if body != nil {
            req.httpBody = Data(text.utf8)
            req.setValue("application/json", forHTTPHeaderField: "content-type")
        }
        return try await send(req)
    }

    static func companion(account: String, chain: String, key: Curve25519.Signing.PrivateKey) async throws -> Companion {
        try await signed("GET", "/api/companion/me", body: nil, account: account, chain: chain, key: key)
    }
    static func macCommand(_ action: String, device: String, account: String, chain: String, key: Curve25519.Signing.PrivateKey) async throws {
        struct OK: Decodable { let ok: Bool? }
        _ = try await signed("POST", "/api/companion/command", body: ["device": .string(device), "action": .string(action)], account: account, chain: chain, key: key, as: OK.self)
    }
    static func attestStatus(account: String, chain: String, key: Curve25519.Signing.PrivateKey) async throws -> AttestReply {
        try await signed("GET", "/api/attest", body: nil, account: account, chain: chain, key: key)
    }
    /// The not-a-US-person confirmation (lib/compliance/us.ts ATTEST_STATEMENT_V1); from the US mlx.app answers 451.
    static func attest(account: String, chain: String, key: Curve25519.Signing.PrivateKey) async throws -> AttestReply {
        try await signed("POST", "/api/attest", body: ["notUS": .bool(true), "statement": .string("us-v1"), "lang": .string(attestLanguage), "app": .string("node")],
                         account: account, chain: chain, key: key)
    }
    /// The statement as shown, in the language MLX Node shows it in (the site's `us.confirmCheck`); the record keeps
    /// the statement id (us-v1, whose English text is the binding one) and this language.
    static var attestText: String {
        String(localized: "I'm not a US person: not a citizen or resident of the United States or its territories, not there now, and not acting for a US person or company.")
    }
    /// The language the panel shows ("en", "de", "zh-Hans"…), recorded with the confirmation.
    static var attestLanguage: String { Bundle.main.preferredLocalizations.first ?? "en" }

    // MARK: transactions

    static func submit(_ json: String) async throws -> TxRecord {
        let rec: TxRecord = try await post("/api/tx", json: Data(json.utf8))
        if rec.status == "failed" { throw Failure.server(rec.error ?? String(localized: "The ledger refused it.")) }
        return rec
    }

    static func sendTx(_ body: [String: Canon], from account: String, nonce: Int, chain: String, key: Curve25519.Signing.PrivateKey) async throws -> TxRecord {
        let tx = try MLXSign.transaction(chain: chain, from: account, nonce: nonce, ts: Int64(Date().timeIntervalSince1970 * 1000), key: key, body: body)
        return try await submit(tx.json)
    }

    /// A deposit (or "receive from another network") checkout, credited to `account` as MLX or USDC. A native coin can
    /// be asked for in the coin (`coin`), else in dollars (`usd`).
    static func createDeposit(account: String, usd: Decimal?, coin: Decimal?, chain: String, token: String, receive: String) async throws -> Invoice {
        var body: [String: Any] = ["kind": "deposit", "account": account, "chain": chain, "token": token, "receive": receive,
                                   "device": ["class": "mac", "chip": SystemInfo.chip, "appleSilicon": true, "memoryGB": SystemInfo.memoryGB]]
        if let coin { body["coin"] = NSDecimalNumber(decimal: coin).doubleValue }
        body["usd"] = NSDecimalNumber(decimal: usd ?? 100).doubleValue
        struct R: Decodable { let invoice: Invoice }
        return try await post("/api/pay", json: try JSONSerialization.data(withJSONObject: body), as: R.self).invoice
    }

    /// A seat bought with crypto: the checkout for `tier`, minted to `account` once paid.
    static func createSeatCheckout(account: String, tier: String, chain: String, token: String) async throws -> Invoice {
        let body: [String: Any] = ["kind": "node", "tier": tier, "account": account, "chain": chain, "token": token,
                                   "device": ["class": "mac", "chip": SystemInfo.chip, "appleSilicon": true, "memoryGB": SystemInfo.memoryGB]]
        struct R: Decodable { let invoice: Invoice }
        return try await post("/api/pay", json: try JSONSerialization.data(withJSONObject: body), as: R.self).invoice
    }

    struct DirectDepositCredit: Decodable, Equatable, Identifiable {
        let chain: String
        let token: String
        let usdc: String
        let txHash: String
        let at: Double
        var id: String { "\(chain)-\(txHash)-\(at)" }
    }
    struct DirectDepositPendingBtc: Decodable, Equatable, Identifiable {
        let txHash: String
        let sats: String
        let btc: String
        var id: String { txHash }
    }
    struct DirectDepositInfo: Decodable, Equatable {
        let account: String
        let evm: String
        let solana: String
        let btc: String
        let minUsd: Double
        let history: [DirectDepositCredit]
    }
    struct DirectDepositCheck: Decodable, Equatable {
        let credited: [DirectDepositCredit]
        let pendingBtc: [DirectDepositPendingBtc]?
        let history: [DirectDepositCredit]?
    }

    static func directDepositAddresses(account: String) async throws -> DirectDepositInfo {
        let q = account.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? account
        return try await get("/api/wallet/deposit-address?account=\(q)")
    }
    static func checkDirectDeposits(account: String) async throws -> DirectDepositCheck {
        try await post("/api/wallet/deposit-address", json: try JSONSerialization.data(withJSONObject: ["account": account]))
    }

    static func payInfo() async throws -> PayInfo { try await get("/api/pay") }
    static func invoice(_ id: String) async throws -> Invoice {
        struct R: Decodable { let invoice: Invoice }
        return try await get("/api/pay/\(id)", as: R.self).invoice
    }

    /// The payer pasted the transaction ID of a transfer the checkout didn't pick up (POST /api/pay/<id>/claim,
    /// lib/pay/recover.ts claimByHash): "credited" or "review"; refusals come back as Failure.refused with the code
    /// notFound | used | mismatch | retry | busy.
    struct ClaimReply: Decodable { let status: String; let amount: String?; let token: String? }
    static func claim(invoice id: String, tx: String) async throws -> ClaimReply {
        try await post("/api/pay/\(id)/claim", json: try JSONSerialization.data(withJSONObject: ["tx": tx]))
    }

    /// What this Mac tells the ledger about itself when it buys a seat (lib/chain/ledger.ts sanitizeDevice).
    static var device: Canon {
        .object(["class": .string("mac"), "chip": .string(String(SystemInfo.chip.filter { $0.isLetter || $0.isNumber || $0 == " " }.prefix(24))),
                 "appleSilicon": .bool(true), "memoryGB": .int(SystemInfo.memoryGB), "cores": .int(SystemInfo.cores)])
    }

    // MARK: Trade API & Hyperliquid

    static func tradeStatus(for account: String) async throws -> TradeStatus {
        let q = account.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? account
        return try await get("/api/trade/status?for=\(q)")
    }

    static func attestTrade(account: String, chain: String, key: Curve25519.Signing.PrivateKey) async throws -> AttestReply {
        try await signed("POST", "/api/attest", body: ["notUS": .bool(true), "statement": .string("trade-v1"), "lang": .string(attestLanguage), "app": .string("node")],
                         account: account, chain: chain, key: key)
    }

    static func hlBridgeTreasury() async throws -> String {
        struct R: Decodable { let treasury: String? }
        let r: R = try await get("/api/bridge/hyperliquid")
        return (r.treasury ?? "").lowercased()
    }

    private struct HLClearinghouse: Decodable {
        struct Summary: Decodable { let accountValue: String; let totalMarginUsed: String }
        struct AssetPos: Decodable { let position: HLPosition }
        let marginSummary: Summary
        let withdrawable: String
        let assetPositions: [AssetPos]
    }

    private static func hlPost<T: Decodable>(_ path: String, body: Data, as: T.Type = T.self) async throws -> T {
        var req = URLRequest(url: hlApi.appendingPathComponent(path))
        req.httpMethod = "POST"
        req.timeoutInterval = 20
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.httpBody = body
        let (data, res) = try await URLSession.shared.data(for: req)
        let status = (res as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw Failure.server("Trading venue answered \(status). Try again in a minute.") }
        return try JSONDecoder().decode(T.self, from: data)
    }

    static func hlAccount(address: String) async throws -> HLAccount {
        func fetchDex(_ dex: String?) async throws -> HLClearinghouse {
            var payload: [String: Any] = ["type": "clearinghouseState", "user": address.lowercased()]
            if let dex { payload["dex"] = dex }
            return try await hlPost("info", body: try JSONSerialization.data(withJSONObject: payload))
        }
        async let main = fetchDex(nil)
        async let xyz = try? fetchDex("xyz")
        let s = try await main
        let d = await xyz
        let pos = s.assetPositions.map(\.position) + (d?.assetPositions.map(\.position) ?? [])
        let val = (Double(s.marginSummary.accountValue) ?? 0) + (d.flatMap { Double($0.marginSummary.accountValue) } ?? 0)
        let used = (Double(s.marginSummary.totalMarginUsed) ?? 0) + (d.flatMap { Double($0.marginSummary.totalMarginUsed) } ?? 0)
        let pnl = pos.reduce(0.0) { $0 + (Double($1.unrealizedPnl) ?? 0) }
        return HLAccount(value: val, withdrawable: Double(s.withdrawable) ?? 0, used: used, unrealizedPnl: pnl)
    }

    static func sendHlExchange(body: Data) async throws {
        struct Reply: Decodable { let status: String?; let response: String? }
        var req = URLRequest(url: hlApi.appendingPathComponent("exchange"))
        req.httpMethod = "POST"
        req.timeoutInterval = 20
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.httpBody = body
        let (data, res) = try await URLSession.shared.data(for: req)
        let status = (res as? HTTPURLResponse)?.statusCode ?? 0
        if let reply = try? JSONDecoder().decode(Reply.self, from: data), reply.status == "err" {
            throw Failure.server(reply.response ?? "Trading venue refused the move.")
        }
        guard (200..<300).contains(status) else { throw Failure.server("Trading venue answered \(status). Try again in a moment.") }
    }
}
