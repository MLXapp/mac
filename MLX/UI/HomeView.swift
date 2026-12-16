import AppKit
import SwiftUI

/// The home screen (0.21, "the simpler panel"): one status sentence with one line and one button, then two cards, For
/// you and For the network, each with one switch and two numbers, then the wallet as one row and this Mac's model at
/// the foot. Detail lives one tap away (the cards open their pages). One height in every state.
struct MenuView: View {
    @EnvironmentObject var m: AppModel
    @ObservedObject private var hub = Hub.shared
    @ObservedObject private var wallet = NativeWallet.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            HomeStatusLine()
            if let n = m.relinked {
                RelinkRow(notice: n).transition(.opacity.combined(with: .move(edge: .top)))
            }
            ForYouHomeCard()
            NetworkHomeCard()
            walletRow
            Spacer(minLength: 0)
            Text(verbatim: "\(SystemInfo.productName) · \(SystemInfo.chip) · \(SystemInfo.memoryGB) GB")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .lineLimit(1)
            Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut("q").opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
            Button("Close") { m.closePanel?() }.keyboardShortcut(.cancelAction).opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
            Button("Settings") { m.go(.settings) }.keyboardShortcut(",").opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
        }
        .padding(16)
        .frame(width: PanelView.width, height: PanelSize.height, alignment: .top)
        .animation(.smooth(duration: 0.35), value: m.relinked)
    }

    // MARK: header

    private var header: some View {
        HStack(spacing: 6) {
            Emblem(size: 26).padding(.trailing, 4)
            Text(verbatim: "MLX Node").font(.system(size: 15, weight: .semibold))
            Spacer()
            PanelIconButton(icon: "bell", label: Text("Alerts"), dot: hub.red ? .red : hub.blue ? .blue : nil) { m.go(.inbox) }
            PanelIconButton(icon: "gearshape", label: Text("Settings")) { m.go(.settings) }
        }
        .frame(minHeight: 32)
    }

    // MARK: wallet

    @ViewBuilder private var walletRow: some View {
        let name = m.account ?? wallet.name
        PanelList {
            if let name {
                PanelRow(Text("Wallet").fontWeight(.semibold), value: Text(verbatim: name), chevron: true, divider: false) { m.openWallet() }
            } else {
                PanelRow(Text("Add a Wallet…").fontWeight(.semibold), value: Text("Create or sign in"), chevron: true, divider: false) { m.connect() }
            }
        }
    }
}

/// The status sentence on its own (0.21.2): it follows the live speed, which changes up to ten times a second while
/// the Mac works, so only this redraws then, not the whole home screen (0.21.1 redrew every card each tenth of a
/// second, and opening a page felt stuck).
struct HomeStatusLine: View {
    @EnvironmentObject var m: AppModel
    @ObservedObject private var updater = AppModel.shared.updater
    @ObservedObject private var owner = OwnerService.shared
    @ObservedObject private var live = AppModel.shared.live

    var body: some View {
        StatusBlock(status: status, updater: updater)
            .animation(.smooth(duration: 0.35), value: status)
    }

    private var status: HomeStatus {
        var i = HomeStatus.Input()
        i.online = m.online
        i.servingOwner = m.workingForOwner
        i.ownerModelName = owner.model.pick.name
        i.ownerTokPerSec = owner.tourTPS ?? owner.model.tokPerSec
        i.forYouOn = owner.forYouOn
        i.modelFits = owner.fits
        if case .downloading = owner.modelState { i.modelDownloading = owner.wanted }
        if owner.modelState == .loading { i.modelDownloading = owner.wanted }
        i.modelReady = owner.modelState == .ready
        i.agentSeen = !owner.agents.isEmpty
        i.networkOn = m.networkOn
        i.linked = m.phase == .ready
        i.paused = m.limits.paused
        i.pausedFromPhone = m.pausedFromPhone
        i.startByHand = m.limits.manual
        switch m.activity {
        case .working(let job, _): i.networkJob = job.hasPrefix("paid-") ? .paid : .check
        case .downloading, .calibrating: i.networkJob = .preparing
        default: i.networkJob = nil
        }
        i.networkTokPerSec = live.held
        if case .waiting(let r) = m.activity { i.waitingReason = r }
        i.idleMinutes = m.limits.idleMinutes
        if m.updateAvailable || updater.state != .idle { i.updateVersion = updater.busy ? (updater.version ?? m.latest?.version) : m.latest?.version }
        return HomeStatus.of(i)
    }

}

/// The dot, the sentence, the line under it and the one button.
struct StatusBlock: View {
    @EnvironmentObject var m: AppModel
    let status: HomeStatus
    @ObservedObject var updater: Updater

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Circle().fill(dotColor).frame(width: 10, height: 10)
                    .accessibilityHidden(true)
                Text(sentence)
                    .font(.system(size: 26, weight: .bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .contentTransition(.opacity)
            }
            HStack(alignment: .center, spacing: 8) {
                Text(lineText)
                    .font(.system(size: 13))
                    .foregroundStyle(failed ? Color.red : .secondary)
                    .monospacedDigit()
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
                    .frame(maxWidth: .infinity, alignment: .leading)
                button
            }
            // two lines' room, so a long line never moves the cards
            .frame(minHeight: 34, alignment: .center)
        }
        .accessibilityElement(children: .combine)
        .animation(.smooth(duration: 0.2), value: status)
        .animation(.smooth(duration: 0.2), value: updater.state)
    }

    private var dotColor: Color {
        switch status.dot {
        case .forYou: return .blue
        case .network: return .orange
        case .idle: return .gray
        }
    }

    private var sentence: LocalizedStringKey {
        switch status.sentence {
        case .workingForYou: return "Working for you"
        case .servingNetwork: return "Serving the network"
        case .resting: return "Resting"
        case .paused: return "Paused"
        case .gettingReady: return "Getting ready"
        case .offline: return "Offline"
        case .off: return "Off"
        }
    }

    private var failed: Bool {
        if case .failed = updater.state, status.button == .update { return true }
        return false
    }

    /// The line, in the Mac's language. While an update installs, its progress takes the line.
    private var lineText: String {
        if status.button == .update {
            switch updater.state {
            case .downloading(let p): return p > 0 ? String(localized: "Downloading… \(Int((p * 100).rounded()))%") : String(localized: "Downloading…")
            case .verifying: return String(localized: "Checking signature…")
            case .installing: return String(localized: "Installing…")
            case .readyToRelaunch: return String(localized: "Restarting MLX Node…")
            case .failed(let message): return message
            case .manual(let message): return message
            case .idle: break
            }
        }
        return Self.text(status.line)
    }

    static func text(_ line: HomeStatus.Line) -> String {
        switch line {
        case .ownerModel(let name, let tps):
            return tps.map { String(localized: "\(name) · \($0) tokens a second") } ?? name
        case .networkJob(let paid, let tps):
            if let tps { return paid ? String(localized: "Paid job · \(tps) tokens a second") : String(localized: "Network check · \(tps) tokens a second") }
            return paid ? String(localized: "Paid job") : String(localized: "Network check")
        case .networkPreparing: return String(localized: "Getting the network's model ready")
        case .untilYouResume: return String(localized: "Until you resume")
        case .fromYourIPhone: return String(localized: "From your iPhone")
        case .downloadingModel: return String(localized: "Downloading the model for your agent")
        case .offline: return String(localized: "For you still works on this Mac. Network work waits.")
        case .turnOn: return String(localized: "Turn on For you or For the network")
        case .connectAgent: return String(localized: "Connect your coding agent to put the model to work")
        case .startsAfterAway(let n): return n == 1 ? String(localized: "Starts after 1 minute away") : String(localized: "Starts after \(n) minutes away")
        case .startsWhenPluggedIn: return String(localized: "Starts when plugged in")
        case .waitingForJob: return String(localized: "Waiting for the next job")
        case .coolingDown: return String(localized: "Cooling down")
        case .outsideHours: return String(localized: "Outside your hours")
        case .lowPowerMode: return String(localized: "Waits while Low Power Mode is on")
        case .startByHand: return String(localized: "Starts when you press Start Now")
        case .addWallet: return String(localized: "Add a wallet to serve the network")
        case .update(let v): return String(localized: "MLX Node \(v) is ready to install")
        case .starting: return String(localized: "Starting…")
        }
    }

    @ViewBuilder private var button: some View {
        switch status.button {
        case .pause: Button("Pause") { m.pause() }.controlSize(.regular)
        case .resume: Button("Resume") { m.resume() }.controlSize(.regular)
        case .startNow: Button("Start Now") { m.startNow() }.controlSize(.regular)
        case .update:
            switch updater.state {
            case .idle:
                Button("Update") { updater.update(to: m.latest?.version ?? "", size: m.latest?.size, model: m) }
                    .buttonStyle(.borderedProminent).controlSize(.regular)
            case .failed:
                Button("Try Again") { updater.update(to: m.latest?.version ?? "", size: m.latest?.size, model: m) }.controlSize(.regular)
            default:
                ProgressView().controlSize(.small)
            }
        case .none: EmptyView()
        }
    }
}

/// For you on the home screen: the switch, two numbers, the connect row. Tapping opens its page.
struct ForYouHomeCard: View {
    @EnvironmentObject var m: AppModel
    @ObservedObject private var owner = OwnerService.shared

    var body: some View {
        PanelCard {
            HStack {
                Text("For you").font(.system(size: 15, weight: .semibold))
                CardChevron()
                Spacer()
                    .frame(height: 22)
                if owner.fits {
                    Toggle("For you", isOn: $owner.forYouOn).labelsHidden().toggleStyle(.switch)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
            if !owner.fits {
                Text("This Mac has \(SystemInfo.memoryGB) GB of memory. The model for your agent needs 16 GB.")
                    .font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                Text("The plugin still trims your agent's tool output by rule.")
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else if downloading, let p = progress {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Downloading \(owner.model.pick.name)").font(.system(size: 13, weight: .semibold))
                    ProgressView(value: p).progressViewStyle(.linear).animation(.linear(duration: 0.3), value: p)
                    let (d, t) = owner.downloadGB(p)
                    Text(DownloadLine.text(done: d, total: t, secondsLeft: owner.secondsLeft))
                        .font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit().contentTransition(.numericText())
                }
                .transition(.opacity)
            } else {
                let off = !owner.forYouOn
                HStack(alignment: .top, spacing: 12) {
                    PanelFigure(value: off ? nil : owner.meterToday.handled.formatted(), caption: Text("tokens handled on this Mac today"), dim: off)
                    PanelFigure(value: off ? nil : owner.meterToday.keptOut.formatted(), caption: Text("kept out of your agent's context (estimated)"), dim: off)
                }
                .transition(.opacity)
            }
            }
            // the card keeps one height whatever it shows (figures, a download, the 16 GB note)
            .frame(maxWidth: .infinity, minHeight: 60, maxHeight: 60, alignment: .topLeading)
            connectRow
        }
        .tapCard { m.go(.forYou) }
        .animation(.smooth(duration: 0.35), value: owner.modelState)
        .animation(.smooth(duration: 0.35), value: owner.forYouOn)
    }

    private var downloading: Bool {
        guard owner.wanted, owner.forYouOn else { return false }
        if case .downloading = owner.modelState { return true }
        return owner.modelState == .loading
    }

    private var progress: Double? {
        switch owner.modelState {
        case .downloading(let p): return p
        case .loading: return 1
        default: return nil
        }
    }

    private var connectRow: some View {
        let agent = owner.recentAgents.first
        return Button { m.go(agent == nil ? .connectAgent : .forYou) } label: {
            HStack(spacing: 8) {
                Circle().fill(agent == nil ? Color.gray.opacity(0.5) : .green).frame(width: 7, height: 7)
                if let agent { Text("\(agent.name) is connected").font(.system(size: 13)) } else { Text("Connect your coding agent").font(.system(size: 13)) }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.hoverRow)
    }
}

/// For the network on the home screen: the switch, jobs done today, MLX mined today. Without a wallet: one line.
struct NetworkHomeCard: View {
    @EnvironmentObject var m: AppModel

    var body: some View {
        let linked = m.phase == .ready
        PanelCard {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("For the network").font(.system(size: 15, weight: .semibold))
                        CardChevron()
                    }
                    Text("When you're away").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("For the network", isOn: Binding(get: { linked && m.networkOn }, set: { m.networkOn = $0 }))
                    .labelsHidden().toggleStyle(.switch).disabled(!linked)
            }
            VStack(alignment: .leading, spacing: 6) {
            if !linked {
                Text("Add a wallet to serve the network and mine MLX. For you works without one.")
                    .font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                let off = !m.networkOn
                HStack(alignment: .top, spacing: 12) {
                    PanelFigure(value: off ? nil : m.today.current().jobs.formatted(), caption: Text("jobs done today"), dim: off)
                    PanelFigure(value: off ? nil : m.earning.map { EarnCard.amount($0.today) }, caption: Text("MLX mined today"), dim: off)
                }
            }
            }
            .frame(maxWidth: .infinity, minHeight: 46, maxHeight: 46, alignment: .topLeading)
        }
        .tapCard { m.go(.network) }
        .animation(.smooth(duration: 0.35), value: m.networkOn)
        .animation(.smooth(duration: 0.35), value: linked)
    }
}
