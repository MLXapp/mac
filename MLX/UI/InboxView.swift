import AppKit
import SwiftUI

/// Alerts (0.11; the 0.21 look in 0.21.2, board Alerts): updates, announcements, gifts and wallet news, Today and
/// Earlier, newest first. Unread lines are bold; opening the page marks what's on screen read after a moment.
struct InboxPanel: View {
    @EnvironmentObject var m: AppModel
    @ObservedObject private var hub = Hub.shared

    var body: some View {
        PanelPage {
            PageHeader(Text("Alerts")) {
                if hub.unread > 0 { SoftButton(title: Text("Mark All Read")) { hub.markAllRead() } }
            }
        } content: {
            if hub.inbox.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "bell").font(.system(size: 30)).foregroundStyle(.secondary)
                    Text("Nothing yet").font(.system(size: 17, weight: .semibold))
                    Text("Updates and news from your wallet show up here.").font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 40)
            } else {
                ForEach(sections, id: \.id) { s in
                    GroupLabel(Text(s.title))
                    PanelList {
                        ForEach(Array(s.items.enumerated()), id: \.element.id) { i, item in
                            let divider = i < s.items.count - 1
                            Group {
                                if item.kind == .message {
                                    MessageRow(item: item, unread: !hub.read.contains(item.id), divider: divider)
                                } else {
                                    InboxRow(item: item, unread: !hub.read.contains(item.id), divider: divider) { open(item) }
                                }
                            }
                            .contextMenu {
                                Button("Mark as Read") { hub.markRead([item.id]) }
                                Button("Remove") { hub.remove(item) }
                            }
                        }
                    }
                }
            }
        } footer: {
            if hub.inbox.isEmpty {
                SoftButton(title: Text("Notification Settings…")) {
                    UserDefaults.standard.set("general", forKey: "settings.tab.v2")
                    m.go(.settings)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .animation(.smooth(duration: 0.3), value: hub.inbox)
        .task {
            // what's on screen counts as seen once the page has been open a moment
            try? await Task.sleep(for: .seconds(1.5))
            hub.markRead(hub.inbox.prefix(8).map(\.id))
        }
    }

    private struct Section { let id: Int; let title: LocalizedStringKey; let items: [InboxItem] }

    private var sections: [Section] {
        let cal = Calendar.current
        let today = hub.inbox.filter { cal.isDateInToday($0.at) }
        let earlier = hub.inbox.filter { !cal.isDateInToday($0.at) }
        return [Section(id: 0, title: "Today", items: today), Section(id: 1, title: "Earlier", items: earlier)].filter { !$0.items.isEmpty }
    }

    private func open(_ item: InboxItem) {
        hub.markRead([item.id])
        guard let link = item.link else { return }
        if let u = URL(string: link), u.scheme == "https" {
            NSWorkspace.shared.open(u)
        }
    }
}

/// "09:41" today, "2 Dec" before.
enum AlertTime {
    static func text(_ d: Date) -> String {
        Calendar.current.isDateInToday(d) ? d.formatted(date: .omitted, time: .shortened) : d.formatted(.dateTime.day().month(.abbreviated))
    }
}

private struct InboxRow: View {
    let item: InboxItem
    let unread: Bool
    var divider = true
    let action: () -> Void
    @EnvironmentObject var m: AppModel
    @ObservedObject private var updater = AppModel.shared.updater

    private var icon: String {
        switch item.kind {
        case .update: return "arrow.down.circle"
        case .app: return "sparkles"
        case .announcement: return "megaphone"
        case .wallet: return "wallet.pass"
        case .message: return "envelope"
        }
    }
    /// An update notice for a version that's still newer than this one gets its Update button.
    private var canUpdate: Bool { item.kind == .update && m.updateAvailable }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            ZStack {
                if canUpdate && unread {
                    Circle().fill(Color.red).frame(width: 7, height: 7)
                } else {
                    Image(systemName: icon).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                }
            }
            .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).font(.system(size: 13, weight: unread ? .semibold : .regular)).lineLimit(2)
                Text(item.body.isEmpty ? AlertTime.text(item.at) : item.body).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 6)
            if canUpdate {
                switch updater.state {
                case .idle:
                    Button("Update") { updater.update(to: m.latest?.version ?? "", size: m.latest?.size, model: m) }
                        .buttonStyle(.borderedProminent).controlSize(.small)
                case .failed:
                    Button("Try Again") { updater.update(to: m.latest?.version ?? "", size: m.latest?.size, model: m) }.controlSize(.small)
                default:
                    ProgressView().controlSize(.small)
                }
            }
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .hoverFill()
        .onTapGesture(perform: action)
        .overlay(alignment: .bottom) { if divider { Divider().opacity(0.7) } }
        .animation(.smooth(duration: 0.3), value: unread)
    }
}

/// A message from mlx.app to this wallet (Admin → Push, 0.16): its text with working links (they open in the default
/// browser), and its gift with Claim and the time left to claim it.
private struct MessageRow: View {
    let item: InboxItem
    let unread: Bool
    var divider = true
    @EnvironmentObject var m: AppModel
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: item.gift == nil ? "envelope" : "gift").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.accentColor)
                .frame(width: 16).padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(item.gift.map { "\(item.title): \(Hub.giftTitle($0))" } ?? item.title)
                        .font(.system(size: 13, weight: unread ? .semibold : .regular)).lineLimit(2)
                    Spacer(minLength: 6)
                    if let g = item.gift, let id = item.msg { claimButton(g, id: id) }
                }
                if let g = item.gift, !g.claimed {
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        let left = g.claimBy.map { $0.timeIntervalSince(ctx.date) }
                        if let left, left <= 0 { Text("Expired").font(.system(size: 11)).foregroundStyle(.secondary) }
                        else if let left { Text("Claim within \(Self.hours(left))").font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary) }
                    }
                } else if item.gift?.claimed == true {
                    Text("Claimed").font(.system(size: 11)).foregroundStyle(.green)
                }
                if !item.body.isEmpty {
                    Text(Linkify.attributed(item.body))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .tint(.accentColor)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                if item.gift == nil {
                    Text(AlertTime.text(item.at)).font(.system(size: 11)).foregroundStyle(.tertiary)
                }
                if let error {
                    Text(error).font(.system(size: 11)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity)
                }
            }
        }
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) { if divider { Divider().opacity(0.7) } }
        .environment(\.openURL, OpenURLAction { url in
            if let s = url.scheme?.lowercased(), s == "https" || s == "http" { NSWorkspace.shared.open(url) }
            return .handled
        })
        .animation(.smooth(duration: 0.3), value: item.gift)
        .animation(.smooth(duration: 0.3), value: error)
    }

    /// "47:12:09": hours run on past a day (Admin types claim deadlines as hh:mm:ss).
    static func hours(_ seconds: TimeInterval) -> String {
        let t = max(0, Int(seconds))
        return String(format: "%02d:%02d:%02d", t / 3600, (t / 60) % 60, t % 60)
    }

    @ViewBuilder
    private func claimButton(_ g: MessageGift, id: String) -> some View {
        if !g.claimed, (g.claimBy.map { $0 > Date() } ?? true) {
            Button {
                claim(id)
            } label: {
                HStack(spacing: 6) {
                    if busy { ProgressView().controlSize(.mini) }
                    Text(busy ? "Claiming…" : "Claim")
                }
            }
            .controlSize(.small)
            .disabled(busy)
        }
    }

    private func claim(_ id: String) {
        guard !busy else { return }
        busy = true
        error = nil
        Task {
            do {
                try await m.claimGift(id)
            } catch {
                self.error = (error as? API.Failure)?.message ?? error.localizedDescription
            }
            busy = false
        }
    }
}

/// Links in a message, made tappable: "www.t.me/MLXcommunity" and "https://mlx.app/nodes" both open in the browser.
enum Linkify {
    static func attributed(_ text: String) -> AttributedString {
        var out = AttributedString(text)
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return out }
        let ns = text as NSString
        for match in detector.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            guard var url = match.url, let r = Range(match.range, in: text), let ar = Range(r, in: out) else { continue }
            guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { continue }
            if scheme == "http", var c = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                c.scheme = "https"
                url = c.url ?? url
            }
            out[ar].link = url
        }
        return out
    }

    /// Seconds → "dd:hh:mm:ss".
    static func countdown(_ seconds: TimeInterval) -> String {
        let t = max(0, Int(seconds))
        return String(format: "%02d:%02d:%02d:%02d", t / 86400, (t / 3600) % 24, (t / 60) % 60, t % 60)
    }
}
