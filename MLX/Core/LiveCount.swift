import Foundation

/// A figure that counts up between reads (0.22.3, fix list F-1 and F-6): the last read from mlx.app (base units) plus
/// its pace (base units a second) for the seconds since, never more than `cap` seconds ahead, and never stepping back
/// for a small correction within the same UTC day. Pure, so the tests can run it.
enum LiveCount {
    /// Base units now: `base` read at `at`, growing at `rate` while `running`.
    static func value(base: Double, rate: Double, at: Date, now: Date, running: Bool, cap: TimeInterval = 600) -> Double {
        guard running, rate > 0, rate.isFinite else { return max(0, base) }
        let since = min(max(0, now.timeIntervalSince(at)), cap)
        return max(0, base) + rate * since
    }

    /// "+0.412318" (six decimals), "+0.12000" (five), "0" with nothing yet. Base units = a millionth of an MLX; cut,
    /// never rounded up, and worked out in whole units so no float rounding moves a digit.
    static func text(_ units: Double, decimals: Int, plus: Bool = true) -> String {
        guard units.isFinite, units >= 1 else { return "0" }
        let u = Int64(min(units, 9e15))
        let whole = u / 1_000_000
        let frac = String(format: "%06lld", u % 1_000_000).prefix(max(0, min(6, decimals)))
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "en_US")
        let w = f.string(from: NSNumber(value: whole)) ?? "\(whole)"
        return (plus ? "+" : "") + w + (frac.isEmpty ? "" : "." + frac)
    }

    /// Keeps a counter from stepping back, and from standing still while it should climb. Within a UTC day a lower
    /// reading is not shown: while the figure is running (`rate` > 0) it keeps climbing at half its pace until the
    /// reading catches up (a new read that comes in a little under what was being shown, every 15 s, used to freeze
    /// it for those seconds: "mined today gets stuck", 0.22.3); still, it is held. A reading that stays lower for
    /// `hold` seconds is a real correction and is taken. A new day starts over.
    final class Ratchet {
        private var last: Double = 0
        private var lastAt: Date?
        private var day: Int = -1
        private var lowSince: Date?
        let hold: TimeInterval
        init(hold: TimeInterval = 180) { self.hold = hold }
        func shown(_ v: Double, rate: Double = 0, now: Date) -> Double {
            let d = Int(floor(now.timeIntervalSince1970 / 86_400))
            defer { lastAt = now }
            if d != day { day = d; last = v; lowSince = nil; return v }
            if v >= last { last = v; lowSince = nil; return v }
            if let since = lowSince, now.timeIntervalSince(since) >= hold { last = v; lowSince = nil; return v }
            if lowSince == nil { lowSince = now }
            if rate > 0, rate.isFinite, let at = lastAt {
                last += 0.5 * rate * min(max(0, now.timeIntervalSince(at)), 5)
            }
            return last
        }
    }
}
