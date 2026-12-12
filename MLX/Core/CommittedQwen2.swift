// Qwen2 for MLX Node's jobs, with commit-then-open recording (MLX Node 0.10; see Commit.swift).
//
// The model is mlx-swift-lm 3.32.3's Libraries/MLXLLM/Models/Qwen2.swift (MIT License, Copyright © 2024 Apple
// Inc.; port of mlx-lm's qwen2.py), unchanged in what it computes. The one addition: on every decode step (one
// token at a time), each layer hands its input `x`, `h` after attention and `o` after the MLP at that position
// to `CommitRecorder.shared`, which stays off unless a job turned it on. Registered for "qwen2" in place of the
// library's model (Worker.load), so Qwen2.5-0.5B, the jobs' model, loads as this class.

import Foundation
import MLX
import MLXLLM
import MLXLMCommon
import MLXNN

/// Collects the rows the layers hand over during one job. One job at a time (Worker is an actor), so a lock is
/// all it needs.
final class CommitRecorder: @unchecked Sendable {
    static let shared = CommitRecorder()
    private let lock = NSLock()
    private var on = false
    // one array per decode step, [1, 3 · layers, hidden] (x, h, o of every layer), evaluated with the step
    private var entries: [(pos: Int, row: MLXArray)] = []
    /// The self-test turns recording off once to measure what it costs.
    var disabled = false

    func start() {
        lock.lock(); defer { lock.unlock() }
        entries.removeAll(keepingCapacity: true)
        on = !disabled
    }

    var isOn: Bool {
        lock.lock(); defer { lock.unlock() }
        return on
    }

    func record(pos: Int, row: MLXArray) {
        lock.lock(); defer { lock.unlock() }
        if on { entries.append((pos, row)) }
    }

    /// Stop and build the commitment for decode steps j = 1 … steps (the step at KV position prompt − 1 + j takes
    /// generated token j as its input). Nil when anything is missing.
    func finish(prompt: Int, steps: Int, layers: Int) -> Committed? {
        lock.lock()
        on = false
        let got = entries
        entries.removeAll()
        lock.unlock()
        guard steps > 0, layers > 0 else { return nil }
        var slots = [MLXArray?](repeating: nil, count: steps)
        for e in got {
            let j = e.pos - prompt + 1
            guard j >= 1, j <= steps, e.row.dim(1) == 3 * layers else { continue }
            slots[j - 1] = e.row
        }
        let steps1 = slots.compactMap { $0 }
        guard steps1.count == steps else { return nil }
        // [steps · layers, 3, hidden], the model's dtype (each step's row is x, h, o per layer, in layer order)
        let all = concatenated(steps1, axis: 0).reshaped(steps * layers, 3, -1)
        eval(all)
        let n = steps * layers
        let dtype: String
        switch all.dtype {
        case .float16: dtype = "f16"
        case .bfloat16: dtype = "bf16"
        default: return nil
        }
        let data = all.asData(access: .copy).data
        let per = data.count / n
        guard per > 0, per * n == data.count else { return nil }
        let split = (0 ..< n).map { k in data.subdata(in: (k * per) ..< ((k + 1) * per)) }
        return Committed(layers: layers, steps: steps, dtype: dtype, rows: split)
    }
}

class CQwen2Attention: Module {
    let args: CQwen2Configuration
    let scale: Float

    @ModuleInfo(key: "q_proj") var wq: Linear
    @ModuleInfo(key: "k_proj") var wk: Linear
    @ModuleInfo(key: "v_proj") var wv: Linear
    @ModuleInfo(key: "o_proj") var wo: Linear

    let rope: RoPE

    init(_ args: CQwen2Configuration) {
        self.args = args
        let dim = args.hiddenSize
        let heads = args.attentionHeads
        let kvHeads = args.kvHeads
        let headDim = args.hiddenSize / heads
        self.scale = pow(Float(headDim), -0.5)
        _wq.wrappedValue = Linear(dim, heads * headDim, bias: true)
        _wk.wrappedValue = Linear(dim, kvHeads * headDim, bias: true)
        _wv.wrappedValue = Linear(dim, kvHeads * headDim, bias: true)
        _wo.wrappedValue = Linear(heads * headDim, dim, bias: false)
        var ropeScale: Float = 1
        if let s = args.ropeScaling, s["type"] == .string("linear"), let f = s["factor"]?.asFloat() { ropeScale = 1 / f }
        self.rope = RoPE(dimensions: headDim, traditional: args.ropeTraditional, base: args.ropeTheta, scale: ropeScale)
    }

    func callAsFunction(_ x: MLXArray, mask: MLXFast.ScaledDotProductAttentionMaskMode, cache: KVCache?) -> MLXArray {
        let (B, L) = (x.dim(0), x.dim(1))
        var queries = wq(x)
        var keys = wk(x)
        var values = wv(x)
        queries = queries.reshaped(B, L, args.attentionHeads, -1).transposed(0, 2, 1, 3)
        keys = keys.reshaped(B, L, args.kvHeads, -1).transposed(0, 2, 1, 3)
        values = values.reshaped(B, L, args.kvHeads, -1).transposed(0, 2, 1, 3)
        let offset = cache?.ropeOffset
        queries = applyRotaryPosition(rope, to: queries, offset: offset)
        keys = applyRotaryPosition(rope, to: keys, offset: offset)
        let output = attentionWithCacheUpdate(queries: queries, keys: keys, values: values, cache: cache, scale: scale, mask: mask)
            .transposed(0, 2, 1, 3)
            .reshaped(B, L, -1)
        return wo(output)
    }
}

class CQwen2MLP: Module, UnaryLayer {
    @ModuleInfo(key: "gate_proj") var gate: Linear
    @ModuleInfo(key: "down_proj") var down: Linear
    @ModuleInfo(key: "up_proj") var up: Linear

    init(dimensions: Int, hiddenDimensions: Int) {
        _gate.wrappedValue = Linear(dimensions, hiddenDimensions, bias: false)
        _down.wrappedValue = Linear(hiddenDimensions, dimensions, bias: false)
        _up.wrappedValue = Linear(dimensions, hiddenDimensions, bias: false)
    }

    func callAsFunction(_ x: MLXArray) -> MLXArray {
        down(silu(gate(x)) * up(x))
    }
}

class CQwen2TransformerBlock: Module {
    @ModuleInfo(key: "self_attn") var attention: CQwen2Attention
    let mlp: CQwen2MLP
    @ModuleInfo(key: "input_layernorm") var inputLayerNorm: RMSNorm
    @ModuleInfo(key: "post_attention_layernorm") var postAttentionLayerNorm: RMSNorm
    let index: Int

    init(_ args: CQwen2Configuration, index: Int) {
        self.index = index
        _attention.wrappedValue = CQwen2Attention(args)
        self.mlp = CQwen2MLP(dimensions: args.hiddenSize, hiddenDimensions: args.intermediateSize)
        _inputLayerNorm.wrappedValue = RMSNorm(dimensions: args.hiddenSize, eps: args.rmsNormEps)
        _postAttentionLayerNorm.wrappedValue = RMSNorm(dimensions: args.hiddenSize, eps: args.rmsNormEps)
    }

    /// The layer's output, and `h` (after attention) for the commitment.
    func forward(_ x: MLXArray, mask: MLXFast.ScaledDotProductAttentionMaskMode, cache: KVCache?) -> (h: MLXArray, out: MLXArray) {
        var r = attention(inputLayerNorm(x), mask: mask, cache: cache)
        let h = x + r
        r = mlp(postAttentionLayerNorm(h))
        return (h, h + r)
    }
}

class CQwen2ModelInner: Module {
    @ModuleInfo(key: "embed_tokens") var embedTokens: Embedding
    fileprivate let layers: [CQwen2TransformerBlock]
    let norm: RMSNorm

    init(_ args: CQwen2Configuration) {
        precondition(args.vocabularySize > 0)
        _embedTokens.wrappedValue = Embedding(embeddingCount: args.vocabularySize, dimensions: args.hiddenSize)
        self.layers = (0 ..< args.hiddenLayers).map { CQwen2TransformerBlock(args, index: $0) }
        self.norm = RMSNorm(dimensions: args.hiddenSize, eps: args.rmsNormEps)
    }

    func callAsFunction(_ inputs: MLXArray, cache: [KVCache]? = nil) -> MLXArray {
        var h = embedTokens(inputs)
        let mask = createAttentionMask(h: h, cache: cache?.first)
        // a decode step (one token) while a job records: x, h, o of every layer go into one array for this step,
        // computed with the step (asyncEval), so nothing is held back from the next step
        let rec = CommitRecorder.shared
        let recording = inputs.dim(0) == 1 && inputs.dim(1) == 1 && rec.isOn
        let pos = cache?.first?.offset ?? 0
        var parts: [MLXArray] = []
        if recording { parts.reserveCapacity(3 * layers.count) }
        for (i, layer) in layers.enumerated() {
            let (mid, out) = layer.forward(h, mask: mask, cache: cache?[i])
            if recording { parts.append(contentsOf: [h, mid, out]) }
            h = out
        }
        if recording {
            let row = concatenated(parts, axis: 1)  // [1, 3 · layers, hidden]
            asyncEval(row)
            rec.record(pos: pos, row: row)
        }
        return norm(h)
    }
}

final class CQwen2Model: Module, LLMModel, KVCacheDimensionProvider {
    let vocabularySize: Int
    let kvHeads: [Int]
    let model: CQwen2ModelInner
    let configuration: CQwen2Configuration
    @ModuleInfo(key: "lm_head") var lmHead: Linear?

    init(_ args: CQwen2Configuration) {
        self.configuration = args
        self.vocabularySize = args.vocabularySize
        self.kvHeads = (0 ..< args.hiddenLayers).map { _ in args.kvHeads }
        self.model = CQwen2ModelInner(args)
        if !args.tieWordEmbeddings {
            _lmHead.wrappedValue = Linear(args.hiddenSize, args.vocabularySize, bias: false)
        }
    }

    func callAsFunction(_ inputs: MLXArray, cache: [KVCache]?) -> MLXArray {
        let out = model(inputs, cache: cache)
        if let lmHead { return lmHead(out) }
        return model.embedTokens.asLinear(out)
    }

    func sanitize(weights: [String: MLXArray]) -> [String: MLXArray] {
        weights.filter { key, _ in
            if key.contains("self_attn.rotary_emb.inv_freq") { return false }
            // tied embeddings: no lm_head module to load into (the library's filterLMHeadWeights)
            if configuration.tieWordEmbeddings, key.split(separator: ".").contains("lm_head") { return false }
            return true
        }
    }

    var loraLayers: [Module] { model.layers }

    /// The layers' count and hidden size, for the commitment.
    var layerCount: Int { configuration.hiddenLayers }

    /// Register this model for "qwen2" in place of the library's (once per launch).
    static func register() async {
        await LLMTypeRegistry.shared.registerModelType("qwen2") { data in
            CQwen2Model(try JSONDecoder().decode(CQwen2Configuration.self, from: data))
        }
    }
}

struct CQwen2Configuration: Codable, Sendable {
    var hiddenSize: Int
    var hiddenLayers: Int
    var intermediateSize: Int
    var attentionHeads: Int
    var rmsNormEps: Float
    var vocabularySize: Int
    var kvHeads: Int
    var ropeTheta: Float = 1_000_000
    var ropeTraditional: Bool = false
    var ropeScaling: [String: StringOrNumber]? = nil
    var tieWordEmbeddings = false

    enum CodingKeys: String, CodingKey {
        case hiddenSize = "hidden_size"
        case hiddenLayers = "num_hidden_layers"
        case intermediateSize = "intermediate_size"
        case attentionHeads = "num_attention_heads"
        case rmsNormEps = "rms_norm_eps"
        case vocabularySize = "vocab_size"
        case kvHeads = "num_key_value_heads"
        case ropeTheta = "rope_theta"
        case ropeTraditional = "rope_traditional"
        case ropeScaling = "rope_scaling"
        case tieWordEmbeddings = "tie_word_embeddings"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hiddenSize = try c.decode(Int.self, forKey: .hiddenSize)
        hiddenLayers = try c.decode(Int.self, forKey: .hiddenLayers)
        intermediateSize = try c.decode(Int.self, forKey: .intermediateSize)
        attentionHeads = try c.decode(Int.self, forKey: .attentionHeads)
        rmsNormEps = try c.decode(Float.self, forKey: .rmsNormEps)
        vocabularySize = try c.decode(Int.self, forKey: .vocabularySize)
        kvHeads = try c.decode(Int.self, forKey: .kvHeads)
        ropeTheta = try c.decodeIfPresent(Float.self, forKey: .ropeTheta) ?? 1_000_000
        ropeTraditional = try c.decodeIfPresent(Bool.self, forKey: .ropeTraditional) ?? false
        ropeScaling = try c.decodeIfPresent([String: StringOrNumber].self, forKey: .ropeScaling)
        tieWordEmbeddings = try c.decodeIfPresent(Bool.self, forKey: .tieWordEmbeddings) ?? false
    }
}
