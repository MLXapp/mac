import AppKit
import Foundation
import SwiftUI

/// `"MLX Node.app/Contents/MacOS/MLX" --selftest`: checks this build end to end without the UI.
/// Signs a heartbeat to mlx.app (proves the signature format matches the server), then downloads
/// the smallest beta model and runs one greedy job on the GPU. Used by CI and for support.
enum SelfTest {
    /// `"/Volumes/MLX Node/MLX Node.app/Contents/MacOS/MLX" --selftest-install [--eject]`: what pressing Install does,
    /// without the window (CI runs it from the notarized disk image). Exit 0 with "installed: <path> (before: <v>)".
    static func install() async -> Int32 {
        func say(_ s: String) { FileHandle.standardOutput.write(Data((s + "\n").utf8)) }
        let here = Bundle.main.bundleURL
        say("MLX Node \(SystemInfo.appVersion) install test from \(here.path)")
        guard DiskImage.isRunningFromDiskImage(here) else {
            say("not running from a disk image (real path: \(Translocation.realPath(of: here) ?? "?"))")
            return 5
        }
        let client = UpdaterClient()
        defer { client.close() }
        do {
            let done = try await client.installFromDisk(source: here.path, eject: CommandLine.arguments.contains("--eject"))
            say("installed: \(done.path) (before: \(done.previous ?? "none"))")
            return 0
        } catch {
            say("install failed: \(error.localizedDescription)")
            return 6
        }
    }

    /// The catalog, its signature, the shared rollout vector and an installed-apps scan, or nil if any fails.
    @MainActor static func hubCheck() async -> String? {
        // lib/apps/core.ts and scripts/test/apps.test.mts: sha256("trader:0.1.35:abc") → 77 (mod 100)
        guard Hub.inRollout(device: "abc", app: "trader", version: "0.1.35", pct: 78), !Hub.inRollout(device: "abc", app: "trader", version: "0.1.35", pct: 77) else {
            return nil
        }
        struct Signed: Decodable { let payload: String; let sig: String; let key: String }
        guard let (data, resp) = try? await URLSession.shared.data(from: API.baseURL.appendingPathComponent("api/apps")),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let s = try? JSONDecoder().decode(Signed.self, from: data),
              Hub.verify(payload: s.payload, sig: s.sig, key: s.key),
              let apps = try? JSONDecoder().decode([CatalogApp].self, from: Data(s.payload.utf8)) else { return nil }
        let svc = UpdaterClient()
        let found = await svc.scanApps(apps.filter { !$0.isNode }.map(\.bundleId))
        svc.close()
        return "\(apps.count) apps (\(apps.map { "\($0.name) \($0.version ?? "–")" }.joined(separator: ", "))), \(found.count) installed here"
    }

    /// The 31 languages MLX Node speaks, as Apple codes (mlx.app's LOCALES; zh → zh-Hans, zh-hant → zh-Hant).
    static let languages = ["en", "zh-Hans", "zh-Hant", "hi", "es", "ar", "bn", "pt", "ru", "ja", "de", "fr", "ur", "id", "tr",
                            "vi", "ko", "it", "fa", "th", "pl", "uk", "nl", "ms", "fil", "sw", "ta", "te", "mr", "gu", "el"]

    /// `Bundle.main.localizations.count`, how many of `languages` have a compiled Localizable.strings, and which don't.
    static func localizationCheck() -> (declared: Int, compiled: Int, missing: [String]) {
        let b = Bundle.main
        // English is the development language: its text is the code's, so it only needs its en.lproj
        let missing = languages.filter { l in
            l == "en" ? !b.localizations.contains("en")
                : b.path(forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: l) == nil
        }
        return (b.localizations.count, languages.count - missing.count, missing)
    }

    static func run() async -> Int32 {
        func say(_ s: String) { FileHandle.standardOutput.write(Data((s + "\n").utf8)) }
        do {
            say("MLX Node \(SystemInfo.appVersion) self-test on \(SystemInfo.os), Apple \(SystemInfo.chip), \(SystemInfo.memoryGB) GB")
            // every language of the site (lib/i18n/config.ts LOCALES, 31) must ship: a Release build without them exits 8
            let langs = localizationCheck()
            say("localizations: \(langs.declared) declared, \(langs.compiled) with their strings (\(langs.missing.isEmpty ? "none missing" : "missing " + langs.missing.joined(separator: ", ")))")
            #if !DEBUG
            if langs.declared < Self.languages.count || langs.compiled < Self.languages.count { return 8 }
            #endif
            // fair use (0.14.4): the sandboxed app must be able to read which Mac it is, or one Mac could count many times
            guard let hwid = SystemInfo.hardwareID, hwid.count == 64 else {
                say("hardware id: the Mac's hardware UUID couldn't be read")
                return 9
            }
            say("hardware id: ok (\(hwid.prefix(8))…, hashed on this Mac)")
            let key = try DeviceKey.loadOrCreate()
            say("device key: \(key.kind.rawValue) \(key.publicKeyHex.prefix(12))…")
            let api = API(key: key)
            say("chain: \(try await api.chain()) at \(api.base.absoluteString)")
            let hello = HelloBody(
                app: SystemInfo.appVersion, os: SystemInfo.os, chip: SystemInfo.chip, memoryGB: SystemInfo.memoryGB, cores: SystemInfo.cores,
                state: "off", reason: "self-test", thermal: SystemInfo.thermal, onAC: SystemInfo.onAC, limits: Limits(), calibration: nil,
                stops: .init(count: 0, p50: 0, max: 0))
            let r = try await api.post("api/worker/hello", hello, as: HelloReply.self)
            say("signed heartbeat accepted: invited=\(r.invited) jobs=\(r.jobs)")
            guard let seats = seatDecoding() else {
                say("seats: the earning reply (0.9.2 seat fields) didn't decode as expected")
                return 4
            }
            say("seats: \(seats)")
            let link = try await api.linkURL(account: Signing.anyWallet)
            say("link url ok (\(link.absoluteString.count) chars)")
            // the wallet built into MLX Node (0.12): the shared keychain group (signed builds) and the ledger's public reads
            if let problem = SharedWallet.selfTest() {
                say("shared wallet: \(problem)")
                if CommandLine.arguments.contains("--need-shared-wallet") { return 6 }
            } else {
                say("shared wallet: ok (keychain group \(SharedWallet.accessGroup))")
            }
            let token = try await Ledger.token()
            let offers = try await Ledger.seatOffers()
            say("wallet: chain \(await Ledger.chain()), MLX \(token.price), \(offers.count) seats on sale")
            // the installer service inside the app (Contents/XPCServices) must answer, or 0.8.2+ can't update itself
            let updater = UpdaterClient()
            let answer = await updater.ping()
            updater.close()
            guard let answer else {
                say("updater: the installer service (MLXUpdater.xpc) didn't answer")
                return 3
            }
            say("updater: \(answer)")
            // the hub (0.11): the catalog from mlx.app with a valid signature, the rollout rule shared with the server,
            // and the installer service finding the other MLX apps (none on CI's Mac: an empty list is the answer)
            switch await hubCheck() {
            case .some(let line): say("hub: \(line)")
            case .none:
                say("hub: the app catalog didn't load or its signature didn't check")
                return 7
            }
            if CommandLine.arguments.contains("--no-model") { return 0 }
            let w = Worker()
            await w.setMemoryShare(50)
            let t0 = Date()
            try await w.load("mlx-community/Qwen2.5-0.5B-Instruct-4bit") { _ in }
            say(String(format: "model loaded in %.1f s", Date().timeIntervalSince(t0)))
            // sample the live meter the menu uses while the job runs
            let live = w.live
            let sampler = Task { () -> (peak: Double, mean: Double) in
                var xs: [Double] = []
                while !Task.isCancelled {
                    let s = live.snapshot()
                    if s.phase == .generating, s.tokPerSec > 0 { xs.append(s.tokPerSec) }
                    try? await Task.sleep(for: .milliseconds(100))
                }
                return (xs.max() ?? 0, xs.isEmpty ? 0 : xs.reduce(0, +) / Double(xs.count))
            }
            let out = try await w.run(prompt: "List the planets of the solar system in order from the Sun.", maxTokens: 48)
            sampler.cancel()
            let meter = await sampler.value
            say(String(format: "generated %ld tokens at %.1f tok/s, first token %ld ms, stop=%@", out.tokens.count, out.tokPerSec, out.ttftMs, out.stop))
            say(String(format: "live meter: %.1f tok/s mean, %.1f peak (1 s window, as the menu shows), %ld tokens counted", meter.mean, meter.peak, live.snapshot().tokens))
            let pod = Worker.podReady
            say("pod-ready: jaccl=\(pod.jaccl) rdma=\(pod.rdma)")
            say("output hash \(out.outHash)")
            say("text: \(out.text.replacingOccurrences(of: "\n", with: " ").prefix(160))")
            // commit-then-open (0.10): the run's commitment, a fixture of openings for mlx.app's verifier, and what
            // recording costs (the same job again without it)
            guard let c = out.committed else {
                say("commit: the run recorded no commitment")
                return 5
            }
            say("commit: \(c.steps) steps × \(c.layers) layers, \(c.dtype), root \(c.root.hex.prefix(16))…")
            if CommandLine.arguments.contains("--commit-out") {
                var openings: [[String: Any]] = []
                for j in stride(from: 1, through: c.steps, by: max(1, c.steps / 6)) {
                    for l in [0, 1, c.layers / 2, c.layers - 2, c.layers - 1] {
                        if let o = c.open(j: j, l: l) { openings.append(["j": j, "l": l, "x": o.x, "h": o.h, "o": o.o, "path": o.path]) }
                    }
                }
                let fixture: [String: Any] = ["chip": SystemInfo.chip, "ids": out.tokens, "steps": c.steps, "layers": c.layers, "dtype": c.dtype, "root": c.root.hex, "openings": openings]
                // the app is sandboxed: the file goes in its container's temporary folder, and CI copies it from there
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("commit-fixture.json")
                do {
                    try JSONSerialization.data(withJSONObject: fixture).write(to: url)
                    say("commit: \(openings.count) openings written to \(url.path)")
                } catch {
                    say("commit: couldn't write the fixture: \(error.localizedDescription)")
                }
            }
            // what recording costs, warm: off, on, off, on (the first run above also warmed the GPU up)
            var off: [Double] = [], on: [Double] = []
            var same = true
            for k in 0 ..< 4 {
                CommitRecorder.shared.disabled = k % 2 == 0
                let r = try await w.run(prompt: "List the planets of the solar system in order from the Sun.", maxTokens: 48)
                if k % 2 == 0 { off.append(r.tokPerSec) } else { on.append(r.tokPerSec) }
                same = same && r.outHash == out.outHash
            }
            CommitRecorder.shared.disabled = false
            let mean = { (xs: [Double]) in xs.reduce(0, +) / Double(max(1, xs.count)) }
            say(String(format: "recording cost: %.1f tok/s with, %.1f without (%+.1f%%), same tokens: %@", mean(on), mean(off), (mean(on) / max(0.001, mean(off)) - 1) * 100, same ? "yes" : "no"))
            return out.tokens.isEmpty ? 2 : 0
        } catch {
            say("self-test failed: \(error.localizedDescription)")
            return 1
        }
    }

    /// The earning shapes the panel reads: mlx.app's seat fields (0.9.2: a free M4 Pro, Ultra running as Pro there), a
    /// dedicated seat, and an older reply without any of them, and the per-hour rates the panel shows (0.9.4: "~0.83
    /// MLX/h"). Nil when one decodes or formats wrong.
    static func seatDecoding() -> String? {
        let base = #""units":0,"weight":0.125,"today":"0","mined":"0","perDayCap":"1000000","perDayCapSmall":"20000000","score":0,"started":true"#
        let free = "{" + base + #","usdPerMlx":0.01,"seat":"free","throttled":true,"macTier":"M","chip":"M4 Pro","freePerDay":"1000000","best":"M","maxTimes":80,"offers":[{"tier":"N","name":"Nano","price":50,"units":0.5,"perDay":"4000000","fullPerDay":"4000000","times":4,"lockDays":20,"fits":"full"},{"tier":"M","name":"Pro","price":1000,"units":10,"perDay":"80000000","fullPerDay":"80000000","times":80,"lockDays":7,"fits":"full"},{"tier":"L","name":"Ultra","price":4000,"units":40,"perDay":"80000000","fullPerDay":"320000000","times":80,"lockDays":3,"fits":"reduced","earnsAs":"Pro"}]}"#
        let dedicated = #"{"units":10,"weight":10,"today":"0","mined":"0","perDayCap":"80000000","perDayCapSmall":"20000000","score":0,"started":true,"seat":"dedicated","throttled":false,"seatTier":"M","seatName":"Pro","seatNumber":12,"best":"M","maxTimes":80,"offers":[{"tier":"M","name":"Pro","price":1000,"units":10,"perDay":"80000000","fullPerDay":"80000000","times":80,"lockDays":7,"fits":"full"}]}"#
        let old = "{" + base + "}"
        let d = JSONDecoder()
        guard let a = try? d.decode(HelloReply.Earning.self, from: Data(free.utf8)),
              let b = try? d.decode(HelloReply.Earning.self, from: Data(dedicated.utf8)),
              let c = try? d.decode(HelloReply.Earning.self, from: Data(old.utf8)),
              let j = try? d.decode(JobReply.self, from: Data(#"{"job":null,"retryIn":90,"throttled":true}"#.utf8)),
              // a heartbeat reply with fields in the wrong shape still decodes, and huge limits are clamped (never a trap)
              let h = try? d.decode(HelloReply.self, from: Data(#"{"account":"luca.mlx","invited":true,"jobs":true,"next":1e300,"latest":{"version":1},"commands":[{"id":"a","action":"limits","limits":{"idleMinutes":1e300,"maxThermal":3}},7,{"id":"b","action":"pause"}]}"#.utf8))
        else { return nil }
        guard h.account == "luca.mlx", h.jobs, h.next == 3600, h.latest == nil, h.commands?.map(\.id) == ["a", "b"],
              h.commands?.first?.limits?.applied(to: Limits()).idleMinutes == 60
        else { return nil }
        guard a.isThrottled, !a.dedicated, a.bestOffer?.name == "Pro", a.offers?.last?.reduced == true,
              a.upgradeTimes.map({ HelloReply.Earning.times($0) }) == "80×", a.seatTitle == String(localized: "Free seat"),
              b.dedicated, !b.isThrottled, b.seatTitle == String(localized: "\("Pro") seat #\(12)"), !b.canUpgrade, b.currentOffer?.tier == "M",
              a.currentOffer == nil, a.freeDay == 1, b.freeDay == 1, c.freeDay == 1,
              HelloReply.Earning.perHour(1) == "0.0417", HelloReply.Earning.perHour(30) == "1.25",
              HelloReply.Earning.perHour(80) == "3.33", HelloReply.Earning.perHour(480) == "20",
              HelloReply.Earning.perHour(20) == "0.83", HelloReply.Earning.perHour(4) == "0.17",
              HelloReply.Earning.rate(1) == "~0.0417 MLX/h", HelloReply.Earning.rate(20) == "~0.83 MLX/h",
              HelloReply.Earning.rate(30) == "~1.25 MLX/h", HelloReply.Earning.rate(80) == "~3.33 MLX/h",
              HelloReply.Earning.rate(320) == "~13.33 MLX/h", HelloReply.Earning.rate(480) == "~20 MLX/h",
              c.offers == nil, !c.dedicated, c.isThrottled, c.upgradeTimes.map({ HelloReply.Earning.times($0) }) == "20×",
              j.job == nil, j.retryIn == 90, j.throttled == true
        else { return nil }
        return "\(SystemInfo.macName()): free \(HelloReply.Earning.rate(a.freeDay ?? 0)), \(a.seatTitle) up to \(HelloReply.Earning.times(a.maxTimes ?? 0)), dedicated \(b.seatTitle), older reply ok, throttled job reply ok, lenient heartbeat ok"
    }
}

// MARK: - The panel tour (0.19)

extension SelfTest {
    /// `--selftest-tour`: pictures of the panel for the release, light and dark, with example numbers and nothing sent:
    /// the home page (Now, Done, Mined), a new checked job sliding into Done, the home stopped, and Deposit. The app
    /// shows each in a real window and prints `shot|<name>|<window number>|<file>`, then waits (up to 10 s) for that
    /// file, which CI writes after `screencapture -l` (artifact `panel-tour`). Exit 0 with "tour: …", or 10.
    @MainActor static func tour() async -> Int32 {
        func say(_ s: String) { FileHandle.standardOutput.write(Data((s + "\n").utf8)) }
        say("MLX Node \(SystemInfo.appVersion) panel tour")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("panel-tour", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let shots = ShotCount()
        for scheme in ["light", "dark"] {
            if let problem = await homeTour(scheme: scheme, dir: dir, say: say, shots: shots) {
                say("tour failed, \(scheme): \(problem)")
                return 10
            }
        }
        say("tour: the home states, the pages, the first run, the wallet's pages and Deposit; light and dark, \(shots.n) pictures")
        return 0
    }
}

extension SelfTest {
    /// Prints the shot line for `win` and waits (up to 10 s) for CI to write the picture.
    @MainActor private static func tourShot(_ win: NSWindow, _ name: String, scheme: String, dir: URL, say: (String) -> Void, shots: ShotCount) async {
        try? await Task.sleep(for: .milliseconds(1200))
        shots.n += 1
        let file = dir.appendingPathComponent("\(scheme)-\(String(format: "%02d", shots.n))-\(name).png")
        say("shot|\(file.deletingPathExtension().lastPathComponent)|\(win.windowNumber)|\(file.path)")
        for _ in 0 ..< 100 where !FileManager.default.fileExists(atPath: file.path) { try? await Task.sleep(for: .milliseconds(100)) }
    }

    /// 0.19: the panel's home in its real popover (working, a job just checked, stopped) and the Deposit page with its
    /// coin picker. Example numbers; nothing is sent.
    @MainActor private static func homeTour(scheme: String, dir: URL, say: (String) -> Void, shots: ShotCount) async -> String? {
        let m = AppModel.shared
        let json = #"{"units":2.5,"weight":2.5,"today":"412345","mined":"12483910","perDayCap":"20000000","perDayCapSmall":"20000000","score":0,"started":true,"seat":"dedicated","throttled":false,"macTier":"S","chip":"M5","seatTier":"S","seatName":"Core","seatNumber":2,"best":"S","maxTimes":20,"offers":[{"tier":"S","name":"Core","price":250,"units":2.5,"perDay":"20000000","fullPerDay":"20000000","times":20,"lockDays":10,"fits":"full"}]}"#
        guard let e = try? JSONDecoder().decode(HelloReply.Earning.self, from: Data(json.utf8)) else { return "the example seat didn't decode" }
        m.tourHome(earning: e, jobs: 128, tokens: 20_480, checked: 40, passed: 39)
        guard m.phase == .ready else { return "the home page isn't ready" }

        // the panel on the popover's own material, in a borderless window as tall as the panel (CI's screen is shorter
        // than the panel, and a popover would be cut to fit it)
        let host = NSHostingView(rootView: ZStack { TourBackground(); PanelView().environmentObject(m) }.frame(width: PanelView.width))
        let size = host.fittingSize
        let pw = TourWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        pw.isOpaque = false
        pw.backgroundColor = .clear
        pw.level = .floating
        pw.appearance = NSAppearance(named: scheme == "dark" ? .darkAqua : .aqua)
        pw.contentView = host
        if let sc = NSScreen.main?.frame { pw.setFrameTopLeftPoint(NSPoint(x: sc.midX - size.width / 2, y: sc.maxY - 30)) }
        NSApp.activate(ignoringOtherApps: true)
        pw.makeKeyAndOrderFront(nil)
        defer { pw.orderOut(nil) }
        say("panel: \(Int(size.width)) × \(Int(size.height)) pt on a \(Int(NSScreen.main?.frame.height ?? 0)) pt tall screen")
        // 0.22: the example wallet first (the home screen shows it), then the home's states, then one of each page
        let w = NativeWallet.shared
        w.tourExample()
        for t in AppModel.TourState.allCases {
            m.tourState(t)
            await tourShot(pw, "home-\(t.rawValue)", scheme: scheme, dir: dir, say: say, shots: shots)
        }
        m.tourState(.mining)
        for (screen, name) in [(AppModel.Screen.network, "mining-activity"), (.limits, "this-mac"), (.settings, "settings")] {
            m.go(screen)
            await tourShot(pw, name, scheme: scheme, dir: dir, say: say, shots: shots)
        }
        m.go(.home, remember: false)
        for step in AppModel.SetupStep.allCases {
            m.setupGo(step)
            await tourShot(pw, "first-run-\(step.rawValue + 1)", scheme: scheme, dir: dir, say: say, shots: shots)
        }
        m.tourEndSetup()

        // the wallet's pages, with the example wallet (luca.mlx); nothing is read from mlx.app for it
        m.go(.wallet)
        let pages: [(NativeWallet.Page?, String)] = [
            (nil, "wallet"), (.token("MLX"), "wallet-mlx"), (.locked, "wallet-locked"), (.activity, "wallet-activity"),
            (.send, "wallet-send"), (.receive, "wallet-receive"), (.swap(buy: true), "wallet-swap"), (.seats, "wallet-seats"),
            (.buySeat("M"), "wallet-buy-seat"), (.invite, "wallet-invite"), (.network, "wallet-network"), (.level(2), "wallet-level-2"),
            (.person("maria.mlx"), "wallet-person"), (.phrase, "wallet-24-words"),
        ]
        for (page, name) in pages {
            w.show(page)
            await tourShot(pw, name, scheme: scheme, dir: dir, say: say, shots: shots)
        }
        m.go(.inbox)
        await tourShot(pw, "alerts", scheme: scheme, dir: dir, say: say, shots: shots)
        m.go(.home, remember: false)
        pw.orderOut(nil)

        // Deposit: opens without Touch ID or a passkey, the chosen coin plain to see
        let page = ZStack {
            TourBackground()
            DepositPage(verb: .deposit).padding(16)
        }
        .frame(width: PanelView.width, height: 600)
        let dh = NSHostingView(rootView: page)
        let win = TourWindow(contentRect: NSRect(x: 0, y: 0, width: PanelView.width, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        win.isOpaque = false
        win.backgroundColor = .clear
        win.level = .floating
        win.appearance = NSAppearance(named: scheme == "dark" ? .darkAqua : .aqua)
        win.contentView = dh
        win.center()
        win.makeKeyAndOrderFront(nil)
        win.makeFirstResponder(nil)
        defer { win.orderOut(nil) }
        // the networks and coins come from mlx.app (public, unsigned)
        try? await Task.sleep(for: .seconds(4))
        guard !NativeWallet.shared.authActive else { return "Deposit asked for Touch ID or a passkey" }
        await tourShot(win, "deposit", scheme: scheme, dir: dir, say: say, shots: shots)
        return nil
    }
}

/// A borderless window that can be key, for the tour's pictures.
private final class TourWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

/// Pictures taken so far in the tour.
private final class ShotCount { var n = 0 }

/// The panel's own surface behind a page in the tour's pictures (the popover's material).
private struct TourBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .popover
        v.blendingMode = .behindWindow
        v.state = .active
        v.wantsLayer = true
        v.layer?.cornerRadius = 14
        v.layer?.masksToBounds = true
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}
