import Foundation

// What comes from outside the app (mlx.app's replies, commands from the owner's phone, links and clipboard text from
// the wallet page), made safe before the app acts on it. Pure: no UI, no network, so the tests build this file alone.

/// Numbers from mlx.app turned into whole numbers without ever trapping: `Int(1e300)` would crash MLX Node.
enum Safe {
    /// `v` rounded and clamped to `range`; nil when missing or not a number.
    static func int(_ v: Double?, in range: ClosedRange<Int>) -> Int? {
        guard let v, !v.isNaN else { return nil }
        let r = v.rounded()
        // compared as Doubles first, so only values strictly inside the range are converted
        if r <= Double(range.lowerBound) { return range.lowerBound }
        if r >= Double(range.upperBound) { return range.upperBound }
        return Int(r)
    }

    /// `v` as a whole number of at least 0 (base units, prices): never traps, 0 when it isn't a number.
    static func count(_ v: Double) -> Int { int(v, in: 0...Int.max) ?? 0 }
}

// MARK: commands from the owner's iPhone or iPad

/// New limits sent from MLX.app (`POST /api/companion/command`). Every field is optional and decoded on its own, so a
/// field in the wrong shape is ignored instead of failing the whole heartbeat reply.
struct RemoteLimits: Decodable, Equatable {
    var idleMinutes: Double? = nil
    var memoryPct: Double? = nil
    var hoursFrom: Double? = nil
    var hoursTo: Double? = nil
    var onlyOnAC: Bool? = nil
    var maxThermal: String? = nil
    var paused: Bool? = nil

    /// `base` with these limits on top, each clamped to what the panel itself allows.
    func applied(to base: Limits) -> Limits {
        var l = base
        if let v = Safe.int(idleMinutes, in: 0...60) { l.idleMinutes = v }
        if let v = Safe.int(memoryPct, in: 20...75) { l.memoryPct = v }
        if let v = Safe.int(hoursFrom, in: 0...24) { l.hoursFrom = v }
        if let v = Safe.int(hoursTo, in: 0...24) { l.hoursTo = v }
        if let v = onlyOnAC { l.onlyOnAC = v }
        if let v = maxThermal, ["fair", "serious"].contains(v) { l.maxThermal = v }
        if let v = paused { l.paused = v }
        return l.clamped()
    }
}

extension RemoteLimits {
    enum CodingKeys: String, CodingKey { case idleMinutes, memoryPct, hoursFrom, hoursTo, onlyOnAC, maxThermal, paused }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        idleMinutes = c.looseNumber(.idleMinutes)
        memoryPct = c.looseNumber(.memoryPct)
        hoursFrom = c.looseNumber(.hoursFrom)
        hoursTo = c.looseNumber(.hoursTo)
        onlyOnAC = (try? c.decodeIfPresent(Bool.self, forKey: .onlyOnAC)) ?? nil
        maxThermal = (try? c.decodeIfPresent(String.self, forKey: .maxThermal)) ?? nil
        paused = (try? c.decodeIfPresent(Bool.self, forKey: .paused)) ?? nil
    }
}

/// One command from the phone: pause, resume or limits. A command without an id or action is skipped (`LenientList`).
struct RemoteCommand: Decodable {
    let id: String
    let action: String
    let limits: RemoteLimits?

    init(id: String, action: String, limits: RemoteLimits? = nil) {
        self.id = id
        self.action = action
        self.limits = limits
    }

    enum CodingKeys: String, CodingKey { case id, action, limits }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        action = try c.decode(String.self, forKey: .action)
        limits = (try? c.decodeIfPresent(RemoteLimits.self, forKey: .limits)) ?? nil
    }
}

/// A JSON array whose elements that don't decode are skipped, so one bad element can't fail the reply around it.
struct LenientList<T: Decodable>: Decodable {
    let items: [T]

    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        var out: [T] = []
        while !c.isAtEnd {
            if let v = try? c.decode(T.self) {
                out.append(v)
            } else if (try? c.decode(Skip.self)) == nil {
                break  // can't step past it: stop rather than loop
            }
        }
        items = out
    }

    /// Takes any element without reading it (moves the container on by one).
    private struct Skip: Decodable { init(from decoder: Decoder) throws {} }
}

extension KeyedDecodingContainer {
    /// A finite number sent as a number or as a string; nil when missing, neither, or not finite.
    func looseNumber(_ key: Key) -> Double? {
        if let d = (try? decodeIfPresent(Double.self, forKey: key)) ?? nil { return d.isFinite ? d : nil }
        if let s = (try? decodeIfPresent(String.self, forKey: key)) ?? nil, let d = Double(s.trimmingCharacters(in: .whitespaces)), d.isFinite { return d }
        return nil
    }
}

// MARK: links from the wallet page

/// Where a link from the wallet panel may go.
enum LinkPolicy {
    /// What MLX Node hands to macOS: web pages, Mail, and the payment links the crypto checkout's "Open in wallet" makes
    /// (lib/pay: `solana:`, `ethereum:`, `bitcoin:`; the wallet app asks before paying). Nothing else: no `file:`, no
    /// other apps' schemes, no `mlx:` (MLX Node's own links are for MLX Harness, never for a web page).
    static let outsideSchemes: Set<String> = ["http", "https", "mailto", "solana", "ethereum", "bitcoin"]

    static func opensOutside(_ url: URL) -> Bool {
        guard let s = url.scheme?.lowercased(), outsideSchemes.contains(s) else { return false }
        if s == "http" || s == "https" { return !(url.host ?? "").isEmpty }
        return true
    }

    /// An mlx.app page: https on mlx.app or *.mlx.app, or the local test server `localHost` (any scheme of http/https).
    /// A `blob:` URL counts by the page that made it ("blob:https://wallet.mlx.app/<id>").
    static func isMLXPage(_ url: URL, localHost: String? = nil) -> Bool {
        let scheme = url.scheme?.lowercased()
        if scheme == "blob" {
            guard let inner = URL(string: String(url.absoluteString.dropFirst(5))), inner.scheme?.lowercased() != "blob" else { return false }
            return isMLXPage(inner, localHost: localHost)
        }
        guard scheme == "https" || scheme == "http", let h = url.host?.lowercased(), !h.isEmpty else { return false }
        if let l = localHost?.lowercased(), !l.isEmpty, h == l { return true }
        return scheme == "https" && (h == "mlx.app" || h.hasSuffix(".mlx.app"))
    }
}

// MARK: clipboard

enum Secret {
    /// Text that looks like a wallet recovery phrase (12 to 24 BIP-39 words: 3 to 8 lowercase letters each). Copied
    /// from the panel, it is kept off Universal Clipboard and clipboard histories and cleared after a minute.
    static func looksLikeRecoveryPhrase(_ text: String) -> Bool {
        let words = text.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" || $0 == "\r" })
        guard [12, 15, 18, 21, 24].contains(words.count) else { return false }
        return words.allSatisfy { w in (3...8).contains(w.count) && w.allSatisfy { $0 >= "a" && $0 <= "z" } }
    }
}

// MARK: who this Mac works for

/// The wallet this Mac works for changed without a connect started on this Mac (the panel shows it once, with the
/// time, so a takeover can't go unnoticed).
struct Relink: Codable, Equatable {
    let account: String
    let at: Date

    static let key = "relinked.v1"

    static func load(_ d: UserDefaults = .standard) -> Relink? {
        d.data(forKey: key).flatMap { try? JSONDecoder().decode(Relink.self, from: $0) }
    }

    func save(_ d: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { d.set(data, forKey: Relink.key) }
    }

    static func clear(_ d: UserDefaults = .standard) { d.removeObject(forKey: key) }

    /// What to do with the account mlx.app reports, given the one this Mac last knew (`known`, "" when none) and whether
    /// a connect started here is waiting for its wallet. `.notice` only for a change to another wallet nobody started
    /// here; the first account seen is recorded quietly, and a connect records its own.
    enum Decision: Equatable { case same, record, notice, leave }

    static func decide(reported: String?, known: String, connecting: Bool) -> Decision {
        guard let reported, !reported.isEmpty else { return .leave }  // unlinked: the panel already asks to connect
        if reported == known { return .same }
        if known.isEmpty { return .record }
        return connecting ? .leave : .notice
    }
}
