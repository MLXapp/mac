import Foundation

/// The trim service's rules (0.20, master plan §0 item 3, "rules first"): shorten a tool's output before a coding agent
/// reads it. Pure: no model, no I/O. A port of the packs' `helper/trim-rules.mjs` (MLXapp/mlx-node-packs); keep the two
/// in step. Failures and errors are kept word for word; passing lines and repeats fold; progress noise goes.
enum TrimRules {
    /// Rough token count, the same way every time (≈ 4 characters a token). Shown as "estimated" wherever shown.
    static func tokens(_ s: String) -> Int { (s.count + 3) / 4 }
    static let minTokens = 2000
    static let targetTokens = 1200

    struct Result: Equatable {
        let text: String
        let trimmed: Bool
        let before: Int
        let after: Int
        let kept: Int
    }

    private static func re(_ p: String, _ ci: Bool = false) -> NSRegularExpression {
        // patterns are fixed and tested; a bad one is a programming error
        try! NSRegularExpression(pattern: p, options: ci ? [.caseInsensitive] : [])
    }
    private static let ansi = re("\u{1b}\\[[0-9;?]*[ -/]*[@-~]|\u{1b}\\][^\u{07}]*(\u{07}|\u{1b}\\\\)")
    private static let important = re(#"\b(error|errors|err!|fail|failed|failure|failures|fatal|panic|exception|traceback|assert|assertion|warning|warn|denied|refused|not found|cannot|can't|unable|undefined|segfault|abort|killed|timeout|timed out|expected|received|mismatch)\b|^\s*(E\s|FAIL|✗|✘|×|›)|^\s*at\s+\S+\s+\(|^\s*File ".*", line \d+"#, true)
    private static let noise = re(#"^\s*$|[█▓▒░■□▪▫]{3,}|\[[=#>\- ]{5,}\]|^\s*\d{1,3}(\.\d+)?%\s*(\||$)|^\s*(downloading|fetching|resolving|extracting|unpacking|progress)\b.*\d+%|^[\s⠁-⣿|/\\-]{1,3}$|^\s*(npm|yarn|pnpm) (http|timing|sill|verb)\b"#, true)
    private static let passed = re(#"^\s*(✓|✔|ok\b|PASS\b|passed\b|\.{3,}\s*ok$)|\bPASSED\b|\.\.\. ok$"#)
    private static let durations = re(#"\d+(\.\d+)?(ms|s|m)\b"#)

    private static func has(_ r: NSRegularExpression, _ s: String) -> Bool {
        r.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }
    private static func isImportant(_ s: String) -> Bool { has(important, s) }

    static func trim(_ raw: String, min: Int = minTokens, target: Int = targetTokens, context: Int = 2) -> Result {
        let before = tokens(raw)
        if before < min { return Result(text: raw, trimmed: false, before: before, after: before, kept: 0) }

        // 1. colour codes and carriage-return redraws (the last state of a redrawn line stays)
        let plain = ansi.stringByReplacingMatches(in: raw, range: NSRange(raw.startIndex..., in: raw), withTemplate: "")
        var lines = plain.components(separatedBy: "\n").map { l -> String in
            guard l.contains("\r") else { return l }
            return l.components(separatedBy: "\r").filter { !$0.isEmpty }.last ?? ""
        }

        // 2. noise out, passing lines folded into one count, runs of identical lines folded
        var out: [String] = []
        var passing = 0
        var last: String?
        var repeatCount = 0
        func flush() {
            if repeatCount > 0 { out.append("  [the line above repeated \(repeatCount) more time\(repeatCount == 1 ? "" : "s")]") }
            repeatCount = 0
        }
        for l in lines {
            let imp = isImportant(l)
            if !imp && has(noise, l) { continue }
            if !imp && has(passed, l) { passing += 1; continue }
            let n = durations.stringByReplacingMatches(in: l, range: NSRange(l.startIndex..., in: l), withTemplate: "#")
                .trimmingCharacters(in: .whitespaces)
            if let last, n == last { repeatCount += 1; continue }
            flush()
            out.append(l)
            last = n
        }
        flush()
        if passing > 0 { out.insert("[\(passing) passing line\(passing == 1 ? "" : "s") folded]", at: 0) }
        lines = out

        func done(_ s: String, _ imp: Int) -> Result {
            let after = tokens(s)
            if Double(after) >= Double(before) * 0.9 { return Result(text: raw, trimmed: false, before: before, after: before, kept: 0) }
            return Result(text: s, trimmed: true, before: before, after: after, kept: imp)
        }
        let folded = lines.joined(separator: "\n")
        if tokens(folded) <= target { return done(folded, lines.filter(isImportant).count) }

        // 3. still long: every important line with a little context, the head and the tail
        var keep = Set<Int>()
        for i in 0..<Swift.min(15, lines.count) { keep.insert(i) }
        for i in Swift.max(0, lines.count - 25)..<lines.count { keep.insert(i) }
        var imp = 0
        for (i, l) in lines.enumerated() where isImportant(l) {
            imp += 1
            for j in Swift.max(0, i - context)...Swift.min(lines.count - 1, i + context) { keep.insert(j) }
        }
        var kept: [String] = []
        var gap = 0
        for i in lines.indices {
            if keep.contains(i) {
                if gap > 0 { kept.append("  [… \(gap) line\(gap == 1 ? "" : "s") left out …]") }
                gap = 0
                kept.append(lines[i])
            } else { gap += 1 }
        }
        if gap > 0 { kept.append("  [… \(gap) line\(gap == 1 ? "" : "s") left out …]") }
        return done(kept.joined(separator: "\n"), imp)
    }
}
