import AppKit
import CryptoKit
import Foundation
import SwiftUI
import UserNotifications

/// One of the MLX apps mlx.app's catalog lists (GET /api/apps, lib/apps/core.ts). Since 0.19 MLX Node reads only its own
/// entry (the rollout of its own updates); it no longer installs other apps.
struct CatalogApp: Codable, Identifiable, Equatable {
    let id: String
    let name: String
    let bundleId: String
    let team: String
    let fileNames: [String]
    let blurb: String
    let version: String?
    let minOS: String
    let size: Int?
    let sha256: String?
    let url: String?
    let notes: String
    /// available, new, beta or soon
    let status: String
    let rollout: Int
    let page: String
    let icon: String

    var installable: Bool { version != nil && url != nil && status != "soon" }
    var isNode: Bool { bundleId == UpdateKit.bundleID }
}

/// A line in MLX Node's notification centre: an announcement from mlx.app, an app update, wallet news, or a message sent
/// to this wallet from mlx.app (Admin → Push, 0.16), maybe with a gift to claim.
struct InboxItem: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case announcement, app, update, wallet, message }
    let id: String
    let kind: Kind
    let at: Date
    let title: String
    let body: String
    /// https link (opens in the browser).
    let link: String?
    /// A message's gift (MLX, USDC or a seat) and its claim state.
    var gift: MessageGift? = nil
    /// The message's id on mlx.app (what Claim sends).
    var msg: String? = nil
}

struct MessageGift: Codable, Equatable {
    /// MLX, USDC or seat
    let kind: String
    /// base units (6 decimals) for MLX and USDC
    let amount: String?
    let tier: String?
    /// Claim before this; nil = no deadline.
    let claimBy: Date?
    var claimed: Bool
}

/// MLX Node's notification centre and the two dots on the menu bar icon (0.11; since 0.19 without installing other
/// apps). Red: a newer MLX Node. Blue: something unread. Red wins when both apply. The catalog is still read for MLX
/// Node's own rollout.
@MainActor
final class Hub: ObservableObject {
    static let shared = Hub()

    @Published private(set) var apps: [CatalogApp] = Hub.loadCached()
    @Published private(set) var inbox: [InboxItem] = Hub.loadInbox()
    @Published private(set) var read: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "hub.read") ?? [])
    /// MLX Node updates itself while the panel is closed (Settings → General; on by default).
    @Published var autoUpdate: Bool = UserDefaults.standard.object(forKey: "hub.autoUpdate") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoUpdate, forKey: "hub.autoUpdate") }
    }
    /// Banners for MLX Node's updates / for announcements and mlx.app's messages (Settings → Notifications). Update
    /// banners are off on new installs since 0.18.3 (the notification centre still lists them).
    @Published var notifyApps: Bool = UserDefaults.standard.object(forKey: "hub.notifyApps") as? Bool ?? Hub.updateNoticesDefault {
        didSet { UserDefaults.standard.set(notifyApps, forKey: "hub.notifyApps") }
    }
    @Published var notifyNews: Bool = UserDefaults.standard.object(forKey: "hub.notifyNews") as? Bool ?? true {
        didSet { UserDefaults.standard.set(notifyNews, forKey: "hub.notifyNews") }
    }
    /// Update notices default (0.21, the owner's edit on the approved design): on for a Mac set up from 0.21 on; a Mac
    /// installed from 0.18.3 to 0.20 (which had them off) keeps that; older Macs had them on.
    static var updateNoticesDefault: Bool {
        guard Install.isNew else { return true }
        let d = UserDefaults.standard
        let setUp = !(d.string(forKey: "wallet") ?? "").isEmpty || d.data(forKey: "calibration") != nil
        return !setUp
    }
    /// This Mac's device key (the rollout is a stable choice per Mac and version).
    var device = ""
    /// MLX Node's own update (from the heartbeat): part of the red dot.
    var nodeUpdate = false { didSet { if nodeUpdate != oldValue { objectWillChange.send() } } }

    /// The newest message to this wallet the notification centre has (Admin → Push): the heartbeat's `msgRev`.
    private(set) var msgRev: Int = UserDefaults.standard.integer(forKey: "hub.msgRev")
    private var catalogRev: String? = UserDefaults.standard.string(forKey: "hub.catalogRev")
    private var inboxRev: Int = UserDefaults.standard.integer(forKey: "hub.inboxRev")
    private var lastFetch = Date.distantPast

    // MARK: what the dots read

    var nodeEntry: CatalogApp? { apps.first { $0.isNode } }
    var unread: Int { inbox.filter { !read.contains($0.id) }.count }

    var red: Bool { nodeUpdate }
    var blue: Bool { unread > 0 }

    // MARK: from the heartbeat

    /// The heartbeat carries the catalog's and the announcements' revisions; fetch only what moved (and the catalog at
    /// least every 6 hours, so a missed revision can't leave an update unseen).
    func hello(catalogRev rev: String?, inboxRev ir: Int?, seat: String?) {
        let stale = Date().timeIntervalSince(lastFetch) > 6 * 3600
        if let rev, rev != catalogRev || stale || apps.isEmpty {
            Task { await refreshCatalog(rev: rev) }
        } else if apps.isEmpty || stale {
            Task { await refreshCatalog(rev: nil) }
        }
        if let ir, ir != inboxRev {
            Task { await refreshInbox(seat: seat, rev: ir) }
        }
    }

    func refreshCatalog(rev: String?) async {
        struct Signed: Decodable { let payload: String; let sig: String; let key: String; let rev: String }
        let url = API.baseURL.appendingPathComponent("api/apps")
        guard let (data, resp) = try? await Hub.session.data(from: url), (resp as? HTTPURLResponse)?.statusCode == 200,
              let s = try? JSONDecoder().decode(Signed.self, from: data) else { return }
        // the sequencer key this Mac's ledger witness pinned, if it has; otherwise the key sent along (still a check the
        // payload arrived whole)
        let pinned = UserDefaults.standard.string(forKey: "witness.sequencer")
        guard Hub.verify(payload: s.payload, sig: s.sig, key: pinned ?? s.key) else { return }
        guard let list = try? JSONDecoder().decode([CatalogApp].self, from: Data(s.payload.utf8)) else { return }
        lastFetch = Date()
        withAnimation(.smooth(duration: 0.35)) { apps = list }
        catalogRev = s.rev
        UserDefaults.standard.set(s.rev, forKey: "hub.catalogRev")
        UserDefaults.standard.set(Data(s.payload.utf8), forKey: "hub.catalog")
    }

    func refreshInbox(seat: String?, rev: Int) async {
        struct Page: Decodable {
            struct Item: Decodable { let id: String; let at: Double; let title: String; let body: String; let link: String? }
            let items: [Item]
        }
        var c = URLComponents(url: API.baseURL.appendingPathComponent("api/inbox"), resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "app", value: SystemInfo.appVersion)] + (seat.map { [URLQueryItem(name: "seat", value: $0)] } ?? [])
        guard let url = c.url, let (data, resp) = try? await Hub.session.data(from: url), (resp as? HTTPURLResponse)?.statusCode == 200,
              let page = try? JSONDecoder().decode(Page.self, from: data) else { return }
        let first = UserDefaults.standard.object(forKey: "hub.inboxRev") == nil
        inboxRev = rev
        UserDefaults.standard.set(rev, forKey: "hub.inboxRev")
        let known = Set(inbox.map(\.id))
        let fresh = page.items.filter { !known.contains("a-\($0.id)") }
        // announcements taken down leave the list; local items (updates, wallet) stay
        let live = Set(page.items.map { "a-\($0.id)" })
        var list = inbox.filter { $0.kind != .announcement || live.contains($0.id) }
        for i in fresh {
            list.append(InboxItem(id: "a-\(i.id)", kind: .announcement, at: Date(timeIntervalSince1970: i.at / 1000), title: i.title, body: i.body, link: i.link))
        }
        setInbox(list)
        // the first look on a fresh install only remembers what's there (no banner for old news)
        if !first, notifyNews {
            for i in fresh.prefix(3) { banner(id: "a-\(i.id)", title: i.title, body: i.body) }
        }
    }

    // MARK: messages from mlx.app (Admin → Push)

    /// The wallet's messages, newest state wins (a claim made elsewhere shows as claimed); a banner for each new one.
    func setMessages(_ items: [WalletMessage], rev: Int) {
        let first = UserDefaults.standard.object(forKey: "hub.msgRev") == nil
        msgRev = rev
        UserDefaults.standard.set(rev, forKey: "hub.msgRev")
        var list = inbox
        var fresh: [InboxItem] = []
        for m in items {
            let id = "m-\(m.id)"
            let gift = m.gift.map { g in
                MessageGift(kind: g.kind, amount: g.amount, tier: g.tier, claimBy: m.claimBy.map { Date(timeIntervalSince1970: $0 / 1000) }, claimed: m.claimed != nil)
            }
            let item = InboxItem(id: id, kind: .message, at: Date(timeIntervalSince1970: m.at / 1000), title: String(m.title.prefix(120)), body: String(m.body.prefix(800)), link: nil, gift: gift, msg: m.id)
            if let i = list.firstIndex(where: { $0.id == id }) {
                list[i] = item
            } else {
                list.append(item)
                fresh.append(item)
            }
        }
        setInbox(list)
        // the first look after updating only shows banners for messages from the last day
        // a banner when News from MLX is on (the notification centre lists every message either way)
        for i in fresh.prefix(3) where notifyNews && (!first || Date().timeIntervalSince(i.at) < 86_400) {
            let what = i.gift.map { "🎁 " + Hub.giftTitle($0) } ?? ""
            banner(id: i.id, title: i.title, body: [i.body, what].filter { !$0.isEmpty }.joined(separator: "\n"))
        }
    }

    func markClaimed(_ msgId: String) {
        let list = inbox.map { item -> InboxItem in
            guard item.msg == msgId, var g = item.gift else { return item }
            g.claimed = true
            var next = item
            next.gift = g
            return next
        }
        setInbox(list)
    }

    /// "25 MLX", "10.5 USDC", "Core seat".
    static func giftTitle(_ g: MessageGift) -> String {
        if g.kind == "seat" { return String(localized: "\(Seats.name(g.tier ?? "S")) seat") }
        let n = (Double(g.amount ?? "0") ?? 0) / 1_000_000
        return "\(n.formatted(.number.precision(.fractionLength(0...6)))) \(g.kind)"
    }

    // MARK: notification centre

    func post(_ item: InboxItem, banner show: Bool) {
        guard !inbox.contains(where: { $0.id == item.id }) else { return }
        setInbox(inbox + [item])
        if show { banner(id: item.id, title: item.title, body: item.body) }
    }

    func markRead(_ ids: [String]) {
        let next = read.union(ids)
        guard next != read else { return }
        read = next
        UserDefaults.standard.set(Array(next.suffix(500)), forKey: "hub.read")
    }

    func markAllRead() { markRead(inbox.map(\.id)) }

    func remove(_ item: InboxItem) { setInbox(inbox.filter { $0.id != item.id }) }

    private func setInbox(_ list: [InboxItem]) {
        let sorted = Array(list.sorted { $0.at > $1.at }.prefix(100))
        withAnimation(.smooth(duration: 0.3)) { inbox = sorted }
        if let d = try? JSONEncoder().encode(sorted) { UserDefaults.standard.set(d, forKey: "hub.inbox") }
    }

    private func banner(id: String, title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = ["inbox": id]
        let center = UNUserNotificationCenter.current()
        Task {
            let settings = await center.notificationSettings()
            if settings.authorizationStatus == .notDetermined {
                _ = try? await center.requestAuthorization(options: [.alert, .sound])
            }
            try? await center.add(UNNotificationRequest(identifier: "hub-\(id)", content: content, trigger: nil))
        }
    }

    // MARK: helpers

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 20
        c.httpAdditionalHeaders = ["User-Agent": "MLX-Mac/\(SystemInfo.appVersion) (\(SystemInfo.os))"]
        return URLSession(configuration: c)
    }()

    private static func loadCached() -> [CatalogApp] {
        guard let d = UserDefaults.standard.data(forKey: "hub.catalog") else { return [] }
        return (try? JSONDecoder().decode([CatalogApp].self, from: d)) ?? []
    }

    private static func loadInbox() -> [InboxItem] {
        guard let d = UserDefaults.standard.data(forKey: "hub.inbox") else { return [] }
        return (try? JSONDecoder().decode([InboxItem].self, from: d)) ?? []
    }

    /// The sequencer's Ed25519 signature over sha256("mlx-apps-v1\n" + payload) (lib/apps/core.ts catalogMessage).
    nonisolated static func verify(payload: String, sig: String, key: String) -> Bool {
        guard let k = Data(hexString: key), let pk = try? Curve25519.Signing.PublicKey(rawRepresentation: k), let s = Data(hexString: sig) else { return false }
        let digest = Data(SHA256.hash(data: Data(("mlx-apps-v1\n" + payload).utf8)))
        return pk.isValidSignature(s, for: digest)
    }

    /// The same stable rollout choice as lib/apps/core.ts inRollout: sha256("app:version:device"), first two bytes, mod 100.
    nonisolated static func inRollout(device: String, app: String, version: String, pct: Int) -> Bool {
        if pct >= 100 { return true }
        if pct <= 0 { return false }
        let h = Array(SHA256.hash(data: Data("\(app):\(version):\(device)".utf8)))
        return (Int(h[0]) << 8 | Int(h[1])) % 100 < pct
    }
}
