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
