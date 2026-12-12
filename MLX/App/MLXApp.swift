import AppKit
import Combine
import QuartzCore
import SwiftUI

@main
struct MLXApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    // Everything lives in the panel under the menu bar icon (PanelController); no windows.
    var body: some Scene {
        Settings { EmptyView() }
    }
}

extension AppModel {
    static let shared = AppModel()
    var isWorking: Bool {
        if case .working = activity { return true }
        if case .calibrating = activity { return true }
        return false
    }
    /// Mining, as the network counts it (lib/compute/rewards.ts `eligible`): set up, online, not paused, and working,
    /// measuring, downloading a model, or ready and waiting for the next job. Stepping aside for MLX Harness is a pause.
    var isMining: Bool {
        guard phase == .ready, online, !limits.paused, !isYielded else { return false }
        switch activity {
        case .working, .calibrating, .downloading: return true
        case .waiting(let reason): return reason == "Ready"
        case .paused: return false
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var panel: PanelController?

    private var keys: Any?
    /// Opened from its disk image: the installer window instead of the menu bar icon (0.9.8).
    private var installer: InstallWindow?
    /// An mlx:// link asked for the panel before it existed (the installer opens a fresh install with one).
    private var pendingShow = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        // decide "new install or not" before anything (setup, calibration) writes the markers it reads
        _ = Install.isNew
        if CommandLine.arguments.contains("--selftest-install") {
            Task { exit(await SelfTest.install()) }
            return
        }
        if CommandLine.arguments.contains("--selftest-tour") {
            Task { @MainActor in exit(await SelfTest.tour()) }
            return
        }
        if CommandLine.arguments.contains("--selftest") {
            Task { exit(await SelfTest.run()) }
            return
        }
        // opened from the disk image: install into Applications first; nothing else starts (no device key, no icon)
        if DiskImage.isRunningFromDiskImage() {
            Task { @MainActor in
                let w = InstallWindow()
                installer = w
                w.show()
            }
            return
        }
        keys = Self.editingKeys()
        Task { @MainActor in
            // restarted by the updater: let the old version quit first, so there's only ever one menu bar icon
            let restart = await Updater.afterUpdate()
            let updated = restart.map { UpdateKit.isNewer(SystemInfo.appVersion, than: $0.from) } ?? false
            // an install from before 0.9.0 is still called MLX.app: it takes its new name (MLX Node.app) now, while it is
            // restarting anyway, and starts again from there before any icon shows
            if updated, let restart {
                let moving = await Updater.moveToCurrentName(after: restart)
                if moving { return }
            }
            if let restart { Updater.keepLoginItem(after: restart) }
            let m = AppModel.shared
            let p = PanelController(model: m)
            panel = p
            WalletNews.shared.onOpen = { [weak p] in
                m.openWallet()
                p?.show()
            }
            WalletNews.shared.onOpenInbox = { [weak p] _ in
                // MLX Node's own notices open its notification centre
                m.go(.inbox)
                p?.show()
            }
            m.start()
            if updated { m.updater.showUpdated(SystemInfo.appVersion) }
            // first run (or not finished setting up): open the panel on the setup steps; after an update, back
            // where the owner pressed Update, now saying it's done
            try? await Task.sleep(for: .milliseconds(900))
            if m.phase != .ready || m.setupOpen || updated || pendingShow { p.show() }
            pendingShow = false
        }
    }

    /// mlx:// links. Another app that runs a model on this Mac asks MLX Node to step aside (`mlx://yield?by=harness&minutes=N`)
    /// and to carry on (`mlx://resume?by=harness`); those never open the panel. Any other link shows the panel (mlx://store
    /// and mlx://install too: 0.19 has no store window, `LinkCommand.parse`).
    /// Any app on this Mac can open these links: the 1…60 minute clamp and the yield ending on its own bound what one
    /// can do, and the owner's own pause is never touched (`LinkCommand`, `YieldState`).
    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in
            if installer != nil { return }
            var show = false
            for url in urls {
                switch LinkCommand.parse(url) {
                case .yield(let minutes): AppModel.shared.yieldForHarness(minutes: minutes)
                case .resume: AppModel.shared.endYield()
                case .ignore: break
                case .invite(let ref):
                    NativeWallet.setPendingInviter(ref)
                    show = true
                case .show: show = true
                }
            }
            if show {
                if let panel { panel.show() } else { pendingShow = true }
            }
        }
    }

    /// ⌘C, ⌘V, ⌘X, ⌘A, ⌘Z and ⇧⌘Z in the panel (the wallet, the invite code). A menu bar app has no Edit
    /// menu on screen, so these go straight to whatever has focus.
    private static func editingKeys() -> Any? {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            let mods = e.modifierFlags.intersection([.command, .shift, .option, .control])
            guard mods == .command || mods == [.command, .shift] else { return e }
            // the typed letter; with a non-Latin input source (Korean, Russian…) fall back to the key's
            // position on a US keyboard, as the system's own shortcuts do
            var k = e.charactersIgnoringModifiers?.lowercased() ?? ""
            if !(k.count == 1 && k.first!.isASCII) {
                let us: [UInt16: String] = [8: "c", 9: "v", 7: "x", 0: "a", 6: "z"]
                k = us[e.keyCode] ?? ""
            }
            let action: Selector?
            switch (k, mods.contains(.shift)) {
            case ("c", false): action = #selector(NSText.copy(_:))
            case ("v", false): action = #selector(NSText.paste(_:))
            case ("x", false): action = #selector(NSText.cut(_:))
            case ("a", false): action = #selector(NSText.selectAll(_:))
            case ("z", false): action = Selector(("undo:"))
            case ("z", true): action = Selector(("redo:"))
            default: action = nil
            }
            guard let action else { return e }
            return NSApp.sendAction(action, to: nil, from: nil) ? nil : e
        }
    }
}

/// The menu bar icon and its panel: an NSPopover hosting the SwiftUI panel, so the app can open it
/// itself (first run, mlx:// links) and it resizes smoothly as screens change.
@MainActor
final class PanelController: NSObject, NSPopoverDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let popover = NSPopover()
    private var bag = Set<AnyCancellable>()

    init(model: AppModel) {
        super.init()
        let host = NSHostingController(rootView: PanelView().environmentObject(model))
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        // stays open while you work in other apps (0.14.2): it closes from the ✕ on its main page or the menu bar icon
        popover.behavior = .applicationDefined
        popover.animates = true
        // the panel's tint reaches under the arrow too (0.18.1; content keeps clear of the arrow by its safe area)
        popover.hasFullSizeContent = true
        popover.delegate = self
        if let b = item.button {
            b.image = BrandMark.menuIcon(mining: false)
            b.setAccessibilityLabel("MLX Node")
            b.target = self
            b.action = #selector(toggle)
        }
        model.closePanel = { [weak self] in self?.close() }
        // filled orange while the Mac mines (the same states the network counts as eligible: working, or ready and
        // waiting for the next job); the plain template otherwise. A red dot for updates, a blue one for something new
        // (Hub, 0.11). Fades between states instead of jumping.
        let hub = Hub.shared
        Publishers.Merge(model.objectWillChange.map { _ in () }, hub.objectWillChange.map { _ in () })
            .debounce(for: .milliseconds(80), scheduler: RunLoop.main)
            .map { _ in IconState(mining: model.isMining, dot: hub.red ? .red : hub.blue ? .blue : nil) }
            .prepend(IconState(mining: false, dot: nil))
            .removeDuplicates()
            .sink { [weak self] s in self?.setIcon(s) }
            .store(in: &bag)
    }

    private struct IconState: Equatable {
        enum Dot { case red, blue }
        let mining: Bool
        let dot: Dot?
    }

    private func setIcon(_ s: IconState) {
        guard let b = item.button else { return }
        b.wantsLayer = true
        let fade = CATransition()
        fade.type = .fade
        fade.duration = 0.35
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        b.layer?.add(fade, forKey: "icon")
        let dot: NSColor? = switch s.dot {
        case .red?: .systemRed
        case .blue?: .systemBlue
        case nil: nil
        }
        b.image = BrandMark.menuIcon(mining: s.mining, dot: dot)
        b.setAccessibilityLabel(s.dot == .red ? String(localized: "MLX Node, update available") : s.dot == .blue ? String(localized: "MLX Node, something new") : "MLX Node")
    }

    @objc private func toggle() {
        popover.isShown ? close() : show()
    }

    func close() {
        guard popover.isShown else { return }
        popover.performClose(nil)
    }

    func show() {
        guard let b = item.button, !popover.isShown else { return }
        AppModel.shared.panelOpen = true
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func popoverDidClose(_ notification: Notification) {
        // the panel opens again where it was left (0.14.3); only the 24 words close with it, since they always ask again
        let m = AppModel.shared
        m.panelOpen = false
        if m.screen == .wallet, NativeWallet.shared.path.last == .phrase { NativeWallet.shared.pop() }
        // an automatic update of MLX Node waits until the panel is closed
        m.autoUpdateNode()
    }

    // MARK: detaching (drag the panel off the menu bar: a small floating window, for a deposit that takes a while)

    func popoverShouldDetach(_ popover: NSPopover) -> Bool { true }
}
