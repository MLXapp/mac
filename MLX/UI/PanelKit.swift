import AppKit
import SwiftUI

// Building blocks of the 0.21 panel ("the simpler panel"): one height for every page, plain content cards, one
// accent-coloured button a page, 28-point icon buttons, figures with a caption under them.

enum PanelSize {
    /// Every 0.21 page is this tall (points); longer pages scroll inside it.
    static let height: CGFloat = 600
}

/// One motion for moving between pages (0.21.2: "much much more snappy"): 0.38 s felt like waiting; a quarter
/// of a second still slides the whole way, so nothing jumps.
enum PanelMotion {
    static let page = Animation.smooth(duration: 0.24)
    static let hover = Animation.easeOut(duration: 0.12)
}

/// A soft fill under the cursor and a stronger one while pressed, for the panel's own tappable rows, chips and back
/// arrows (0.21.2: things "do not feel clickable"). Plain buttons on macOS show neither. `inset` grows the fill
/// past the content with negative values, so a row's highlight reaches nearly to its card's edges.
struct HoverFill: ViewModifier {
    var radius: CGFloat = 8
    var inset = EdgeInsets()
    var circle = false
    var pressed = false
    @Environment(\.isEnabled) private var enabled
    @State private var hover = false

    func body(content: Content) -> some View {
        let level: Double = !enabled ? 0 : pressed ? 0.11 : hover ? 0.06 : 0
        content
            .background {
                Group {
                    if circle { Circle().fill(Color.primary.opacity(level)) } else { RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Color.primary.opacity(level)) }
                }
                .padding(inset)
                .allowsHitTesting(false)
            }
            .onHover { h in withAnimation(PanelMotion.hover) { hover = h } }
            .animation(.easeOut(duration: 0.08), value: pressed)
    }
}

struct HoverStyle: ButtonStyle {
    var radius: CGFloat = 8
    var inset = EdgeInsets()
    var circle = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.modifier(HoverFill(radius: radius, inset: inset, circle: circle, pressed: configuration.isPressed))
    }
}

extension ButtonStyle where Self == HoverStyle {
    /// A row in a PanelList: the fill reaches 8 points past the text on both sides.
    static var hoverRow: HoverStyle { HoverStyle(radius: 8, inset: EdgeInsets(top: 2, leading: -8, bottom: 2, trailing: -8)) }
    static func hover(radius: CGFloat = 8, inset: EdgeInsets = EdgeInsets(), circle: Bool = false) -> HoverStyle {
        HoverStyle(radius: radius, inset: inset, circle: circle)
    }
}

extension View {
    /// The same hover fill for a row that is tapped rather than a Button (the Alerts list).
    func hoverFill(radius: CGFloat = 8, inset: EdgeInsets = EdgeInsets(top: 2, leading: -8, bottom: 2, trailing: -8)) -> some View {
        modifier(HoverFill(radius: radius, inset: inset))
    }
}

/// The back arrow every page has: a 30-point circle that lights under the cursor, and a target larger than it
/// (38 points) so a click near it still lands. Esc does the same.
struct BackButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.left")
                .font(.system(size: 14, weight: .semibold))
                .frame(width: 30, height: 30)
                .padding(4)
                .contentShape(Rectangle())
        }
        .buttonStyle(HoverStyle(inset: EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4), circle: true))
        .foregroundStyle(.secondary)
        .padding(-4)
        .keyboardShortcut(.cancelAction)
        .help(Text("Back"))
        .accessibilityLabel(Text("Back"))
    }
}

private struct PanelHoverKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// True while the cursor is over a tappable card (its chevron lights up with it).
    var panelHover: Bool {
        get { self[PanelHoverKey.self] }
        set { self[PanelHoverKey.self] = newValue }
    }
}

/// A whole card that opens a page: under the cursor it lifts a little (a soft shadow), gets an accent-coloured rim and
/// a faint fill, and its chevron lights up. Controls inside it (a switch) keep working on their own.
struct TapCard: ViewModifier {
    let action: () -> Void
    @State private var hover = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        content
            .overlay { shape.fill(Color.primary.opacity(hover ? 0.025 : 0)).allowsHitTesting(false) }
            .overlay { shape.strokeBorder(Color.accentColor.opacity(hover ? 0.55 : 0), lineWidth: 1.5).allowsHitTesting(false) }
            .shadow(color: .black.opacity(hover ? 0.12 : 0), radius: hover ? 8 : 0, y: hover ? 2 : 0)
            .environment(\.panelHover, hover)
            .contentShape(shape)
            .onTapGesture(perform: action)
            .onHover { h in withAnimation(PanelMotion.hover) { hover = h } }
    }
}

extension View {
    func tapCard(_ action: @escaping () -> Void) -> some View { modifier(TapCard(action: action)) }
}

/// The chevron after a card's title: faint at rest, the accent colour (and a step to the right) under the cursor.
struct CardChevron: View {
    @Environment(\.panelHover) private var hover
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(hover ? Color.accentColor : Color.secondary.opacity(0.5))
            .offset(x: hover ? 2 : 0)
            .accessibilityHidden(true)
    }
}

/// A plain content surface: white in light mode, the control background in dark (no glass on content).
struct PanelCard<Content: View>: View {
    var padding: CGFloat = 14
    var spacing: CGFloat = 10
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) { content() }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(PanelCardFill.color, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

enum PanelCardFill {
    static let color = Color(nsColor: .controlBackgroundColor)
}

/// Rows on one card with hairlines between them (a grouped list).
struct PanelList<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(PanelCardFill.color, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// A row in a PanelList: title, optional value, optional chevron; the whole row is the target.
struct PanelRow<Trailing: View>: View {
    let title: Text
    var subtitle: Text?
    var value: Text?
    var chevron = false
    var external = false
    var destructive = false
    var divider = true
    var action: (() -> Void)?
    @ViewBuilder var trailing: () -> Trailing

    init(_ title: Text, subtitle: Text? = nil, value: Text? = nil, chevron: Bool = false, external: Bool = false,
         destructive: Bool = false, divider: Bool = true, action: (() -> Void)? = nil,
         @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }) {
        self.title = title
        self.subtitle = subtitle
        self.value = value
        self.chevron = chevron
        self.external = external
        self.destructive = destructive
        self.divider = divider
        self.action = action
        self.trailing = trailing
    }

    var body: some View {
        let row = HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                title.font(.system(size: 13)).foregroundStyle(destructive ? Color.red : .primary)
                if let subtitle { subtitle.font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 6)
            if let value { value.font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
            trailing()
            if chevron || external {
                Image(systemName: external ? "arrow.up.forward.square" : "chevron.right")
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
            }
        }
        .frame(minHeight: 40)
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        VStack(spacing: 0) {
            if let action {
                Button(action: action) { row }.buttonStyle(.hoverRow)
            } else {
                row
            }
        }
        .overlay(alignment: .bottom) { if divider { Divider().opacity(0.7) } }
    }
}

/// A grouped list row with a leading token/account icon, matching `TradeHomeRow`'s alignment.
struct PanelIconRow<Leading: View, Trailing: View>: View {
    let title: Text
    var subtitle: Text?
    var chevron = false
    var divider = true
    var action: (() -> Void)?
    @ViewBuilder var leading: () -> Leading
    @ViewBuilder var trailing: () -> Trailing

    init(_ title: Text, subtitle: Text? = nil, chevron: Bool = false, divider: Bool = true,
         action: (() -> Void)? = nil,
         @ViewBuilder leading: @escaping () -> Leading,
         @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }) {
        self.title = title
        self.subtitle = subtitle
        self.chevron = chevron
        self.divider = divider
        self.action = action
        self.leading = leading
        self.trailing = trailing
    }

    var body: some View {
        let row = HStack(spacing: 10) {
            leading()
            VStack(alignment: .leading, spacing: 1) {
                title.font(.system(size: 13)).foregroundStyle(.primary)
                if let subtitle { subtitle.font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 6)
            trailing()
            if chevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
            }
        }
        .frame(minHeight: 42)
        .contentShape(Rectangle())
        VStack(spacing: 0) {
            if let action {
                Button(action: action) { row }.buttonStyle(.hoverRow)
            } else {
                row
            }
        }
        .overlay(alignment: .bottom) { if divider { Divider().opacity(0.7) } }
    }
}

/// A number with its caption under it: "184,200 / tokens handled on this Mac today". "—" while it isn't there.
struct PanelFigure: View {
    let value: String?
    let caption: Text
    var size: CGFloat = 22
    var dim = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: value ?? "—")
                .font(.system(size: size, weight: .bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .contentTransition(.numericText())
            caption.font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .opacity(dim ? 0.45 : 1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A 28 × 28 icon button with a tooltip, an accessibility label and an optional dot (red: an update; blue: news).
struct PanelIconButton: View {
    let icon: String
    let label: Text
    var dot: Color?
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(hover ? Color.primary : .secondary)
                .frame(width: 28, height: 28)
                .background(Circle().fill(Color.primary.opacity(hover ? 0.08 : 0)))
                .overlay(alignment: .topTrailing) {
                    if let dot { Circle().fill(dot).frame(width: 7, height: 7).offset(x: -4, y: 4).transition(.scale.combined(with: .opacity)) }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
        .animation(.smooth(duration: 0.3), value: dot)
    }
}

/// The back chevron and a page title, with an optional switch at the trailing end.
struct PageHeader<Trailing: View>: View {
    @EnvironmentObject var m: AppModel
    let title: Text
    var back: AppModel.Screen = .home
    @ViewBuilder var trailing: () -> Trailing

    init(_ title: Text, back: AppModel.Screen = .home, @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }) {
        self.title = title
        self.back = back
        self.trailing = trailing
    }

    var body: some View {
        HStack(spacing: 6) {
            BackButton { m.goBack(fallback: back) }
            title.font(.system(size: 17, weight: .bold)).lineLimit(1)
            Spacer(minLength: 6)
            trailing()
        }
        .frame(minHeight: 32)
    }
}

/// A page of the 0.21 panel: header, content that scrolls inside the one height, an optional footer line.
struct PanelPage<Header: View, Content: View, Footer: View>: View {
    @ViewBuilder let header: () -> Header
    @ViewBuilder let content: () -> Content
    @ViewBuilder let footer: () -> Footer

    init(@ViewBuilder header: @escaping () -> Header, @ViewBuilder content: @escaping () -> Content,
         @ViewBuilder footer: @escaping () -> Footer = { EmptyView() }) {
        self.header = header
        self.content = content
        self.footer = footer
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) { content() }
                    .padding(.bottom, 4)
                    .scrollGutter()
            }
            .scrollerInMargin()
            footer()
        }
        .padding(16)
        .frame(width: PanelView.width, height: PanelSize.height, alignment: .top)
    }
}

/// A small caption above a group: "Today", "Agents", "Heat".
struct GroupLabel: View {
    let text: Text
    init(_ text: Text) { self.text = text }
    var body: some View {
        text.font(.system(size: 11)).foregroundStyle(.secondary).padding(.horizontal, 14).padding(.top, 2).padding(.bottom, -6)
            .accessibilityAddTraits(.isHeader)
    }
}

/// One line of a command with Copy (the plugin's install lines). "Copied" for two seconds.
struct CopyCommand: View {
    let command: String
    @State private var copied = false

    var body: some View {
        HStack(spacing: 8) {
            Text(verbatim: command)
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
                withAnimation(.smooth(duration: 0.25)) { copied = true }
                Task {
                    try? await Task.sleep(for: .seconds(2))
                    withAnimation(.smooth(duration: 0.25)) { copied = false }
                }
            } label: {
                Text(copied ? "Copied" : "Copy").frame(minWidth: 44)
            }
            .controlSize(.regular)
            .contentTransition(.opacity)
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .padding(.vertical, 4)
        .background(PanelCardFill.color, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
    }
}

enum PluginLines {
    static let marketplace = "claude plugin marketplace add MLXapp/mlx-node-packs"
    static let install = "claude plugin install mlx-node@mlx"
}

/// The page's one accent-coloured button, full width, 36 points tall.
struct MainButton: View {
    let title: Text
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            title.font(.system(size: 13, weight: .semibold)).frame(maxWidth: .infinity, minHeight: 26)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(disabled)
        .keyboardShortcut(.defaultAction)
    }
}

/// "6.4 of 15.2 GB · about 9 minutes left"
enum DownloadLine {
    static func text(done: Double, total: Double, secondsLeft: Int?) -> String {
        let d = String(format: "%.1f", done), t = String(format: "%.1f", total)
        guard let s = secondsLeft, s > 0 else { return String(localized: "\(d) of \(t) GB") }
        let min = max(1, Int((Double(s) / 60).rounded()))
        return min == 1 ? String(localized: "\(d) of \(t) GB · about 1 minute left") : String(localized: "\(d) of \(t) GB · about \(min) minutes left")
    }
}

/// "2 min ago", "just now"
enum Ago {
    static func text(_ d: Date, now: Date = Date()) -> String {
        let s = Int(now.timeIntervalSince(d))
        if s < 60 { return String(localized: "just now") }
        return d.formatted(.relative(presentation: .named, unitsStyle: .abbreviated))
    }
}
