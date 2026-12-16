import SwiftUI

/// First run (0.22, "the miner", board N22FirstRun): three steps. 1 what this Mac joins and the three ways in
/// (Freenoder · Get a seat · Buy MLX); 2 create the wallet (a name and "Invited by", both ending in a fixed .mlx; or
/// I Have a Wallet: a passkey or the 24 words); 3 "You're mining.": mining has started on a free seat, Top Up or Not
/// Now. Mining starts at the end of step 2 (plan §4.2: network work on, Pause while I use the Mac off, not paused).
struct SetupPanel: View {
    @EnvironmentObject var m: AppModel
    typealias Step = AppModel.SetupStep
    @ObservedObject private var wallet = NativeWallet.shared
    /// Step 2's second face: sign in to a wallet this person already has.
    enum Have: Equatable { case create, choose, words }
    @State private var have: Have = .create
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        ZStack {
            content
                .id(pageKey)
                .transition(.asymmetric(
                    insertion: .move(edge: m.forward ? .trailing : .leading).combined(with: .opacity),
                    removal: .move(edge: m.forward ? .leading : .trailing).combined(with: .opacity)))
        }
        .frame(width: PanelView.width, height: PanelSize.height, alignment: .top)
        .clipped()
        .animation(PanelMotion.page, value: have)
        // a wallet created or signed in to on step 2 (it links this Mac): mining starts, then step 3
        .onChange(of: wallet.name) { _, n in
            guard n != nil, m.setupStep == .wallet else { return }
            m.startMining()
            m.setupGo(.mining)
        }
    }

    private var pageKey: String {
        if case .failed = m.phase { return "failed" }
        return "\(m.setupStep)-\(have)"
    }

    @ViewBuilder private var content: some View {
        if case .failed(let why) = m.phase {
            page(step: nil, title: Text("MLX Node couldn't start."), text: Text(why)) {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 40)).foregroundStyle(.orange)
            } actions: {
                MainButton(title: Text("Try Again")) { m.retryStart() }
                Link("Get help", destination: URL(string: "mailto:support@mlx.app?subject=MLX%20Node%20couldn%27t%20start")!).font(.system(size: 11))
            }
        } else {
            switch m.setupStep {
            case .join: AnyView(joinStep)
            case .wallet: AnyView(walletStep)
            case .mining: AnyView(miningStep)
            }
        }
    }

    // MARK: 1 · what this Mac joins

    private var joinStep: some View {
        page(step: 1, title: Text("The Apple Silicon Supercomputer."),
             text: Text("Macs people already own, doing AI work together. There are three ways to join.")) {
            ThreeWays(free: Text("Create a wallet and press Start. This Mac mines MLX on a free seat."),
                      buy: Text("Top up with crypto and hold the token."))
        } actions: {
            MainButton(title: Text("Start Free")) {
                // a Mac that already has a wallet (signed in from MLX Trader, or linked before) goes straight to mining
                if wallet.hasWallet || m.phase == .ready {
                    m.startMining()
                    m.setupGo(.mining)
                } else {
                    have = .create
                    m.setupGo(.wallet)
                }
            }
            Text("You can get a seat or buy MLX at any time from the wallet.").font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }

    // MARK: 2 · create your wallet

    @ViewBuilder private var walletStep: some View {
        switch have {
        case .create:
            frame(step: 2, back: { m.setupGo(.join) }, title: Text("Create your wallet."),
                  text: Text("The MLX your Mac mines goes here. Touch ID opens it. There is no password to remember.")) {
                CreateWallet(onHaveWallet: { have = .choose })
            }
        case .choose:
            frame(step: 2, back: { have = .create }, title: Text("Open your wallet."),
                  text: Text("Use the passkey you made it with, or its 24 recovery words.")) {
                VStack(spacing: 8) {
                    if let error { FormError(text: error) }
                    Spacer(minLength: 0)
                    if Passkey.available {
                        FormFooter(title: busy ? Text("Waiting for the passkey…") : Text("Use a Passkey"), busy: busy) { passkey() }
                    }
                    wide(Text("Enter 24 Words")) { have = .words }
                    wide(Text("Create a New Wallet")) { have = .create }
                }
            }
        case .words:
            frame(step: 2, back: { have = .choose }, title: Text("Enter your 24 words."),
                  text: Text("In order, with a space between each.")) {
                RestoreWords()
            }
        }
    }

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
            do { try await wallet.restoreWithPasskey() } catch {
                if !NativeWallet.cancelled(error) { self.error = error.localizedDescription }
            }
            busy = false
        }
    }

    // MARK: 3 · you're mining

    private var miningStep: some View {
        let name = wallet.name ?? m.account ?? ""
        return page(step: 3, title: Text("You're mining."),
                    text: Text("\(name) is ready and this Mac has started on a free seat. Top up now to get a seat or buy MLX, or do it later from the wallet.")) {
            PanelList {
                PanelRow(Text("Get a seat"), subtitle: SeatTimes.short(m.earning), chevron: true) { m.finishSetup(); m.openNodes() }
                PanelRow(Text("Buy MLX"), subtitle: Text("With USDC, USDT, SOL, ETH or BTC"), chevron: true) { m.finishSetup(); m.openWallet(page: .deposit) }
                PanelRow(Text("Invite friends"), subtitle: Text("You get 20% of the MLX they mine"), chevron: true, divider: false) { m.finishSetup(); m.openWallet(page: .invite) }
            }
        } actions: {
            MainButton(title: Text("Top Up")) { m.finishSetup(); m.openWallet(page: .deposit) }
            Button("Not Now") { m.finishSetup() }.controlSize(.large)
        }
    }

    // MARK: page

    private func page<A: View, B: View>(step: Int?, title: Text, text: Text, @ViewBuilder hero: () -> A, @ViewBuilder actions: () -> B) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let step {
                Text("Step \(step) of 3").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            title.font(.system(size: 26, weight: .bold)).fixedSize(horizontal: false, vertical: true)
            text.font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            hero()
            Spacer(minLength: 0)
            VStack(spacing: 8) { actions() }.frame(maxWidth: .infinity)
        }
        .padding(16)
        .frame(width: PanelView.width, height: PanelSize.height, alignment: .topLeading)
    }

    /// Step 2's pages: a back arrow beside "Step 2 of 3", the title and line, then a form that fills the rest (its own
    /// button sits at the bottom).
    private func frame<A: View>(step: Int, back: @escaping () -> Void, title: Text, text: Text, @ViewBuilder form: () -> A) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                BackButton(action: back)
                Text("Step \(step) of 3").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            title.font(.system(size: 26, weight: .bold)).fixedSize(horizontal: false, vertical: true)
            text.font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            form().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(16)
        .frame(width: PanelView.width, height: PanelSize.height, alignment: .topLeading)
    }
}
