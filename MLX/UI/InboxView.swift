import AppKit
import SwiftUI

/// The notification centre (0.11): updates, new apps, announcements from mlx.app and wallet news, newest first.
/// Unread items are marked with a blue dot; opening the page marks what's on screen read after a moment.
struct InboxPanel: View {
    @EnvironmentObject var m: AppModel
    @ObservedObject private var hub = Hub.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SubHeader(title: "Notifications")
                if hub.unread > 0 {
                    Button("Mark all read") { hub.markAllRead() }.buttonStyle(.link).font(.callout)
                }
            }
            if hub.inbox.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "bell").font(.system(size: 28)).foregroundStyle(.tertiary)
                    Text("Nothing yet").font(.headline)
                    Text("Updates, new apps and news from your wallet show up here.")
                        .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(sections, id: \.id) { s in
                            Text(s.title).font(.callout.weight(.semibold)).foregroundStyle(.secondary)
                                .padding(.top, 8).padding(.horizontal, 4)
                            ForEach(s.items) { item in
                                Group {
                                    if item.kind == .message {
                                        MessageRow(item: item, unread: !hub.read.contains(item.id))
                                    } else {
                                        InboxRow(item: item, unread: !hub.read.contains(item.id)) { open(item) }
                                    }
                                }
                                .contextMenu {
                                    Button("Mark as read") { hub.markRead([item.id]) }
                                    Button("Remove") { hub.remove(item) }
                                }
                            }
                        }
                    }
                    .padding(.bottom, 4)
                    .scrollGutter()
                }
                .frame(maxHeight: 520)
                .scrollerInMargin()
            }
        }
        .padding(16)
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

private struct InboxRow: View {
    let item: InboxItem
    let unread: Bool
    let action: () -> Void
    @State private var hover = false

    private var icon: (String, Color) {
        switch item.kind {
        case .update: return ("arrow.down.circle.fill", .red)
        case .app: return ("sparkles", .blue)
        case .announcement: return ("megaphone.fill", .blue)
        case .wallet: return ("wallet.pass.fill", BrandMark.orange)
        case .message: return ("envelope.fill", BrandMark.orange)
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: icon.0)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(icon.1)
                    .frame(width: 32, height: 32)
                    .background(icon.1.opacity(0.12), in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(item.title).font(.body.weight(unread ? .semibold : .regular)).lineLimit(2)
                        Spacer(minLength: 6)
                        Text(item.at.formatted(.relative(presentation: .named))).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    }
                    if !item.body.isEmpty {
                        Text(item.body).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).lineLimit(4)
                    }
                }
                Circle().fill(Color.blue).frame(width: 8, height: 8).padding(.top, 6).opacity(unread ? 1 : 0)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(hover ? Color.primary.opacity(0.06) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
        .animation(.smooth(duration: 0.3), value: unread)
    }
}


/// A message from mlx.app to this wallet (Admin → Push, 0.16): its text with working links (they open in the default
/// browser), and its gift with Claim and the time left to claim it.
private struct MessageRow: View {
    let item: InboxItem
    let unread: Bool
    @EnvironmentObject var m: AppModel
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: item.gift == nil ? "envelope.fill" : "gift.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(BrandMark.orange)
                .frame(width: 32, height: 32)
                .background(BrandMark.orange.opacity(0.12), in: Circle())
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(item.title).font(.body.weight(unread ? .semibold : .regular)).lineLimit(2)
                    Spacer(minLength: 6)
                    Text(item.at.formatted(.relative(presentation: .named))).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
                if !item.body.isEmpty {
                    Text(Linkify.attributed(item.body))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .tint(.accentColor)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                if let g = item.gift, let id = item.msg {
                    gift(g, id: id)
                }
                if let error {
                    Text(error).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity)
                }
            }
            Circle().fill(Color.blue).frame(width: 8, height: 8).padding(.top, 6).opacity(unread ? 1 : 0)
        }
        .padding(10)
        .environment(\.openURL, OpenURLAction { url in
            if let s = url.scheme?.lowercased(), s == "https" || s == "http" { NSWorkspace.shared.open(url) }
            return .handled
        })
        .animation(.smooth(duration: 0.3), value: item.gift)
        .animation(.smooth(duration: 0.3), value: error)
    }

    @ViewBuilder
    private func gift(_ g: MessageGift, id: String) -> some View {
        HStack(spacing: 10) {
            Text(Hub.giftTitle(g)).font(.body.weight(.semibold)).monospacedDigit()
            Spacer(minLength: 6)
            if g.claimed {
                Label("Claimed", systemImage: "checkmark.circle.fill").font(.callout.weight(.semibold)).foregroundStyle(.green)
                    .transition(.opacity)
            } else {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    let left = g.claimBy.map { $0.timeIntervalSince(ctx.date) }
                    if let left, left <= 0 {
                        Text("Expired").font(.callout).foregroundStyle(.secondary)
                    } else {
                        HStack(spacing: 10) {
                            if let left {
                                Text("Claim within \(Linkify.countdown(left))").font(.callout).monospacedDigit().foregroundStyle(.secondary)
                            }
                            Button {
                                claim(id)
                            } label: {
                                HStack(spacing: 6) {
                                    if busy { ProgressView().controlSize(.small) }
                                    if busy { Text("Claiming…") } else { Text("Claim") }
                                }
                            }
                            .prominentStyle().tint(BrandMark.orange)
                            .disabled(busy)
                        }
                    }
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(BrandMark.orange.opacity(0.08)))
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
