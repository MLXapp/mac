import AppKit
import Combine
import Foundation
import ServiceManagement
import SwiftUI

/// Everything the app knows and does. The scheduler checks every few seconds whether the Mac is
/// idle, plugged in and cool; then it runs one test job at a time, watching ten times a second for
/// the owner to come back, and stops at once when they do.
@MainActor
final class AppModel: ObservableObject {
    enum Phase: Equatable { case starting, needsInvite, needsLink, ready, failed(String) }
    enum Activity: Equatable {
        case waiting(String)
        case paused
        case downloading(String, Double)
        case working(String, Int)
        case calibrating(Double)
    }
    struct Recent: Identifiable, Codable, Equatable {
        var id = UUID()
        let job: String
        let model: String
        let tokens: Int
        let tokPerSec: Double
        let stop: String
        let at: Date
        /// mlx.app's verdict on this answer (0.19): true matched other Macs', false didn't, nil not compared (yet).
        var checked: Bool? = nil

        /// "Check job" for the network's own known-answer stream, "Paid job" for a Compute API request.
        var kind: String { job.hasPrefix("paid-") ? String(localized: "Paid job") : String(localized: "Check job") }
    }
    struct Calibration: Codable, Equatable { let tokPerSec: Double; let model: String; let at: Date }

    /// What the panel shows. Everything lives in the one panel under the menu bar icon.
    enum Screen: Hashable { case home, settings, feedback, connect, invite, wallet, upgrade, inbox, forYou, network, limits, connectAgent }
    /// First-run steps (0.21: three): the model for this Mac, connect your coding agent, when you're away. None needs a
    /// wallet; network work waits until one is added.
    enum SetupStep: Int, CaseIterable { case join, wallet, mining }
    /// Connecting this Mac to a wallet in the browser.
    enum ConnectState: Equatable { case idle, waiting, done(String), failed(String) }

    @Published private(set) var screen: Screen = .home
    /// Slide direction for the next screen change.
    @Published private(set) var forward = true
    @Published private(set) var setupStep: SetupStep = .join
    /// True while the first-run steps are on screen (they stay up for limits and the speed test).
    @Published private(set) var setupOpen = false
    @Published private(set) var connectState: ConnectState = .idle
    /// Where the wallet's back button goes: the screen that opened it.
    @Published private(set) var walletReturn: Screen = .home
    /// The current connect request went to the browser (not the wallet in the panel).
    @Published private(set) var connectInBrowser = false
    private var connectTask: Task<Void, Never>?
    private var reRedeemed = false

    @Published private(set) var phase: Phase = .starting
    @Published private(set) var activity: Activity = .waiting("Starting…")
    @Published private(set) var account: String?
    /// The wallet this Mac works for changed without a connect started here: shown once in the panel ("Now linked to
    /// …", with the time) until the owner dismisses it or connects again, so a takeover can't go unnoticed.
    @Published private(set) var relinked: Relink? = Relink.load()
    @Published private(set) var jobsAllowed = false
    @Published private(set) var latest: HelloReply.Latest?
    /// MLX this Mac's wallet has earned for compute (from the last heartbeat).
    @Published private(set) var earning: HelloReply.Earning?
    @Published private(set) var recent: [Recent] = []
    @Published private(set) var calibration: Calibration?
    @Published private(set) var lastError: String?
    @Published private(set) var stopTimes: [Int] = []
    @Published private(set) var online = true
    @Published private(set) var today = DayStats.load()
    /// The model of the job running now (or last run), as shown in the menu: "Qwen2.5 0.5B · 4-bit".
    @Published private(set) var currentModel: String?
    /// mlx.app gives this Mac (a free seat) AI jobs now and then and said when to ask again: until then the Mac is ready
    /// and waiting, which the network counts as mining, and the panel says "Waiting for the next AI job".
    @Published private(set) var waitingForJob = false
    /// The home page's two disclosures (0.18.1): this Mac's seat under the Mac line, today's numbers under the status
    /// pill. Closed at launch, kept while MLX Node runs.
    @Published var homeMacOpen = false
    @Published var homeStatsOpen = false
    /// Live speed, samples and token count for the menu, published apart so they don't redraw everything.
    let live = LiveStats()
    @Published var limits: Limits = .load() {
        didSet {
            guard limits != oldValue else { return }
            limits.save()
            if limits.paused != oldValue.paused { Task { await heartbeat() } }
        }
    }
    /// The For the network switch (0.21): whether this Mac does network work at all. Stays as set; Pause never changes
    /// it. On for Macs set up before 0.21; the first run's "Serve the network when I'm away" sets it on a new Mac.
    @Published var networkOn: Bool = UserDefaults.standard.object(forKey: "network.on") as? Bool ?? true {
        didSet {
            guard networkOn != oldValue else { return }
            UserDefaults.standard.set(networkOn, forKey: "network.on")
            Task { await heartbeat(); await tick() }
        }
    }
    /// The last pause came from MLX on the owner's iPhone or iPad ("Paused · From your iPhone").
    @Published private(set) var pausedFromPhone = UserDefaults.standard.bool(forKey: "pause.phone") {
        didSet { UserDefaults.standard.set(pausedFromPhone, forKey: "pause.phone") }
    }
    /// Start Now with an idle time set (0.21): network work runs without waiting for the owner to be away, until Pause
    /// (or the next launch). With "Never" Start Now is today's manual Start.
    @Published private(set) var startedByHand = false
    /// The first run finished on this Mac (0.21; Macs linked before never see it).
    /// The panel shows the first run (or why MLX Node can't start) instead of the home screen.
    var showsSetup: Bool {
        if case .failed = phase { return true }
        return setupOpen || (phase != .ready && !firstRunDone)
    }
    var firstRunDone: Bool {
        get { UserDefaults.standard.bool(forKey: "firstRun.done") }
        set { UserDefaults.standard.set(newValue, forKey: "firstRun.done") }
    }

    /// Stepping aside for MLX Harness (mlx://yield): no new network jobs until it ends on its own or is resumed. Apart
    /// from the owner's pause (`limits.paused`), which it never changes.
    @Published private(set) var yielding: YieldState = { YieldState().save(); return YieldState() }()
    /// True while MLX Node steps aside for MLX Harness.
    var isYielded: Bool { self.yielding.isActive(at: Date()) }

    /// 0.20, rules of the road: the owner's own request starts at once; a check job running now lets go of the GPU (as
    /// on a pause) and network work waits until the owner has been quiet for `ownerQuietSeconds`. Time spent working
    /// for the owner mines nothing.
    @Published private(set) var ownerBusy = 0
    private(set) var ownerLast: Date?
    nonisolated static let ownerQuietSeconds: TimeInterval = 120
    nonisolated static let ownerReason = "Working for you"
    var workingForOwner: Bool {
        ownerBusy > 0 || (ownerLast.map { Date().timeIntervalSince($0) < AppModel.ownerQuietSeconds } ?? false)
    }
    func ownerBegan() {
        ownerBusy += 1
        ownerLast = Date()
        if !busy, phase == .ready, !stopping { setActivity(.waiting(AppModel.ownerReason)) }
    }
    func ownerEnded() {
        ownerBusy = max(0, ownerBusy - 1)
        ownerLast = Date()
    }

    private(set) var inviteCode: String? {
        get { UserDefaults.standard.string(forKey: "invite") }
        set { UserDefaults.standard.set(newValue, forKey: "invite") }
    }
    var walletName: String {
        get { UserDefaults.standard.string(forKey: "wallet") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "wallet") }
    }

    private(set) var key: DeviceKey?
    private var api: API?
    let worker = Worker()
    /// Updating MLX in place (the Update button in the panel).
    let updater = Updater()
    /// Set while an update installs: no new work starts and the running job lets go at once.
    private var stopping = false
    private var wakeObserver: NSObjectProtocol?
    private var calibrationSpec: CalibrationSpec?
    private var noJobsUntil = Date.distantPast
    /// Commit-then-open (0.10): the slice mlx.app asked for, sent with the next job request (no extra round trip).
    private var pendingOpen: OpenBody?
    /// 0.19.3: the next job, which came with the last result's reply. Used if the Mac asks within a minute; after a
    /// longer pause it asks /api/worker/job again (mlx.app hands the job out again either way).
    private var queuedJob: (reply: JobReply, at: Date)?
    /// What the panel says while there's no job and none is asked for (mlx.app's reason, without its full stop).
    private var noJobsReason = "No work right now"
    /// Seconds between heartbeats: mlx.app's `next` (10 s while commands from the phone are waiting), 10 to 120.
    private var helloEvery: Double = 60
    private var busy = false
    private var loops: [Task<Void, Never>] = []
    private var lastHello = Date.distantPast
    /// Commands from the phone carried out but not yet acknowledged to mlx.app.
    private var acks: [String] = []
    /// Saves the panel's place as it changes (0.14.3, `PanelMemory`).
    private var placeSink: AnyCancellable?

    var deviceID: String { key?.publicKeyHex ?? "" }
    var isBeta: Bool { true }

    // MARK: start

    func start() {
        guard key == nil else { return }
        guard openKey() else { return }
        if let d = UserDefaults.standard.data(forKey: "recent"), let r = try? JSONDecoder().decode([Recent].self, from: d) { recent = r }
        if let d = UserDefaults.standard.data(forKey: "calibration"), let c = try? JSONDecoder().decode(Calibration.self, from: d) { calibration = c }
        stopTimes = UserDefaults.standard.array(forKey: "stops") as? [Int] ?? []
        // 0.20: the local port for the owner's own tools (127.0.0.1 only, with the key in Application Support/MLX)
        OwnerService.shared.start()
        Task {
            await refreshPhase()
            await heartbeat()
            if phase == .ready { firstRunDone = true }
            if phase != .ready && !firstRunDone {
                setupStep = .join
                setupOpen = true
            } else {
                restorePanelPlace()
            }
            placeSink = rememberPanelPlace()
        }
        // after sleep the next heartbeat (and a newer version, if there is one) shouldn't wait for the minute
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in await self?.heartbeatAfterWake() }
        }
        loops = [
            Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(self?.helloEvery ?? 60))
                    await self?.heartbeat()
                    // wallet news for the wallet open in the panel, else the one this Mac works for
                    await WalletNews.shared.check(account: NativeWallet.shared.name ?? self?.account)
                    // witness the MLX ledger: check the newest checkpoint and cosign it (every ten minutes)
                    if let api = self?.api { await Witness.shared.tick(api: api) }
                }
            },
            Task { [weak self] in
                while !Task.isCancelled {
                    await self?.tick()
                    try? await Task.sleep(for: .seconds(4))
                }
            },
            Task { [weak self] in
                // sample the worker's live counter ten times a second
                while !Task.isCancelled {
                    guard let self else { return }
                    self.live.update(self.worker.live.snapshot(), peak: self.worker.live.takePeak(), now: ProcessInfo.processInfo.systemUptime)
                    if self.today.day != DayStats.key(for: Date()) { self.today = self.today.current() }
                    try? await Task.sleep(for: .milliseconds(100))
                }
            },
        ]
    }

    /// This Mac's device key and the API that signs with it. On failure the phase says why: the setup screen shows it
    /// with Try again (0.16.1; before, a Mac whose key couldn't be opened sat on Connect with a button that did nothing).
    private func openKey() -> Bool {
        guard SystemInfo.isAppleSilicon else {
            phase = .failed(String(localized: "MLX Node needs a Mac with Apple Silicon (M1 or later)."))
            return false
        }
        do {
            let k = try DeviceKey.loadOrCreate()
            key = k
            api = API(key: k)
            return true
        } catch {
            phase = .failed(error.localizedDescription)
            return false
        }
    }

    /// Start again after a failed start (the setup screen's Try again, or Connect while nothing could start).
    func retryStart() {
        guard key == nil else { return }
        phase = .starting
        start()
    }

    func refreshPhase() async {
        guard let api else { return }
        // since the public release no invite is needed: a Mac works once it's linked to a wallet
        do {
            let o = try await api.owner()
            online = true
            noteAccount(o.account)
            account = o.account
            phase = o.linked ? .ready : .needsLink
        } catch {
            online = false
            if phase == .starting {
                // offline at launch (a restart before Wi-Fi is up): a Mac that knew its wallet carries on as linked and
                // the next heartbeat that reaches mlx.app confirms it (or sends it to Connect if it was unlinked since).
                // Before 0.18.3 it opened the setup at Welcome, so the owner linked the Mac all over again.
                if account == nil, !walletName.isEmpty { account = walletName }
                phase = account == nil ? .needsLink : .ready
            }
        }
    }

    // MARK: invite + link

    func redeem(_ raw: String) async -> String? {
        guard let api else { return String(localized: "Not ready") }
        let code = raw.uppercased().replacingOccurrences(of: " ", with: "")
        struct Body: Encodable { let code: String }
        do {
            _ = try await api.post("api/worker/redeem", Body(code: code), as: OK.self)
            inviteCode = code
            await refreshPhase()
            await heartbeat()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Connect this Mac to a wallet: the wallet opens right here in the panel (or in the browser, if
    /// asked) with an open request from this Mac. The owner signs in or creates a wallet, confirms it's
    /// them and approves; this notices on its own and goes back to where it started.
    func connect(inBrowser: Bool = false) {
        // never a button that does nothing: nothing started yet (no device key) → try once more, else say why
        if api == nil { retryStart() }
        guard let api else {
            if case .failed(let why) = phase { connectState = .failed(why) }
            else { connectState = .failed(String(localized: "MLX Node is still starting. Try again in a moment.")) }
            return
        }
        // the wallet built into MLX Node (0.12): link straight away with Touch ID, or get a wallet onto this Mac first
        if !inBrowser {
            let native = NativeWallet.shared
            if native.hasWallet {
                connectTask?.cancel()
                connectInBrowser = false
                connectState = .waiting
                connectTask = Task {
                    do { try await native.linkThisMac() } catch {
                        connectState = NativeWallet.cancelled(error) ? .idle : .failed(error.localizedDescription)
                    }
                }
            } else {
                openWallet(returnTo: screen)
            }
            return
        }
        connectTask?.cancel()
        connectState = .waiting
        connectInBrowser = inBrowser
        // where to come back to: the setup step, Settings → Wallet, or the wallet itself (Macs sheet)
        let origin: Screen = screen == .wallet ? walletReturn : screen
        let fromWallet = screen == .wallet
        connectTask = Task {
            let before = (try? await api.owner())?.at ?? 0
            do {
                let url = try await api.linkURL(account: Signing.anyWallet)
                NSWorkspace.shared.open(url)
            } catch {
                connectState = .failed(error.localizedDescription)
                return
            }
            for _ in 0..<450 {  // 15 minutes, then the request has expired anyway
                try? await Task.sleep(for: .seconds(2))
                if Task.isCancelled { return }
                if let o = try? await api.owner(), o.linked, let a = o.account, (o.at ?? 0) > before {
                    await linked(a, origin: fromWallet ? nil : origin)
                    return
                }
            }
            connectState = .failed(String(localized: "Still waiting for your wallet. Connect again and approve this Mac in the wallet."))
        }
    }

    /// The `bind_device` body that links this Mac to `account` (the wallet in MLX Node signs and sends it).
    func bindBody(account: String, chain: String) throws -> [String: Canon] {
        guard let api else { throw API.Failure(message: String(localized: "MLX Node is still starting. Try again in a moment.")) }
        return try api.bindBody(account: account, chain: chain)
    }

    /// The wallet in MLX Node linked this Mac to `a` (no browser involved).
    func didLinkNatively(_ a: String) async { await linked(a, origin: nil) }

    /// The wallet linked this Mac to `a`. Coming from setup or Settings, the panel lets the wallet's
    /// "Mac linked" show for a moment, then slides back there; from the wallet's own Macs sheet it stays.
    private func linked(_ a: String, origin: Screen?) async {
        account = a
        walletName = a
        // the owner just connected this Mac here: an earlier "Now linked to …" notice has done its job
        if relinked != nil { dismissRelink() }
        phase = .ready
        withAnimation(.smooth(duration: 0.4)) { connectState = .done(a) }
        await heartbeat()
        guard let origin, screen == .wallet else { return }
        try? await Task.sleep(for: .seconds(1.6))
        if screen == .wallet { go(origin) }
    }

    /// Show the wallet in the panel (native since 0.12), on its home page or on `page`.
    func openWallet(returnTo: Screen? = nil, page: NativeWallet.Page? = nil) {
        NativeWallet.shared.show(page)
        walletReturn = returnTo ?? (screen == .wallet ? walletReturn : screen)
        go(.wallet)
    }

    /// The wallet's seats.
    func openNodes() { openWallet(page: .seats) }

    /// Buying the seat `tier` in the wallet; its back button returns to the screen that opened it (the upgrade screen).
    func openBuy(tier: String) { openWallet(page: .buySeat(tier)) }

    /// Compares the wallet mlx.app reports with the one this Mac last knew (`walletName`). A change to another wallet
    /// while no connect started on this Mac is waiting is recorded and shown in the panel.
    private func noteAccount(_ reported: String?) {
        let connecting = connectState == .waiting
        switch Relink.decide(reported: reported, known: walletName, connecting: connecting) {
        case .same, .leave:
            return
        case .record:
            if let reported { walletName = reported }
        case .notice:
            guard let reported else { return }
            walletName = reported
            let n = Relink(account: reported, at: Date())
            n.save()
            withAnimation(.smooth(duration: 0.35)) { relinked = n }
        }
    }

    /// The owner saw the "Now linked to …" notice.
    func dismissRelink() {
        Relink.clear()
        withAnimation(.smooth(duration: 0.35)) { relinked = nil }
    }

    func cancelConnect() {
        connectTask?.cancel()
        connectState = .idle
    }

    // MARK: navigation

    /// Opens the panel where it was when MLX Node last quit (0.14.3): the screen, the wallet's pages and where the
    /// wallet's back button leads. Only on a set-up Mac and only while nothing else has moved the panel since launch
    /// (an mlx:// link that opened Apps wins). The 24 words are never reopened.
    private func restorePanelPlace() {
        guard screen == .home, NativeWallet.shared.path.isEmpty, let mem = PanelMemory.load(),
              let s = Screen(memoryID: mem.screen), s != .home else { return }
        walletReturn = Screen(memoryID: mem.walletReturn) ?? .home
        if s == .wallet {
            let pages = mem.wallet.compactMap(NativeWallet.Page.init(memoryID:))
            NativeWallet.shared.show(nil)
            NativeWallet.shared.path = pages
            NativeWallet.shared.entry = min(mem.entry ?? 0, pages.count)
        }
        forward = true
        screen = s
    }

    /// Where each screen was opened from (0.18.1): its back button returns there (Apps from Settings goes back to
    /// Settings, from the notification centre back to it), else to the screen's usual parent.
    private var cameFrom: [Screen: Screen] = [:]

    /// The back button of `screen`: where it was opened from, else `fallback`.
    func goBack(fallback: Screen) {
        let from = screen
        let to = cameFrom[from].flatMap { $0 == from ? nil : $0 } ?? fallback
        cameFrom[from] = nil
        go(to, remember: false)
    }

    func go(_ s: Screen, remember: Bool = true) {
        if remember, s != screen, s != .home { cameFrom[s] = screen }
        // deeper screens slide in from the right; going back slides the other way
        forward = Self.depth(s) > Self.depth(screen)
        // Settings → Wallet starts fresh; coming back from the wallet keeps "Connected to …"
        if s == .connect, screen == .settings, case .done = connectState { connectState = .idle }
        // leaving the wallet (perhaps with a seat just bought): ask mlx.app now, so the panel shows the new seat at once
        let fromWallet = screen == .wallet && s != .wallet
        withAnimation(PanelMotion.page) { screen = s }
        if fromWallet { Task { await heartbeat() } }
    }

    private static func depth(_ s: Screen) -> Int {
        switch s {
        case .home: return 0
        case .settings, .upgrade, .inbox, .forYou, .network: return 1
        case .feedback, .connect, .invite, .limits, .connectAgent: return 2
        case .wallet: return 3
        }
    }

    func setupGo(_ s: SetupStep) {
        forward = s.rawValue > setupStep.rawValue
        withAnimation(.smooth(duration: 0.4)) {
            setupStep = s
            setupOpen = true
        }
    }

    /// Setup always ends running (23 Oct 2026: "new devices enter in started mode instead of paused"), even on a
    /// Mac that kept a paused setting from an earlier install.
    func finishSetup() {
        if limits.paused { limits.paused = false }
        startMining()
        firstRunDone = true
        applyLoginDefault()
        forward = true
        withAnimation(.smooth(duration: 0.4)) { setupOpen = false }
    }

    /// 0.22 (plan §4.2): mining starts at the end of the first run: network work on, "Pause while I use the Mac" off
    /// (no idle wait), not paused. The owner pauses with the home screen's button.
    func startMining() {
        if !networkOn { networkOn = true }
        if limits.idleMinutes != 0 || limits.paused {
            var l = limits
            l.idleMinutes = 0
            l.paused = false
            limits = l
        }
        Task { await tick() }
    }

    /// The tour's end of the first run: closes it without starting anything.
    func tourEndSetup() {
        firstRunDone = true
        withAnimation(.smooth(duration: 0.4)) { setupOpen = false }
    }

    /// Start or stop (manual mode), pause or resume (idle mode).
    func toggleRunning() {
        if limits.paused { resume() } else { pause() }
    }

    /// The status button's Pause (0.21): network work stops now; For you keeps answering; the switches stay.
    func pause() {
        startedByHand = false
        pausedFromPhone = false
        limits.paused = true
    }

    func resume() {
        pausedFromPhone = false
        limits.paused = false
        Task { await tick() }
    }

    /// Start Now: network work starts without waiting for the owner to be away (with "Never", today's manual Start).
    func startNow() {
        pausedFromPhone = false
        if !limits.manual { startedByHand = true }
        if !networkOn { networkOn = true }
        limits.paused = false
        Task { await tick() }
    }

    /// The limits the scheduler applies now: with Start Now and an idle time set, as if "Never".
    var effectiveLimits: Limits {
        guard startedByHand else { return limits }
        var l = limits
        l.idleMinutes = 0
        return l
    }

    // MARK: heartbeat

    func heartbeat() async {
        guard let api else { return }
        lastHello = Date()
        let (state, reason): (String, String) = {
            switch activity {
            // stepping aside for MLX Harness reports as paused: the Mac does no network work then, so it isn't
            // eligible to mine (lib/compute/rewards.ts `eligible`), and MLX World and the phone show it as paused
            case .paused: return ("paused", !networkOn && !limits.paused ? "Off" : isYielded && !limits.paused ? AppModel.yieldReason : "Paused")
            case .waiting(let r): return ("idle-waiting", r)
            case .downloading: return ("downloading", "")
            case .working(let j, _): return ("working", j)
            case .calibrating: return ("calibrating", "")
            }
        }()
        let s = stopTimes.sorted()
        let day = today.current()
        var body = HelloBody(
            app: SystemInfo.appVersion, os: SystemInfo.os, chip: SystemInfo.chip, memoryGB: SystemInfo.memoryGB, cores: SystemInfo.cores,
            state: state, reason: String(reason.prefix(80)), thermal: SystemInfo.thermal, onAC: SystemInfo.onAC, limits: limits,
            calibration: calibration.map { HelloBody.Calibration(tokPerSec: $0.tokPerSec, model: $0.model) },
            stops: .init(count: s.count, p50: s.isEmpty ? 0 : s[s.count / 2], max: s.last ?? 0))
        body.ack = acks
        body.today = .init(jobs: day.jobs, tokens: day.tokens, passRate: day.passRate)
        body.tps = (live.tokPerSec * 10).rounded() / 10
        let sentAcks = acks
        let sent = ContinuousClock.now
        do {
            let r = try await api.post("api/worker/hello", body, as: HelloReply.self)
            NetPing.shared.answered(since: sent)
            online = true
            acks.removeAll { sentAcks.contains($0) }
            if let cmds = r.commands, !cmds.isEmpty { apply(cmds) }
            jobsAllowed = r.jobs
            if let n = r.next { helloEvery = Double(min(max(n, 10), 120)) }
            if r.earning != earning { withAnimation(.smooth(duration: 0.4)) { earning = r.earning } }
            // the chart hums on a dedicated seat and beats like a heart on a free one (it eases between the two)
            live.steady = r.earning?.isThrottled == false
            // a dedicated seat now (just bought, or moved to this Mac): AI jobs come non-stop, so stop waiting at once
            if r.earning?.isThrottled == false, waitingForJob {
                noJobsUntil = .distantPast
                withAnimation(.smooth(duration: 0.35)) { waitingForJob = false }
            }
            if let a = r.account {
                noteAccount(a)
                account = a
            }
            if r.account == nil, phase == .ready { phase = .needsLink }
            // a new device key (0.5 moved it out of the Keychain) needs the saved invite redeemed again
            if !r.invited, let code = inviteCode, !reRedeemed {
                reRedeemed = true
                _ = await redeem(code)
            }
            calibrationSpec = r.calibration
            // a newer public build slides the update card in
            if r.latest != latest { withAnimation(.smooth(duration: 0.35)) { latest = r.latest } }
            // the hub (0.11): the app catalog and the announcements, fetched only when they changed
            let hub = Hub.shared
            hub.device = deviceID
            hub.nodeUpdate = updateAvailable
            hub.hello(catalogRev: r.catalogRev, inboxRev: r.inboxRev, seat: r.earning?.seat)
            // messages and gifts from mlx.app (Admin → Push, 0.16): fetched when the wallet's revision moves
            if let rev = r.msgRev, rev != hub.msgRev, r.account != nil { Task { await refreshMessages(rev: rev) } }
            autoUpdateNode()
        } catch {
            // no answer at all turns the wallet page's line red; an error mlx.app answered with is still an answer
            if NetPing.isNoAnswer(error) { NetPing.shared.noAnswer() } else if !(error is CancellationError) { NetPing.shared.answered(since: sent) }
            online = false
        }
    }

    /// The wallet's messages from mlx.app (Admin → Push): into the notification centre, a banner for each new one.
    func refreshMessages(rev: Int) async {
        guard let api else { return }
        struct Empty: Encodable {}
        guard let r = try? await api.post("api/worker/messages", Empty(), as: MessagesReply.self) else { return }
        Hub.shared.setMessages(r.items, rev: rev)
    }

    /// Claim a gift sent to this wallet (Admin → Push): mlx.app moves it on the ledger; the wallet shows it right after.
    func claimGift(_ id: String) async throws {
        guard let api else { throw API.Failure(message: String(localized: "MLX Node is still starting. Try again in a moment.")) }
        struct Claim: Encodable { let id: String }
        struct Done: Decodable { let ok: Bool? }
        _ = try await api.post("api/worker/claim", Claim(id: id), as: Done.self)
        Hub.shared.markClaimed(id)
        await NativeWallet.shared.refresh()
    }

    /// The network takes a few seconds to come back after sleep: try at 3, 10 and 30 seconds until mlx.app answers.
    private func heartbeatAfterWake() async {
        for delay in [3, 10, 30] {
            try? await Task.sleep(for: .seconds(delay))
            await heartbeat()
            if online { return }
        }
    }

    // MARK: commands from the phone

    /// Pause, resume or new limits sent from MLX.app on the owner's iPhone or iPad. Acknowledged with the next
    /// heartbeat, which comes a few seconds later so the phone sees the change quickly.
    private func apply(_ cmds: [HelloReply.Command]) {
        var l = limits
        for c in cmds where !acks.contains(c.id) {
            switch c.action {
            case "pause":
                l.paused = true
                pausedFromPhone = true
                startedByHand = false
            case "resume":
                l.paused = false
                pausedFromPhone = false
                // the phone has no network switch: its Resume turns network work back on
                if !networkOn { networkOn = true }
                // the owner pressed Resume on the phone, which shows a yielded Mac as paused: carry on now
                endYield()
            case "limits":
                // clamped before any number becomes an Int (a huge one would crash MLX Node)
                if let r = c.limits { l = r.applied(to: l) }
            default: break
            }
            acks.append(c.id)
        }
        l = l.clamped()
        if l != limits { withAnimation(.smooth(duration: 0.35)) { limits = l } }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            await self?.heartbeat()
        }
    }

    // MARK: stepping aside for another app (mlx://yield; MLX Harness was the first to ask)

    /// What the heartbeat says while MLX Node steps aside (English for mlx.app; the panel shows `yieldLine`).
    nonisolated static let yieldReason = "Paused for another app"
    /// The same in the Mac's language, for the panel.
    static var yieldLine: String { String(localized: "Paused for another app") }

    /// The reasons the scheduler keeps in `.waiting` (and Policy's) are English, because the heartbeat sends them to
    /// mlx.app (MLX World and MLX.app show them); this is the same reason in the Mac's language, for the panel. A
    /// reason from mlx.app itself (why there's no job) is shown as mlx.app wrote it.
    nonisolated static func waitingLine(_ r: String) -> String {
        switch r {
        case "Starting…": return String(localized: "Starting…")
        case "Ready": return String(localized: "Ready")
        case "Waiting for mlx.app": return String(localized: "Waiting for mlx.app")
        case "Offline": return String(localized: "Offline")
        case "No work right now": return String(localized: "No work right now")
        case "Updating MLX Node": return String(localized: "Updating MLX Node")
        case yieldReason, "Paused for MLX Harness": return String(localized: "Paused for another app")
        case ownerReason: return String(localized: "Working for you")
        case "Stopped": return String(localized: "Stopped")
        case "Paused": return String(localized: "Paused")
        case "Waiting for power": return String(localized: "Waiting for power")
        case "Low Power Mode is on": return String(localized: "Low Power Mode is on")
        case "Letting your Mac cool down": return String(localized: "Letting your Mac cool down")
        case "Working": return String(localized: "Working")
        case "Working while you're away": return String(localized: "Working while you're away")
        case "You're back": return String(localized: "You're back")
        case "Unplugged": return String(localized: "Unplugged")
        case "Low Power Mode": return String(localized: "Low Power Mode")
        case "Cooling down": return String(localized: "Cooling down")
        case "Outside your hours": return String(localized: "Outside your hours")
        default: break
        }
        // "Outside your hours (22:00–07:00)", "Starts after 3 min idle", "Starts after 45 s idle"
        if r.hasPrefix("Outside your hours ("), r.hasSuffix(")") {
            let span = r.dropFirst("Outside your hours (".count).dropLast()
            let parts = span.components(separatedBy: "–")
            if parts.count == 2 { return String(localized: "Outside your hours (\(parts[0])–\(parts[1]))") }
        }
        if r.hasPrefix("Starts after "), r.hasSuffix(" idle") {
            let mid = r.dropFirst("Starts after ".count).dropLast(" idle".count).split(separator: " ")
            if mid.count == 2, let n = Int(mid[0]) {
                if mid[1] == "min" { return String(localized: "Starts after \(n) min idle") }
                if mid[1] == "s" { return String(localized: "Starts after \(n) s idle") }
            }
        }
        return r
    }

    /// mlx://yield?by=harness&minutes=N: MLX Harness runs a model on this Mac. No new network jobs for N minutes
    /// (a repeated link extends it, never past 60 minutes from now); a job running now lets go of the GPU within a
    /// tenth of a second, as on a pause, and an idle model is unloaded so its memory is free at once. Never shows the
    /// panel and never changes the owner's pause.
    func yieldForHarness(minutes: Int) {
        var y = yielding
        y.extend(minutes: minutes, now: Date())
        let started = !isYielded
        y.save()
        withAnimation(.smooth(duration: 0.35)) { yielding = y }
        guard started else { return }
        let running = busy
        if !running {
            if phase == .ready, !stopping { setActivity(.paused) }
            Task { [worker] in await worker.unload() }
        }
        // a running job stops within a tenth of a second (`watch`): report the pause once it has
        Task {
            if running { try? await Task.sleep(for: .milliseconds(400)) }
            await heartbeat()
        }
    }

    /// mlx://resume?by=harness, the panel's Resume now, or Resume on the phone: carry on now (an owner pause stays).
    /// `kick` asks for the next job at once (the scheduler, which calls this when the time runs out, goes on itself).
    func endYield(kick: Bool = true) {
        guard yielding.until != nil else { return }
        let y = YieldState()
        y.save()
        withAnimation(.smooth(duration: 0.35)) { yielding = y }
        if case .paused = activity, phase == .ready, !busy, !stopping { setActivity(holdActivity() ?? .waiting("Ready")) }
        Task { await heartbeat() }
        if kick { Task { await tick() } }
    }

    // MARK: scheduler

    /// Every 4 seconds. A dedicated seat gets AI jobs back to back: as soon as a job's result is in, the next job is
    /// asked for, with every check made again first (pause, limits, battery, heat, the owner coming back, an update),
    /// so the GPU works without gaps. A free seat keeps its rhythm: one job per tick, and mlx.app holds the request for
    /// a random 1–9 s before handing out a short job.
    private func tick() async {
        while await step() && backToBack {}
    }

    /// AI jobs come back to back on this Mac's seat (mlx.app says the seat isn't throttled).
    private var backToBack: Bool { earning?.isThrottled == false }

    /// One scheduler step: true when a job ran to the end and its result was delivered.
    private func step() async -> Bool {
        guard phase == .ready, !busy, !stopping, !Task.isCancelled else { return false }
        if yielding.until != nil, !isYielded { endYield(kick: false) }  // stepping aside ran out: carry on
        if let hold = holdActivity() {
            setActivity(hold)
            return false
        }
        return await runOneJob()
    }

    /// What the Mac shows while it doesn't ask for a job, or nil when it's ready to ask for one now.
    private func holdActivity() -> Activity? {
        if limits.paused || isYielded || !networkOn { return .paused }
        if workingForOwner { return .waiting(AppModel.ownerReason) }
        let r = Policy.readiness(SystemInfo.conditions(), effectiveLimits)
        guard r.ok else { return .waiting(r.reason) }
        guard jobsAllowed else { return .waiting(online ? "Waiting for mlx.app" : "Offline") }
        // a throttled free seat is ready for its next AI job ("Ready": the network counts it as mining)
        guard Date() >= noJobsUntil else { return .waiting(waitingForJob ? "Ready" : noJobsReason) }
        return nil
    }

    private func setActivity(_ a: Activity) {
        if a != activity { activity = a }
    }

    /// Ask mlx.app for a job, run it and send the result. True only when the job ran to the end and mlx.app took the
    /// result (the scheduler then asks for the next one at once on a dedicated seat).
    private func runOneJob() async -> Bool {
        guard let api else { return false }
        busy = true
        defer { busy = false }
        struct Ask: Encodable { let memoryGB: Int; let open: OpenBody? }
        let reply: JobReply
        if let q = queuedJob, Date().timeIntervalSince(q.at) < 60 {
            queuedJob = nil
            reply = q.reply
        } else {
            queuedJob = nil
            do {
                let ask = Ask(memoryGB: SystemInfo.memoryGB, open: pendingOpen)
                pendingOpen = nil
                let sent = ContinuousClock.now
                reply = try await api.post("api/worker/job", ask, as: JobReply.self)
                // mlx.app says how long it held the request on purpose (0.22.5 servers); without that, no reading
                if let held = reply.heldMs { NetPing.shared.answered(since: sent, heldMs: held) }
            } catch {
                if NetPing.isNoAnswer(error) { NetPing.shared.noAnswer() }
                online = false
                lastError = error.localizedDescription
                return false
            }
        }
        guard let job = reply.job else {
            // a free seat gets AI jobs now and then: ask again when mlx.app says (5 s to 15 min); without a time, as
            // before, in 15 minutes
            let wait = reply.retryIn.map { min(max($0, 5), 15 * 60) } ?? 15 * 60
            noJobsUntil = Date().addingTimeInterval(wait)
            let throttled = reply.throttled == true
            if throttled != waitingForJob { withAnimation(.smooth(duration: 0.35)) { waitingForJob = throttled } }
            if throttled {
                // not a failure: the network is pacing a free seat
                lastError = nil
                setActivity(.waiting("Ready"))
            } else {
                let why = (reply.reason ?? "No work right now").trimmingCharacters(in: CharacterSet(charactersIn: ". "))
                noJobsReason = why.isEmpty ? "No work right now" : why
                setActivity(.waiting(noJobsReason))
            }
            return false
        }
        if waitingForJob { withAnimation(.smooth(duration: 0.35)) { waitingForJob = false } }
        // MLX Harness asked for the Mac while this job was on its way: leave it (mlx.app hands it out again)
        if isYielded {
            await worker.unload()
            setActivity(.paused)
            return false
        }
        await worker.setMemoryShare(limits.memoryPct)
        // download and load, stopping if the owner comes back
        if await worker.loadedModel != job.modelId {
            setActivity(.downloading(job.model, 0))
            let load = Task { [worker] in
                try await worker.load(job.modelId) { p in Task { @MainActor in self.updateDownload(job.model, p) } }
            }
            if await watch(load) != nil {
                await worker.unload()
                return false
            }
            if case .failure(let e) = await load.result {
                lastError = String(localized: "Couldn't load \(job.model): \(e.localizedDescription)")
                noJobsUntil = Date().addingTimeInterval(10 * 60)
                return false
            }
        }
        currentModel = AppModel.display(id: job.modelId)
        setActivity(.working(job.id, 0))
        let run = Task { [worker] in try await worker.run(prompt: job.prompt, maxTokens: job.maxTokens) }
        let stopped = await watch(run)
        let result = await run.result
        if let stopped {
            // time from the owner's first touch to the job letting go of the GPU
            let ms = Int(Date().timeIntervalSince(stopped.since) * 1000)
            if stopped.byOwner { recordStop(ms) }
            await worker.unload()
            setActivity(isYielded ? .paused : .waiting(stopped.reason))
        }
        switch result {
        case .success(let out):
            var body = ResultBody(job: job.id, outHash: out.outHash, tokens: out.tokens.count, promptTokens: out.promptTokens, tokPerSec: out.tokPerSec, ttftMs: out.ttftMs, ms: out.ms, stop: stopped == nil ? out.stop : "cancelled", text: out.text)
            // commit-then-open (0.10): the root over this run's hidden states goes with the result
            let committed = body.stop == "cancelled" ? nil : out.committed
            if let c = committed {
                body.ids = out.tokens
                body.commit = CommitInfo(v: Commit.version, root: c.root.hex, steps: c.steps, layers: c.layers, dtype: c.dtype)
            }
            // a finished job asks for the next one in the same request (0.19.3); the slice the previous result was asked
            // to open goes with it
            if body.stop != "cancelled" {
                body.next = true
                body.memoryGB = SystemInfo.memoryGB
                body.open = pendingOpen
                pendingOpen = nil
            }
            let sent = ContinuousClock.now
            let reply = try? await api.post("api/worker/result", body, as: ResultReply.self)
            if let reply {
                // with a next job the request may have been held on purpose; it says for how long (0.22.5 servers)
                if body.next != true { NetPing.shared.answered(since: sent) }
                else if let held = reply.next?.heldMs { NetPing.shared.answered(since: sent, heldMs: held) }
            }
            if let next = reply?.next { queuedJob = (next, Date()) }
            // mlx.app named one slice: it goes with the next job request (a lost one is only a missed check)
            if let ask = reply?.open, let c = committed, let o = c.open(j: ask.j, l: ask.l) {
                pendingOpen = OpenBody(job: job.id, j: ask.j, l: ask.l, x: o.x, h: o.h, o: o.o, path: o.path)
            }
            if body.stop != "cancelled" {
                // a result counts as checked only when mlx.app compared it with other Macs' answers to the same job
                // (`match`); a result that was only received is not a passed check
                let match = reply?.match
                today.record(tokens: out.tokens.count, checked: match != nil, passed: match == true)
                today.save()
            }
            let rec = Recent(job: job.id, model: AppModel.display(id: job.modelId), tokens: out.tokens.count, tokPerSec: out.tokPerSec, stop: body.stop, at: Date(),
                             checked: body.stop == "cancelled" ? nil : reply?.match)
            withAnimation(.smooth(duration: 0.4)) { recent = Array(([rec] + recent).prefix(20)) }
            if let d = try? JSONEncoder().encode(recent) { UserDefaults.standard.set(d, forKey: "recent") }
            lastError = nil
            return stopped == nil && body.stop != "cancelled" && reply != nil
        case .failure(let e):
            if stopped == nil { lastError = e.localizedDescription }
            return false
        }
    }

    private func updateDownload(_ model: String, _ p: Double) {
        if case .downloading = activity { activity = .downloading(model, p) }
    }

    struct Stopped { let reason: String; let since: Date; let byOwner: Bool }

    /// Watch a running task ten times a second; cancel it the moment work must stop.
    private func watch<T: Sendable>(_ task: Task<T, Error>) async -> Stopped? {
        let done = DoneFlag()
        Task { _ = await task.result; await done.set() }
        while !(await done.value) {
            if stopping {
                task.cancel()
                return Stopped(reason: "Updating MLX Node", since: Date(), byOwner: false)
            }
            // stepping aside for MLX Harness lets go of the GPU and the model's memory the same way as a pause
            if isYielded {
                task.cancel()
                return Stopped(reason: AppModel.yieldReason, since: Date(), byOwner: false)
            }
            if !networkOn {
                task.cancel()
                return Stopped(reason: "Off", since: Date(), byOwner: false)
            }
            // the owner's own request takes the GPU (0.20)
            if ownerBusy > 0 {
                task.cancel()
                return Stopped(reason: AppModel.ownerReason, since: Date(), byOwner: true)
            }
            let c = SystemInfo.conditions()
            if let why = Policy.mustStop(c, effectiveLimits) {
                let byOwner = c.idleSeconds < 1.0
                task.cancel()
                return Stopped(reason: why, since: byOwner ? Date().addingTimeInterval(-c.idleSeconds) : Date(), byOwner: byOwner)
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return nil
    }

    private func recordStop(_ ms: Int) {
        stopTimes = Array((stopTimes + [ms]).suffix(50))
        UserDefaults.standard.set(stopTimes, forKey: "stops")
    }

    // MARK: calibration

    /// A fixed run on the smallest model to measure this Mac (asked for by the owner, so it runs now).
    func calibrate() async -> String? {
        guard !busy, !stopping else { return String(localized: "MLX Node is busy. Try again in a moment.") }
        busy = true
        defer { busy = false }
        let spec = calibrationSpec ?? CalibrationSpec(modelId: "mlx-community/Qwen2.5-0.5B-Instruct-4bit", prompt: "Write a short story of about 200 words about a lighthouse keeper who learns to code.", maxTokens: 256)
        await worker.setMemoryShare(limits.memoryPct)
        currentModel = AppModel.display(id: spec.modelId)
        setActivity(.calibrating(0))
        do {
            try await worker.load(spec.modelId) { p in Task { @MainActor in self.activity = .calibrating(p * 0.6) } }
            setActivity(.calibrating(0.7))
            let out = try await worker.run(prompt: spec.prompt, maxTokens: spec.maxTokens)
            await worker.unload()
            let c = Calibration(tokPerSec: out.tokPerSec, model: spec.modelId.components(separatedBy: "/").last ?? spec.modelId, at: Date())
            calibration = c
            if let d = try? JSONEncoder().encode(c) { UserDefaults.standard.set(d, forKey: "calibration") }
            setActivity(.waiting("Ready"))
            await heartbeat()
            return nil
        } catch {
            await worker.unload()
            setActivity(.waiting("Ready"))
            return error.localizedDescription
        }
    }

    // MARK: feedback

    func sendFeedback(_ text: String, diagnostics: Bool) async -> String? {
        guard let api else { return String(localized: "Not ready") }
        struct Body: Encodable { let text: String; let diagnostics: [String: String]? }
        var d: [String: String]? = nil
        if diagnostics {
            let s = stopTimes.sorted()
            d = [
                "app": SystemInfo.appVersion, "os": SystemInfo.os, "chip": SystemInfo.chip, "memoryGB": "\(SystemInfo.memoryGB)",
                "thermal": SystemInfo.thermal, "onAC": "\(SystemInfo.onAC)", "activity": "\(activity)", "limits": "\(limits)",
                "stopsMs": s.map(String.init).joined(separator: ","), "lastError": lastError ?? "", "key": key?.kind.rawValue ?? "",
            ]
        }
        do {
            _ = try await api.post("api/worker/feedback", Body(text: text, diagnostics: d), as: OK.self)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    // MARK: misc

    /// "mlx-community/Llama-3.2-1B-Instruct-4bit" → "Llama 3.2 1B · 4-bit".
    nonisolated static func display(id: String) -> String {
        var base = id.components(separatedBy: "/").last ?? id
        var bits: String?
        for b in ["3", "4", "6", "8"] where base.lowercased().hasSuffix("-\(b)bit") {
            bits = "\(b)-bit"
            base = String(base.dropLast(5))
        }
        for word in ["-Instruct", "-Chat", "-it"] where base.hasSuffix(word) { base = String(base.dropLast(word.count)) }
        base = base.replacingOccurrences(of: "-", with: " ")
        return bits.map { "\(base) · \($0)" } ?? base
    }

    var updateAvailable: Bool {
        guard let v = latest?.version else { return false }
        return UpdateKit.isNewer(v, than: SystemInfo.appVersion)
    }

    /// MLX Node updates itself (0.11, decided 28 Oct 2026): once a newer public build is offered and this Mac is in its
    /// rollout, it installs it on its own, while the panel is closed, once per version (a failure leaves the Update
    /// button, as before). Off with Settings → General → Update automatically.
    func autoUpdateNode() {
        guard Hub.shared.autoUpdate, updateAvailable, let v = latest?.version, !updater.busy, !panelOpen else { return }
        let rollout = Hub.shared.nodeEntry?.version == v ? Hub.shared.nodeEntry?.rollout ?? 100 : 100
        guard Hub.inRollout(device: deviceID, app: "node", version: v, pct: rollout) else { return }
        let key = "autoUpdate.tried.\(v)"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        updater.update(to: v, size: latest?.size, model: self)
    }

    /// The CI tour's pictures of the home page (`--selftest-tour`, never in normal use): a linked Mac at work on a Core
    /// seat, with example numbers for today and its last jobs. Nothing is saved and nothing is sent.
    func tourHome(earning e: HelloReply.Earning, jobs: Int, tokens: Int, checked: Int, passed: Int) {
        phase = .ready
        setupOpen = false
        account = "luca.mlx"
        earning = e
        online = true
        activity = .working("tour", 0)
        var d = DayStats(day: DayStats.key(for: Date()))
        d.jobs = jobs
        d.tokens = tokens
        d.checked = checked
        d.passed = passed
        today = d
        let model = "Qwen2.5 0.5B · 4-bit"
        currentModel = model
        // 30 s of a dedicated seat's hum at ~400 tok/s, so the chart and the number look as they do at work
        live.steady = true
        let start = ProcessInfo.processInfo.systemUptime - 30
        for i in 0 ..< 300 {
            let rate = 392 + 12 * sin(Double(i) / 9) + Double((i * 37) % 7)
            live.update(LiveCounter.Snapshot(phase: .generating, tokPerSec: rate, tokens: i * 40), now: start + Double(i) * 0.1)
        }
        recent = [76, 84, 91].map { n in
            Recent(job: "qwen05-2s\(n)", model: model, tokens: 160, tokPerSec: 402, stop: "length", at: Date().addingTimeInterval(-Double(n) * 9), checked: true)
        }
    }

    /// The tour (0.21): one of the home screen's twelve states, with example numbers. Nothing is saved or sent.
    enum TourState: String, CaseIterable {
        case mining, freeSeat, paused, waiting, waitingWarm, offline, update, noWallet, pausedPhone
    }

    /// The seat the tour started with (a Core seat), so the free-seat picture can swap it and put it back.
    private static var tourSeat: HelloReply.Earning?

    func tourState(_ t: TourState) {
        if Self.tourSeat == nil { Self.tourSeat = earning }
        earning = Self.tourSeat
        firstRunDone = true
        phase = .ready
        online = true
        latest = nil
        networkOn = true
        pausedFromPhone = false
        startedByHand = false
        var l = limits
        l.paused = false
        l.idleMinutes = 0
        limits = l
        ownerBusy = 0
        ownerLast = nil
        activity = .working("tour", 0)
        // the wallet page's network line, with an example reading (F-17)
        NetPing.shared.note(24)
        switch t {
        case .mining:
            break
        case .freeSeat:
            let free = #"{"units":0,"weight":0.125,"today":"354100","mined":"2041700","perDayCap":"1000000","perDayCapSmall":"1000000","score":0,"started":true,"seat":"free","throttled":true,"macTier":"M","chip":"M4 Pro","freePerDay":"1000000","best":"M","maxTimes":80,"offers":[{"tier":"M","name":"Pro","price":1000,"units":10,"perDay":"80000000","fullPerDay":"80000000","times":80,"lockDays":7,"fits":"full"}]}"#
            earning = try? JSONDecoder().decode(HelloReply.Earning.self, from: Data(free.utf8))
        case .paused:
            limits.paused = true
            activity = .paused
        case .waiting:
            limits.idleMinutes = 3
            limits.onlyOnAC = true
            activity = .waiting("Waiting for power")
        case .waitingWarm:
            // a wait the owner didn't set: no Change on the line under the header (F-16)
            activity = .waiting("Letting your Mac cool down")
        case .offline:
            online = false
            activity = .waiting("Offline")
        case .update:
            latest = try? JSONDecoder().decode(HelloReply.Latest.self, from: Data(#"{"version":"0.22.1","notes":"Smaller download, faster start."}"#.utf8))
        case .noWallet:
            phase = .needsLink
            activity = .waiting("Ready")
        case .pausedPhone:
            limits.paused = true
            pausedFromPhone = true
            activity = .paused
        }
    }

    /// The panel is on screen (set by PanelController): MLX Node doesn't restart itself under the owner's eyes.
    var panelOpen = false {
        // 0.22: the home screen shows the wallet, so it refreshes while the panel is open and rests while it's closed
        didSet {
            guard panelOpen != oldValue else { return }
            if panelOpen { NativeWallet.shared.start() } else { NativeWallet.shared.stop() }
        }
    }
    /// Closes the panel (set by PanelController; the ✕ on the main page). The panel no longer closes on outside clicks.
    var closePanel: (() -> Void)?

    /// Before the new version is swapped in: start nothing new, stop the job running now (it lets go of the GPU
    /// within a tenth of a second, as when the owner comes back) and free the model's memory.
    func stopForUpdate() async {
        stopping = true
        setActivity(.waiting("Updating MLX Node"))
        var waited = 0
        while busy && waited < 80 {
            try? await Task.sleep(for: .milliseconds(100))
            waited += 1
        }
        await worker.unload()
    }

    /// The update didn't install: carry on working.
    func resumeAfterUpdate() {
        stopping = false
        setActivity(.waiting("Ready"))
    }

    var invitePage: URL {
        var c = URLComponents(string: "https://mlx.app/beta")!
        if let code = inviteCode { c.queryItems = [URLQueryItem(name: "code", value: code)] }
        return c.url!
    }

    /// Asking macOS (SMAppService) is a round trip to a system service, and Settings asked on every redraw (0.21.1:
    /// part of why Settings felt stuck). Read once, again each time Settings opens, and after a change.
    private var loginItemOn: Bool?
    var launchAtLogin: Bool {
        get {
            if let v = loginItemOn { return v }
            let v = SMAppService.mainApp.status == .enabled
            loginItemOn = v
            return v
        }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch { lastError = error.localizedDescription }
            loginItemOn = SMAppService.mainApp.status == .enabled
            objectWillChange.send()
        }
    }
    /// 0.22.5 (F-15: "default on", then "keep it to new installs only"): a new install registers the login item
    /// at the end of its first run (`finishSetup`). Macs set up before keep whatever they had. Once only, behind a saved
    /// flag, so someone who turns it off afterwards stays off. macOS shows its own notice. A register that fails (or
    /// needs approval in System Settings) is left as it is and never tried again in a loop.
    func applyLoginDefault() {
        let d = UserDefaults.standard
        guard !d.bool(forKey: Self.loginDefaultKey) else { return }
        d.set(true, forKey: Self.loginDefaultKey)
        if SMAppService.mainApp.status != .enabled { try? SMAppService.mainApp.register() }
        loginItemOn = SMAppService.mainApp.status == .enabled
        objectWillChange.send()
    }
    static let loginDefaultKey = "loginItem.defaultOn.v1"

    func refreshLoginItem() {
        let v = SMAppService.mainApp.status == .enabled
        if v != loginItemOn { loginItemOn = v; objectWillChange.send() }
    }

    /// Remove the beta invite from this Mac (Settings). Work goes on: invites are no longer needed.
    func forgetInvite() {
        inviteCode = nil
        reRedeemed = true
        Task { await heartbeat() }
    }

    var currentInvite: String? { inviteCode }
}

private actor DoneFlag {
    var value = false
    func set() { value = true }
}
