import AppKit
import SwiftUI

// The wallet's forms in the 0.21 look (0.21.2, boards Send, Receive, Swap, Seats): a label over each field, errors
// under the field they're about saying what to do, small buttons (Max, ½, 2×) inside the field, a review page, a done
// page. One accent button a page, at the bottom.

/// The small grey label over a field: "To", "Token", "Amount".
struct FormLabel: View {
    let text: Text
    init(_ text: Text) { self.text = text }
    var body: some View { text.font(.system(size: 11)).foregroundStyle(.secondary) }
}

/// A small button inside a field, smaller than the field: Max, ½, 2×.
struct InlineChip: View {
    let title: Text
    var disabled = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            title.font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.hover(radius: 5))
        .disabled(disabled)
        .opacity(disabled ? 0.4 : 1)
    }
}

/// The field's box: white (the text background), a hairline border, red when the field has an error.
struct FormBox<Content: View>: View {
    var error = false
    @ViewBuilder let content: () -> Content
    var body: some View {
        HStack(spacing: 6) { content() }
            .padding(.horizontal, 9)
            .frame(minHeight: 28)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(error ? Color.red.opacity(0.85) : Color.primary.opacity(0.14), lineWidth: error ? 1.2 : 1))
            .animation(.smooth(duration: 0.25), value: error)
    }
}

/// "⚠ No wallet has that name. Check the spelling." under the field, in red.
struct FormError: View {
    let text: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 10, weight: .semibold))
            Text(text).font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(.red)
        .transition(.opacity.combined(with: .move(edge: .top)))
    }
}

/// "⚠ Paste the address from its owner…" in orange: a warning that isn't an error.
struct FormWarning: View {
    let text: Text
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 10, weight: .semibold))
            text.font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(.orange)
    }
}

/// A labelled text field with an optional suffix, small buttons inside it and its error under it.
struct FormField<Chips: View>: View {
    let label: Text
    let placeholder: Text
    @Binding var text: String
    var mono = false
    var suffix: String? = nil
    var error: String? = nil
    @ViewBuilder var chips: () -> Chips

    init(_ label: Text, placeholder: Text, text: Binding<String>, mono: Bool = false, suffix: String? = nil, error: String? = nil,
         @ViewBuilder chips: @escaping () -> Chips = { EmptyView() }) {
        self.label = label
        self.placeholder = placeholder
        self._text = text
        self.mono = mono
        self.suffix = suffix
        self.error = error
        self.chips = chips
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            FormLabel(label)
            FormBox(error: error != nil) {
                TextField(text: $text, prompt: placeholder) { label }
                    .textFieldStyle(.plain)
                    .font(mono ? .system(size: 12, design: .monospaced) : .system(size: 13))
                    .autocorrectionDisabled()
                if let suffix { Text(verbatim: suffix).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary) }
                chips()
            }
            if let error { FormError(text: error) }
        }
        .animation(.smooth(duration: 0.25), value: error)
    }
}

/// A labelled choice that looks like a field with a chevron (Token: MLX ›); a menu of the choices.
struct FormChoice: View {
    let label: Text
    let value: String
    let options: [String]
    let pick: (String) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            FormLabel(label)
            MenuField(options: options, pick: pick) {
                FormBox {
                    Text(verbatim: value).font(.system(size: 13)).foregroundStyle(.primary)
                    Spacer()
                    if options.count > 1 { Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary) }
                }
            }
            .disabled(options.count < 2)
        }
    }
}

/// A fixed value shown like a field (Token: USDC on Solana).
struct FormFixed: View {
    let label: Text
    let value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            FormLabel(label)
            FormBox { Text(verbatim: value).font(.system(size: 13)); Spacer() }
        }
    }
}

/// MLX Network | Solana: macOS's own segmented control, full width.
struct FormSegments<T: Hashable>: View {
    let options: [(T, Text)]
    @Binding var value: T
    var body: some View {
        Picker(selection: Binding(get: { value }, set: { v in withAnimation(.smooth(duration: 0.3)) { value = v } })) {
            ForEach(options.indices, id: \.self) { i in options[i].1.tag(options[i].0) }
        } label: { EmptyView() }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(maxWidth: .infinity)
    }
}

/// Label · value rows on one card (Fee · None, Arrives · In a few seconds).
struct FormFacts: View {
    let rows: [(Text, String)]
    var body: some View {
        PanelList {
            ForEach(rows.indices, id: \.self) { i in
                PanelRow(rows[i].0, value: Text(verbatim: rows[i].1), divider: i < rows.count - 1)
            }
        }
    }
}

/// The top of a review page: "25 MLX", "to maria.mlx".
struct ReviewHead: View {
    let amount: String
    let line: Text?
    var body: some View {
        VStack(spacing: 4) {
            Text(verbatim: amount).font(.system(size: 28, weight: .bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
            if let line { line.font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.center) }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 6)
    }
}

/// The page's accent button and, under it, one line of help ("Touch ID or your Mac's password confirms.").
struct FormFooter: View {
    let title: Text
    var disabled = false
    var busy = false
    var note: Text? = nil
    let action: () -> Void
    var body: some View {
        VStack(spacing: 8) {
            Button(action: action) {
                HStack(spacing: 6) {
                    if busy { ProgressView().controlSize(.small) }
                    title.font(.system(size: 13, weight: .semibold))
                }
                .frame(maxWidth: .infinity, minHeight: 26)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(disabled || busy)
            .keyboardShortcut(.defaultAction)
            if let note { note.font(.system(size: 11)).foregroundStyle(.secondary).multilineTextAlignment(.center) }
        }
    }
}

/// The done page: a green check, what happened, to whom and when.
struct DoneHead: View {
    let title: String
    let line: String
    let id: String
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "checkmark.circle").font(.system(size: 30, weight: .regular)).foregroundStyle(.green)
                .symbolEffect(.bounce, value: id)
            Text(verbatim: title).font(.system(size: 17, weight: .semibold)).multilineTextAlignment(.center)
            Text(verbatim: line).font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 40)
    }
}

/// Done · Send Another · View on the Explorer.
struct DoneFooter: View {
    var again: Text? = nil
    let hash: String?
    let done: () -> Void
    var another: (() -> Void)? = nil
    var body: some View {
        VStack(spacing: 10) {
            FormFooter(title: Text("Done"), action: done)
            HStack(spacing: 8) {
                if let again, let another { SoftButton(title: again, action: another) }
                if let hash {
                    SoftButton(title: Text("View on the Explorer")) {
                        if let u = URL(string: "\(Ledger.explorer)/tx/\(hash)") { NSWorkspace.shared.open(u) }
                    }
                }
            }
        }
    }
}

/// Address poisoning before a send to Solana, the web wallet's rule (lib/wallet/poison.ts, same vectors): an address
/// with the same first and last four characters as one this wallet sent to before, but a different middle.
enum Poison {
    static let ends = 4
    static func lookalike(_ a: String, _ b: String) -> Bool {
        let x = a.trimmingCharacters(in: .whitespaces), y = b.trimmingCharacters(in: .whitespaces)
        guard x != y, x.count >= ends * 2 + 2, y.count >= ends * 2 + 2 else { return false }
        return x.prefix(ends) == y.prefix(ends) && x.suffix(ends) == y.suffix(ends)
    }
    /// The earlier address `to` looks like, or nil.
    static func match(_ to: String, sentTo: [String]) -> String? {
        let t = to.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, !sentTo.contains(t) else { return nil }
        return sentTo.first { lookalike(t, $0) }
    }
}

// MARK: send

struct SendPage: View {
    @ObservedObject private var w = NativeWallet.shared
    enum Net: Hashable { case mlx, solana }
    enum Step: Equatable { case form, review, done(String) }
    @State private var net: Net = .mlx
    @State private var to = ""
    @State private var token = "MLX"
    @State private var amountText = ""
    @State private var step: Step = .form
    @State private var busy = false
    @State private var error: String?
    @State private var sent: (amount: Decimal, token: String, to: String, at: Date)?
    /// MLX Network: nil while unknown, true when the name has a wallet, false when it doesn't (checked as you type).
    @State private var nameExists: Bool?
    @State private var lookalikeOK = false

    static let solanaFee: Decimal = 0.5 // WITHDRAW_FEE in lib/chain/ledger.ts
    static let solanaMin: Decimal = 10

    private var tokenNow: String { net == .solana ? "USDC" : token }
    private var amount: Decimal? { Ledger.parse(amountText) }
    private var balance: Decimal { w.account?.balance(tokenNow) ?? 0 }
    private var max: Decimal { net == .solana ? Swift.max(0, balance - Self.solanaFee) : balance }
    private var recipient: String {
        let t = to.trimmingCharacters(in: .whitespacesAndNewlines)
        return net == .solana ? t : MLXSign.walletName(t)
    }
    private var isAddressOnMLX: Bool { recipient.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil }
    private var sentToSolana: [String] {
        w.activity.filter { $0.tx.body.type == "withdraw" && $0.tx.body.chain == "solana" && $0.tx.from == w.name }.compactMap(\.tx.body.address)
    }
    private var lookalike: String? { net == .solana ? Poison.match(recipient, sentTo: sentToSolana) : nil }

    private var toError: String? {
        guard !to.isEmpty else { return nil }
        if net == .mlx {
            if isAddressOnMLX { return nil }
            if !MLXSign.isWalletName(recipient) { return String(localized: "Wallet names look like luca.mlx.") }
            if recipient == w.name { return String(localized: "That's this wallet. Send to another name.") }
            if nameExists == false { return String(localized: "No wallet has that name. Check the spelling.") }
        } else if recipient.range(of: "^[1-9A-HJ-NP-Za-km-z]{32,44}$", options: .regularExpression) == nil {
            return String(localized: "That isn't a Solana address. Paste it again from its owner.")
        }
        return nil
    }
    private var amountError: String? {
        guard !amountText.isEmpty else { return nil }
        guard let amount, amount > 0 else { return String(localized: "Enter an amount, like 25.") }
        if net == .solana && amount < Self.solanaMin { return String(localized: "The smallest amount to Solana is \(WalletFmt.plain(Self.solanaMin, decimals: 2)) USDC.") }
        if amount > max {
            return net == .solana
                ? String(localized: "You can send up to \(WalletFmt.amount(max, token: "USDC")) USDC (0.50 USDC goes to the network fee).")
                : String(localized: "You have \(WalletFmt.amount(balance, token: token)) \(token). Enter that or less.")
        }
        return nil
    }
    private var ready: Bool {
        toError == nil && amountError == nil && !to.isEmpty && (amount ?? 0) > 0 && (net == .solana || isAddressOnMLX || nameExists == true)
    }

    var body: some View {
        ZStack(alignment: .top) {
            switch step {
            case .form: form.transition(slide)
            case .review: review.transition(slide)
            case .done(let hash): done(hash).transition(slide)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(PanelMotion.page, value: step)
        .onChange(of: step) { _, s in syncStep(s) }
        .onChange(of: net) { _, _ in error = nil; nameExists = nil; lookalikeOK = false }
        // a person's page opens Send with their name in (0.22.3, F-7)
        .onAppear { if let t = w.sendTo { to = t; net = .mlx; w.sendTo = nil } }
        .task(id: net == .mlx ? recipient : "") { await checkName() }
        .onDisappear { if w.step != nil { w.step = nil } }
    }

    @State private var forward = true
    private var slide: AnyTransition {
        .asymmetric(insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                    removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity))
    }
    private func go(_ s: Step, forward f: Bool = true) {
        forward = f
        step = s
    }
    private func syncStep(_ s: Step) {
        switch s {
        case .form: w.step = nil
        case .review: w.step = .init(title: String(localized: "Review"), back: { go(.form, forward: false) })
        case .done: w.step = .init(title: String(localized: "Send"), back: { w.popToRoot() })
        }
    }

    private func checkName() async {
        guard net == .mlx, MLXSign.isWalletName(recipient), recipient != w.name else { nameExists = nil; return }
        nameExists = nil
        try? await Task.sleep(for: .milliseconds(450))
        guard !Task.isCancelled else { return }
        if let free = try? await Ledger.nameFree(recipient), !Task.isCancelled { nameExists = !free }
    }

    // MARK: form

    private var form: some View {
        WalletScroll {
            FormSegments(options: [(Net.mlx, Text("MLX Network")), (Net.solana, Text(verbatim: "Solana"))], value: $net)
            VStack(alignment: .leading, spacing: 5) {
                FormField(Text("To"), placeholder: net == .mlx ? Text("name.mlx") : Text("Solana address"), text: $to, mono: net == .solana, error: toError)
                if net == .mlx, nameExists == true, toError == nil {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold))
                        Text("\(recipient) is on MLX").font(.system(size: 11))
                    }
                    .foregroundStyle(.green)
                    .transition(.opacity)
                }
            }
            if net == .mlx {
                FormChoice(label: Text("Token"), value: token, options: tokens) { token = $0; amountText = "" }
            } else {
                FormFixed(label: Text("Token"), value: "USDC")
            }
            FormField(Text("Amount"), placeholder: Text(verbatim: "0"), text: $amountText, error: amountError) {
                InlineChip(title: Text("Max"), disabled: max <= 0) { amountText = WalletFmt.plain(max, decimals: 6) }
            }
            if net == .mlx {
                FormFacts(rows: [
                    (Text("Available"), "\(WalletFmt.amount(max, token: token)) \(token)"),
                    (Text("Fee"), String(localized: "None")),
                ])
            } else {
                FormFacts(rows: [
                    (Text("Network fee"), "0.50 USDC"),
                    (Text("Leaves your wallet"), "\(WalletFmt.amount((amount ?? 0) + Self.solanaFee, token: "USDC")) USDC"),
                    (Text("Minimum"), "\(WalletFmt.plain(Self.solanaMin, decimals: 2)) USDC"),
                ])
                FormWarning(text: Text("Check every character of the address. Paste it from its owner, never from your history."))
                if let match = lookalike {
                    VStack(alignment: .leading, spacing: 8) {
                        FormWarning(text: Text("This address looks like one you sent to before, but it isn't the same: \(short(match)). Check every character with its owner."))
                        Toggle(isOn: $lookalikeOK) { Text("I checked every character").font(.system(size: 12)) }
                            .toggleStyle(.checkbox)
                    }
                }
            }
            if let error { FormError(text: error) }
        } footer: {
            // one screen (0.22, board N22Send): Touch ID is the review
            FormFooter(title: busy ? Text("Sending…") : ((amount ?? 0) > 0 ? Text("Send \(amountText2)") : Text("Send")),
                       disabled: !ready || (lookalike != nil && !lookalikeOK), busy: busy,
                       note: Text("Touch ID confirms. A send can't be undone.")) {
                error = nil
                submit()
            }
        }
        .animation(.smooth(duration: 0.25), value: nameExists)
    }

    private var arrivesSolana: String {
        if let a = amount, a > 0 { return String(localized: "\(WalletFmt.amount(a, token: "USDC")) USDC, in a few minutes") }
        return String(localized: "In a few minutes")
    }

    private var tokens: [String] { (w.account?.usdt ?? 0) > 0 ? ["MLX", "USDC", "USDT"] : ["MLX", "USDC"] }

    // MARK: review

    private var amountText2: String { "\(WalletFmt.short(amount ?? 0, token: tokenNow)) \(tokenNow)" }

    private var review: some View {
        WalletScroll {
            ReviewHead(amount: amountText2, line: Text("to \(net == .solana ? short(recipient) : recipient)"))
            FormFacts(rows: net == .mlx ? [
                (Text("From"), w.name ?? ""),
                (Text("Network"), String(localized: "MLX Network")),
                (Text("Fee"), String(localized: "None")),
                (Text("Arrives"), String(localized: "In a few seconds")),
            ] : [
                (Text("From"), w.name ?? ""),
                (Text("To"), recipient),
                (Text("Network"), "Solana"),
                (Text("Fee"), "0.50 USDC"),
                (Text("Arrives"), arrivesSolana),
            ])
            if let match = lookalike {
                VStack(alignment: .leading, spacing: 8) {
                    FormWarning(text: Text("This address looks like one you sent to before, but it isn't the same: \(short(match)). Check every character with its owner."))
                    Toggle(isOn: $lookalikeOK) { Text("I checked every character").font(.system(size: 12)) }
                        .toggleStyle(.checkbox)
                }
            }
            Text(net == .mlx ? "A transfer can't be undone. Check the name before you send." : "A send to Solana can't be undone. Never send to an exchange address that needs a memo.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let error { FormError(text: error) }
        } footer: {
            FormFooter(title: busy ? Text("Sending…") : Text("Send \(amountText2)"), disabled: lookalike != nil && !lookalikeOK, busy: busy,
                       note: Text("Touch ID or your Mac's password confirms.")) { submit() }
        }
    }

    private func short(_ a: String) -> String { a.count > 16 ? "\(a.prefix(6))…\(a.suffix(6))" : a }

    // MARK: done

    private func done(_ hash: String) -> some View {
        WalletScroll {
            if let s = sent {
                DoneHead(title: s.token == "USDC" && net == .solana ? String(localized: "\(WalletFmt.short(s.amount, token: s.token)) USDC on its way to Solana") : String(localized: "Sent \(WalletFmt.short(s.amount, token: s.token)) \(s.token)"),
                         line: net == .solana ? String(localized: "It usually arrives within a few minutes.") : String(localized: "to \(s.to) · \(Ago.text(s.at))"),
                         id: hash)
            }
        } footer: {
            DoneFooter(again: Text("Send Another"), hash: hash, done: { w.popToRoot() }, another: {
                amountText = ""
                to = ""
                sent = nil
                go(.form, forward: false)
            })
        }
    }

    private func submit() {
        guard let amount, let units = Ledger.units(amount) else { return }
        busy = true
        error = nil
        let t = tokenNow
        Task {
            do {
                let rec: Ledger.TxRecord
                var dest = recipient
                if net == .mlx {
                    // an address on MLX (64 hex): send to the wallet that holds it
                    if isAddressOnMLX { dest = try await Ledger.account(pk: dest).name }
                    rec = try await w.send(["type": .string("transfer"), "to": .string(dest), "token": .string(t), "amount": .string(units)],
                                           reason: String(localized: "send \(WalletFmt.amount(amount, token: t)) \(t) to \(dest)", comment: "Touch ID prompt; completes the system's sentence “MLX Node is trying to …”"))
                } else {
                    rec = try await w.send(["type": .string("withdraw"), "token": .string("USDC"), "amount": .string(units), "chain": .string("solana"), "address": .string(recipient)],
                                           reason: String(localized: "send \(WalletFmt.amount(amount, token: "USDC")) USDC to Solana", comment: "Touch ID prompt; completes the system's sentence “MLX Node is trying to …”"))
                }
                sent = (amount, t, dest, Date())
                go(.done(rec.hash))
            } catch {
                if !NativeWallet.cancelled(error) { self.error = error.localizedDescription }
            }
            busy = false
        }
    }
}

/// A row or field that opens a menu of choices and keeps its own look.
/// (SwiftUI's Menu on macOS draws only the label's text and image, so a field box came out as "› value".)
struct MenuField<Label: View>: View {
    let options: [String]
    var titles: [String]? = nil
    let pick: (String) -> Void
    @ViewBuilder let label: () -> Label
    @State private var anchor = MenuAnchor()

    var body: some View {
        Button {
            anchor.pop(options: options, titles: titles ?? options, pick: pick)
        } label: { label().contentShape(Rectangle()) }
        .buttonStyle(.hover(radius: 8))
        .background(AnchorView(anchor: anchor))
    }
}

@MainActor final class MenuAnchor {
    weak var view: NSView?
    private var actions: [MenuAction] = []
    func pop(options: [String], titles: [String], pick: @escaping (String) -> Void) {
        guard let view, options.count > 1 else { return }
        let menu = NSMenu()
        actions = zip(options, titles).map { o, t in MenuAction(title: t) { pick(o) } }
        for a in actions {
            let item = NSMenuItem(title: a.title, action: #selector(MenuAction.run), keyEquivalent: "")
            item.target = a
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: view.bounds.height + 4), in: view)
    }
}

final class MenuAction: NSObject {
    let title: String
    let run_: () -> Void
    init(title: String, run: @escaping () -> Void) { self.title = title; self.run_ = run }
    @objc func run() { run_() }
}

private struct AnchorView: NSViewRepresentable {
    let anchor: MenuAnchor
    func makeNSView(context: Context) -> NSView { let v = FlippedView(); anchor.view = v; return v }
    func updateNSView(_ v: NSView, context: Context) { anchor.view = v }
    private final class FlippedView: NSView { override var isFlipped: Bool { true } }
}
