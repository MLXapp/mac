import Foundation

/// The small HTTP/1.1 layer of MLX Node's local port (0.20, "for you first"). Pure: parsing, the rules every request
/// meets, and response bytes. The listener lives in LocalPort.swift.
enum LocalHTTP {
    static let port: UInt16 = 47_821
    static let maxHeader = 16 * 1024
    static let maxBody = 8 * 1024 * 1024

    struct Request: Equatable {
        let method: String
        let path: String
        let headers: [String: String]  // lower-cased names
        let body: Data
        func header(_ name: String) -> String? { headers[name.lowercased()] }
    }

    enum Parse: Equatable {
        case incomplete
        case bad(String)
        case request(Request, consumed: Int)
    }

    /// One request from the start of `data`, once all of it (headers and Content-Length body) has arrived.
    static func parse(_ data: Data) -> Parse {
        let sep = Data("\r\n\r\n".utf8)
        guard let end = data.range(of: sep) else {
            return data.count > maxHeader ? .bad("headers too large") : .incomplete
        }
        guard end.lowerBound <= maxHeader, let head = String(data: data[data.startIndex..<end.lowerBound], encoding: .utf8) else {
            return .bad("headers too large")
        }
        var lines = head.components(separatedBy: "\r\n")
        let first = lines.removeFirst().split(separator: " ", omittingEmptySubsequences: true)
        guard first.count == 3, first[2].hasPrefix("HTTP/1.") else { return .bad("bad request line") }
        var headers: [String: String] = [:]
        for l in lines {
            guard let c = l.firstIndex(of: ":") else { return .bad("bad header") }
            let name = l[..<c].trimmingCharacters(in: .whitespaces).lowercased()
            let value = l[l.index(after: c)...].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { return .bad("bad header") }
            headers[name] = value
        }
        if headers["transfer-encoding"] != nil { return .bad("chunked bodies aren't accepted") }
        let length = Int(headers["content-length"] ?? "0") ?? -1
        guard length >= 0, length <= maxBody else { return .bad("body too large") }
        let bodyStart = end.upperBound
        guard data.distance(from: bodyStart, to: data.endIndex) >= length else { return .incomplete }
        let bodyEnd = data.index(bodyStart, offsetBy: length)
        var path = String(first[1])
        if let q = path.firstIndex(of: "?") { path = String(path[..<q]) }
        return .request(
            Request(method: String(first[0]).uppercased(), path: path, headers: headers, body: Data(data[bodyStart..<bodyEnd])),
            consumed: data.distance(from: data.startIndex, to: bodyEnd))
    }

    /// Loopback Host only (a page that rebinds a name to 127.0.0.1 arrives with its own Host), no web page, the key.
    static func refusal(_ r: Request, key: String, port: UInt16 = port) -> (status: Int, message: String)? {
        let hosts: Set<String> = ["127.0.0.1:\(port)", "localhost:\(port)", "[::1]:\(port)"]
        guard let host = r.header("host")?.lowercased(), hosts.contains(host) else { return (421, "wrong host") }
        if r.header("origin") != nil { return (403, "web pages can't call MLX Node") }
        if let site = r.header("sec-fetch-site"), site == "cross-site" || site == "same-site" { return (403, "web pages can't call MLX Node") }
        guard !key.isEmpty, let auth = r.header("authorization"), auth.hasPrefix("Bearer "),
            constantTimeEqual(String(auth.dropFirst(7)), key)
        else { return (401, "missing or wrong key") }
        return nil
    }

    static func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        var diff = UInt8(x.count == y.count ? 0 : 1)
        for i in 0..<max(x.count, y.count) { diff |= (i < x.count ? x[i] : 0) ^ (i < y.count ? y[i] : 0) }
        return diff == 0
    }

    static func reason(_ status: Int) -> String {
        switch status {
        case 200: return "OK"
        case 400: return "Bad Request"
        case 401: return "Unauthorized"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 405: return "Method Not Allowed"
        case 413: return "Payload Too Large"
        case 421: return "Misdirected Request"
        case 503: return "Service Unavailable"
        default: return "Error"
        }
    }

    static func response(_ status: Int, body: Data, type: String = "application/json") -> Data {
        var h = "HTTP/1.1 \(status) \(reason(status))\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\n"
        h += "Cache-Control: no-store\r\nConnection: close\r\n\r\n"
        return Data(h.utf8) + body
    }

    static func json(_ status: Int, _ object: Any) -> Data {
        let body = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
        return response(status, body: body)
    }

    static func error(_ status: Int, _ message: String) -> Data { json(status, ["error": ["message": message]]) }

    /// Head of a streamed answer (server-sent events); each event is `event(_:)`, the end `done`.
    static let streamHead = Data("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n".utf8)
    static func event(_ object: Any) -> Data {
        let body = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
        return Data("data: ".utf8) + body + Data("\n\n".utf8)
    }
    static let done = Data("data: [DONE]\n\n".utf8)
}

/// The owner's model, chosen by this Mac's memory (handover 05 part A; master plan §0: served to the owner only in 0.20).
enum OwnerModelChoice {
    struct Pick: Equatable {
        let id: String
        let name: String
        let downloadGB: Double
        /// The smallest pick still needs 16 GB: below that the model and the Mac's own work don't fit together.
        var fits: Bool = true
    }

    static let minimumGB = 16

    static func pick(memoryGB: Int) -> Pick {
        if memoryGB >= 48 { return Pick(id: "mlx-community/Qwen3.8-27B-4bit", name: "Qwen3.8 27B", downloadGB: 16.1) }
        if memoryGB >= 32 { return Pick(id: "mlx-community/gemma-4-26b-a4b-it-4bit", name: "Gemma 4 26B A4B", downloadGB: 15.3) }
        return Pick(id: "mlx-community/Qwen3-8B-4bit", name: "Qwen3 8B", downloadGB: 4.6, fits: memoryGB >= minimumGB)
    }
}

/// What the helper reports and the panel shows: requests handled, tokens generated for the owner, tokens kept out of the
/// agent's context (estimated), trims. Per UTC day, kept 60 days.
struct OwnerMeter: Codable, Equatable {
    struct Day: Codable, Equatable {
        var requests = 0, generated = 0, keptOut = 0, trims = 0
        /// Tokens this Mac's model read and wrote for the owner (0.21): prompt + answer of each call (rule-only trims don't count).
        var handled = 0

        init(requests: Int = 0, generated: Int = 0, keptOut: Int = 0, trims: Int = 0, handled: Int = 0) {
            self.requests = requests
            self.generated = generated
            self.keptOut = keptOut
            self.trims = trims
            self.handled = handled
        }
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            requests = try c.decodeIfPresent(Int.self, forKey: .requests) ?? 0
            generated = try c.decodeIfPresent(Int.self, forKey: .generated) ?? 0
            keptOut = try c.decodeIfPresent(Int.self, forKey: .keptOut) ?? 0
            trims = try c.decodeIfPresent(Int.self, forKey: .trims) ?? 0
            handled = try c.decodeIfPresent(Int.self, forKey: .handled) ?? 0
        }
    }
    var days: [String: Day] = [:]

    static func day(_ d: Date = Date()) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }

    /// Adds counts as reported; anything not a sane non-negative number is ignored.
    mutating func add(_ counts: [String: Any], at d: Date = Date()) {
        let key = Self.day(d)
        var x = days[key] ?? Day()
        func n(_ k: String) -> Int {
            guard let v = counts[k] as? NSNumber, v.doubleValue.isFinite, v.doubleValue > 0 else { return 0 }
            return min(Int(v.doubleValue), 1_000_000_000)
        }
        x.requests += n("requests")
        x.generated += n("generated")
        x.keptOut += n("keptOut")
        x.trims += n("trims")
        x.handled += n("handled")
        days[key] = x
        let keep = Set((0..<60).map { Self.day(d.addingTimeInterval(-Double($0) * 86_400)) })
        days = days.filter { keep.contains($0.key) }
    }

    var today: Day { days[Self.day()] ?? Day() }
    /// The last `n` days, oldest first (a day with nothing is zero).
    func last(_ n: Int, from d: Date = Date()) -> [Day] {
        (0..<n).reversed().map { days[Self.day(d.addingTimeInterval(-Double($0) * 86_400))] ?? Day() }
    }
    var total: Day {
        days.values.reduce(into: Day()) {
            $0.requests += $1.requests
            $0.generated += $1.generated
            $0.keptOut += $1.keptOut
            $0.trims += $1.trims
            $0.handled += $1.handled
        }
    }
}
