import Foundation
import HuggingFace
import SwiftUI
import MLX
import MLXHuggingFace
import MLXLLM
import MLXLMCommon
import Tokenizers

/// The owner's model (0.20, "for you first"): one model chosen by this Mac's memory, served only to its owner's own
/// tools on the local port. It never runs network jobs (those keep the small check model in `Worker`), and while it
/// answers, network work steps aside (`AppModel.ownerBusy`).
actor OwnerModel {
    enum State: Equatable {
        case none
        case downloading(Double)
        case loading
        case ready
        case failed(String)
    }

    let pick: OwnerModelChoice.Pick
    private(set) var state: State = .none
    private var context: ModelContext?
    private var loading: Task<Void, Error>?
    nonisolated let live = LiveCounter()

    init(memoryGB: Int = Int(ProcessInfo.processInfo.physicalMemory / 1_073_741_824)) {
        pick = OwnerModelChoice.pick(memoryGB: memoryGB)
    }

    /// Download (first time) and load. Safe to call again: one load at a time.
    func prepare(progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        if context != nil { return }
        if let loading { return try await loading.value }
        let id = pick.id
        let t = Task {
            state = .downloading(0)
            let ctx = try await LLMModelFactory.shared.load(
                from: #hubDownloader(),
                using: #huggingFaceTokenizerLoader(),
                configuration: ModelConfiguration(id: id),
                progressHandler: { p in
                    progress(p.fractionCompleted)
                    Task { await self.setProgress(p.fractionCompleted) }
                }
            )
            context = ctx
            state = .ready
        }
        loading = t
        do {
            try await t.value
        } catch {
            // a stopped download isn't a failure
            state = Task.isCancelled || error is CancellationError ? .none : .failed(error.localizedDescription)
            loading = nil
            throw error
        }
        loading = nil
    }

    private func setProgress(_ p: Double) {
        if case .downloading = state { state = p >= 1 ? .loading : .downloading(p) }
    }

    func unload() {
        loading?.cancel()
        loading = nil
        context = nil
        state = .none
        Memory.clearCache()
    }

    /// Stop a download that's under way (the files fetched so far stay; Download carries on from there).
    func stopDownload() {
        loading?.cancel()
        loading = nil
        if context == nil { state = .none }
    }

    /// The owner's speed right now, tokens a second (nil between answers).
    nonisolated var tokPerSec: Int? {
        let s = live.snapshot()
        return s.phase == .generating && s.tokPerSec > 0 ? Int(s.tokPerSec.rounded()) : nil
    }

    struct Message: Sendable {
        let role: String
        let content: String
    }

    struct Done: Sendable {
        let promptTokens: Int
        let completionTokens: Int
        let stop: String
    }

    /// Answer a chat. Text arrives through `onText` as it is generated; returns the counts at the end.
    func chat(_ messages: [Message], maxTokens: Int, temperature: Float, onText: @Sendable (String) -> Bool) async throws -> Done {
        guard let ctx = context else {
            throw API.Failure(message: "MLX Node's model isn't ready on this Mac. Open MLX Node → Settings → Agents to download it.")
        }
        let chat: [Chat.Message] = messages.map {
            switch $0.role {
            case "system", "developer": return .system($0.content)
            case "assistant": return .assistant($0.content)
            default: return .user($0.content)
            }
        }
        // thinking off for the models whose template has a switch (answers come back direct)
        let input = try await ctx.processor.prepare(input: UserInput(chat: chat, additionalContext: ["enable_thinking": false]))
        let params = GenerateParameters(maxTokens: maxTokens, temperature: temperature)
        let stream = try generate(input: input, parameters: params, context: ctx)
        var info: GenerateCompletionInfo?
        var produced = 0
        live.begin()
        defer { live.end() }
        loop: for await g in stream {
            switch g {
            case .chunk(let s):
                produced += 1
                live.token()
                if !onText(s) || Task.isCancelled { break loop }
            case .info(let i): info = i
            default: break
            }
        }
        Memory.clearCache()
        let stop: String
        switch info?.stopReason {
        case .some(.length): stop = "length"
        default: stop = "stop"
        }
        return Done(promptTokens: info?.promptTokenCount ?? input.text.tokens.size, completionTokens: info?.generationTokenCount ?? produced, stop: stop)
    }
}

/// The routes of the local port: status, models, chat completions (whole or streamed), the meter.
private final class TextBox: @unchecked Sendable { var text = "" }

@MainActor
final class OwnerService: ObservableObject {
    static let shared = OwnerService()

    /// Mirrors of the model's state and the meter for the panel (refreshed once a second while something changes).
    @Published private(set) var modelState: OwnerModel.State = .none
    @Published private(set) var meterToday = OwnerMeter.Day()
    /// The programs that called the port, by name, with their last call (0.21; saved). A caller names itself with the
    /// `x-mlx-client` header ("claude-code/1.0"); the name is only a label, never trusted for anything else.
    @Published private(set) var agents: [String: Date] = OwnerService.loadAgents()
    /// The For you switch (0.21): off, the model is unloaded and the port refuses chats and trims (the plugin then keeps
    /// the original output). Stays as set.
    @Published var forYouOn: Bool = UserDefaults.standard.object(forKey: "owner.on") as? Bool ?? true {
        didSet {
            guard forYouOn != oldValue, !tourMode else { return }
            UserDefaults.standard.set(forYouOn, forKey: "owner.on")
            if forYouOn { if wanted && Self.kept && model.pick.fits { Task { try? await model.prepare() } } } else { Task { await model.unload() } }
        }
    }
    /// For "6.4 of 15.2 GB · about 9 minutes left": when the download was last seen and how far it was.
    private var rate: (at: Date, p: Double, perSec: Double)?
    @Published private(set) var secondsLeft: Int?
    private var watching: Task<Void, Never>?
    /// The CI tour (`--selftest-tour`): example state, never in normal use. While set, nothing real overwrites it.
    @Published private(set) var tourMode = false
    @Published var tourFits: Bool?
    @Published var tourTPS: Int?
    /// This Mac can have the model (16 GB or more).
    var fits: Bool { tourFits ?? model.pick.fits }

    func tourSet(state: OwnerModel.State, today: OwnerMeter.Day, agents: [String: Date], wanted: Bool) {
        tourMode = true
        modelState = state
        meterToday = today
        var m = OwnerMeter()
        for (i, f) in [0.55, 0.8, 0.35, 0.95, 0.7, 0.6, 1.0].enumerated() {
            var d = today
            d.handled = Int(Double(today.handled) * f)
            m.days[OwnerMeter.day(Date().addingTimeInterval(-Double(6 - i) * 86_400))] = d
        }
        meter = m
        self.agents = agents
        tourWanted = wanted
    }
    private var tourWanted: Bool?
    /// The tour's For you switch (never saved, never loads or unloads anything).
    func tourForYou(_ on: Bool) { forYouOn = on }

    private func watchState() {
        guard watching == nil else { return }
        watching = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if self.tourMode { try? await Task.sleep(for: .seconds(1)); continue }
                let st = await self.model.state
                if st != self.modelState { withAnimation(.smooth(duration: 0.35)) { self.modelState = st } }
                self.noteProgress(st)
                if self.meter.today != self.meterToday { withAnimation(.smooth(duration: 0.35)) { self.meterToday = self.meter.today } }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    let model = OwnerModel()
    private(set) var meter: OwnerMeter = OwnerService.loadMeter()
    private(set) var lastRequest: Date?
    private var port: LocalPort?
    private var key = AgentKey.load()

    var listening: Bool { port?.listening ?? false }
    var keyFile: String { AgentKey.url.path }

    /// The owner chose to have the model (Settings → Agents → Download, or first run). Only then is it downloaded;
    /// after that it loads at launch from the disk.
    var wanted: Bool {
        get { tourWanted ?? UserDefaults.standard.bool(forKey: "owner.model.wanted") }
        set { UserDefaults.standard.set(newValue, forKey: "owner.model.wanted") }
    }

    func downloadModel() {
        guard model.pick.fits else { return }
        wanted = true
        if !forYouOn { forYouOn = true }
        Task { try? await model.prepare() }
    }

    /// Pause a download (the files so far stay); Download carries on.
    func pauseDownload() { Task { await model.stopDownload() } }

    /// Cancel a download: nothing more is fetched and the model isn't wanted any more.
    func cancelDownload() {
        wanted = false
        Task { await model.stopDownload() }
    }

    private func noteProgress(_ st: OwnerModel.State) {
        guard case .downloading(let p) = st else { rate = nil; if secondsLeft != nil { secondsLeft = nil }; return }
        let now = Date()
        if let r = rate, p > r.p, now.timeIntervalSince(r.at) >= 1 {
            let per = (p - r.p) / now.timeIntervalSince(r.at)
            let smooth = r.perSec > 0 ? r.perSec * 0.8 + per * 0.2 : per
            rate = (now, p, smooth)
            let left = smooth > 0 ? Int(((1 - p) / smooth).rounded()) : nil
            if left != secondsLeft { secondsLeft = left }
        } else if rate == nil {
            rate = (now, p, 0)
        }
    }

    /// Download progress in GB of the model's size: (done, total).
    func downloadGB(_ p: Double) -> (Double, Double) { (model.pick.downloadGB * p, model.pick.downloadGB) }

    /// Where the downloader keeps a model (the Hugging Face cache layout "models--org--name", or "org/name"), looked
    /// for in this app's Caches, Documents and Application Support only. Only folders named exactly for this model.
    nonisolated static func modelFolders(_ id: String) -> [URL] {
        let parts = id.split(separator: "/").map(String.init)
        guard parts.count == 2 else { return [] }
        let fm = FileManager.default
        let hubName = "models--\(parts[0])--\(parts[1])"
        var found: [URL] = []
        let roots = [FileManager.SearchPathDirectory.cachesDirectory, .documentDirectory, .applicationSupportDirectory]
            .compactMap { fm.urls(for: $0, in: .userDomainMask).first }
        for root in roots {
            guard let e = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { continue }
            for case let u as URL in e {
                if e.level > 5 { e.skipDescendants(); continue }
                if u.lastPathComponent == hubName || (u.lastPathComponent == parts[1] && u.deletingLastPathComponent().lastPathComponent == parts[0]) {
                    found.append(u)
                    e.skipDescendants()
                }
            }
        }
        return found
    }

    /// Programs that called in the last 7 days, newest first.
    var recentAgents: [(name: String, at: Date)] {
        agents.filter { Date().timeIntervalSince($0.value) < 7 * 86_400 }.sorted { $0.value > $1.value }.map { ($0.key, $0.value) }
    }

    /// A caller's name for the panel: "claude-code/0.2" → "Claude Code"; no name → "An agent on this Mac".
    nonisolated static func agentName(_ header: String?) -> String {
        let raw = (header ?? "").split(separator: "/").first.map(String.init)?.trimmingCharacters(in: .whitespaces).lowercased() ?? ""
        switch raw {
        case "": return String(localized: "An agent on this Mac")
        case "claude-code", "claude": return "Claude Code"
        case "codex": return "Codex"
        case "cursor": return "Cursor"
        default:
            let clean = raw.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == " " }.prefix(24)
            return clean.split(separator: "-").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        }
    }

    private func noteCall(_ r: LocalHTTP.Request) {
        let name = Self.agentName(r.header("x-mlx-client"))
        var a = agents
        a[name] = Date()
        // keep the 8 most recent names
        if a.count > 8, let oldest = a.min(by: { $0.value < $1.value })?.key { a[oldest] = nil }
        withAnimation(.smooth(duration: 0.35)) { agents = a }
        if let d = try? JSONEncoder().encode(a) { UserDefaults.standard.set(d, forKey: "owner.agents.v1") }
    }

    private static func loadAgents() -> [String: Date] {
        guard let d = UserDefaults.standard.data(forKey: "owner.agents.v1"), let a = try? JSONDecoder().decode([String: Date].self, from: d) else { return [:] }
        return a
    }

    func removeModel() {
        wanted = false
        Task { await model.unload() }
        // the files go too: Remove Model frees the disk
        for dir in Self.modelFolders(model.pick.id) { try? FileManager.default.removeItem(at: dir) }
    }

    /// 0.22 ("the miner", 15 Dec 2026: the coding-agent work is parked, code kept): the local model and the
    /// port on 127.0.0.1 stay only on a Mac that had the model before 0.22 (Settings → About → Advanced → Local
    /// model); a new install or a Mac that never downloaded it opens no port and loads no model. Decided once, at the
    /// first launch of 0.22.
    static let kept: Bool = {
        let d = UserDefaults.standard
        if d.object(forKey: "owner.kept.v022") == nil { d.set(d.bool(forKey: "owner.model.wanted"), forKey: "owner.kept.v022") }
        return d.bool(forKey: "owner.kept.v022")
    }()

    func start() {
        guard Self.kept || tourMode else { return }
        watchState()
        if wanted && forYouOn && model.pick.fits { Task { try? await model.prepare() } }
        guard port == nil else { return }
        let k = key
        let p = LocalPort(key: { k }) { req, reply in await OwnerService.shared.handle(req, reply) }
        port = p
        p.start()
    }

    func newKey() {
        key = AgentKey.renew()
        port?.stop()
        port = nil
        start()
    }

    // MARK: routes

    func handle(_ r: LocalHTTP.Request, _ reply: LocalPort.Reply) async {
        // every call that reached a route holds the key: it counts as this program having called
        if ["/status", "/v1/models", "/v1/meter", "/v1/chat/completions", "/v1/trim"].contains(r.path) { noteCall(r) }
        if !forYouOn, r.method == "POST", r.path == "/v1/chat/completions" || r.path == "/v1/trim" {
            return reply.whole(LocalHTTP.error(503, "For you is off in MLX Node on this Mac."))
        }
        switch (r.method, r.path) {
        case ("GET", "/status"):
            let st = await model.state
            reply.whole(LocalHTTP.json(200, [
                "ok": true, "app": "MLX Node", "version": SystemInfo.appVersion,
                "model": st == .ready ? model.pick.id as Any : NSNull() as Any,
                "state": Self.stateName(st),
                "on": forYouOn,
                "meter": ["today": Self.dict(meter.today), "total": Self.dict(meter.total), "estimated": true],
            ]))
        case ("GET", "/v1/models"):
            reply.whole(LocalHTTP.json(200, ["object": "list", "data": [["id": model.pick.id, "object": "model", "owned_by": "this Mac"]]]))
        case ("POST", "/v1/meter"):
            guard let j = try? JSONSerialization.jsonObject(with: r.body) as? [String: Any] else { return reply.whole(LocalHTTP.error(400, "bad JSON")) }
            meter.add(j)
            saveMeter()
            reply.whole(LocalHTTP.json(200, ["ok": true]))
        case ("POST", "/v1/chat/completions"):
            await chat(r, reply)
        case ("POST", "/v1/trim"):
            // The trim service (rules only in 0.20): {text, min?, target?} → the shorter text. The caller keeps the original.
            guard let j = try? JSONSerialization.jsonObject(with: r.body) as? [String: Any], let text = j["text"] as? String else {
                return reply.whole(LocalHTTP.error(400, "text is required"))
            }
            let min = Swift.max(200, (j["min"] as? Int) ?? TrimRules.minTokens)
            let target = Swift.max(100, (j["target"] as? Int) ?? TrimRules.targetTokens)
            let t = TrimRules.trim(text, min: min, target: target)
            if t.trimmed {
                meter.add(["trims": 1, "keptOut": t.before - t.after])
                saveMeter()
            }
            reply.whole(LocalHTTP.json(200, ["text": t.text, "trimmed": t.trimmed, "before": t.before, "after": t.after,
                                              "kept": t.kept, "estimated": true, "by": "rules"]))
        case (_, "/status"), (_, "/v1/models"), (_, "/v1/meter"), (_, "/v1/chat/completions"), (_, "/v1/trim"):
            reply.whole(LocalHTTP.error(405, "method not allowed"))
        default:
            reply.whole(LocalHTTP.error(404, "not found"))
        }
    }

    private func chat(_ r: LocalHTTP.Request, _ reply: LocalPort.Reply) async {
        guard let j = try? JSONSerialization.jsonObject(with: r.body) as? [String: Any], let raw = j["messages"] as? [[String: Any]], !raw.isEmpty else {
            return reply.whole(LocalHTTP.error(400, "messages are required"))
        }
        let messages = raw.compactMap { m -> OwnerModel.Message? in
            guard let role = m["role"] as? String else { return nil }
            if let s = m["content"] as? String { return .init(role: role, content: s) }
            // content parts: only text parts are read
            if let parts = m["content"] as? [[String: Any]] {
                return .init(role: role, content: parts.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined(separator: "\n"))
            }
            return nil
        }
        let maxTokens = min(max((j["max_tokens"] as? Int) ?? (j["max_completion_tokens"] as? Int) ?? 1024, 1), 8192)
        let temperature = Float(min(max((j["temperature"] as? Double) ?? 0.2, 0), 2))
        let stream = (j["stream"] as? Bool) ?? false
        let id = "chatcmpl-" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(20).lowercased()
        let created = Int(Date().timeIntervalSince1970)
        let name = model.pick.id

        lastRequest = Date()
        AppModel.shared.ownerBegan()
        defer {
            lastRequest = Date()
            AppModel.shared.ownerEnded()
        }
        if stream {
            reply.begin()
            reply.chunk(LocalHTTP.event(["id": id, "object": "chat.completion.chunk", "created": created, "model": name, "choices": [["index": 0, "delta": ["role": "assistant"], "finish_reason": NSNull()]]]))
        }
        let box = TextBox()
        do {
            let done = try await model.chat(messages, maxTokens: maxTokens, temperature: temperature) { piece in
                if stream {
                    guard reply.isOpen else { return false }
                    reply.chunk(LocalHTTP.event(["id": id, "object": "chat.completion.chunk", "created": created, "model": name, "choices": [["index": 0, "delta": ["content": piece], "finish_reason": NSNull()]]]))
                } else {
                    box.text += piece
                }
                return true
            }
            meter.add(["requests": 1, "generated": done.completionTokens, "handled": done.promptTokens + done.completionTokens])
            saveMeter()
            let usage = ["prompt_tokens": done.promptTokens, "completion_tokens": done.completionTokens, "total_tokens": done.promptTokens + done.completionTokens]
            if stream {
                reply.chunk(LocalHTTP.event(["id": id, "object": "chat.completion.chunk", "created": created, "model": name, "choices": [["index": 0, "delta": [:], "finish_reason": done.stop]], "usage": usage]))
                reply.chunk(LocalHTTP.done)
                reply.end()
            } else {
                reply.whole(LocalHTTP.json(200, [
                    "id": id, "object": "chat.completion", "created": created, "model": name,
                    "choices": [["index": 0, "message": ["role": "assistant", "content": box.text], "finish_reason": done.stop]],
                    "usage": usage,
                ]))
            }
        } catch {
            if stream {
                reply.chunk(LocalHTTP.event(["error": ["message": error.localizedDescription]]))
                reply.end()
            } else {
                reply.whole(LocalHTTP.error(503, error.localizedDescription))
            }
        }
    }

    // MARK: helpers

    nonisolated static func stateName(_ s: OwnerModel.State) -> String {
        switch s {
        case .none: return "none"
        case .downloading: return "downloading"
        case .loading: return "loading"
        case .ready: return "ready"
        case .failed: return "failed"
        }
    }

    nonisolated static func dict(_ d: OwnerMeter.Day) -> [String: Int] {
        ["requests": d.requests, "generated": d.generated, "keptOut": d.keptOut, "trims": d.trims, "handled": d.handled]
    }

    private static func loadMeter() -> OwnerMeter {
        guard let d = UserDefaults.standard.data(forKey: "owner.meter.v1"), let m = try? JSONDecoder().decode(OwnerMeter.self, from: d) else { return OwnerMeter() }
        return m
    }

    private func saveMeter() {
        if let d = try? JSONEncoder().encode(meter) { UserDefaults.standard.set(d, forKey: "owner.meter.v1") }
    }
}
