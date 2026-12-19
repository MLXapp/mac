import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI

// Small pieces the native wallet's pages share (0.12).

/// A scroll view as tall as its content, up to `max`: the popover sizes itself to what's inside, and a plain
/// ScrollView has no height of its own to offer it.
struct FitScroll<Content: View>: View {
    var max: CGFloat = 540
    @ViewBuilder let content: () -> Content
    @State private var height: CGFloat = 120

    var body: some View {
        ScrollView {
            content()
                .scrollGutter()
                .background(GeometryReader { g in Color.clear.preference(key: FitHeight.self, value: g.size.height) })
        }
        .scrollIndicators(.automatic)
        .frame(height: min(height, max))
        .scrollerInMargin()
        .onPreferenceChange(FitHeight.self) { h in
            guard h > 0, abs(h - height) > 0.5 else { return }
            withAnimation(.smooth(duration: 0.3)) { height = h }
        }
    }
}

private struct FitHeight: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = Swift.max(value, nextValue()) }
}

/// A quiet rounded surface for a group of rows.
struct WalletCard<Content: View>: View {
    var padding: CGFloat = 12
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// The MLX token's mark: the X inside a ring (MDI alpha-x-circle-outline), in the brand gradient.
struct TokenGlyph: View {
    var token: String = "MLX"
    var size: CGFloat = 32
    var body: some View {
        switch token {
        case "MLX":
            ZStack {
                Circle().fill(BrandMark.gradient)
                XShape().fill(.white).frame(width: size * 0.3, height: size * 0.46)
            }
            .frame(width: size, height: size)
        case "LOCKED":
            ZStack {
                Circle().fill(BrandMark.gradient).opacity(0.85)
                Image(systemName: "lock.fill").font(.system(size: size * 0.42, weight: .semibold)).foregroundStyle(.white)
            }
            .frame(width: size, height: size)
        default:
            ZStack {
                Circle().fill(Color(red: 0.16, green: 0.46, blue: 0.79))
                Text(verbatim: "$").font(.system(size: size * 0.52, weight: .bold, design: .rounded)).foregroundStyle(.white)
            }
            .frame(width: size, height: size)
        }
    }
}

/// A wallet's picture: its first letter on a colour picked from the name (stable for a name).
/// A wallet's picture: the explorer's own (fix list F-9, `Core/Avatar.swift`, a port of mlx.app's lib/avatar.ts), drawn
/// in its 80 × 80 box scaled to `size`, clipped to a circle.
struct WalletAvatar: View {
    let name: String
    var size: CGFloat = 28
    var body: some View {
        let p = Avatar.picture(name)
        Canvas { ctx, sz in
            let k = sz.width / 80
            ctx.scaleBy(x: k, y: k)
            ctx.clip(to: Path(ellipseIn: CGRect(x: 0, y: 0, width: 80, height: 80)))
            ctx.fill(Path(CGRect(x: 0, y: 0, width: 80, height: 80)),
                     with: .linearGradient(Gradient(colors: [WalletAvatar.color(.hsl(p.bg2)), WalletAvatar.color(.hsl(p.bg))]), startPoint: .zero, endPoint: CGPoint(x: 80, y: 80)))
            for s in p.shapes { WalletAvatar.draw(s, in: &ctx) }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    static func color(_ paint: Avatar.Paint) -> Color {
        switch paint {
        case .hsl(let c):
            let v = c.rgb
            return Color(.sRGB, red: v.r, green: v.g, blue: v.b)
        case .hex(let h):
            let n = UInt32(h.dropFirst(), radix: 16) ?? 0
            return Color(.sRGB, red: Double((n >> 16) & 255) / 255, green: Double((n >> 8) & 255) / 255, blue: Double(n & 255) / 255)
        }
    }

    /// rotate(deg 40 40), as SVG writes it
    private static func turned(_ deg: Double) -> CGAffineTransform {
        CGAffineTransform(translationX: 40, y: 40).rotated(by: deg * .pi / 180).translatedBy(x: -40, y: -40)
    }

    static func draw(_ s: Avatar.Shape, in ctx: inout GraphicsContext) {
        switch s {
        case let .circle(cx, cy, r, fill):
            ctx.fill(Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r)), with: .color(color(fill)))
        case let .rect(x, y, w, h, rx, fill, rotate, opacity):
            let path = Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: rx).applying(turned(rotate))
            ctx.fill(path, with: .color(color(fill).opacity(opacity ?? 1)))
        case let .wave(y, quads, fill, rotate):
            var path = Path()
            path.move(to: CGPoint(x: -20, y: y))
            for q in quads { path.addQuadCurve(to: CGPoint(x: q.2, y: q.3), control: CGPoint(x: q.0, y: q.1)) }
            path.addLine(to: CGPoint(x: 100, y: 120))
            path.addLine(to: CGPoint(x: -20, y: 120))
            path.closeSubpath()
            ctx.fill(path.applying(turned(rotate)), with: .color(color(fill)))
        case let .tri(px, py, ax, ay, bx, by, fill):
            var path = Path()
            path.move(to: CGPoint(x: px, y: py))
            path.addLine(to: CGPoint(x: ax, y: ay))
            path.addLine(to: CGPoint(x: bx, y: by))
            path.closeSubpath()
            ctx.fill(path, with: .color(color(fill)))
        }
    }
}

/// A round action under the balances: Deposit, Swap, Send, Receive.
struct ActionButton: View {
    let title: Text
    let icon: String
    var disabled = false
    let action: () -> Void
    @State private var hover = false

    init(title: LocalizedStringKey, icon: String, disabled: Bool = false, action: @escaping () -> Void) {
        self.title = Text(title)
        self.icon = icon
        self.disabled = disabled
        self.action = action
    }
    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .glassCircle(hover: hover)
                title.font(.callout)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.4 : 1)
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
    }
}

extension View {
    /// A round control: interactive Liquid Glass on macOS 26, a soft fill before.
    @ViewBuilder func glassCircle(hover: Bool) -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular.interactive(), in: Circle())
        } else {
            self.background(Circle().fill(hover ? Color.primary.opacity(0.14) : Color.primary.opacity(0.08)))
        }
    }
}

/// A row that opens something: icon, title, detail, value, chevron.
struct WalletRow<Leading: View, Trailing: View>: View {
    let action: (() -> Void)?
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing
    @State private var hover = false

    init(action: (() -> Void)? = nil, @ViewBuilder leading: @escaping () -> Leading, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.action = action
        self.leading = leading
        self.trailing = trailing
    }

    var body: some View {
        let row = HStack(spacing: 10) {
            leading()
            Spacer(minLength: 8)
            trailing()
            if action != nil { Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary) }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(hover && action != nil ? Color.primary.opacity(0.06) : .clear))
        .contentShape(Rectangle())
        if let action {
            Button(action: action) { row }.buttonStyle(.plain)
                .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
        } else {
            row
        }
    }
}

/// Two choices side by side (MLX Network | Solana Network…), the chosen one filled.
struct Segments<T: Hashable>: View {
    let options: [(T, Text)]
    @Binding var value: T
    @Namespace private var ns

    init(options: [(T, LocalizedStringKey)], value: Binding<T>) {
        self.options = options.map { ($0.0, Text($0.1)) }
        self._value = value
    }
    /// Labels shown as they are (token names).
    @_disfavoredOverload init(options: [(T, String)], value: Binding<T>) {
        self.options = options.map { ($0.0, Text(verbatim: $0.1)) }
        self._value = value
    }
    var body: some View {
        HStack(spacing: 4) {
            ForEach(options.indices, id: \.self) { i in
                let o = options[i]
                let on = o.0 == value
                Button { withAnimation(.smooth(duration: 0.25)) { value = o.0 } } label: {
                    o.1.font(.callout.weight(on ? .semibold : .regular))
                        // 0.18.1 (the chosen coin was too faint in dark mode): white on the accent colour, the
                        // others plain
                        .foregroundStyle(on ? Color.white : Color.primary.opacity(0.75))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background {
                            // one pill that slides to the chosen option (no crossfade between two)
                            if on {
                                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.accentColor)
                                    .shadow(color: Color.accentColor.opacity(0.35), radius: 3, y: 1)
                                    .matchedGeometryEffect(id: "pill", in: ns)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .glassTrack(cornerRadius: 10)
    }
}

extension View {
    /// A control's track: Liquid Glass on macOS 26, a soft fill before.
    @ViewBuilder func glassTrack(cornerRadius: CGFloat) -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        } else {
            self.background(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(Color.primary.opacity(0.07)))
        }
    }

    /// A floating capsule (the wallet's toast): Liquid Glass on macOS 26, the regular material before.
    @ViewBuilder func glassCapsule() -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular, in: Capsule())
        } else {
            self.background(.regularMaterial, in: Capsule())
        }
    }
}

/// A labelled text field in the wallet's style.
struct WalletField: View {
    let label: Text
    let placeholder: Text
    @Binding var text: String
    var suffix: String? = nil
    var mono = false

    init(label: LocalizedStringKey, placeholder: LocalizedStringKey, text: Binding<String>, suffix: String? = nil, mono: Bool = false) {
        self.label = Text(label)
        self.placeholder = Text(placeholder)
        self._text = text
        self.suffix = suffix
        self.mono = mono
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            label.font(.callout).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                TextField(text: $text, prompt: placeholder) { label }
                    .textFieldStyle(.plain)
                    .font(mono ? .system(size: 14, design: .monospaced) : .system(size: 15))
                    .autocorrectionDisabled()
                if let suffix { Text(suffix).font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(nsColor: .textBackgroundColor).opacity(0.6)))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
        }
    }
}

/// A line of small print under a form: fees, what happens next.
struct FinePrint: View {
    let text: Text
    init(text: LocalizedStringKey) { self.text = Text(text) }
    @_disfavoredOverload init<S: StringProtocol>(text: S) { self.text = Text(text) }
    var body: some View { text.font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
}

/// An error under a form.
struct ErrorLine: View {
    let text: Text
    init(text: LocalizedStringKey) { self.text = Text(text) }
    @_disfavoredOverload init<S: StringProtocol>(text: S) { self.text = Text(text) }
    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            text.font(.callout).fixedSize(horizontal: false, vertical: true)
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }
}

/// A subtle "Open in browser ↗" link (token pages, the activity, a seat).
struct BrowserLink: View {
    let title: Text
    let url: String
    init(title: LocalizedStringKey, url: String) {
        self.title = Text(title)
        self.url = url
    }
    var body: some View {
        Button {
            if let u = URL(string: url) { NSWorkspace.shared.open(u) }
        } label: {
            HStack(spacing: 3) {
                title
                Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .semibold))
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
    }
}

/// The big figure on a page, sized down to fit its line.
struct BigFigure: View {
    let text: String
    var unit: String? = nil
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(text).font(.system(size: 30, weight: .semibold, design: .rounded)).monospacedDigit()
                .contentTransition(.numericText())
            if let unit { Text(unit).font(.system(size: 17, weight: .semibold)).foregroundStyle(.secondary) }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.45)
    }
}

enum Clip {
    static func copy(_ s: String, concealed: Bool = false) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(s, forType: .string)
        if concealed {
            // password managers' convention: clipboard history apps skip it; cleared after a minute
            pb.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
            let count = pb.changeCount
            DispatchQueue.main.asyncAfter(deadline: .now() + 60) {
                if NSPasteboard.general.changeCount == count { NSPasteboard.general.clearContents() }
            }
        }
    }
}

/// A QR code of `text`, crisp at any size.
struct QRCode: View {
    let text: String
    var size: CGFloat = 168
    var body: some View {
        Group {
            if let img = QRCode.image(text) {
                Image(nsImage: img).interpolation(.none).resizable().scaledToFit()
            } else {
                RoundedRectangle(cornerRadius: 8).fill(.quaternary)
            }
        }
        .frame(width: size, height: size)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white))
    }

    static func image(_ text: String) -> NSImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage else { return nil }
        let rep = NSCIImageRep(ciImage: out)
        let img = NSImage(size: rep.size)
        img.addRepresentation(rep)
        return img
    }
}

/// "Copy" with a check for a moment after.
struct CopyButton: View {
    let title: LocalizedStringKey
    let value: String
    @State private var done = false
    var body: some View {
        Button {
            Clip.copy(value)
            withAnimation(.smooth(duration: 0.2)) { done = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { withAnimation(.smooth(duration: 0.2)) { done = false } }
        } label: {
            Label(done ? "Copied" : title, systemImage: done ? "checkmark" : "doc.on.doc").contentTransition(.symbolEffect(.replace))
        }
        .borderedOrGlass()
    }
}

/// Seat tiers: their names and a glyph (the stack, tinted by size).
enum Seats {
    static func name(_ tier: String) -> String {
        switch tier {
        case "N": return "Nano"
        case "T": return "Lite"
        case "S": return "Core"
        case "M": return "Pro"
        case "L": return "Ultra"
        case "SX": return "Core Latest"
        case "MX": return "Pro Latest"
        case "LX": return "Ultra Latest"
        default: return tier
        }
    }
    static func color(_ tier: String) -> Color {
        switch tier.prefix(1) {
        case "N": return .teal
        case "T": return .green
        case "S": return .blue
        case "M": return .purple
        case "L": return BrandMark.orange
        default: return .gray
        }
    }
}

struct SeatGlyph: View {
    let tier: String
    var size: CGFloat = 32
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(Seats.color(tier).gradient)
            .frame(width: size, height: size)
            .overlay(Image(systemName: "square.stack.3d.up.fill").font(.system(size: size * 0.44, weight: .semibold)).foregroundStyle(.white))
    }
}

/// Both halves shown before paying for MLX (B-36 L1-9):
/// "You pay $100.00. $50.00 goes to the people who brought you to MLX. $50.00 buys your MLX: about 4,854 MLX."
struct BuySplitNote: View {
    let pay: Decimal
    let toNetwork: Decimal
    let buys: Decimal
    var mlx: Decimal? = nil

    private var text: String {
        let p = WalletFmt.usd(NSDecimalNumber(decimal: pay).doubleValue, digits: 2)
        let n = WalletFmt.usd(NSDecimalNumber(decimal: toNetwork).doubleValue, digits: 2)
        let b = WalletFmt.usd(NSDecimalNumber(decimal: buys).doubleValue, digits: 2)
        if let mlx, mlx > 0 {
            let m = Self.fmtMlx(mlx)
            return String(localized: "You pay \(p). \(n) goes to the people who brought you to MLX. \(b) buys your MLX: about \(m) MLX.")
        }
        return String(localized: "You pay \(p). \(n) goes to the people who brought you to MLX. \(b) buys your MLX.")
    }

    private static func fmtMlx(_ d: Decimal) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.numberStyle = .decimal
        f.groupingSeparator = ","
        f.usesGroupingSeparator = true
        f.minimumFractionDigits = 0
        f.maximumFractionDigits = d < 1 ? 2 : 0
        return f.string(from: NSDecimalNumber(decimal: d)) ?? WalletFmt.short(d, token: "MLX")
    }

    var body: some View {
        PanelCard(spacing: 4) {
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Both halves shown before paying for a seat (B-36 L1-9):
/// "Core seat, $250.00. $125.00 goes to the people who brought you to MLX. $125.00 goes to the network's treasury."
struct SeatSplitNote: View {
    let seat: String
    let pay: Decimal
    let toNetwork: Decimal
    let buys: Decimal

    private var text: String {
        let p = WalletFmt.usd(NSDecimalNumber(decimal: pay).doubleValue, digits: 2)
        let n = WalletFmt.usd(NSDecimalNumber(decimal: toNetwork).doubleValue, digits: 2)
        let b = WalletFmt.usd(NSDecimalNumber(decimal: buys).doubleValue, digits: 2)
        return String(localized: "\(seat), \(p). \(n) goes to the people who brought you to MLX. \(b) goes to the network's treasury.")
    }

    var body: some View {
        PanelCard(spacing: 4) {
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
