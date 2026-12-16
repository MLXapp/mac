import Foundation

/// A wallet's picture, drawn from its name (fix list F-9, 15 Dec 2026: "make sure we use same icons as in
/// explorer.mlx.app for user avatars"). A port of mlx.app's `lib/avatar.ts`: the same name gives the same picture,
/// shape for shape and colour for colour. The same seed, random sequence and rounding as the site, so `svg(name)`
/// equals the site's `avatarSvg(name)` character for character (MLXTests/AvatarTests reads the site's own output).
enum Avatar {
    enum Style: String { case bauhaus, orbits, waves, facets }

    /// One HSL colour, as the site writes it (whole degrees and percents).
    struct HSL: Equatable {
        let h: Int, s: Int, l: Int
        var css: String { "hsl(\(h), \(s)%, \(l)%)" }
        /// sRGB 0…1
        var rgb: (r: Double, g: Double, b: Double) {
            let s = Double(self.s) / 100, l = Double(self.l) / 100, h = Double(self.h) / 360
            if s == 0 { return (l, l, l) }
            let q = l < 0.5 ? l * (1 + s) : l + s - l * s
            let p = 2 * l - q
            func c(_ t0: Double) -> Double {
                var t = t0
                if t < 0 { t += 1 }
                if t > 1 { t -= 1 }
                if t < 1.0 / 6 { return p + (q - p) * 6 * t }
                if t < 1.0 / 2 { return q }
                if t < 2.0 / 3 { return p + (q - p) * (2.0 / 3 - t) * 6 }
                return p
            }
            return (c(h + 1.0 / 3), c(h), c(h - 1.0 / 3))
        }
    }

    enum Paint: Equatable { case hsl(HSL), hex(String) }

    /// What the picture is made of, in its 80 × 80 box, clipped to a circle, over a diagonal gradient.
    enum Shape: Equatable {
        case circle(cx: Double, cy: Double, r: Double, fill: Paint)
        /// rotated by `rotate` degrees about (40, 40)
        case rect(x: Double, y: Double, w: Double, h: Double, rx: Double, fill: Paint, rotate: Double, opacity: Double?)
        /// a band of waves: start (x, y), quadratic segments (control x, y, end x, y), then down to the bottom
        case wave(y: Double, quads: [(Double, Double, Double, Double)], fill: Paint, rotate: Double)
        /// a triangle from the point (px, py) to two corners
        case tri(px: Double, py: Double, ax: Double, ay: Double, bx: Double, by: Double, fill: Paint)

        static func == (a: Shape, b: Shape) -> Bool { "\(a)" == "\(b)" }
    }

    struct Picture {
        let seed: UInt32
        let style: Style
        /// gradient from top left (`bg2`) to bottom right (`bg`)
        let bg2: HSL, bg: HSL
        let shapes: [Shape]
    }

    // FNV-1a, then a final avalanche (the site's seedOf)
    static func seed(_ key: String) -> UInt32 {
        var h: UInt32 = 0x811c9dc5
        for u in key.utf16 {
            h ^= UInt32(u)
            h = h &* 0x01000193
        }
        h ^= h >> 16
        h = h &* 0x85ebca6b
        h ^= h >> 13
        return h
    }

    /// The site's rng (mulberry32), as a sequence.
    struct RNG {
        var a: UInt32
        init(_ seed: UInt32) { a = seed == 0 ? 1 : seed }
        mutating func next() -> Double {
            a = a &+ 0x6d2b79f5
            var t = (a ^ (a >> 15)) &* (1 | a)
            t = (t &+ ((t ^ (t >> 7)) &* (61 | t))) ^ t
            return Double(t ^ (t >> 14)) / 4294967296
        }
    }

    /// JavaScript's Math.round (halves go up)
    static func jsRound(_ x: Double) -> Double { (x + 0.5).rounded(.down) }
    /// The site's f(): one decimal
    static func f(_ n: Double) -> Double { jsRound(n * 10) / 10 }

    static func hsl(_ h: Double, _ s: Double, _ l: Double) -> HSL {
        let hh = Int(jsRound((h.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)))
        return HSL(h: hh, s: Int(jsRound(s)), l: Int(jsRound(l)))
    }

    static func picture(_ name: String) -> Picture {
        var key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if key.hasSuffix(".mlx") { key = String(key.dropLast(4)) }
        let seed = seed(key)
        var rng = RNG(seed)
        func r() -> Double { rng.next() }
        let styles: [Style] = [.bauhaus, .orbits, .waves, .facets]
        let style = styles[Int(seed % 4)]

        let h = r() * 360
        let schemes: [[Double]] = [[0, 35, 180, 210], [0, 120, 240, 60], [0, 150, 210, 30], [0, -40, 40, 180]]
        let scheme = schemes[Int((r() * 4).rounded(.down))]
        let dark = r() < 0.3
        let bg: HSL
        if dark {
            let s = 45 + r() * 20
            bg = hsl(h, s, 16 + r() * 8)
        } else {
            let s = 60 + r() * 20
            bg = hsl(h, s, 60 + r() * 10)
        }
        let bg2 = dark ? hsl(h + 25, 50, 26) : hsl(h + 25, 80, 70)
        var c: [HSL] = []
        for (i, o) in scheme.dropFirst().enumerated() {
            let s = 62 + r() * 20
            let light: [Double] = [32, 88, 48]
            c.append(hsl(h + o, s, dark ? 55 + Double(i) * 8 : light[i]))
        }
        let ink: Paint = .hex(dark ? "#fafafa" : "#1a1a1a")

        var shapes: [Shape] = []
        switch style {
        case .bauhaus:
            let cx = 18 + r() * 44, cy = 18 + r() * 44
            shapes.append(.circle(cx: f(cx), cy: f(cy), r: f(20 + r() * 14), fill: .hsl(c[0])))
            let sq = 22 + r() * 18, rot = r() * 90
            let x = f(40 - sq / 2 + (r() - 0.5) * 30)
            let y = f(40 - sq / 2 + (r() - 0.5) * 30)
            shapes.append(.rect(x: x, y: y, w: f(sq), h: f(sq), rx: 3, fill: .hsl(c[1]), rotate: f(rot), opacity: 0.92))
            let bar = r() * 180
            let by = f(34 + (r() - 0.5) * 30)
            let bh = f(6 + r() * 6)
            shapes.append(.rect(x: -10, y: by, w: 100, h: bh, rx: 0, fill: .hsl(c[2]), rotate: f(bar), opacity: nil))
            let dx = f(14 + r() * 52)
            let dy = f(14 + r() * 52)
            shapes.append(.circle(cx: dx, cy: dy, r: f(4 + r() * 4), fill: ink))
        case .orbits:
            let cx = 26 + r() * 28, cy = 26 + r() * 28
            let rings = 3 + Int((r() * 2).rounded(.down))
            for i in stride(from: rings, through: 1, by: -1) {
                shapes.append(.circle(cx: f(cx), cy: f(cy), r: f(Double(i) * (46 / Double(rings))), fill: .hsl(c[(rings - i) % 3])))
            }
            let a = r() * Double.pi * 2, d = 18 + r() * 14
            shapes.append(.circle(cx: f(cx + cos(a) * d), cy: f(cy + sin(a) * d), r: f(5 + r() * 4), fill: ink))
        case .waves:
            let rot = (r() - 0.5) * 70
            let amp = 6 + r() * 7, len = 30 + r() * 25
            func band(_ y: Double, _ col: HSL) -> Shape {
                var quads: [(Double, Double, Double, Double)] = []
                var x = -20.0
                while x <= 100 {
                    let even = ((x + 20) / (len / 2)).truncatingRemainder(dividingBy: 2) == 0
                    quads.append((f(x + len / 4), f(y + (even ? -amp : amp)), f(x + len / 2), f(y)))
                    x += len / 2
                }
                return .wave(y: f(y), quads: quads, fill: .hsl(col), rotate: f(rot))
            }
            let y1 = 22 + r() * 8
            let b1 = band(y1, c[0])
            let y2 = 42 + r() * 6
            let b2 = band(y2, c[1])
            let y3 = 60 + r() * 6
            shapes += [b1, b2, band(y3, c[2])]
        case .facets:
            let px = 22 + r() * 36, py = 22 + r() * 36
            let corners: [(Double, Double)] = [(0, 0), (80, 0), (80, 80), (0, 80)]
            for i in 0..<4 {
                let (ax, ay) = corners[i], (bx, by) = corners[(i + 1) % 4]
                shapes.append(.tri(px: f(px), py: f(py), ax: ax, ay: ay, bx: bx, by: by, fill: i == 0 ? .hsl(bg) : .hsl(c[(i - 1) % 3])))
            }
            shapes.append(.circle(cx: f(px), cy: f(py), r: f(7 + r() * 5), fill: ink))
        }
        return Picture(seed: seed, style: style, bg2: bg2, bg: bg, shapes: shapes)
    }

    // ---- the site's SVG, character for character (for the shared tests)

    /// JavaScript's number → string for the one-decimal values the site writes ("12.3", "12", "-5.2", "0").
    static func js(_ n: Double) -> String {
        if n == 0 { return "0" }
        if n == n.rounded() { return String(Int(n)) }
        var s = String(format: "%.1f", n)
        if s.hasSuffix("0") { s = String(s.dropLast(2)) }
        return s
    }

    static func base36(_ n: UInt32) -> String { String(n, radix: 36) }

    static func svg(_ name: String) -> String {
        let p = picture(name)
        func paint(_ x: Paint) -> String {
            switch x {
            case .hsl(let c): return c.css
            case .hex(let s): return s
            }
        }
        var body = ""
        for s in p.shapes {
            switch s {
            case let .circle(cx, cy, r, fill):
                body += "<circle cx=\"\(js(cx))\" cy=\"\(js(cy))\" r=\"\(js(r))\" fill=\"\(paint(fill))\"/>"
            case let .rect(x, y, w, h, rx, fill, rotate, opacity):
                if let o = opacity {
                    body += "<rect x=\"\(js(x))\" y=\"\(js(y))\" width=\"\(js(w))\" height=\"\(js(h))\" rx=\"\(js(rx))\" fill=\"\(paint(fill))\" transform=\"rotate(\(js(rotate)) 40 40)\" opacity=\"\(o)\"/>"
                } else {
                    body += "<rect x=\"\(js(x))\" y=\"\(js(y))\" width=\"\(js(w))\" height=\"\(js(h))\" fill=\"\(paint(fill))\" transform=\"rotate(\(js(rotate)) 40 40)\"/>"
                }
            case let .tri(px, py, ax, ay, bx, by, fill):
                body += "<path d=\"M\(js(px)) \(js(py)) L\(js(ax)) \(js(ay)) L\(js(bx)) \(js(by)) Z\" fill=\"\(paint(fill))\"/>"
            case .wave:
                break
            }
        }
        if p.style == .waves {
            let waves = p.shapes.compactMap { s -> (Double, [(Double, Double, Double, Double)], Paint, Double)? in
                if case let .wave(y, q, fill, rot) = s { return (y, q, fill, rot) }
                return nil
            }
            let rot = waves.first?.3 ?? 0
            body += "<g transform=\"rotate(\(js(rot)) 40 40)\">"
            for (y, quads, fill, _) in waves {
                var d = "M -20 \(js(y))"
                for q in quads { d += " Q \(js(q.0)) \(js(q.1)) \(js(q.2)) \(js(q.3))" }
                body += "<path d=\"\(d) L 100 120 L -20 120 Z\" fill=\"\(paint(fill))\"/>"
            }
            body += "</g>"
        }
        let id = "av\(base36(p.seed))"
        return "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 80 80\">"
            + "<defs><linearGradient id=\"\(id)g\" x1=\"0\" y1=\"0\" x2=\"1\" y2=\"1\"><stop offset=\"0\" stop-color=\"\(p.bg2.css)\"/><stop offset=\"1\" stop-color=\"\(p.bg.css)\"/></linearGradient>"
            + "<clipPath id=\"\(id)c\"><circle cx=\"40\" cy=\"40\" r=\"40\"/></clipPath></defs>"
            + "<g clip-path=\"url(#\(id)c)\"><rect width=\"80\" height=\"80\" fill=\"url(#\(id)g)\"/>\(body)</g></svg>"
    }
}
