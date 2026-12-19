import AppKit
import SwiftUI

/// The MLX emblem: the X from the site, white on the ink-to-orange gradient.
enum BrandMark {
    static let ink = Color(red: 0.114, green: 0.114, blue: 0.122)
    static let orange = Color(red: 0.941, green: 0.541, blue: 0.0)
    static let gradient = LinearGradient(colors: [ink, orange], startPoint: .topLeading, endPoint: .bottomTrailing)

    /// The X outline in the 7×11 box the site uses (viewBox 8.5 6.5 7 11).
    static func xPath(in r: CGRect) -> CGPath {
        let pts: [(CGFloat, CGFloat)] = [(9, 7), (11, 12), (9, 17), (11, 17), (12, 14.5), (13, 17), (15, 17), (13, 12), (15, 7), (13, 7), (12, 9.5), (11, 7)]
        let s = min(r.width / 7, r.height / 11)
        let ox = r.midX - 3.5 * s, oy = r.midY - 5.5 * s
        let p = CGMutablePath()
        for (i, (x, y)) in pts.enumerated() {
            let pt = CGPoint(x: ox + (x - 8.5) * s, y: oy + (y - 6.5) * s)
            i == 0 ? p.move(to: pt) : p.addLine(to: pt)
        }
        p.closeSubpath()
        return p
    }

    /// Menu bar icon: the MDI "alpha-x-box" glyph (pictogrammers.com/library/mdi/icon/alpha-x-box), a rounded square
    /// with the X cut out. A template image (follows light and dark menu bars) while MLX isn't mining; filled with the
    /// brand orange while it mines (the Mac is eligible to earn: working, or ready and waiting for the next job).
    /// The glyph's fill (0.20, three states): blue while the Mac works for its owner, orange while it works for the
    /// network, nil = the plain template while it rests.
    static func menuGlyph(mining: Bool, forYou: Bool) -> NSColor? {
        if forYou { return .systemBlue }
        return mining ? NSColor(srgbRed: 0.941, green: 0.541, blue: 0.0, alpha: 1) : nil
    }

    /// The menu bar icon (0.21): a template image, so macOS colours it for any menu bar: the box filled while the Mac
    /// works (for its owner or the network), outlined while it rests.
    static func menuIcon(mining: Bool, forYou: Bool = false) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let working = mining || forYou
        let img = NSImage(size: size, flipped: true) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            drawGlyph(ctx, in: rect, working: working, color: .black)
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = forYou ? "MLX Node, working for you" : mining ? "MLX Node, serving the network" : "MLX Node, resting"
        return img
    }

    /// Filled box with the X cut out (working), or the box's outline with the X drawn in (resting).
    static func drawGlyph(_ ctx: CGContext, in rect: CGRect, working: Bool, color: NSColor) {
        let r = rect.insetBy(dx: 1.5, dy: 1.5)
        ctx.setFillColor(color.cgColor)
        if working {
            ctx.addPath(boxPath(in: r))
            ctx.fillPath(using: .evenOdd)
        } else {
            let s = min(r.width, r.height) / 18
            let box = CGRect(x: r.midX - 9 * s, y: r.midY - 9 * s, width: 18 * s, height: 18 * s).insetBy(dx: 0.7, dy: 0.7)
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(1.4)
            ctx.addPath(CGPath(roundedRect: box, cornerWidth: 2 * s, cornerHeight: 2 * s, transform: nil))
            ctx.strokePath()
            ctx.addPath(xOnlyPath(in: r))
            ctx.fillPath()
        }
    }

    /// The X of the alpha-x box alone, in the same grid as `boxPath`.
    static func xOnlyPath(in r: CGRect) -> CGPath {
        let s = min(r.width, r.height) / 18
        let ox = r.midX - 9 * s, oy = r.midY - 9 * s
        let p = CGMutablePath()
        let pts: [(CGFloat, CGFloat)] = [(9, 7), (11, 12), (9, 17), (11, 17), (12, 14.5), (13, 17), (15, 17), (13, 12), (15, 7), (13, 7), (12, 9.5), (11, 7)]
        for (i, (x, y)) in pts.enumerated() {
            let pt = CGPoint(x: ox + (x - 3) * s, y: oy + (y - 3) * s)
            i == 0 ? p.move(to: pt) : p.addLine(to: pt)
        }
        p.closeSubpath()
        return p
    }

    /// The menu bar icon with a dot beside the glyph: red for an update, blue for something new. With a dot the image
    /// can't be a template, so the glyph takes the menu bar's own text colour when it is drawn; only the dot has colour.
    static func menuIcon(mining: Bool, forYou: Bool = false, dot: NSColor?) -> NSImage {
        guard let dot else { return menuIcon(mining: mining, forYou: forYou) }
        let size = NSSize(width: 18, height: 18)
        let img = NSImage(size: size, flipped: true) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            drawGlyph(ctx, in: rect, working: mining || forYou, color: .labelColor)
            let d: CGFloat = 7
            let c = CGRect(x: rect.maxX - d - 0.5, y: rect.minY + 0.5, width: d, height: d)
            ctx.setBlendMode(.clear)
            ctx.fillEllipse(in: c.insetBy(dx: -1.5, dy: -1.5))
            ctx.setBlendMode(.normal)
            ctx.setFillColor(dot.cgColor)
            ctx.fillEllipse(in: c)
            return true
        }
        img.isTemplate = false
        img.accessibilityDescription = dot == .systemRed ? "MLX Node, update available" : "MLX Node, something new"
        return img
    }

    /// MDI alpha-x-box in its 24-unit grid (box 3…21, corner radius 2, the X from xPath), fitted to `r`.
    /// Filled even-odd, the X is a hole in the box.
    static func boxPath(in r: CGRect) -> CGPath {
        let s = min(r.width, r.height) / 18
        let ox = r.midX - 9 * s, oy = r.midY - 9 * s
        let p = CGMutablePath()
        p.addRoundedRect(in: CGRect(x: ox, y: oy, width: 18 * s, height: 18 * s), cornerWidth: 2 * s, cornerHeight: 2 * s)
        let pts: [(CGFloat, CGFloat)] = [(9, 7), (11, 12), (9, 17), (11, 17), (12, 14.5), (13, 17), (15, 17), (13, 12), (15, 7), (13, 7), (12, 9.5), (11, 7)]
        for (i, (x, y)) in pts.enumerated() {
            let pt = CGPoint(x: ox + (x - 3) * s, y: oy + (y - 3) * s)
            i == 0 ? p.move(to: pt) : p.addLine(to: pt)
        }
        p.closeSubpath()
        return p
    }
}

struct XShape: Shape {
    func path(in rect: CGRect) -> Path { Path(BrandMark.xPath(in: rect)) }
}

/// The app icon in SwiftUI: rounded square, gradient, white X.
struct Emblem: View {
    var size: CGFloat = 56
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            .fill(BrandMark.gradient)
            .frame(width: size, height: size)
            .overlay(XShape().fill(.white).frame(width: size * 0.36, height: size * 0.56))
            .shadow(color: BrandMark.orange.opacity(0.25), radius: size * 0.18, y: size * 0.08)
    }
}

// MARK: token coins (matching wallet.mlx.app TokenMark & GlassCoin)

private struct CoinGlassOverlay: View {
    var body: some View {
        GeometryReader { g in
            let w = min(g.size.width, g.size.height)
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [.white.opacity(0.55), .white.opacity(0.08), .clear],
                            center: UnitPoint(x: 0.32, y: 0.16),
                            startRadius: 0,
                            endRadius: max(10, w * 0.58)
                        )
                    )
                Circle()
                    .strokeBorder(.white.opacity(0.32), lineWidth: max(0.5, w * 0.025))
            }
        }
        .allowsHitTesting(false)
    }
}

/// The MLX token coin matching wallet.mlx.app's filled `TokenMark`, with an optional lock badge.
struct MlxTokenIcon: View {
    var size: CGFloat = 24
    var locked: Bool = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let start = colorScheme == .dark ? Color.white.opacity(0.92) : BrandMark.ink
        let badge = size * 0.44
        ZStack(alignment: .bottomTrailing) {
            Circle()
                .fill(LinearGradient(colors: [start, BrandMark.orange], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: size, height: size)
                .overlay(XShape().fill(.white).frame(width: size * 0.35, height: size * 0.55))
                .overlay(CoinGlassOverlay())
            if locked {
                Circle()
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .frame(width: badge, height: badge)
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.16), lineWidth: 0.7))
                    .overlay(
                        Image(systemName: "lock.fill")
                            .font(.system(size: size * 0.23, weight: .bold))
                            .foregroundStyle(.secondary)
                    )
                    .offset(x: size * 0.08, y: size * 0.08)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The official USDC white emblem (opposing arcs + centered `$`) mapped from `components/pay/Coins.tsx`.
struct UsdcMarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 18
        let cx = rect.midX
        let cy = rect.midY
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: cx + (x - 12) * s, y: cy + (y - 12) * s)
        }

        let center = CGPoint(x: cx, y: cy)
        let innerR = 5.64 * s
        let outerR = 6.74 * s
        let p = CGMutablePath()

        // Right opposing arc
        p.addArc(center: center, radius: innerR, startAngle: -1.279, endAngle: 1.279, clockwise: false)
        p.addLine(to: CGPoint(x: cx + outerR * cos(1.328), y: cy + outerR * sin(1.328)))
        p.addArc(center: center, radius: outerR, startAngle: 1.328, endAngle: -1.328, clockwise: true)
        p.closeSubpath()

        // Left opposing arc
        p.addArc(center: center, radius: innerR, startAngle: .pi - 1.279, endAngle: .pi + 1.279, clockwise: false)
        p.addLine(to: CGPoint(x: cx + outerR * cos(.pi + 1.328), y: cy + outerR * sin(.pi + 1.328)))
        p.addArc(center: center, radius: outerR, startAngle: .pi + 1.328, endAngle: .pi - 1.328, clockwise: true)
        p.closeSubpath()

        // Centered dollar mark from USDC_BODY in components/pay/Coins.tsx
        p.move(to: pt(14.419, 13.258))
        p.addCurve(to: pt(10.813, 10.631), control1: pt(14.419, 10.957), control2: pt(10.813, 11.902))
        p.addCurve(to: pt(11.876, 9.883), control1: pt(10.813, 10.175), control2: pt(11.179, 9.883))
        p.addCurve(to: pt(13.086, 10.833), control1: pt(12.709, 9.883), control2: pt(12.996, 10.288))
        p.addLine(to: pt(14.233, 10.833))
        p.addCurve(to: pt(12.563, 8.970), control1: pt(14.131, 9.809), control2: pt(13.543, 9.163))
        p.addLine(to: pt(12.563, 8.066))
        p.addLine(to: pt(11.438, 8.066))
        p.addLine(to: pt(11.438, 8.938))
        p.addCurve(to: pt(9.688, 10.631), control1: pt(10.363, 9.075), control2: pt(9.688, 9.700))
        p.addCurve(to: pt(13.299, 13.325), control1: pt(9.688, 12.943), control2: pt(13.299, 12.076))
        p.addCurve(to: pt(12.073, 14.112), control1: pt(13.299, 13.797), control2: pt(12.844, 14.112))
        p.addCurve(to: pt(10.611, 13.055), control1: pt(11.066, 14.112), control2: pt(10.734, 13.668))
        p.addLine(to: pt(9.490, 13.055))
        p.addCurve(to: pt(11.437, 15.054), control1: pt(9.563, 14.177), control2: pt(10.254, 14.878))
        p.addLine(to: pt(11.437, 15.940))
        p.addLine(to: pt(12.562, 15.940))
        p.addLine(to: pt(12.562, 15.065))
        p.addCurve(to: pt(14.418, 13.258), control1: pt(13.715, 14.916), control2: pt(14.418, 14.245))
        p.closeSubpath()

        return Path(p)
    }
}

/// The USDC coin matching wallet.mlx.app's `GlassCoin(token: "USDC")`.
struct UsdcTokenIcon: View {
    var size: CGFloat = 24
    var body: some View {
        Circle()
            .fill(Color(red: 0.043, green: 0.325, blue: 0.749))
            .frame(width: size, height: size)
            .overlay(UsdcMarkShape().fill(.white))
            .overlay(CoinGlassOverlay())
            .accessibilityHidden(true)
    }
}

/// The USDT T emblem matching `components/pay/Coins.tsx` (`USDT_BODY`).
struct UsdtTShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 19.8
        let cx = rect.midX
        let cy = rect.midY
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: cx + (x - 12) * s, y: cy + (y - 12) * s)
        }
        let p = CGMutablePath()
        p.move(to: pt(7.15, 6.75))
        p.addLine(to: pt(16.85, 6.75))
        p.addLine(to: pt(16.85, 8.70))
        p.addLine(to: pt(12.98, 8.70))
        p.addLine(to: pt(12.98, 17.65))
        p.addLine(to: pt(11.02, 17.65))
        p.addLine(to: pt(11.02, 8.70))
        p.addLine(to: pt(7.15, 8.70))
        p.closeSubpath()
        return Path(p)
    }
}

/// The USDT coin matching wallet.mlx.app's `GlassCoin(token: "USDT")`.
struct UsdtTokenIcon: View {
    var size: CGFloat = 24
    var body: some View {
        let s = size / 19.8
        Circle()
            .fill(Color(red: 0.149, green: 0.631, blue: 0.482))
            .frame(width: size, height: size)
            .overlay(UsdtTShape().fill(.white))
            .overlay(
                Ellipse()
                    .stroke(.white, lineWidth: max(0.8, 1.1 * s))
                    .frame(width: 10.7 * s, height: 3.0 * s)
                    .offset(y: -0.55 * s)
            )
            .overlay(CoinGlassOverlay())
            .accessibilityHidden(true)
    }
}

/// Token emblem switcher matching wallet.mlx.app.
struct TokenIconView: View {
    let token: String
    var size: CGFloat = 24
    var locked: Bool = false

    var body: some View {
        switch token.uppercased() {
        case "USDC": UsdcTokenIcon(size: size)
        case "USDT": UsdtTokenIcon(size: size)
        default: MlxTokenIcon(size: size, locked: locked)
        }
    }
}
