import SwiftUI

/// Settings (0.11): six tabs across the top, like a Mac's own Settings window, so each one stays short and readable:
/// General, Node (when MLX Node may work, this Mac, the ledger witness), Wallet, Notifications, Help (0.19: no Apps tab).
struct SettingsPanel: View {
    @EnvironmentObject var m: AppModel
    @AppStorage("settings.tab") private var tab: Tab = .node

    enum Tab: String, CaseIterable, Identifiable {
        case general, node, wallet, notifications, help
        var id: String { rawValue }
        var title: LocalizedStringKey {
            switch self {
            case .general: return "General"
            case .node: return "Node"
            case .wallet: return "Wallet"
            case .notifications: return "Alerts"
            case .help: return "Help"
            }
        }
        var icon: String {
            switch self {
            case .general: return "gearshape"
            case .node: return "cpu"
            case .wallet: return "wallet.pass"
            case .notifications: return "bell.badge"
            case .help: return "questionmark.circle"
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SubHeader(title: "Settings")
            TabStrip(tab: $tab)
            ScrollView {
                Group {
                    switch tab {
                    case .general: GeneralTab()
                    case .node: NodeTab()
                    case .wallet: WalletTab()
                    case .notifications: NotificationsTab()
                    case .help: HelpTab()
                    }
                }
                .id(tab)
                .transition(.opacity)
                .padding(.bottom, 4)
                .scrollGutter()
            }
            .frame(maxHeight: 480)
            .scrollerInMargin()
            .animation(.smooth(duration: 0.3), value: tab)
        }
        .padding(16)
    }
}

/// The tab strip: an icon over a short name, the chosen tab tinted. Every target is 56 × 48 pt.
private struct TabStrip: View {
    @Binding var tab: SettingsPanel.Tab
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 2) {
            ForEach(SettingsPanel.Tab.allCases) { t in
                Button {
                    withAnimation(.smooth(duration: 0.3)) { tab = t }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: t.icon).font(.system(size: 16, weight: .medium)).frame(height: 20)
                        Text(t.title).font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(tab == t ? Color.accentColor : .secondary)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background {
                        if tab == t {
                            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.accentColor.opacity(0.12))
                                .matchedGeometryEffect(id: "tab", in: ns)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(t.title)
                .accessibilityAddTraits(tab == t ? .isSelected : [])
            }
        }
        .padding(3)
        .glassTrack(cornerRadius: 12)
    }
}

// MARK: - the tabs

private struct GeneralTab: View {
    @EnvironmentObject var m: AppModel
    @ObservedObject private var hub = Hub.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsGroup("Startup") {
                Toggle(isOn: Binding(get: { m.launchAtLogin }, set: { m.launchAtLogin = $0 })) {
                    SettingsLabel("Open MLX Node when you log in", "It starts in the menu bar, ready to work when you let it.")
                }
                .toggleStyle(.switch)
            }
            SettingsGroup("Updates") {
                Toggle(isOn: $hub.autoUpdate) {
                    SettingsLabel("Update automatically", "MLX Node installs a new version on its own while the panel is closed.")
                }
                .toggleStyle(.switch)
            }
            SettingsGroup("Look") {
                SettingsLabel("Follows your Mac", "Light or dark, with the system's appearance and accent colour.")
            }
            SettingsGroup("About") {
                InfoRow("Version", SystemInfo.appVersion)
                InfoRow("This Mac", SystemInfo.name)
            }
            Button(role: .destructive) { NSApp.terminate(nil) } label: {
                Label("Quit MLX Node", systemImage: "power").frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .keyboardShortcut("q")
        }
    }
}

private struct NodeTab: View {
    @EnvironmentObject var m: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsGroup("When MLX Node may work") { LimitsForm() }
            SettingsGroup("This Mac") {
                InfoRow("Chip", "Apple \(SystemInfo.chip)")
                InfoRow("Memory", String(localized: "\(SystemInfo.memoryGB) GB"))
                InfoRow("System", SystemInfo.os)
                InfoRow("Key", m.key?.kind.rawValue ?? "–")
                InfoRow("Device ID", m.deviceID.isEmpty ? "–" : String(m.deviceID.prefix(8)) + "…" + String(m.deviceID.suffix(6)), mono: true)
                if let c = m.calibration { InfoRow("Speed", String(localized: "\(Int(c.tokPerSec.rounded())) tok/s")) }
                Button(m.calibration == nil ? "Measure this Mac" : "Measure again") { Task { _ = await m.calibrate() } }
            }
            SettingsGroup("Ledger witness") { WitnessRows() }
        }
    }
}

private struct WalletTab: View {
    @EnvironmentObject var m: AppModel
    @ObservedObject private var w = NativeWallet.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsGroup("Wallet") {
                HStack(spacing: 10) {
                    if let n = w.name { WalletAvatar(name: n, size: 30) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(w.name == nil ? "No wallet on this Mac yet" : "On this Mac").font(.callout).foregroundStyle(.secondary)
                        (w.name.map { Text($0) } ?? Text("Create one or sign in")).font(.body.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    Button(w.name == nil ? "Set up" : "Open") { m.openWallet(returnTo: .settings) }
                }
                if w.name != nil {
                    LinkRow("Wallet settings", "Your 24 words, passkey, Macs, removing it from this Mac") { m.openWallet(returnTo: .settings, page: .settings) }
                }
            }
            SettingsGroup("Mining") {
                InfoRow("This Mac mines for", m.account ?? String(localized: "No wallet yet"))
                if w.name != nil && !w.thisMacLinked {
                    Button("Link this Mac to \(w.name ?? "")") { m.connect() }
                }
                Button(m.account == nil ? "Connect in the browser instead" : "Change in the browser") { m.connect(inBrowser: true) }.buttonStyle(.link)
            }
            SettingsGroup("Your keys") {
                SettingsLabel("Kept in this Mac's keychain", "The wallet's 24 words are sealed in this Mac's keychain and shared only with other MLX apps on this Mac. Sending and showing the words ask for Touch ID or your Mac's password.")
            }
        }
    }
}

private struct NotificationsTab: View {
    @ObservedObject private var news = WalletNews.shared
    @ObservedObject private var hub = Hub.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsGroup("Banners") {
                Toggle(isOn: Binding(get: { news.enabled }, set: { news.setEnabled($0) })) {
                    SettingsLabel("Wallet", "Money received, deposits, seats and withdrawals.")
                }
                .toggleStyle(.switch)
                Toggle(isOn: $hub.notifyApps) {
                    SettingsLabel("Updates", "When a new version of MLX Node is ready.")
                }
                .toggleStyle(.switch)
                Toggle(isOn: $hub.notifyNews) {
                    SettingsLabel("News from MLX", "Announcements about the network and the apps.")
                }
                .toggleStyle(.switch)
                if news.denied {
                    Text("Allow MLX Node in System Settings → Notifications to see banners.")
                        .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
            }
            SettingsLabel("The bell keeps everything", "Every notice also stays in MLX Node's notification centre, banners or not.")
        }
    }
}

private struct HelpTab: View {
    @EnvironmentObject var m: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsGroup("Help") {
                LinkRow("Send feedback", "Something got in the way? We read every note.") { m.go(.feedback) }
                LinkRow("Write to support", verbatim: "support@mlx.app") { NSWorkspace.shared.open(URL(string: "mailto:support@mlx.app")!) }
                LinkRow("Guides", verbatim: "mlx.app/learn", external: true) { NSWorkspace.shared.open(URL(string: "https://mlx.app/learn")!) }
                LinkRow("Developer docs", verbatim: "docs.mlx.app", external: true) { NSWorkspace.shared.open(URL(string: "https://docs.mlx.app")!) }
            }
        }
    }
}

// MARK: - building blocks

/// A titled group of settings on a quiet card.
struct SettingsGroup<Content: View>: View {
    let title: Text
    let content: Content
    init(_ title: LocalizedStringKey, @ViewBuilder _ content: () -> Content) {
        self.title = Text(title)
        self.content = content()
    }
    @_disfavoredOverload init<S: StringProtocol>(_ title: S, @ViewBuilder _ content: () -> Content) {
        self.title = Text(title)
        self.content = content()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            title.font(.callout.weight(.semibold)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 12) { content }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }
}

/// A setting's name and one line under it.
struct SettingsLabel: View {
    let title: Text
    let detail: Text?
    init(_ title: LocalizedStringKey, _ detail: LocalizedStringKey? = nil) {
        self.title = Text(title)
        self.detail = detail.map { Text($0) }
    }
    @_disfavoredOverload init<S: StringProtocol>(_ title: S, _ detail: S? = nil) {
        self.title = Text(title)
        self.detail = detail.map { Text($0) }
    }
    init(text title: Text, _ detail: Text?) {
        self.title = title
        self.detail = detail
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            title.font(.body.weight(.medium))
            if let detail { detail.font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

struct InfoRow: View {
    let k: Text
    let v: String
    var mono = false
    /// `k` is a label to translate; `v` is a value shown as it is (names, versions, numbers).
    init(_ k: LocalizedStringKey, _ v: String, mono: Bool = false) {
        self.k = Text(k)
        self.v = v
        self.mono = mono
    }
    init(verbatim k: String, _ v: String, mono: Bool = false) {
        self.k = Text(verbatim: k)
        self.v = v
        self.mono = mono
    }
    var body: some View {
        HStack {
            k.font(.callout).foregroundStyle(.secondary)
            Spacer()
            Text(v).font(mono ? .system(.callout, design: .monospaced) : .callout).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
        }
    }
}

/// A row that opens something: title, a line under it, a chevron (or an arrow for the browser).
struct LinkRow: View {
    let title: Text
    let detail: Text
    var external = false
    let action: () -> Void
    init(_ title: LocalizedStringKey, _ detail: LocalizedStringKey, external: Bool = false, action: @escaping () -> Void) {
        self.title = Text(title)
        self.detail = Text(detail)
        self.external = external
        self.action = action
    }
    /// A translated title over a value shown as it is (an address, a domain).
    init(_ title: LocalizedStringKey, verbatim detail: String, external: Bool = false, action: @escaping () -> Void) {
        self.title = Text(title)
        self.detail = Text(verbatim: detail)
        self.external = external
        self.action = action
    }
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                SettingsLabel(text: title, detail)
                Spacer()
                Image(systemName: external ? "arrow.up.right" : "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The owner's limits, shared by setup and Settings.
struct LimitsForm: View {
    @EnvironmentObject var m: AppModel

    var body: some View {
        let l = $m.limits
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text("After idle for").font(.callout)
                    Text(m.limits.manual ? "Off: you start and stop MLX Node yourself" : "Pauses when you're back, resumes when you leave")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Text(m.limits.manual ? "Off" : "\(m.limits.idleMinutes) min").monospacedDigit().font(.callout.weight(.medium))
                    .contentTransition(.numericText())
                Stepper("", value: l.idleMinutes, in: 0...60).labelsHidden()
            }
            Toggle("Only when plugged in", isOn: l.onlyOnAC).toggleStyle(.switch).controlSize(.small)
            HStack {
                Text("Memory MLX Node may use").font(.callout)
                Spacer()
                Slider(value: Binding(get: { Double(m.limits.memoryPct) }, set: { m.limits.memoryPct = Int($0) }), in: 20...75, step: 5)
                    .frame(width: 110)
                Text("\(m.limits.memoryPct)%").monospacedDigit().font(.callout).frame(width: 36, alignment: .trailing)
            }
            Picker("Hours", selection: Binding(get: { m.limits.hoursFrom == m.limits.hoursTo ? 0 : 1 }, set: { v in
                if v == 0 { m.limits.hoursFrom = 0; m.limits.hoursTo = 0 } else { m.limits.hoursFrom = 22; m.limits.hoursTo = 7 }
            })) {
                Text("Any time").tag(0)
                Text("Only at night").tag(1)
            }
            .pickerStyle(.segmented)
            if m.limits.hoursFrom != m.limits.hoursTo {
                HStack {
                    Picker("From", selection: l.hoursFrom) { ForEach(0..<24, id: \.self) { Text(Policy.hh($0)).tag($0) } }
                    Picker("To", selection: l.hoursTo) { ForEach(0..<24, id: \.self) { Text(Policy.hh($0)).tag($0) } }
                }
                .controlSize(.small)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
            Picker("Stop when the Mac is", selection: l.maxThermal) {
                Text("Warm").tag("fair")
                Text("Hot").tag("serious")
            }
            .controlSize(.small)
        }
        .animation(.smooth(duration: 0.3), value: m.limits)
    }
}

/// Settings → Ledger witness: what this Mac last checked and cosigned (MLX Node 0.9.7).
struct WitnessRows: View {
    @ObservedObject private var w = Witness.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle().fill(w.problem != nil ? Color.orange : w.state != nil ? Color.green : Color.secondary).frame(width: 7, height: 7)
                Text(w.problem != nil ? "Inconsistency found" : w.state != nil ? "Witnessing the MLX ledger" : "Waiting for the first checkpoint")
                    .font(.system(size: 13, weight: .medium))
            }
            if let p = w.problem {
                Text(p).font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                Button("Show evidence") { w.revealEvidence() }.controlSize(.small)
            }
            if let s = w.state {
                row("Checkpoint", String(localized: "\(s.size.formatted()) blocks · \(s.at.formatted(.relative(presentation: .named)))"))
            }
            if let a = w.anchorCheck {
                row("Solana anchor", a.ok ? String(localized: "Agrees · \(a.at.formatted(.relative(presentation: .named)))") : String(localized: "Doesn't agree"))
            }
            Text("This Mac keeps the newest checkpoint of the MLX ledger, checks that each new one extends it and agrees with the anchor on Solana, and cosigns it with its own key.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Link("How it works", destination: URL(string: "https://explorer.mlx.app/integrity")!).font(.callout)
        }
        .animation(.smooth(duration: 0.35), value: w.state)
        .animation(.smooth(duration: 0.35), value: w.problem)
    }

    private func row(_ k: LocalizedStringKey, _ v: String) -> some View {
        HStack {
            Text(k).font(.callout).foregroundStyle(.secondary)
            Spacer()
            Text(v).font(.callout).lineLimit(1)
        }
    }
}
