import AppKit
import SwiftUI

// The home screen of MLX Node 0.22, "the miner" (boards N22Home, N22Mining, N22Alerts): the header says whether the
// Mac mines (a green blinking dot) with the one button, then Mining activity (two figures only: tokens a second and
// MLX mined today), the seat, the wallet and Invite Friends. A Mac without a wallet gets Create your wallet and the
// three ways to join. Only the Mining activity card follows the live speed, so nothing else redraws ten times a second.

/// The header and the home status, read from the app at one moment.
struct MinerStatusReader {
    @MainActor static func status(_ m: AppModel) -> MinerStatus {
        var i = MinerStatus.Input()
        i.linked = m.phase == .ready
        i.online = m.online
        i.paused = m.limits.paused
        i.networkOn = m.networkOn
        i.pausedFromPhone = m.pausedFromPhone
        i.servingOwner = m.workingForOwner
        switch m.activity {
        case .working(let job, _): i.job = job.hasPrefix("paid-") ? .paid : .check
        case .downloading, .calibrating: i.job = .preparing
        case .waiting(let r): i.waitingReason = r
        case .paused: i.waitingReason = "Ready"
        }
        i.freeSeat = m.earning?.isThrottled ?? false
        i.model = MinerStatus.shortModel(m.currentModel) ?? "Qwen2.5 0.5B"
        i.idleMinutes = m.limits.idleMinutes
        return MinerStatus.of(i)
    }
}

struct MinerHome: View {
    @EnvironmentObject var m: AppModel
    @ObservedObject private var updater = AppModel.shared.updater

    var body: some View {
        let status = MinerStatusReader.status(m)
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                MinerHeader(status: status)
                if let why = WaitReason.of(status.line), status.word == .waiting {
                    WaitReasonRow(why: why).transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let n = m.relinked {
                        RelinkRow(notice: n).transition(.opacity.combined(with: .move(edge: .top)))
                    }
                    if showUpdate { UpdateBanner(updater: updater).transition(.opacity.combined(with: .move(edge: .top))) }
                    if status.word == .notMiningYet {
                        NewMacCards()
                    } else {
                        MiningActivityCard(live: AppModel.shared.live, status: status)
                        SeatHomeCard(blueButton: status.button != .start)
                        WalletHomeBlock()
                    }
                }
                .padding(.bottom, 4)
                .scrollGutter()
            }
            .scrollerInMargin()
            if status.word == .notMiningYet {
                Text(verbatim: "\(SystemInfo.productName) · \(SystemInfo.chip) · \(SystemInfo.memoryGB) GB")
                    .font(.system(size: 11)).foregroundStyle(.secondary).frame(maxWidth: .infinity).lineLimit(1)
            }
        }
        // the keyboard shortcuts, as invisible buttons behind the page (in the stack they took 36 points of spacing)
        .background {
            ZStack {
                Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut("q")
                Button("Close") { m.closePanel?() }.keyboardShortcut(.cancelAction)
                Button("Settings") { m.go(.settings) }.keyboardShortcut(",")
            }
            .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
        }
        .padding(16)
        .frame(width: PanelView.width, height: PanelSize.height, alignment: .top)
        .animation(.smooth(duration: 0.35), value: status)
        .animation(.smooth(duration: 0.35), value: m.relinked)
        .animation(.smooth(duration: 0.35), value: showUpdate)
        .onAppear { NativeWallet.shared.start() }
    }

    private var showUpdate: Bool { m.updateAvailable || updater.state != .idle }
}

// MARK: header

/// "X ● Mining   [Pause] 🔔 ⚙": the emblem, the dot (green and blinking while mining), the word and the one button.
struct MinerHeader: View {
    @EnvironmentObject var m: AppModel
    @ObservedObject var hub = Hub.shared
    let status: MinerStatus

    var body: some View {
        HStack(spacing: 8) {
            Emblem(size: 26).padding(.trailing, 2)
            MiningDot(on: status.mining)
            Text(word)
                .font(.system(size: 20, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .contentTransition(.opacity)
            Spacer(minLength: 6)
            button
            PanelIconButton(icon: "bell", label: Text("Alerts"), dot: hub.red ? .red : hub.blue ? .blue : nil) { m.go(.inbox) }
            PanelIconButton(icon: "gearshape", label: Text("Settings")) { m.go(.settings) }
        }
        .frame(minHeight: 32)
        .accessibilityElement(children: .contain)
    }

    private var word: LocalizedStringKey {
        switch status.word {
        case .mining: return "Mining"
        case .paused: return "Paused"
        case .waiting: return "Waiting"
        case .offline: return "Offline"
        case .notMiningYet: return "Not mining yet"
        }
    }

    @ViewBuilder private var button: some View {
        switch status.button {
        case .pause: Button("Pause") { m.pause() }.controlSize(.large).help(Text("Pause stops everything at once."))
        case .start: Button("Start") { m.startNow() }.buttonStyle(.borderedProminent).controlSize(.large)
        case .startAnyway: Button("Start Anyway") { m.startNow() }.controlSize(.large)
        case .none: EmptyView()
        }
    }
}

/// The status dot: green and blinking while the Mac mines (1.4 s, as on the boards), grey and still otherwise. With
/// Reduce Motion it stays green without blinking.
struct MiningDot: View {
    let on: Bool
    init(on: Bool) { self.on = on }
    var body: some View { LiveDot(color: on ? .green : Color.gray.opacity(0.7), blinks: on, size: 10) }
}

/// A dot that blinks like the Mining dot while `blinks` (down to a quarter and back, 1.4 s); still with Reduce Motion.
/// The wallet page's network line uses it too (F-17).
struct LiveDot: View {
    let color: Color
    let blinks: Bool
    var size: CGFloat = 10
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dim = false

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .opacity(blinks && dim && !reduceMotion ? 0.25 : 1)
            .accessibilityHidden(true)
            .onAppear { blink() }
            .onChange(of: blinks) { _, _ in blink() }
    }

    private func blink() {
        guard blinks, !reduceMotion else {
            withAnimation(.smooth(duration: 0.2)) { dim = false }
            return
        }
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { dim = false }
        DispatchQueue.main.async {
            guard blinks else { return }
            withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) { dim = true }
        }
    }
}

// MARK: update

/// "MLX Node 0.22.1 is ready · Smaller download, faster start. [Update]"; while it installs, its progress.
struct UpdateBanner: View {
    @EnvironmentObject var m: AppModel
    @ObservedObject var updater: Updater

    var body: some View {
        PanelCard {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("MLX Node \(version) is ready").font(.system(size: 13, weight: .semibold))
                    Text(line).font(.system(size: 11)).foregroundStyle(failed ? Color.red : .secondary)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true).monospacedDigit()
                }
                Spacer(minLength: 6)
                switch updater.state {
                case .idle:
                    Button("Update") { updater.update(to: m.latest?.version ?? "", size: m.latest?.size, model: m) }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                case .failed:
                    Button("Try Again") { updater.update(to: m.latest?.version ?? "", size: m.latest?.size, model: m) }.controlSize(.large)
                default:
                    ProgressView().controlSize(.small)
                }
            }
        }
        .animation(.smooth(duration: 0.2), value: updater.state)
    }

    private var version: String { updater.version ?? m.latest?.version ?? "" }
    private var failed: Bool { if case .failed = updater.state { return true }; return false }

    private var line: String {
        switch updater.state {
        case .downloading(let p): return p > 0 ? String(localized: "Downloading… \(Int((p * 100).rounded()))%") : String(localized: "Downloading…")
        case .verifying: return String(localized: "Checking signature…")
        case .installing: return String(localized: "Installing…")
        case .readyToRelaunch: return String(localized: "Restarting MLX Node…")
        case .failed(let message): return message
        case .manual(let message): return message
        case .idle:
            let first = (m.latest?.notes ?? "").split(separator: "\n").first.map(String.init)?
                .trimmingCharacters(in: CharacterSet(charactersIn: "•-· ").union(.whitespaces)) ?? ""
            return first
        }
    }
}

// MARK: mining activity

/// Mining activity: the job kind (or why it waits) at the right, two figures, the last 30 seconds' chart. Opens the
/// Mining Activity page.
struct MiningActivityCard: View {
    @EnvironmentObject var m: AppModel
    @ObservedObject var live: LiveStats
    let status: MinerStatus
    /// On the home screen the card opens Mining Activity; on that page it is just the card.
    var opensPage = true

    var body: some View {
        let mining = status.mining
        PanelCard(spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("Mining activity").font(.system(size: 13, weight: .semibold))
                if opensPage { CardChevron() }
                Spacer(minLength: 6)
                // on Waiting the reason is said once, under the header (F-16), so the card leaves it out
                Text(saidUnderHeader ? "" : MinerLine.text(status.line)).font(.system(size: 11)).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.tail).contentTransition(.opacity)
            }
            HStack(alignment: .top, spacing: 0) {
                MinerFigure(value: "\(mining ? (live.held ?? 0) : 0)", caption: Text("tokens a second"))
                Divider().frame(height: 46).padding(.horizontal, 12)
                MinerFigureBox(caption: Text("MLX mined today")) { MinedTodayLive(mining: mining) }
            }
            ZStack(alignment: .bottom) {
                Sparkline(live: live, shown: mining).opacity(mining ? 1 : 0)
                Rectangle().fill(Color.secondary.opacity(0.5)).frame(height: 2).opacity(mining ? 0 : 1)
            }
            .frame(height: 30)
            .animation(.smooth(duration: 0.35), value: mining)
        }
        .modifier(OptionalTap(on: opensPage) { m.go(.network) })
        .accessibilityElement(children: .combine)
    }

    private var saidUnderHeader: Bool { opensPage && status.word == .waiting && WaitReason.of(status.line) != nil }
}

// MARK: why it waits (0.22.5, F-16)

/// The words of the line under the header.
extension WaitReason {
    var reason: Text {
        switch self {
        case .onBattery: return Text("On battery.")
        case .away: return Text("You're using this Mac.")
        case .warm: return Text("Your Mac is warm.")
        case .lowPower: return Text("Low Power Mode is on.")
        case .outsideHours: return Text("Outside the hours you set.")
        }
    }

    /// `from`: the hour mining may start (Limits.hoursFrom), shown in the Mac's own time format.
    func ends(from hour: Int) -> Text {
        switch self {
        case .onBattery: return Text("Mining starts when this Mac is plugged in.")
        case .away(let n): return n == 1 ? Text("Mining starts after 1 minute away.") : Text("Mining starts after \(n) minutes away.")
        case .warm: return Text("Mining starts again when it has cooled down.")
        case .lowPower: return Text("Mining starts when you turn it off.")
        case .outsideHours: return Text("Mining starts at \(Self.clock(hour)).")
        }
    }

    /// "09:00" or "9:00 AM", as this Mac writes times.
    static func clock(_ hour: Int) -> String {
        let d = Calendar.current.date(bySettingHour: min(max(hour, 0), 23), minute: 0, second: 0, of: Date()) ?? Date()
        return d.formatted(date: .omitted, time: .shortened)
    }
}

/// "On battery. Mining starts when this Mac is plugged in.          Change"
struct WaitReasonRow: View {
    @EnvironmentObject var m: AppModel
    let why: WaitReason

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            (why.reason.foregroundStyle(.primary).fontWeight(.medium) + Text(verbatim: " ") + why.ends(from: m.limits.hoursFrom).foregroundStyle(.secondary))
                .font(.system(size: 12))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if why.changeOnThisMac {
                Button("Change") { m.go(.limits) }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .help(Text("Opens This Mac, where this limit is set"))
            }
        }
        .padding(.horizontal, 2)
        .accessibilityElement(children: .combine)
    }
}

/// A big figure with its caption under it (the Mining activity card's pair).
struct MinerFigure: View {
    let value: String
    let caption: Text
    var body: some View {
        MinerFigureBox(caption: caption) {
            Text(verbatim: value)
                .font(.system(size: 26, weight: .bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .contentTransition(.numericText())
        }
    }
}

/// The same pair around any figure (0.22.3: mined today counts live).
struct MinerFigureBox<Figure: View>: View {
    let caption: Text
    @ViewBuilder let figure: () -> Figure
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            figure()
            caption.font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// "+28.41", "+0.3541": MLX mined today, two decimals from 1, four under it.
enum MinedToday {
    /// "+0.01667": an invite share, five decimals (0.22.3, F-6/F-7).
    static func five(_ units: String?) -> String { LiveCount.text(Double(units ?? "0") ?? 0, decimals: 5) }
    static func text(_ units: String?) -> String {
        let v = (Double(units ?? "0") ?? 0) / 1_000_000
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "en_US")
        f.minimumFractionDigits = v >= 1 ? 2 : (v == 0 ? 0 : 4)
        f.maximumFractionDigits = v >= 1 ? 2 : 4
        return "+" + (f.string(from: NSNumber(value: v)) ?? "0")
    }
}

/// The Mining activity card's line, in the Mac's language.
enum MinerLine {
    static func text(_ l: MinerStatus.Line) -> String {
        switch l {
        case .job(let paid, let short, let model):
            let kind = paid ? String(localized: "Paid job") : String(localized: "Check job")
            if short { return String(localized: "\(kind) · short") }
            return model.map { "\(kind) · \($0)" } ?? kind
        case .preparing: return String(localized: "Getting the model ready")
        case .youPaused: return String(localized: "You paused mining")
        case .fromYourIPhone: return String(localized: "Paused from your iPhone")
        case .onBattery: return String(localized: "On battery · waiting for power")
        case .untilYouAway(let n): return n == 1 ? String(localized: "Starts after 1 minute away") : String(localized: "Starts after \(n) minutes away")
        case .coolingDown: return String(localized: "Cooling down")
        case .outsideHours: return String(localized: "Outside your hours")
        case .lowPowerMode: return String(localized: "Waits while Low Power Mode is on")
        case .ownModel: return String(localized: "Your local model is answering")
        case .offline: return String(localized: "No connection · trying again")
        case .noWallet: return ""
        }
    }
}

// MARK: seat

/// The seat: a dedicated seat is one row (opens the seats); a free seat says what a seat would mine here, with the
/// blue Get a Seat (unless Start is the blue button on this screen).
struct SeatHomeCard: View {
    @EnvironmentObject var m: AppModel
    let blueButton: Bool

    var body: some View {
        // before the first heartbeat answers, a placeholder of the seat row's own height, so the wallet card under
        // it never jumps down when the seat arrives
        if let e = m.earning {
            if e.dedicated { dedicated(e) } else { free(e) }
        } else {
            placeholder
        }
    }

    private var placeholder: some View {
        PanelList {
            HStack(spacing: 12) {
                Image(systemName: "square.stack.3d.up").font(.system(size: 15)).foregroundStyle(.tertiary).frame(width: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: "Core seat #0 · Full speed").font(.system(size: 13, weight: .medium))
                    Text(verbatim: "Mines up to ~0.00 MLX/h on this Mac").font(.system(size: 11))
                }
                .redacted(reason: .placeholder)
                Spacer(minLength: 6)
            }
            .frame(minHeight: 48)
            .accessibilityHidden(true)
        }
    }

    private func dedicated(_ e: HelloReply.Earning) -> some View {
        let perDay = e.currentOffer.map { HelloReply.Earning.value($0.perDay) } ?? HelloReply.Earning.value(e.perDayCap)
        let speed = e.isThrottled ? String(localized: "Jobs come now and then") : String(localized: "Full speed")
        return PanelList {
            Button { m.openNodes() } label: {
                HStack(spacing: 12) {
                    Image(systemName: "square.stack.3d.up").font(.system(size: 15)).foregroundStyle(BrandMark.orange).frame(width: 20)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: "\(e.seatTitle) · \(speed)").font(.system(size: 13, weight: .medium)).lineLimit(1)
                        Text("Mines up to \(HelloReply.Earning.rate(perDay)) on this Mac").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
                }
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.hoverRow)
        }
    }

    private func free(_ e: HelloReply.Earning) -> some View {
        let freeRate = e.freeDay.map { HelloReply.Earning.rate($0) } ?? "~0.0417 MLX/h"
        return PanelCard(spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "square.stack.3d.up").font(.system(size: 15)).foregroundStyle(.secondary).frame(width: 20).padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Free seat").font(.system(size: 13, weight: .semibold))
                    Text("Mines up to \(freeRate) · jobs come now and then").font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(alignment: .center, spacing: 10) {
                Group {
                    if let best = e.bestOffer, let x = e.maxTimes, x > 1 {
                        Text("A \(best.name) seat mines up to \(Self.times(x))× more on this Mac.")
                    } else {
                        Text("A dedicated seat mines more, with jobs non-stop.")
                    }
                }
                .font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                if blueButton {
                    Button("Get a Seat") { m.openNodes() }.buttonStyle(.borderedProminent).controlSize(.large)
                } else {
                    Button("Get a Seat") { m.openNodes() }.controlSize(.large)
                }
            }
        }
    }

    static func times(_ x: Double) -> String {
        x >= 10 ? String(Int(x.rounded())) : String(format: x == x.rounded() ? "%.0f" : "%.1f", x)
    }
}

// MARK: wallet (on home since 0.22.3: WalletHomeBlock in HomeWallet.swift)

/// "1,113.29", "2.0417" (board N22Home): two decimals from 10 MLX, four below.
enum HomeMLX {
    static func text(_ d: Decimal) -> String {
        let v = NSDecimalNumber(decimal: d).doubleValue
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "en_US")
        f.minimumFractionDigits = v >= 10 || v == 0 ? 2 : 4
        f.maximumFractionDigits = v >= 10 || v == 0 ? 2 : 4
        f.roundingMode = .down
        return f.string(from: NSDecimalNumber(decimal: d)) ?? "\(d)"
    }
}

/// A button that shares its row with others equally: blue (the screen's one accent button) or grey.
struct WideButton: View {
    let title: Text
    var blue = false
    let action: () -> Void
    var body: some View {
        if blue {
            Button(action: action) { title.font(.system(size: 13, weight: .semibold)).frame(maxWidth: .infinity, minHeight: 24) }
                .buttonStyle(.borderedProminent).controlSize(.large)
        } else {
            Button(action: action) { title.font(.system(size: 13, weight: .medium)).frame(maxWidth: .infinity, minHeight: 24) }
                .buttonStyle(.bordered).controlSize(.large)
        }
    }
}

// MARK: invite

/// "Invite Friends · 95 in your network · +0.1200 MLX today", or "Nobody yet".
struct InviteHomeRow: View {
    @EnvironmentObject var m: AppModel
    @ObservedObject private var w = NativeWallet.shared

    var body: some View {
        let r = w.referrals
        let people = (r?.levels ?? []).reduce(0, +)
        PanelList {
            Button { m.openWallet(page: .invite) } label: {
                HStack(spacing: 12) {
                    Image(systemName: "gift").font(.system(size: 15)).foregroundStyle(.secondary).frame(width: 20)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Invite Friends").font(.system(size: 13, weight: .medium))
                        if people > 0 {
                            HStack(spacing: 0) {
                                Text("\(people) in your network · ")
                                InviteTodayLive()
                                Text(verbatim: " ")
                                Text("MLX today")
                            }
                            .font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                        }
                    }
                    Spacer(minLength: 6)
                    if people == 0, r != nil { Text("Nobody yet").font(.system(size: 13)).foregroundStyle(.secondary) }
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
                }
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.hoverRow)
        }
    }
}

// MARK: a Mac without a wallet

/// Create your wallet, then the three ways to join (Freenoder · Get a seat · Buy MLX).
struct NewMacCards: View {
    @EnvironmentObject var m: AppModel
    @ObservedObject private var w = NativeWallet.shared

    var body: some View {
        PanelCard(spacing: 10) {
            Text("Create your wallet").font(.system(size: 17, weight: .bold))
            Text("Your Mac mines MLX into it. Touch ID opens it, and it takes about a minute.")
                .font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            MainButton(title: Text("Create Wallet")) { w.startCreate = true; m.openWallet() }
            HStack {
                Spacer()
                Button("I Have a Wallet") { w.startCreate = false; m.openWallet() }.controlSize(.large)
                Spacer()
            }
        }
        GroupLabel(Text("Three ways to join MLX"))
        ThreeWays()
    }
}

/// 1 Freenoder · 2 Get a seat · 3 Buy MLX, each with one line. "Up to N×" only with mlx.app's figure for this Mac.
struct ThreeWays: View {
    @EnvironmentObject var m: AppModel
    var free = Text("This Mac does AI work for the network and mines MLX on a free seat.")
    var buy = Text("Top up with crypto and hold the token, with or without a Mac.")

    var body: some View {
        PanelList {
            way(1, Text("Freenoder"), free, divider: true)
            way(2, Text("Get a seat"), SeatTimes.line(m.earning), divider: true)
            way(3, Text("Buy MLX"), buy, divider: false)
        }
    }

    private func way(_ n: Int, _ title: Text, _ line: Text, divider: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(verbatim: "\(n)").font(.system(size: 12, weight: .bold)).foregroundStyle(Color(nsColor: .windowBackgroundColor))
                .frame(width: 22, height: 22).background(Circle().fill(Color.primary.opacity(0.85)))
            VStack(alignment: .leading, spacing: 2) {
                title.font(.system(size: 13, weight: .semibold))
                line.font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) { if divider { Divider().opacity(0.7) } }
    }
}

/// "A dedicated seat mines up to 80× more on this Mac." with mlx.app's multiple for this Mac's chip, else no figure.
enum SeatTimes {
    static func line(_ e: HelloReply.Earning?) -> Text {
        if let x = e?.maxTimes, x > 1 { return Text("A dedicated seat mines up to \(SeatHomeCard.times(x))× more on this Mac.") }
        return Text("A dedicated seat mines more on this Mac, with jobs non-stop.")
    }
    static func short(_ e: HelloReply.Earning?) -> Text {
        if let x = e?.maxTimes, x > 1 { return Text("This Mac mines up to \(SeatHomeCard.times(x))× more") }
        return Text("This Mac mines more, with jobs non-stop")
    }
}

/// `tapCard` only where the card opens a page.
struct OptionalTap: ViewModifier {
    let on: Bool
    let action: () -> Void
    func body(content: Content) -> some View {
        if on { content.tapCard(action) } else { content }
    }
}
