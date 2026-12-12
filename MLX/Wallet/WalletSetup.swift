import AppKit
import SwiftUI

// Getting a wallet onto this Mac (create one with a name, the invite code and a passkey, or sign in with a passkey or the
// 24 words), the wallet's settings, the 24 words, and the wallet's Macs (0.12; one-screen create since 0.18.4).

struct WalletStart: View {
    @EnvironmentObject var m: AppModel
    @ObservedObject private var w = NativeWallet.shared
    enum Mode { case choose, create, words }
    @State private var mode: Mode = .choose
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Group {
            switch mode {
            case .choose: choose
            case .create: CreateWallet { mode = .choose }
            case .words: RestoreWords { mode = .choose }
            }
        }
        .animation(.smooth(duration: 0.35), value: mode)
    }

    private var choose: some View {
        VStack(spacing: 12) {
            Emblem(size: 56).padding(.top, 4)
            (m.account.map { Text("Sign in to \($0)") } ?? Text("Your MLX wallet")).font(.system(size: 19, weight: .bold)).multilineTextAlignment(.center)
            Text(m.account != nil
                 ? "This Mac works for \(m.account ?? ""). Sign in to it here with its passkey or its 24 words to see and move your MLX and USDC."
                 : "Hold MLX and USDC, send and receive, buy a dedicated seat. One wallet for MLX Node and wallet.mlx.app. Your keys stay on your devices.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            if let error { ErrorLine(text: error) }
            if m.account == nil {
                // a new Mac (0.18.4): creating a wallet comes first, signing in to one you have is right under it
                PrimaryButton(title: "Create a wallet") { withAnimation { mode = .create } }
                if Passkey.available {
                    Button { passkey() } label: { Text(busy ? "Waiting for the passkey…" : "Sign in with a passkey").frame(maxWidth: .infinity) }
                        .borderedOrGlass().controlSize(.large).disabled(busy)
                }
                Button("Enter 24 words") { withAnimation { mode = .words } }.buttonStyle(.link).font(.callout)
                BrowserLink(title: "Use wallet.mlx.app in the browser", url: Ledger.web)
            } else {
                signInChoices
            }
        }
        .frame(maxWidth: .infinity)
        .transition(.opacity)
    }

    /// A Mac that already works for a wallet: sign in to that one first.
    @ViewBuilder private var signInChoices: some View {
        if Passkey.available {
            PrimaryButton(title: busy ? "Waiting for the passkey…" : "Sign in with a passkey", disabled: busy) { passkey() }
        }
        Button { withAnimation { mode = .words } } label: { Text("Enter 24 words").frame(maxWidth: .infinity) }
            .borderedOrGlass().controlSize(.large)
        if !Passkey.available {
            Button { withAnimation { mode = .create } } label: { Text("Create a wallet").frame(maxWidth: .infinity) }
                .borderedOrGlass().controlSize(.large)
        } else {
            Button("Create a new wallet instead") { withAnimation { mode = .create } }.buttonStyle(.link).font(.callout)
        }
        BrowserLink(title: "Use wallet.mlx.app in the browser", url: Ledger.web)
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

/// A new wallet (0.18.4, "only inviter name, and passkey … and done"): a name and the invite code on one screen,
/// then one passkey prompt, and it's opened on the ledger and kept on this Mac. Nobody is asked to copy or check the
/// 24 words here; they wait in the wallet's settings (Show the 24 words) for anyone who wants a paper copy.
struct CreateWallet: View {
    let back: () -> Void
    @ObservedObject private var w = NativeWallet.shared
    @State private var name = ""
    /// The wallet that invited this one (0.15): fixed for good once the wallet is created.
    @State private var inviter = NativeWallet.pendingInviter() ?? ""
    @State private var inviterOK: Bool?
    @State private var free: Bool?
    @State private var checking = false
    /// The new wallet's seed, kept across tries so a passkey already saved for it isn't asked for again.
    @State private var seed: Data?
    /// The name the passkey was saved under (a new name gets a new seed and its own passkey).
    @State private var passkeyFor: String?
    @State private var waitingPasskey = false
    @State private var busy = false
    @State private var error: String?

    private var full: String { MLXSign.walletName(name) }
    private var nameProblem: String? {
        let bare = String(full.dropLast(4))
        if bare.count < 2 { return String(localized: "Use at least 2 characters.") }
        if bare.count > 32 { return String(localized: "Use 32 characters or fewer.") }
        if !MLXSign.isWalletName(full) { return String(localized: "Lowercase letters, numbers and hyphens; start and end with a letter or number.") }
        return nil
    }
    private var ready: Bool { free == true && nameProblem == nil && inviterOK == true && !busy }

    var body: some View {
        FitScroll {
            VStack(alignment: .leading, spacing: 12) {
                Text("Pick a name").font(.title3.weight(.semibold))
                FinePrint(text: "It's how people send you MLX and USDC, and it can't be changed later.")
                WalletField(label: "Wallet name", placeholder: "name", text: $name, suffix: name.hasSuffix(".mlx") ? nil : ".mlx")
                    .onChange(of: name) { _, v in
                        let clean = v.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." }
                        if clean != v { name = clean }
                    }
                Group {
                    if name.isEmpty { Text(verbatim: " ") }
                    else if let p = nameProblem { Text(p).foregroundStyle(.secondary) }
                    else if checking { Text("Checking…").foregroundStyle(.secondary) }
                    else if free == true { Label("\(full) is free", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                    else if free == false { Text("\(full) is taken. Try another.").foregroundStyle(.red) }
                }
                .font(.callout)
                WalletField(label: "Invite code", placeholder: "name", text: $inviter, suffix: inviter.isEmpty || inviter.hasSuffix(".mlx") ? nil : ".mlx")
                    .onChange(of: inviter) { _, v in
                        let clean = v.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." }
                        if clean != v { inviter = clean }
                    }
                if !inviter.isEmpty, inviterOK == false {
                    Text("No wallet has that name. Check the code.").font(.callout).foregroundStyle(.red)
                } else {
                    FinePrint(text: "Wallets are invite-only. The code is the name of the wallet that invited you.")
                }
                if let error { ErrorLine(text: error) }
                if Passkey.available {
                    PrimaryButton(title: waitingPasskey ? "Waiting for the passkey…" : busy ? "Creating \(full)…" : "Create with a passkey", disabled: !ready) { create() }
                    FinePrint(text: "Your passkey opens the wallet on this Mac, on wallet.mlx.app and on your iPhone. Its 24 words are in the wallet's settings if you want a paper copy.")
                } else {
                    PrimaryButton(title: busy ? "Creating \(full)…" : "Create \(full)", disabled: !ready) { create() }
                    FinePrint(text: "The wallet is kept in this Mac's keychain; opening it asks for Touch ID or your Mac's password.")
                }
                Button("Back", action: back).buttonStyle(.link).font(.callout)
            }
            .padding(.bottom, 4)
            .animation(.smooth(duration: 0.3), value: error)
            .animation(.smooth(duration: 0.3), value: inviterOK)
        }
        .task(id: full) {
            free = nil
            guard !name.isEmpty, nameProblem == nil else { return }
            try? await Task.sleep(for: .milliseconds(350))
            if Task.isCancelled { return }
            checking = true
            defer { checking = false }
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

/// Sign in with the 24 words (typed or pasted).
struct RestoreWords: View {
    let back: () -> Void
    @ObservedObject private var w = NativeWallet.shared
    @State private var text = ""
    @State private var busy = false
    @State private var error: String?

    private var words: [String] { text.lowercased().split(whereSeparator: { $0.isWhitespace || $0 == "," }).map(String.init) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Enter your 24 words").font(.title3.weight(.semibold))
            FinePrint(text: "In order, separated by spaces. They stay on this Mac.")
            TextEditor(text: $text)
                .font(.system(size: 13, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(6)
                .frame(height: 110)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(nsColor: .textBackgroundColor).opacity(0.6)))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
                .autocorrectionDisabled()
            HStack {
                Text("\(words.count) of 24").font(.callout).foregroundStyle(words.count == 24 ? .green : .secondary).monospacedDigit()
                Spacer()
                if let bad = words.first(where: { !RecoveryPhrase.words.contains($0) }) {
                    Text("“\(bad)” isn't one of the words").font(.callout).foregroundStyle(.orange)
                }
            }
            if let error { ErrorLine(text: error) }
            PrimaryButton(title: busy ? "Signing in…" : "Sign in", disabled: busy || words.count != 24) { restore() }
            Button("Back", action: back).buttonStyle(.link).font(.callout)
        }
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

// MARK: settings

struct WalletSettingsPage: View {
    @EnvironmentObject var m: AppModel
    @ObservedObject private var w = NativeWallet.shared
    @State private var confirmForget = false
    @State private var linking = false
    @State private var error: String?

    var body: some View {
        FitScroll {
            VStack(alignment: .leading, spacing: 14) {
                SettingsGroup("This wallet") {
                    InfoRow("Name", w.name ?? "")
                    if let a = w.mlxAddress {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Address on MLX").font(.callout).foregroundStyle(.secondary)
                                Text(a).font(.system(size: 11.5, design: .monospaced)).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                            }
                            Spacer()
                            Button { Clip.copy(a); w.say(String(localized: "Address copied")) } label: { Image(systemName: "doc.on.doc") }.buttonStyle(.borderless)
                        }
                    }
                }
                SettingsGroup("Your keys") {
                    Button { w.push(.phrase) } label: { Label("Show the 24 words", systemImage: "key") }.buttonStyle(.link)
                    if Passkey.available {
                        Button { Task { await w.savePasskey() } } label: { Label("Save a passkey for this wallet", systemImage: "person.badge.key") }.buttonStyle(.link)
                    }
                }
                SettingsGroup("Stay signed in") {
                    HStack {
                        SettingsLabel("Ask for Touch ID again after")
                        Spacer()
                        Picker("", selection: $w.sessionMinutes) {
                            ForEach(NativeWallet.sessionChoices, id: \.self) { m in
                                Text(SessionLabel.text(m)).tag(m)
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    Text(w.sessionMinutes == 0
                         ? "Every send, swap, seat and the 24 words ask for Touch ID or your Mac's password."
                         : "After Touch ID, your passkey or the 24 words, the wallet stays open for this long since you last used it, even if MLX Node restarts. Showing the 24 words always asks.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if let until = w.unlockedUntil, w.sessionOpen {
                        HStack {
                            Label {
                                Text("Open until \(until.formatted(date: .omitted, time: .shortened))")
                            } icon: { Image(systemName: "lock.open") }
                            .font(.callout)
                            .contentTransition(.opacity)
                            Spacer()
                            Button("Lock now") { w.lock(); w.say(String(localized: "Wallet locked")) }
                        }
                        .transition(.opacity)
                    }
                }
                .animation(.smooth(duration: 0.3), value: w.sessionOpen)
                SettingsGroup("This Mac") {
                    if w.thisMacLinked {
                        Label("This Mac mines for \(w.name ?? "")", systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.callout)
                    } else {
                        SettingsLabel(text: m.account.map { Text("This Mac mines for \($0)") } ?? Text("This Mac isn't linked yet"),
                                      Text("Link it to \(w.name ?? String(localized: "this wallet")) to mine for it."))
                        Button {
                            linking = true
                            error = nil
                            Task {
                                do { try await w.linkThisMac() } catch { if !NativeWallet.cancelled(error) { self.error = error.localizedDescription } }
                                linking = false
                            }
                        } label: { Text(linking ? "Linking…" : "Link this Mac") }
                        .disabled(linking)
                    }
                    Button { w.push(.macs) } label: { Label("All your Macs", systemImage: "laptopcomputer") }.buttonStyle(.link)
                    if let error { ErrorLine(text: error) }
                }
                SettingsGroup("United States") {
                    switch w.attested {
                    case true?: Label("Confirmed: not a US person", systemImage: "checkmark.seal").font(.callout)
                    case false?: SettingsLabel("Not confirmed yet", "Buying MLX and dedicated seats asks for it once.")
                    case nil: SettingsLabel("Buying MLX and seats", "Asks once to confirm you're not a US person.")
                    }
                }
                SettingsGroup("Remove") {
                    SettingsLabel("Remove from this Mac", "Signs this Mac's apps out of \(w.name ?? String(localized: "the wallet")). The wallet stays on the MLX ledger; your 24 words or passkey bring it back.")
                    Button("Remove from this Mac…", role: .destructive) { confirmForget = true }
                }
                HStack { Spacer(); BrowserLink(title: "Open wallet.mlx.app", url: Ledger.web) }
            }
            .padding(.bottom, 4)
        }
        .task { await w.checkAttestedQuietly() }
        .confirmationDialog("Remove \(w.name ?? String(localized: "the wallet")) from this Mac?", isPresented: $confirmForget) {
            Button("Remove", role: .destructive) { w.forget() }
        } message: {
            Text("Make sure you have its 24 words or a passkey. Other MLX apps on this Mac sign out too.")
        }
    }
}

/// The 24 words, after Touch ID; hidden again after a minute.
struct PhrasePage: View {
    @ObservedObject private var w = NativeWallet.shared
    @State private var words: [String] = []
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if words.isEmpty {
                FinePrint(text: "Anyone who sees these words controls the wallet. Make sure no one's looking and nothing records your screen.")
                if let error { ErrorLine(text: error) }
                PrimaryButton(title: "Show with Touch ID") { reveal() }
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    ForEach(Array(words.enumerated()), id: \.offset) { i, word in
                        HStack(spacing: 5) {
                            Text(verbatim: "\(i + 1)").font(.system(size: 11, design: .monospaced)).foregroundStyle(.tertiary).frame(width: 18, alignment: .trailing)
                            Text(word).font(.system(size: 13, weight: .medium, design: .monospaced))
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 5).padding(.horizontal, 6)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                }
                HStack {
                    Button("Copy") { Clip.copy(words.joined(separator: " "), concealed: true); w.say(String(localized: "Copied for a minute")) }
                    Spacer()
                    Button("Hide") { words = [] }
                }
                FinePrint(text: "The copy stays on this Mac only and is cleared after a minute.")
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

/// Every Mac linked to the wallet: what it's doing, and a switch to pause or resume it.
struct MacsPage: View {
    @ObservedObject private var w = NativeWallet.shared
    var body: some View {
        FitScroll {
            VStack(alignment: .leading, spacing: 10) {
                if let c = w.companion {
                    if c.macs.isEmpty { FinePrint(text: "No Macs linked yet. Open MLX Node on a Mac and link it to \(w.name ?? String(localized: "this wallet")).") }
                    WalletCard(padding: 4) {
                        ForEach(c.macs) { mac in
                            let on = w.pendingMac[mac.pk] ?? mac.running
                            WalletRow {
                                Image(systemName: "laptopcomputer").font(.system(size: 15)).frame(width: 30, height: 30)
                                    .background(Circle().fill(Color.primary.opacity(0.07)))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(mac.name).font(.body.weight(.semibold)).lineLimit(1)
                                    Text(status(mac)).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                                }
                            } trailing: {
                                Toggle("", isOn: Binding(get: { on }, set: { v in Task { await w.setMac(mac.pk, on: v) } }))
                                    .toggleStyle(.switch).labelsHidden().controlSize(.small)
                                    .disabled(!mac.online || w.pendingMac[mac.pk] != nil)
                            }
                        }
                    }
                    FinePrint(text: "A switch reaches the Mac within about ten seconds.")
                } else {
                    PrimaryButton(title: "Unlock to see your Macs") { Task { await w.unlock() } }
                }
            }
            .padding(.bottom, 4)
        }
        .task { if w.companion == nil { await w.unlock() } }
    }

    private func status(_ mac: Ledger.Companion.Mac) -> String {
        if !mac.online { return String(localized: "Offline") + " · \(mac.chip)" }
        var s = mac.state == "paused" ? String(localized: "Paused") : mac.state == "working" ? String(localized: "Working") : String(localized: "Ready")
        if let t = mac.tps, mac.state == "working" { s += String(format: " · %.0f tok/s", t) }
        return s + " · \(mac.chip)"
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
