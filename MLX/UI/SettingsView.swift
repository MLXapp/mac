import SwiftUI

/// Settings (0.22, board N22Settings): four tabs, General · Mining · Wallet · About. Wallet settings live only here.
/// ⌘, opens it. The 0.21 For You and Network tabs are gone; a Mac that kept its local model finds it under About →
/// Advanced.
struct SettingsPanel: View {
    @EnvironmentObject var m: AppModel
    @AppStorage("settings.tab.v2") private var tab: Tab = .general

    enum Tab: String, CaseIterable, Identifiable {
        case general, mining, wallet, about
        var id: String { rawValue }
        var title: LocalizedStringKey {
            switch self {
            case .general: return "General"
            case .mining: return "Mining"
            case .wallet: return "Wallet"
            case .about: return "About"
            }
        }
    }

    var body: some View {
        PanelPage {
            VStack(alignment: .leading, spacing: 12) {
                PageHeader(Text("Settings"))
                Picker("Settings", selection: $tab.animation(.smooth(duration: 0.2))) {
                    ForEach(Tab.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
            }
        } content: {
            Group {
                switch tab {
                case .general: GeneralTab()
                case .mining: MiningTab()
                case .wallet: WalletTab()
                case .about: AboutTab()
                }
            }
            .id(tab)
            .transition(.opacity)
            .onAppear { m.refreshLoginItem() }
        } footer: {
            Group {
                switch tab {
                case .general: Text("Banners follow these switches. Everything also shows in Alerts.")
                case .mining: Text("Mining starts and stops with the button on the home page.")
                case .wallet: Text("The 24 words are sealed in this Mac's keychain. Removing the wallet needs the words or a passkey to bring it back.")
                case .about: Text("MLX is not affiliated with Apple Inc.")
                }
            }
            .font(.system(size: 11)).foregroundStyle(.secondary).frame(maxWidth: .infinity).multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - the tabs

private struct GeneralTab: View {
    @EnvironmentObject var m: AppModel
    @ObservedObject private var hub = Hub.shared
    @ObservedObject private var news = WalletNews.shared

    var body: some View {
        PanelList {
            PanelRow(Text("Start MLX Node at login"), trailing: {
                Toggle("Start MLX Node at login", isOn: Binding(get: { m.launchAtLogin }, set: { m.launchAtLogin = $0 })).labelsHidden().toggleStyle(.switch).controlSize(.mini)
            })
            PanelRow(Text("Language"), value: Text(verbatim: Self.language), chevron: true, divider: false) {
                // macOS keeps each app's language: System Settings → General → Language & Region → Applications
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Localization-Settings.extension")!)
            }
        }
        GroupLabel(Text("Banners"))
        PanelList {
            PanelRow(Text("Wallet"), subtitle: Text("Top-ups, sends, unlocks"), trailing: {
                Toggle("Wallet", isOn: Binding(get: { news.enabled }, set: { news.setEnabled($0) })).labelsHidden().toggleStyle(.switch).controlSize(.mini)
            })
            PanelRow(Text("News from MLX"), divider: false, trailing: {
                Toggle("News from MLX", isOn: $hub.notifyNews).labelsHidden().toggleStyle(.switch).controlSize(.mini)
            })
        }
        if news.denied {
            Text("Allow MLX Node in System Settings → Notifications to see banners.")
                .font(.system(size: 11)).foregroundStyle(.orange).padding(.horizontal, 2).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The language MLX Node shows, in that language ("English", "Deutsch").
    static var language: String {
        let code = Bundle.main.preferredLocalizations.first ?? "en"
        return Locale(identifier: code).localizedString(forIdentifier: code)?.capitalized ?? code
    }
}

/// Settings → Mining: when this Mac may mine, this Mac, its seat.
private struct MiningTab: View {
    @EnvironmentObject var m: AppModel
    @ObservedObject private var w = NativeWallet.shared
    @State private var linking = false

    var body: some View {
        ThisMacLimits()
        PanelList {
            PanelRow(Text("This Mac"), value: Text(verbatim: "\(SystemInfo.productName) · \(SystemInfo.chip)"), chevron: true) { m.go(.limits) }
            PanelRow(Text("Seat"), value: Text(verbatim: seatText), chevron: true, divider: w.name != nil && !w.thisMacLinked) { m.openNodes() }
            if w.name != nil && !w.thisMacLinked {
                PanelRow(Text(linking ? "Linking…" : "Link This Mac to \(w.name ?? "")"), chevron: true, divider: false) {
                    linking = true
                    m.connect()
                    Task { try? await Task.sleep(for: .seconds(2)); linking = false }
                }
            }
        }
    }

    private var seatText: String {
        guard let e = m.earning else { return m.account == nil ? String(localized: "No wallet yet") : "" }
        if e.dedicated, let t = e.seatName, let n = e.seatNumber { return "\(t) #\(n)" }
        return e.seatTitle
    }
}

/// Settings → About: the version, updates, feedback, the legal pages, and Advanced (the ledger witness; the local
/// model only on a Mac that had it before 0.22).
private struct AboutTab: View {
    @EnvironmentObject var m: AppModel
    @ObservedObject private var hub = Hub.shared
    @ObservedObject private var updater = AppModel.shared.updater
    @State private var advanced = false
    @State private var checking = false

    var body: some View {
        PanelList {
            PanelRow(Text(verbatim: "MLX Node \(SystemInfo.appVersion)").fontWeight(.semibold))
            PanelRow(Text("Update automatically"), trailing: {
                Toggle("Update automatically", isOn: $hub.autoUpdate).labelsHidden().toggleStyle(.switch).controlSize(.mini)
            })
            PanelRow(checkTitle, chevron: true, divider: false) {
                if m.updateAvailable {
                    updater.update(to: m.latest?.version ?? "", size: m.latest?.size, model: m)
                    m.go(.home)
                } else {
                    checking = true
                    Task { await m.heartbeat(); checking = false }
                }
            }
        }
        PanelList {
            PanelRow(Text("Send Feedback"), chevron: true) { m.go(.feedback) }
            PanelRow(Text("Terms, Privacy, Risks"), external: true) { NSWorkspace.shared.open(URL(string: "https://mlx.app/terms")!) }
            PanelRow(Text("Help"), external: true) { NSWorkspace.shared.open(URL(string: "https://mlx.app/support")!) }
            PanelRow(Text("Advanced"), chevron: !advanced, divider: false) { withAnimation(.smooth(duration: 0.3)) { advanced.toggle() } }
        }
        if advanced { advancedRows }
    }

    private var checkTitle: Text {
        if checking { return Text("Checking…") }
        if m.updateAvailable { return Text("Update to \(m.latest?.version ?? "")") }
        return Text("Check for Updates")
    }

    private var advancedRows: some View {
            VStack(alignment: .leading, spacing: 12) {
                if OwnerService.kept {
                    PanelList {
                        PanelRow(Text("Local model"), value: Text(verbatim: OwnerService.shared.model.pick.name), chevron: true, divider: false) { m.go(.forYou) }
                    }
                }
                PanelCard { WitnessRows() }
                PanelList {
                    PanelRow(Text("Quit MLX Node"), divider: false) { NSApp.terminate(nil) }
                }
            }
            .transition(.opacity.combined(with: .move(edge: .top)))
    }
}

/// Settings → Wallet: Touch ID, the 24 words, a passkey, the Macs, the US confirmation, removing it from this Mac.
private struct WalletTab: View {
    @EnvironmentObject var m: AppModel
    @ObservedObject private var w = NativeWallet.shared
    @State private var confirmForget = false

    var body: some View {
        if w.name == nil {
            PanelList {
                PanelRow(Text("Add a Wallet…").fontWeight(.semibold), value: Text("Create or sign in"), chevron: true, divider: false) { m.openWallet(returnTo: .settings) }
            }
        } else {
            PanelList {
                PanelRow(Text("Ask for Touch ID again after"), trailing: {
                    Picker("Ask for Touch ID again after", selection: $w.sessionMinutes) {
                        ForEach(NativeWallet.sessionChoices, id: \.self) { Text(SessionLabel.text($0)).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                })
                PanelRow(Text("Show the 24 Words…"), chevron: true) { m.openWallet(returnTo: .settings, page: .phrase) }
                if Passkey.available {
                    PanelRow(Text("Save a Passkey…"), chevron: true, divider: false) { Task { await w.savePasskey() } }
                }
            }
            PanelList {
                PanelRow(Text("All Your Macs"), value: w.companion.map { Text(verbatim: "\($0.macs.count)") }, chevron: true) { m.openWallet(returnTo: .settings, page: .macs) }
                PanelRow(Text("Buying MLX and seats"), value: Text(attestText), divider: false)
            }
            PanelList {
                PanelRow(Text("Remove Wallet From This Mac…"), chevron: true, destructive: true, divider: false) { confirmForget = true }
            }
            .task { await w.checkAttestedQuietly() }
            .alert(Text("Remove \(w.name ?? String(localized: "the wallet")) from this Mac?"), isPresented: $confirmForget) {
                Button("Cancel", role: .cancel) {}
                Button("Remove", role: .destructive) { w.forget() }
            } message: {
                Text("Make sure you have its 24 words or a passkey. Other MLX apps on this Mac sign out too.")
            }
        }
    }

    private var attestText: String {
        switch w.attested {
        case true?: return String(localized: "Confirmed: not a US person")
        case false?: return String(localized: "Not confirmed yet")
        case nil: return String(localized: "Asked once")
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
        .buttonStyle(.hoverRow)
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
