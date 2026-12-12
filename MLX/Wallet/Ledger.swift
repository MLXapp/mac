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

        /// Level shares for this tier, as shown ("20%", "4%", "0.8%"): the same table as lib/chain/curve.ts REF_BPS.
        var rates: [String] { Self.rates(tier) }
        static func rates(_ tier: String?) -> [String] {
            let bps: [Int]
            switch tier { case "kol": bps = [2500, 500, 100]; case "strategic": bps = [3000, 600, 120]; default: bps = [2000, 400, 80] }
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
    struct SpotQuote: Decodable, Equatable {
        let side: String
        let tokenIn: String
        let tokenOut: String
        let amountIn: String
        let out: String
        let minOut: String
        let price: Double
        let error: String?
        var outAmount: Decimal { Ledger.amount(out) }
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
        var expires: Date { Date(timeIntervalSince1970: expiresAt / 1000) }
    }

    /// `us`: this request came from the United States (buying MLX and seats isn't offered there).
    struct AttestReply: Decodable { let attested: Bool?; let us: Bool? }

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
        let (data, res) = try await URLSession.shared.data(for: req)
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

    static func payInfo() async throws -> PayInfo { try await get("/api/pay") }
    static func invoice(_ id: String) async throws -> Invoice {
        struct R: Decodable { let invoice: Invoice }
        return try await get("/api/pay/\(id)", as: R.self).invoice
    }

    /// What this Mac tells the ledger about itself when it buys a seat (lib/chain/ledger.ts sanitizeDevice).
    static var device: Canon {
        .object(["class": .string("mac"), "chip": .string(String(SystemInfo.chip.filter { $0.isLetter || $0.isNumber || $0 == " " }.prefix(24))),
                 "appleSilicon": .bool(true), "memoryGB": .int(SystemInfo.memoryGB), "cores": .int(SystemInfo.cores)])
    }
}
