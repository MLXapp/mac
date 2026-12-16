import Foundation
import Network

/// MLX Node's local port (0.20): 127.0.0.1:47821 only, for the owner's own tools (the agent pack's helper, any app that
/// speaks the OpenAI format). Every request must pass `LocalHTTP.refusal` (loopback Host, no web page, the key).
/// One request per connection; answers close the connection.
final class LocalPort: @unchecked Sendable {
    /// Writes one answer: either `whole(_:)` once, or `begin()` + `chunk(_:)`… + `end()` for a stream.
    final class Reply: @unchecked Sendable {
        private let conn: NWConnection
        private var finished = false
        private let lock = NSLock()
        init(_ conn: NWConnection) { self.conn = conn }

        var isOpen: Bool { lock.withLock { !finished } && conn.state == .ready }

        func whole(_ data: Data) {
            guard lock.withLock({ () -> Bool in defer { finished = true }; return !finished }) else { return }
            conn.send(content: data, completion: .contentProcessed { [conn] _ in conn.cancel() })
        }
        func begin() { chunk(LocalHTTP.streamHead) }
        func chunk(_ data: Data) {
            guard lock.withLock({ !finished }) else { return }
            conn.send(content: data, completion: .contentProcessed { _ in })
        }
        func end() {
            guard lock.withLock({ () -> Bool in defer { finished = true }; return !finished }) else { return }
            conn.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [conn] _ in conn.cancel() })
        }
    }

    typealias Handler = @Sendable (LocalHTTP.Request, Reply) async -> Void

    private let queue = DispatchQueue(label: "app.mlx.localport")
    private var listener: NWListener?
    private let key: @Sendable () -> String
    private let handler: Handler
    private(set) var listening = false
    private(set) var lastError: String?

    init(key: @escaping @Sendable () -> String, handler: @escaping Handler) {
        self.key = key
        self.handler = handler
    }

    func start(port: UInt16 = LocalHTTP.port) {
        guard listener == nil else { return }
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
        params.allowLocalEndpointReuse = true
        do {
            let l = try NWListener(using: params)
            l.newConnectionHandler = { [weak self] c in self?.accept(c) }
            l.stateUpdateHandler = { [weak self] s in
                switch s {
                case .ready: self?.listening = true; self?.lastError = nil
                case .failed(let e): self?.listening = false; self?.lastError = "\(e)"; self?.restart(after: 5)
                case .waiting(let e): self?.lastError = "\(e)"
                case .cancelled: self?.listening = false
                default: break
                }
            }
            listener = l
            l.start(queue: queue)
        } catch {
            lastError = "\(error)"
            restart(after: 5)
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        listening = false
    }

    private func restart(after s: Double) {
        queue.asyncAfter(deadline: .now() + s) { [weak self] in
            guard let self else { return }
            self.listener?.cancel()
            self.listener = nil
            self.start()
        }
    }

    private func accept(_ c: NWConnection) {
        c.start(queue: queue)
        read(c, Data())
        // a connection that never finishes its request is closed after 30 s
        queue.asyncAfter(deadline: .now() + 30) { if c.state != .cancelled, c.state != .ready { c.cancel() } }
    }

    private func read(_ c: NWConnection, _ buf: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] data, _, done, err in
            guard let self else { return c.cancel() }
            var b = buf
            if let data { b.append(data) }
            switch LocalHTTP.parse(b) {
            case .incomplete:
                if done || err != nil { return c.cancel() }
                self.read(c, b)
            case .bad(let why):
                Reply(c).whole(LocalHTTP.error(400, why))
            case .request(let r, _):
                let reply = Reply(c)
                if let no = LocalHTTP.refusal(r, key: self.key()) {
                    reply.whole(LocalHTTP.error(no.status, no.message))
                    return
                }
                let h = self.handler
                Task { await h(r, reply) }
            }
        }
    }
}

/// The key the owner's tools present. Written once to Application Support/MLX/agent-key (only this user can read it);
/// the pack's helper reads that file, so nobody has to paste a key.
enum AgentKey {
    static var url: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MLX", isDirectory: true).appendingPathComponent("agent-key")
    }

    static func load() -> String {
        if let s = try? String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines), s.hasPrefix("mlxk_"), s.count > 20 {
            return s
        }
        return renew()
    }

    /// A new key (Settings → Agents → New key): tools holding the old one stop working at once.
    @discardableResult
    static func renew() -> String {
        var bytes = [UInt8](repeating: 0, count: 24)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let k = "mlxk_" + Data(bytes).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? Data((k + "\n").utf8).write(to: url, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return k
    }
}
