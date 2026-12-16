import Foundation
import Network

/// `"MLX Node.app/Contents/MacOS/MLX" --selftest-listen [--port N] [--seconds S]` (0.20 plan step 1, 12 Dec 2026):
/// can the sandboxed, signed app listen on 127.0.0.1 with `com.apple.security.network.server`? Binds a listener to
/// the loopback address only, answers `GET /ping` with `mlx-listen-ok`, connects to itself once, then keeps serving
/// for S seconds so CI can reach it from outside the sandbox with curl. Exit 0 = it listened and answered itself,
/// 20 = the listener failed (the sandbox refused), 21 = it listened but its own request got no answer.
enum ListenProbe {
    static func run() async -> Int32 {
        func say(_ s: String) { FileHandle.standardOutput.write(Data((s + "\n").utf8)) }
        let args = CommandLine.arguments
        func arg(_ name: String, _ fallback: Int) -> Int {
            guard let i = args.firstIndex(of: name), i + 1 < args.count, let v = Int(args[i + 1]) else { return fallback }
            return v
        }
        let port = UInt16(clamping: arg("--port", 47_821))
        let seconds = max(1, min(arg("--seconds", 30), 300))
        say("MLX Node \(SystemInfo.appVersion) listen probe on 127.0.0.1:\(port)")

        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
        params.allowLocalEndpointReuse = true
        let listener: NWListener
        do {
            listener = try NWListener(using: params)
        } catch {
            say("listener refused: \(error)")
            return 20
        }
        let queue = DispatchQueue(label: "listen-probe")
        listener.newConnectionHandler = { conn in
            conn.start(queue: queue)
            conn.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, _, _ in
                let req = String(decoding: data ?? Data(), as: UTF8.self)
                let ok = req.hasPrefix("GET /ping ")
                let body = ok ? "mlx-listen-ok" : "not found"
                let head = "HTTP/1.1 \(ok ? "200 OK" : "404 Not Found")\r\nContent-Type: text/plain\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n"
                conn.send(content: Data((head + body).utf8), completion: .contentProcessed { _ in conn.cancel() })
            }
        }
        let ready: Bool = await withCheckedContinuation { cont in
            var done = false
            listener.stateUpdateHandler = { state in
                guard !done else { return }
                switch state {
                case .ready: done = true; cont.resume(returning: true)
                case .failed(let e): done = true; say("listener failed: \(e)"); cont.resume(returning: false)
                case .waiting(let e): done = true; say("listener waiting (refused?): \(e)"); cont.resume(returning: false)
                default: break
                }
            }
            listener.start(queue: queue)
        }
        guard ready else { listener.cancel(); return 20 }
        say("listening")

        // one request to itself through the sandbox (network.client is already granted)
        var selfOk = false
        if let url = URL(string: "http://127.0.0.1:\(port)/ping") {
            var req = URLRequest(url: url)
            req.timeoutInterval = 5
            if let (data, resp) = try? await URLSession.shared.data(for: req), (resp as? HTTPURLResponse)?.statusCode == 200 {
                selfOk = String(decoding: data, as: UTF8.self) == "mlx-listen-ok"
            }
        }
        say(selfOk ? "self request: ok" : "self request: no answer")
        guard selfOk else { listener.cancel(); return 21 }

        say("serving for \(seconds) s")
        try? await Task.sleep(nanoseconds: UInt64(seconds) * 1_000_000_000)
        listener.cancel()
        say("done")
        return 0
    }
}
