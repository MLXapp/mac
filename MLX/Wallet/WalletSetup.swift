import AppKit
import SwiftUI

// Getting a wallet onto this Mac and the wallet's other pages in the 0.21 look (0.21.2, boards WalletSetup and
// WalletMore): no wallet (create, passkey, 24 words), create on one screen, the 24 words in one covered field, the
// 24 words shown in one box, all the wallet's Macs, and a locked wallet. Wallet settings live in Settings → Wallet.

struct WalletStart: View {
    @EnvironmentObject var m: AppModel
    @ObservedObject private var w = NativeWallet.shared
    enum Mode: Equatable { case choose, create, words }
    @State private var mode: Mode = .choose
    @State private var forward = true
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        ZStack(alignment: .top) {
            Group {
                switch mode {
                case .choose: choose
                case .create: CreateWallet()
                case .words: RestoreWords()
                }
            }
            .transition(StepSlide.transition(forward))
            .id(mode)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(PanelMotion.page, value: mode)
        .onChange(of: mode) { _, s in
            switch s {
            case .choose: w.step = nil
            case .create: w.step = .init(title: String(localized: "Create a wallet"), back: { go(.choose, forward: false) })
            case .words: w.step = .init(title: String(localized: "Enter your 24 words"), back: { go(.choose, forward: false) })
            }
        }
        .onDisappear { if w.step != nil { w.step = nil } }
        .onAppear {
            guard w.startCreate else { return }
            w.startCreate = false
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { mode = .create }
        }
    }

    private func go(_ s: Mode, forward f: Bool = true) {
        forward = f
        mode = s
    }

    private var choose: some View {
        WalletScroll {
            VStack(spacing: 8) {
                Image(systemName: "person").font(.system(size: 30)).foregroundStyle(Color.accentColor)
                (m.account.map { Text("Sign in to \($0)") } ?? Text("Your MLX wallet")).font(.system(size: 17, weight: .semibold)).multilineTextAlignment(.center)
                Text(m.account != nil
                     ? "This Mac mines for \(m.account ?? ""). Sign in to it with its passkey or its 24 words to see and move your MLX."
                     : "Where the MLX this Mac mines goes. Free to create.")
                    .font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 40)
            if let error { FormError(text: error) }
        } footer: {
            VStack(spacing: 8) {
                if m.account == nil {
                    FormFooter(title: Text("Create a Wallet")) { go(.create) }
                    if Passkey.available { wide(busy ? Text("Waiting for the passkey…") : Text("Sign In With a Passkey")) { passkey() } }
                    wide(Text("Enter 24 Words")) { go(.words) }
                } else {
                    if Passkey.available { FormFooter(title: busy ? Text("Waiting for the passkey…") : Text("Sign In With a Passkey"), busy: busy) { passkey() } }
                    wide(Text("Enter 24 Words")) { go(.words) }
                    wide(Text("Create a New Wallet")) { go(.create) }
                }
            }
        }
    }

    /// A full-width grey button under the accent one.
    private func wide(_ title: Text, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            title.font(.system(size: 13, weight: .medium)).frame(maxWidth: .infinity, minHeight: 26)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .disabled(busy)
    }

    private func passkey() {
        busy = true
        error = nil
        Task {
            do { try await w.restoreWithPasskey() } catch {
                if !NativeWallet.cancelled(error) { self.error = error.localizedDescription }
            }
            busy = false
        }
    }
}

/// A new wallet on one screen: a name and the invite code, then one passkey prompt (0.18.4). The 24 words wait in
/// Settings → Wallet for anyone who wants a paper copy.
struct CreateWallet: View {
    @ObservedObject private var w = NativeWallet.shared
    /// The first run's step 2 (0.22): "I Have a Wallet" under the button.
    var onHaveWallet: (() -> Void)? = nil
    init(onHaveWallet: (() -> Void)? = nil) { self.onHaveWallet = onHaveWallet }
    @State private var name = ""
    /// The wallet that invited this one (0.15): fixed for good once the wallet is created.
    @State private var inviter = NativeWallet.pendingInviter() ?? ""
    @State private var inviterOK: Bool?
    @State private var free: Bool?
    /// The new wallet's seed, kept across tries so a passkey already saved for it isn't asked for again.
    @State private var seed: Data?
    /// The name the passkey was saved under (a new name gets a new seed and its own passkey).
    @State private var passkeyFor: String?
    @State private var waitingPasskey = false
    @State private var busy = false
    @State private var error: String?

    private var full: String { MLXSign.walletName(name) }
    private var nameError: String? {
        guard !name.isEmpty else { return nil }
        let bare = String(full.dropLast(4))
        if bare.count < 2 { return String(localized: "Use at least 2 characters.") }
        if bare.count > 32 { return String(localized: "Use 32 characters or fewer.") }
        if !MLXSign.isWalletName(full) { return String(localized: "Use lowercase letters, numbers and hyphens; start and end with a letter or number.") }
        if free == false { return String(localized: "\(full) is taken. Try another name.") }
        return nil
    }
    private var inviterError: String? {
        guard !inviter.isEmpty, inviterOK == false else { return nil }
        return String(localized: "No wallet on MLX has that name. Check it with whoever invited you.")
    }
    private var ready: Bool { free == true && nameError == nil && inviterOK == true && !busy }

    var body: some View {
        WalletScroll {
            VStack(alignment: .leading, spacing: 6) {
                FormField(Text("Wallet name"), placeholder: Text("name"), text: $name, suffix: ".mlx", error: nameError)
                if free == true, nameError == nil {
                    found(Text("\(full) is free"))
                }
            }
            .onChange(of: name) { _, v in
                let clean = v.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "-" }
                if clean != v { name = clean }
            }
            VStack(alignment: .leading, spacing: 6) {
                // "Invited by" always ends in a fixed .mlx (0.22, board N22FirstRun)
                FormField(Text("Invited by"), placeholder: Text("A wallet name, like maria"), text: $inviter, suffix: ".mlx", error: inviterError)
                    .onChange(of: inviter) { _, v in
                        let clean = v.lowercased().replacingOccurrences(of: ".mlx", with: "").filter { $0.isLetter || $0.isNumber || $0 == "-" }
                        if clean != v { inviter = clean }
                    }
                if inviterOK == true {
                    found(Text("\(MLXSign.walletName(inviter)) is on MLX"))
                } else if inviter.isEmpty {
                    Text("MLX is invite-only. Ask someone on MLX for their name, or open their invite link.")
                        .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let error { FormError(text: error) }
        } footer: {
            VStack(spacing: 8) {
                FormFooter(title: waitingPasskey ? Text("Waiting for Touch ID…") : busy ? Text("Creating \(full)…") : Text("Create with Touch ID"),
                           disabled: !ready, busy: busy) { create() }
                if let onHaveWallet {
                    Button("I Have a Wallet", action: onHaveWallet).controlSize(.large).disabled(busy)
                }
                Text("Your 24 recovery words are in Settings whenever you want to write them down.")
                    .font(.system(size: 11)).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
        }
        .task(id: full) {
            free = nil
            guard !name.isEmpty, MLXSign.isWalletName(full), full.count >= 6 else { return }
            try? await Task.sleep(for: .milliseconds(350))
            if Task.isCancelled { return }
            if let f = try? await Ledger.nameFree(full) { withAnimation(.smooth(duration: 0.25)) { free = f } }
        }
        .task(id: inviter) {
            inviterOK = nil
            guard !inviter.isEmpty else { return }
            try? await Task.sleep(for: .milliseconds(350))
            if Task.isCancelled { return }
            let ref = MLXSign.walletName(inviter)
            guard MLXSign.isWalletName(ref), ref != full else { withAnimation { inviterOK = false }; return }
            // a taken name is an existing wallet
            if let f = try? await Ledger.nameFree(ref) { withAnimation(.smooth(duration: 0.25)) { inviterOK = !f } }
        }
    }

    private func found(_ text: Text) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold))
            text.font(.system(size: 11))
        }
        .foregroundStyle(.green)
    }

    private func create() {
        guard ready else { return }
        busy = true
        error = nil
        let name = full
        let ref = MLXSign.walletName(inviter)
        Task {
            defer { busy = false; waitingPasskey = false }
            do {
                // a passkey saved under another name belongs to that try: start this name with its own seed
                if let p = passkeyFor, p != name { seed = nil; passkeyFor = nil }
                let s = try seed ?? NativeWallet.newSeed()
                seed = s
                if Passkey.available, passkeyFor != name {
                    waitingPasskey = true
                    try await w.savePasskey(seed: s, name: name)
                    passkeyFor = name
                    waitingPasskey = false
                }
                try await w.create(name: name, seed: s, referrer: ref)
                NativeWallet.clearPendingInviter()
            } catch {
                if !NativeWallet.cancelled(error) { self.error = error.localizedDescription }
            }
        }
    }
}

/// The 24 words in one field, separated by spaces (the owner's edit, 12 Dec): what's typed stays covered, a word that
/// isn't one of the 2,048 is shown and underlined in red so it can be fixed. The field never reflows the words into
/// columns: order is left to right.
struct RestoreWords: View {
    @ObservedObject private var w = NativeWallet.shared
    @State private var text = ""
    @State private var busy = false
    @State private var error: String?

    private var words: [String] { text.lowercased().split(whereSeparator: { $0.isWhitespace || $0 == "," }).map(String.init) }
    /// The first word that isn't one of the words, and its position (1-based); a word still being typed at the end
    /// counts only once it can't become one.
    private var bad: (word: String, index: Int)? {
        let typingLast = !(text.last?.isWhitespace ?? true)
        for (i, word) in words.enumerated() where !RecoveryPhrase.words.contains(word) {
            if i == words.count - 1, typingLast, RecoveryPhrase.words.contains(where: { $0.hasPrefix(word) }) { continue }
            return (word, i + 1)
        }
        return nil
    }

    var body: some View {
        WalletScroll {
            FormLabel(Text("Your words, with a space between each"))
            CoveredWords(text: $text, bad: bad?.word)
                .frame(height: 96)
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(bad != nil ? Color.red.opacity(0.85) : Color.primary.opacity(0.14), lineWidth: bad != nil ? 1.2 : 1))
            if let b = bad {
                FormError(text: String(localized: "“\(b.word)” isn't one of the words. Check word \(b.index)."))
            }
            Text(words.count == 24 ? String(localized: "24 of 24.") : String(localized: "\(words.count) of 24. Paste works too: all 24 words at once."))
                .font(.system(size: 11)).foregroundStyle(words.count == 24 && bad == nil ? Color.green : .secondary).monospacedDigit()
            if let error { FormError(text: error) }
        } footer: {
            FormFooter(title: busy ? Text("Signing in…") : Text("Sign In"), disabled: words.count != 24 || bad != nil, busy: busy) { restore() }
        }
        .onDisappear { text = "" }
    }

    private func restore() {
        busy = true
        error = nil
        Task {
            do {
                let seed = try RecoveryPhrase.seed(from: words.joined(separator: " "))
                try await w.restore(seed: seed)
                text = ""
            } catch {
                self.error = error.localizedDescription
            }
            busy = false
        }
    }
}

/// A text box whose letters are drawn as dots (the same monospaced width, so the caret stays in place), except a
/// misspelled word, shown in red and underlined.
struct CoveredWords: View {
    @Binding var text: String
    let bad: String?
    static let font = Font.system(size: 13, design: .monospaced)

    var body: some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: $text)
                .font(Self.font)
                .foregroundStyle(Color.clear)
                .scrollContentBackground(.hidden)
                .autocorrectionDisabled()
                .padding(.horizontal, 4).padding(.vertical, 6)
            covered
                .font(Self.font)
                .padding(.horizontal, 4 + 5).padding(.vertical, 6)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private var covered: Text {
        var out = Text(verbatim: "")
        var word = ""
        func flush() {
            guard !word.isEmpty else { return }
            if let bad, word.lowercased() == bad {
                out = out + Text(verbatim: word).foregroundColor(.red).underline(true, color: .red)
            } else {
                out = out + Text(verbatim: String(repeating: "•", count: word.count)).foregroundColor(.primary)
            }
            word = ""
        }
        for ch in text {
            if ch.isWhitespace || ch == "," { flush(); out = out + Text(verbatim: String(ch)) } else { word.append(ch) }
        }
        flush()
        return out
    }
}

/// The 24 words: hidden until Touch ID, then one box, words separated by spaces, no numbering; copy keeps them on this
/// Mac and clears them after a minute; hidden again after a minute or when the page closes.
struct PhrasePage: View {
    @ObservedObject private var w = NativeWallet.shared
    @State private var words: [String] = []
    @State private var error: String?

    var body: some View {
        Group {
            if words.isEmpty {
                WalletScroll {
                    PanelCard {
                        Text("Hidden").font(.system(size: 15, weight: .semibold))
                        Text("Anyone with these words can take everything in this wallet. MLX never asks for them.")
                            .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    if let error { FormError(text: error) }
                } footer: {
                    FormFooter(title: Text("Show With Touch ID")) { reveal() }
                }
                .transition(.opacity)
            } else {
                WalletScroll {
                    FormLabel(Text("Your words, in order, with a space between each"))
                    Text(verbatim: words.joined(separator: " "))
                        .font(.system(size: 13, design: .monospaced))
                        .lineSpacing(4)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.14)))
                    Text("Write them on paper, in order.").font(.system(size: 11)).foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        SoftButton(title: Text("Copy")) { Clip.copy(words.joined(separator: " "), concealed: true); w.say(String(localized: "Copied for a minute")) }
                        SoftButton(title: Text("Hide")) { words = [] }
                    }
                    .frame(maxWidth: .infinity)
                } footer: {
                    Text("A copy is cleared from the clipboard after 60 seconds.").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .transition(.opacity)
            }
        }
        .animation(.smooth(duration: 0.3), value: words.isEmpty)
        .task(id: words.isEmpty) {
            guard !words.isEmpty else { return }
            try? await Task.sleep(for: .seconds(60))
            words = []
        }
        .onDisappear { words = [] }
    }

    private func reveal() {
        error = nil
        Task {
            do { words = try await w.phrase() } catch { if !NativeWallet.cancelled(error) { self.error = error.localizedDescription } }
        }
    }
}

/// A locked wallet: mining carries on; Touch ID opens it.
struct WalletLocked: View {
    let line: Text
    @ObservedObject private var w = NativeWallet.shared
    @State private var busy = false
    var body: some View {
        WalletScroll {
            VStack(spacing: 8) {
                Image(systemName: "lock").font(.system(size: 30)).foregroundStyle(.secondary)
                Text("\(w.name ?? "") is locked").font(.system(size: 17, weight: .semibold))
                line.font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 40)
        } footer: {
            VStack(spacing: 10) {
                FormFooter(title: Text("Unlock With Touch ID"), busy: busy) {
                    busy = true
                    Task { _ = await w.unlock(); busy = false }
                }
                SoftButton(title: Text("Use a Different Wallet…")) {
                    UserDefaults.standard.set("wallet", forKey: "settings.tab.v2")
                    AppModel.shared.go(.settings)
                }
            }
        }
    }
}

/// Every Mac linked to the wallet by model (never a computer name), what it's doing, and a switch to pause or resume it.
struct MacsPage: View {
    @EnvironmentObject var m: AppModel
    @ObservedObject private var w = NativeWallet.shared
    @State private var asked = false

    var body: some View {
        Group {
            if let c = w.companion {
                WalletScroll {
                    if c.macs.isEmpty {
                        Text("No Macs linked yet. Open MLX Node on a Mac and link it to \(w.name ?? String(localized: "this wallet")).")
                            .font(.system(size: 13)).foregroundStyle(.secondary)
                    } else {
                        PanelList {
                            ForEach(Array(c.macs.enumerated()), id: \.element.id) { i, mac in
                                let on = w.pendingMac[mac.pk] ?? mac.running
                                PanelRow(Text(verbatim: mac.model ?? mac.chip), subtitle: Text(status(mac, seats: c.nodes)), divider: i < c.macs.count - 1, trailing: {
                                    Toggle("", isOn: Binding(get: { on }, set: { v in Task { await w.setMac(mac.pk, on: v) } }))
                                        .toggleStyle(.switch).labelsHidden().controlSize(.mini)
                                        .disabled(!mac.online || w.pendingMac[mac.pk] != nil)
                                })
                            }
                        }
                    }
                    Text("A switch pauses or resumes that Mac from here. Models, never computer names.")
                        .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } footer: {
                    SoftButton(title: Text("Link Another Mac…")) { NSWorkspace.shared.open(URL(string: "https://mlx.app/download")!) }
                }
            } else if asked {
                WalletLocked(line: Text("Mining carries on. Unlock to see your Macs."))
            } else {
                HStack { Spacer(); ProgressView().controlSize(.small); Spacer() }.padding(.vertical, 40)
            }
        }
        .task {
            if w.companion == nil { _ = await w.unlock() }
            asked = true
        }
    }

    private func status(_ mac: Ledger.Companion.Mac, seats: [Ledger.Companion.Seat]) -> String {
        var parts: [String] = []
        if mac.pk == m.deviceID { parts.append(String(localized: "This Mac")) }
        parts.append(mac.chip)
        if let s = seats.first(where: { $0.carriedBy == mac.pk }) {
            parts.append(String(localized: "carries \(Seats.name(s.tier)) seat #\(s.id)"))
        } else {
            parts.append(String(localized: "free seat"))
        }
        if !mac.online { parts.append(String(localized: "offline")) }
        else if mac.state == "paused" { parts.append(String(localized: "paused")) }
        else if mac.state == "working" { parts.append(String(localized: "working")) }
        else { parts.append(String(localized: "resting")) }
        return parts.joined(separator: " · ")
    }
}

/// "Every time", "5 minutes", "4 hours", "7 days"… in the Mac's language (the system formats the durations).
enum SessionLabel {
    static func text(_ minutes: Int) -> String {
        if minutes == 0 { return String(localized: "Every time") }
        let f = DateComponentsFormatter()
        f.unitsStyle = .full
        f.maximumUnitCount = 1
        f.allowedUnits = minutes % 1440 == 0 ? [.day] : minutes % 60 == 0 ? [.hour] : [.minute]
        return f.string(from: TimeInterval(minutes * 60)) ?? "\(minutes)"
    }
}
