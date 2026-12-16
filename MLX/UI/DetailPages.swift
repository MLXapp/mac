import AppKit
import SwiftUI

// The two detail pages behind the home screen's cards (0.21), and the pages under them.

/// For you: the model, today and the last 7 days, the agents that called, "Only for you".
struct ForYouPage: View {
    @EnvironmentObject var m: AppModel
    @ObservedObject private var owner = OwnerService.shared
    @State private var confirmRemove = false

    var body: some View {
        PanelPage {
            PageHeader(Text("For you")) {
                if owner.fits {
                    Toggle("For you", isOn: $owner.forYouOn).labelsHidden().toggleStyle(.switch)
                }
            }
        } content: {
            if !owner.fits {
                small
            } else {
                switch owner.modelState {
                case .ready: ready
                case .downloading, .loading: downloading
                case .none, .failed: notDownloaded
                }
            }
        } footer: {
            Text("Only for you. The model answers only programs on this Mac that hold your key. Nothing reaches it from the network.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .animation(.smooth(duration: 0.35), value: owner.modelState)
        .confirmationDialog("Remove \(owner.model.pick.name) from this Mac?", isPresented: $confirmRemove) {
            Button("Remove Model", role: .destructive) { owner.removeModel() }
        } message: {
            Text("Your coding agent gets the original output until you download it again.")
        }
    }

    // MARK: ready

    @ViewBuilder private var ready: some View {
        PanelList {
            PanelRow(Text(owner.model.pick.name).fontWeight(.semibold),
                     subtitle: Text("Ready · \(String(format: "%.1f", owner.model.pick.downloadGB)) GB on this Mac"))
            PanelRow(Text("Remove Model…"), chevron: true, divider: false) { confirmRemove = true }
        }
        PanelCard {
            Text("Today").font(.system(size: 11)).foregroundStyle(.secondary)
            let t = owner.meterToday
            HStack(alignment: .top, spacing: 8) {
                PanelFigure(value: Compact.text(t.handled), caption: Text("tokens handled on this Mac"))
                PanelFigure(value: t.keptOut.formatted(), caption: Text("kept out of your agent's context (est.)"))
                PanelFigure(value: t.requests.formatted(), caption: Text("calls"))
            }
            Text("Last 7 days · tokens handled").font(.system(size: 11)).foregroundStyle(.secondary).padding(.top, 4)
            WeekBars(values: owner.meter.last(7).map(\.handled))
        }
        agents
    }

    @ViewBuilder private var agents: some View {
        PanelList {
            ForEach(owner.recentAgents, id: \.name) { a in
                PanelRow(Text(verbatim: a.name), value: Text("Last call \(Ago.text(a.at))"))
            }
            PanelRow(Text(owner.recentAgents.isEmpty ? "Connect Your Coding Agent…" : "Connect Another Agent…"), chevron: true, divider: false) { m.go(.connectAgent) }
        }
    }

    // MARK: not downloaded

    @ViewBuilder private var notDownloaded: some View {
        PanelCard {
            Text(owner.model.pick.name).font(.system(size: 15, weight: .semibold))
            Text("Picked for this Mac's \(SystemInfo.memoryGB) GB of memory. \(String(format: "%.1f", owner.model.pick.downloadGB)) GB to download, once.")
                .font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if case .failed(let why) = owner.modelState {
                Text(why).font(.system(size: 11)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            MainButton(title: Text(owner.modelState == .none ? "Download" : "Try Again")) { owner.downloadModel() }
        }
        Text("Your coding agent hands this model the reading, searching and trimming, so the model you pay for sees less. MLX Node keeps serving the network while it downloads.")
            .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 2)
    }

    // MARK: downloading

    @ViewBuilder private var downloading: some View {
        PanelCard {
            Text(owner.model.pick.name).font(.system(size: 15, weight: .semibold))
            let p: Double = { if case .downloading(let p) = owner.modelState { return p }; return 1 }()
            ProgressView(value: p).progressViewStyle(.linear).animation(.linear(duration: 0.3), value: p)
            if owner.modelState == .loading {
                Text("Loading…").font(.system(size: 13)).foregroundStyle(.secondary)
            } else {
                let (d, t) = owner.downloadGB(p)
                Text(DownloadLine.text(done: d, total: t, secondsLeft: owner.secondsLeft))
                    .font(.system(size: 13)).foregroundStyle(.secondary).monospacedDigit().contentTransition(.numericText())
                HStack(spacing: 8) {
                    Button("Pause") { owner.pauseDownload() }
                    Button("Cancel") { owner.cancelDownload() }
                }
            }
        }
        GroupLabel(Text("Meanwhile, connect your coding agent"))
        CopyCommand(command: PluginLines.marketplace)
        CopyCommand(command: PluginLines.install)
    }

    // MARK: a Mac under 16 GB

    @ViewBuilder private var small: some View {
        PanelCard {
            Label { Text("This Mac has \(SystemInfo.memoryGB) GB of memory").font(.system(size: 15, weight: .semibold)) } icon: { Image(systemName: "info.circle") }
            Text("The model for your agent needs 16 GB, so it isn't offered here. This Mac keeps serving the network.")
                .font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        GroupLabel(Text("Still works: trimming by rule"))
        CopyCommand(command: PluginLines.marketplace)
        CopyCommand(command: PluginLines.install)
        Text("The plugin shortens long tool output with fixed rules and keeps the original for 24 hours. No model needed.")
            .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 2)
    }
}

/// Seven small bars, today's in the accent colour.
struct WeekBars: View {
    let values: [Int]
    var body: some View {
        let top = max(values.max() ?? 0, 1)
        HStack(alignment: .bottom, spacing: 10) {
            ForEach(Array(values.enumerated()), id: \.offset) { i, v in
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(i == values.count - 1 ? Color.accentColor : Color.accentColor.opacity(0.25))
                    .frame(height: max(4, CGFloat(v) / CGFloat(top) * 40))
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(height: 40, alignment: .bottom)
        .animation(.smooth(duration: 0.35), value: values)
        .accessibilityLabel(Text("Tokens handled, last 7 days"))
    }
}

/// Connect an agent: the two lines, then a live "waiting for the first call" that turns green.
struct ConnectAgentPage: View {
    @ObservedObject private var owner = OwnerService.shared
    @State private var opened = Date()
    @State private var showKey = false

    var body: some View {
        PanelPage {
            PageHeader(Text("Connect an agent"), back: .forYou)
        } content: {
            Text("Run these two lines in Terminal. The plugin finds this Mac's model and key by itself.")
                .font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            GroupLabel(Text(verbatim: "Claude Code"))
            CopyCommand(command: PluginLines.marketplace)
            CopyCommand(command: PluginLines.install)
            FirstCallLine(since: opened)
            Text("If anything fails, your agent gets the original output. Not affiliated with Anthropic.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 2)
            if showKey {
                PanelList {
                    PanelRow(Text("Local address"), value: Text(verbatim: "127.0.0.1:\(LocalHTTP.port)"))
                    PanelRow(Text("Key file"), value: Text(verbatim: owner.keyFile), divider: false)
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        } footer: {
            PanelList {
                PanelRow(Text("Other Agents"), value: Text("Local address and key"), chevron: !showKey, divider: false) {
                    withAnimation(.smooth(duration: 0.3)) { showKey.toggle() }
                }
            }
        }
        .onAppear { opened = Date() }
    }
}

/// "Waiting for the first call" (a clock) → "First call received from Claude Code" (green), live.
struct FirstCallLine: View {
    @ObservedObject private var owner = OwnerService.shared
    let since: Date
    var body: some View {
        let got = owner.recentAgents.first(where: { $0.at >= since }) ?? owner.recentAgents.first
        HStack(spacing: 8) {
            Image(systemName: got == nil ? "clock" : "checkmark.circle").foregroundStyle(got == nil ? Color.secondary : .green)
            if let got { Text("First call received from \(got.name)") } else { Text("Waiting for the first call") }
            Spacer()
        }
        .font(.system(size: 13))
        .padding(.horizontal, 14)
        .frame(minHeight: 40)
        .background(PanelCardFill.color, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .animation(.smooth(duration: 0.35), value: got?.name)
    }
}

/// For the network: now, today, when it works, the seat.
/// For the network → Now. The speed is a one-second window, so it falls to 0 in the gap between two jobs (the
/// result going up, the next job coming down); 0.21.0 swapped the chart for "Waiting for the next job" in every
/// gap and the card blinked. Now the chart and the last speed stay through a gap of up to 15 s, and the card only
/// says why it waits once the Mac has really stopped (paused, off, or no job for 15 s).
struct NowCard: View {
    @EnvironmentObject var m: AppModel
    @ObservedObject var live: LiveStats
    let idleLine: String

    private var stopped: Bool { m.limits.paused || !m.networkOn || m.activity == .paused }
    private var rate: Int? { stopped ? nil : live.held }

    var body: some View {
        let free = m.earning?.isThrottled ?? true
        PanelCard {
            Text("Now").font(.system(size: 11)).foregroundStyle(.secondary)
            if let rate {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: "\(rate)").font(.system(size: 22, weight: .bold)).monospacedDigit().contentTransition(.numericText())
                    Text("tokens a second").font(.system(size: 13)).foregroundStyle(.secondary)
                }
                Sparkline(live: live, shown: true)
                    .frame(height: 34)
                Text("Last 30 seconds").font(.system(size: 11)).foregroundStyle(.secondary)
            } else {
                HStack(spacing: 8) {
                    Text(verbatim: "—").font(.system(size: 22, weight: .bold))
                    Text(idleLine).font(.system(size: 13)).foregroundStyle(.secondary)
                }
                if free { Text("On a free seat, jobs come now and then.").font(.system(size: 11)).foregroundStyle(.secondary) }
            }
        }
        .animation(.smooth(duration: 0.35), value: rate == nil)
    }
}

struct NetworkPage: View {
    @EnvironmentObject var m: AppModel

    var body: some View {
        let linked = m.phase == .ready
        PanelPage {
            PageHeader(Text("For the network")) {
                if linked { Toggle("For the network", isOn: $m.networkOn).labelsHidden().toggleStyle(.switch) }
            }
        } content: {
            if linked { content } else { noWallet }
        } footer: {
            PanelList {
                PanelRow(Text("See the Network's Work"), external: true, divider: false) {
                    NSWorkspace.shared.open(URL(string: "https://explorer.mlx.app/work")!)
                }
            }
        }
    }

    @ViewBuilder private var content: some View {
        // only Now follows the live speed (ten times a second while working); the rest of the page doesn't redraw with it
        NowCard(live: AppModel.shared.live, idleLine: nowLine)
        let t = m.today.current()
        PanelCard {
            Text("Today").font(.system(size: 11)).foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 8) {
                PanelFigure(value: t.jobs.formatted(), caption: Text("jobs"))
                PanelFigure(value: Compact.text(t.tokens), caption: Text("AI tokens"))
                PanelFigure(value: t.passRate.map { "\(Int(($0 * 100).rounded()))%" }, caption: Text("checks passed"))
            }
            if let last = m.recent.first(where: { $0.checked != nil }) {
                Divider()
                HStack(spacing: 6) {
                    Image(systemName: last.checked == true ? "checkmark" : "xmark").foregroundStyle(last.checked == true ? Color.green : .orange)
                    Text(last.checked == true ? "Last answer matched another Mac · \(Ago.text(last.at))" : "Last answer didn't match · \(Ago.text(last.at))")
                        .font(.system(size: 12))
                    Spacer()
                }
            }
        }
        PanelList {
            PanelRow(Text("Start after I'm away for"), value: Text(awayText), chevron: true) { m.go(.limits) }
            PanelRow(Text("Only when plugged in"), trailing: {
                Toggle("Only when plugged in", isOn: $m.limits.onlyOnAC).labelsHidden().toggleStyle(.switch).controlSize(.mini)
            })
            PanelRow(Text("More Limits"), value: Text("Hours, heat, memory"), chevron: true, divider: false) { m.go(.limits) }
        }
        seat
    }

    private var nowLine: String {
        if m.limits.paused { return m.limits.manual && !m.pausedFromPhone ? StatusBlock.text(.startByHand) : String(localized: "Paused") }
        if case .waiting(let r) = m.activity { return StatusBlock.text(HomeStatus.reasonLine(r, idleMinutes: m.limits.idleMinutes)) }
        return String(localized: "Waiting for the next job")
    }

    private var awayText: String { AwayChoice.text(m.limits.idleMinutes) }

    @ViewBuilder private var seat: some View {
        if let e = m.earning {
            PanelList {
                if e.dedicated {
                    PanelRow(Text(verbatim: e.seatTitle).fontWeight(.semibold),
                             subtitle: Text("\(e.isThrottled ? String(localized: "Jobs come now and then") : String(localized: "Full speed")) · \(EarnCard.amount(e.today)) MLX mined today"),
                             chevron: true, divider: false) { m.openNodes() }
                } else {
                    PanelRow(Text("Free seat").fontWeight(.semibold), subtitle: Text("\(EarnCard.amount(e.today)) MLX mined today"))
                    PanelRow(Text("See Dedicated Seats"), chevron: true, divider: false) {
                        m.openNodes()
                    }
                }
            }
        }
    }

    @ViewBuilder private var noWallet: some View {
        PanelCard {
            Label { Text("Add a wallet to serve the network").font(.system(size: 15, weight: .semibold)) } icon: { Image(systemName: "person") }
            Text("When you're away, this Mac can serve open models for the network and mine MLX for the work. What it mines goes to your wallet.")
                .font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            MainButton(title: Text("Add a Wallet…")) { m.connect() }
        }
        Text("For you works without a wallet.").font(.system(size: 11)).foregroundStyle(.secondary).padding(.horizontal, 2)
    }
}

/// "Start after I'm away for" choices: Never, 1, 3, 5, 10, 30 minutes.
enum AwayChoice {
    static let minutes = [0, 1, 3, 5, 10, 30]
    static func text(_ m: Int) -> String {
        switch m {
        case 0: return String(localized: "Never")
        case 1: return String(localized: "1 minute")
        default: return String(localized: "\(m) minutes")
        }
    }
}

/// More limits: when it starts, hours, heat, memory.
struct MoreLimitsPage: View {
    @EnvironmentObject var m: AppModel

    var body: some View {
        let l = $m.limits
        PanelPage {
            PageHeader(Text("More limits"), back: .network)
        } content: {
            GroupLabel(Text("Start after I'm away for"))
            Picker("Start after I'm away for", selection: Binding(get: { AwayChoice.minutes.contains(m.limits.idleMinutes) ? m.limits.idleMinutes : m.limits.idleMinutes }, set: { m.limits.idleMinutes = $0 })) {
                ForEach(Set(AwayChoice.minutes + [m.limits.idleMinutes]).sorted(), id: \.self) { v in Text(AwayChoice.text(v)).tag(v) }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .padding(.horizontal, 2)
            Text(m.limits.manual ? "Never: network work starts only when you press Start Now, and runs until you pause it." : "It stops the moment you're back.")
                .font(.system(size: 11)).foregroundStyle(.secondary).padding(.horizontal, 2).fixedSize(horizontal: false, vertical: true)
            GroupLabel(Text("Hours"))
            Picker("Hours", selection: Binding(get: { m.limits.hoursFrom == m.limits.hoursTo ? 0 : 1 }, set: { v in
                if v == 0 { m.limits.hoursFrom = 0; m.limits.hoursTo = 0 } else { m.limits.hoursFrom = 22; m.limits.hoursTo = 7 }
            })) {
                Text("Any time").tag(0)
                Text("Only between").tag(1)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            if m.limits.hoursFrom != m.limits.hoursTo {
                PanelList {
                    PanelRow(Text("From"), trailing: {
                        Picker("From", selection: l.hoursFrom) { ForEach(0..<24, id: \.self) { Text(Policy.hh($0)).tag($0) } }.labelsHidden().fixedSize()
                    })
                    PanelRow(Text("To"), divider: false, trailing: {
                        Picker("To", selection: l.hoursTo) { ForEach(0..<24, id: \.self) { Text(Policy.hh($0)).tag($0) } }.labelsHidden().fixedSize()
                    })
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
            GroupLabel(Text("Heat"))
            PanelList {
                PanelRow(Text("Stop when the Mac is"), divider: false, trailing: {
                    Picker("Stop when the Mac is", selection: l.maxThermal) {
                        Text("Warm").tag("fair")
                        Text("Hot").tag("serious")
                    }
                    .labelsHidden().fixedSize()
                })
            }
            GroupLabel(Text("Memory"))
            PanelList {
                PanelRow(Text("Memory MLX Node may use"), divider: false, trailing: {
                    Slider(value: Binding(get: { Double(m.limits.memoryPct) }, set: { m.limits.memoryPct = Int($0) }), in: 20...75, step: 5)
                        .frame(width: 110)
                    Text(verbatim: "\(m.limits.memoryPct)%").monospacedDigit().font(.system(size: 13)).frame(width: 36, alignment: .trailing)
                })
            }
            Text("MLX Node works for the network only when every limit allows it. For you is never limited by these.")
                .font(.system(size: 11)).foregroundStyle(.secondary).padding(.horizontal, 2).fixedSize(horizontal: false, vertical: true)
        }
        .animation(.smooth(duration: 0.3), value: m.limits)
    }
}

/// "1.0M", "184.2K", "9,840": big counts kept short enough for a three-column row.
enum Compact {
    static func text(_ n: Int) -> String {
        switch n {
        case 1_000_000...: return String(format: "%.1fM", Double(n) / 1_000_000)
        case 100_000...: return String(format: "%.1fK", Double(n) / 1_000)
        default: return n.formatted()
        }
    }
}
