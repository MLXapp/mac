import SwiftUI

/// The one panel under the menu bar icon. Every screen (first-run steps, the live view, the wallet,
/// settings, connecting a wallet, the invite code, feedback) slides in here; there are no other windows.
struct PanelView: View {
    @EnvironmentObject var m: AppModel

    /// One width for every page (0.11): the wallet's, so nothing jumps sideways and type stays full size.
    /// 420 since 0.14.2 (400 left too little room beside the scroll bar).
    static let width: CGFloat = 420
    /// Scrolling pages: the scroll view reaches `scrollOut` into the page's right margin and its content keeps
    /// `gutter` clear on the right, so the scroll bar sits near the panel's edge with a gap beside the content.
    static let scrollOut: CGFloat = 12
    static let gutter: CGFloat = 16

    private var key: String {
        if m.screen != .home { return "\(m.screen)" }
        return m.phase != .ready || m.setupOpen ? "setup" : "home"
    }

    var body: some View {
        ZStack(alignment: .top) {
            screen
                .id(key)
                .transition(.asymmetric(
                    insertion: .move(edge: m.forward ? .trailing : .leading).combined(with: .opacity),
                    removal: .move(edge: m.forward ? .leading : .trailing).combined(with: .opacity)))
        }
        .frame(width: PanelView.width)
        .clipped()
        .animation(.smooth(duration: 0.38), value: key)
        // 0.18.1 ("a little bit less see through so that it is easier to read"): a layer of the window colour
        // under everything, arrow included, over the popover's own glass (a fill, never an opacity on an ancestor,
        // so the blur behind stays)
        .background { PanelView.tint.ignoresSafeArea() }
    }

    static let tint = Color(nsColor: .windowBackgroundColor).opacity(0.5)

    @ViewBuilder private var screen: some View {
        switch m.screen {
        case .settings: SettingsPanel()
        case .feedback: FeedbackPanel()
        case .upgrade: UpgradePanel()
        case .connect: ConnectPanel()
        case .invite: InvitePanel()
        case .wallet: WalletPanel()
        case .inbox: InboxPanel()
        case .home:
            if m.phase != .ready || m.setupOpen { SetupPanel() } else { MenuView() }
        }
    }
}

/// Back arrow and title for screens under the main one.
struct SubHeader: View {
    @EnvironmentObject var m: AppModel
    let title: Text
    var back: AppModel.Screen = .home

    init(title: LocalizedStringKey, back: AppModel.Screen = .home) {
        self.title = Text(title)
        self.back = back
    }
    @_disfavoredOverload init<S: StringProtocol>(title: S, back: AppModel.Screen = .home) {
        self.title = Text(title)
        self.back = back
    }

    var body: some View {
        HStack(spacing: 6) {
            Button {
                m.goBack(fallback: back)
            } label: {
                Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold)).frame(width: 26, height: 26).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .keyboardShortcut(.cancelAction)
            title.font(.title3.weight(.semibold))
            Spacer()
        }
    }
}

/// The big button used across the panel.
struct PrimaryButton: View {
    let title: Text
    var disabled = false
    let action: () -> Void

    init(title: LocalizedStringKey, disabled: Bool = false, action: @escaping () -> Void) {
        self.title = Text(title)
        self.disabled = disabled
        self.action = action
    }
    @_disfavoredOverload init<S: StringProtocol>(title: S, disabled: Bool = false, action: @escaping () -> Void) {
        self.title = Text(title)
        self.disabled = disabled
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            title.font(.system(size: 13, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 3)
        }
        .prominentStyle()
        .tint(BrandMark.ink)
        .controlSize(.large)
        .disabled(disabled)
        .keyboardShortcut(.defaultAction)
    }
}

extension View {
    /// Liquid Glass on macOS 26 (the prominent glass button), the bordered prominent button before.
    @ViewBuilder func prominentStyle() -> some View {
        if #available(macOS 26.0, *) { self.buttonStyle(.glassProminent) } else { self.buttonStyle(.borderedProminent) }
    }
}

/// This Mac, as a small card: name, chip, memory, macOS.
struct MacCard: View {
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: SystemInfo.symbol)
                .font(.system(size: 22, weight: .regular))
                .frame(width: 44, height: 44)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(SystemInfo.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Text(verbatim: "Apple \(SystemInfo.chip) · \(SystemInfo.memoryGB) GB · \(SystemInfo.os)")
                    .font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

extension View {
    /// Inside a panel ScrollView: keeps the right edge clear for the scroll bar.
    func scrollGutter() -> some View { padding(.trailing, PanelView.gutter) }
    /// On a panel ScrollView: lets it reach into the page's right margin, where the scroll bar then sits.
    func scrollerInMargin() -> some View { padding(.trailing, -PanelView.scrollOut) }
}
