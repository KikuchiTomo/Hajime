import Foundation

/// llama の形のモデルの構成(GGUF の llama.* の鍵)
public struct LlamaConfiguration: Sendable, Equatable {
    public var embeddingLength: Int
    public var layerCount: Int
    public var headCount: Int
    public var keyValueHeadCount: Int
    public var feedForwardLength: Int
    public var contextLength: Int
    public var vocabularySize: Int
    public var ropeDimensions: Int
    public var ropeFrequencyBase: Float
    public var normEpsilon: Float

    public var headDimension: Int { embeddingLength / headCount }
    public var keyValueDimension: Int { headDimension * keyValueHeadCount }

    init(file: GGUFFile) throws(InferenceError) {
        guard file["general.architecture"]?.text == "llama" else { throw .unsupportedModel("llama の形ではない") }
        func integer(_ key: String) throws(InferenceError) -> Int {
            guard let value = file["llama." + key]?.integer, value > 0 else { throw .unsupportedModel("llama.\(key) が無い") }
            return value
        }
        embeddingLength = try integer("embedding_length")
        layerCount = try integer("block_count")
        headCount = try integer("attention.head_count")
        keyValueHeadCount = file["llama.attention.head_count_kv"]?.integer ?? headCount
        feedForwardLength = try integer("feed_forward_length")
        contextLength = try integer("context_length")
        let headDimension = embeddingLength / headCount
        ropeDimensions = file["llama.rope.dimension_count"]?.integer ?? headDimension
        ropeFrequencyBase = Float(file["llama.rope.freq_base"]?.number ?? 10_000)
        normEpsilon = Float(file["llama.attention.layer_norm_rms_epsilon"]?.number ?? 1e-5)
        vocabularySize = file["llama.vocab_size"]?.integer ?? file["tokenizer.ggml.tokens"]?.elements?.count ?? 0
        guard embeddingLength % headCount == 0, headCount % keyValueHeadCount == 0, ropeDimensions <= headDimension,
              ropeDimensions % 2 == 0, headDimension % 16 == 0 else {
            throw .unsupportedModel("頭の数と幅が合わない")
        }
        if let scaling = file["llama.rope.scaling.type"]?.text, scaling != "none" {
            throw .unsupportedModel("RoPE の伸ばし方(\(scaling))には対応していない")
        }
    }
}

/// llama の形の言語モデル(重みは GGUF の写像のまま)．読み取りだけなので，いくつもの推論の文脈で共有できる
public struct LanguageModel: Sendable {
    public let file: GGUFFile
    public let configuration: LlamaConfiguration
    public let tokenizer: SentencePieceTokenizer

    struct Layer: Sendable {
        var attentionNorm: [Float]
        var query: WeightMatrix
        var key: WeightMatrix
        var value: WeightMatrix
        var attentionOutput: WeightMatrix
        var feedForwardNorm: [Float]
        var gate: WeightMatrix
        var up: WeightMatrix
        var down: WeightMatrix
    }

    let embedding: WeightMatrix
    let layers: [Layer]
    let outputNorm: [Float]
    let output: WeightMatrix

    public init(contentsOf url: URL) throws(InferenceError) {
        try self.init(file: GGUFFile(contentsOf: url))
    }

    public init(file: GGUFFile) throws(InferenceError) {
        self.file = file
        let configuration = try LlamaConfiguration(file: file)
        tokenizer = try SentencePieceTokenizer(file: file)
        let d = configuration.embeddingLength
        func matrix(_ name: String, columns: Int, rows: Int) throws(InferenceError) -> WeightMatrix {
            guard let info = file.tensors[name] else { throw .missingTensor(name) }
            let matrix = try WeightMatrix(info)
            guard matrix.columns == columns, matrix.rows == rows else { throw .missingTensor(name) }
            return matrix
        }
        func vector(_ name: String, length: Int) throws(InferenceError) -> [Float] {
            guard let info = file.tensors[name], info.elementCount == length, info.type == .f32 || info.type == .f16 else {
                throw .missingTensor(name)
            }
            return file.data.withUnsafeBytes { raw in
                [Float](unsafeUninitializedCapacity: length) { buffer, initialized in
                    // テンソルがファイルの中にあることは GGUFFile で確かめた(ファイルは空でない)．length は 1 以上
                    Dequantization.row(type: info.type, source: raw.baseAddress! + info.offset, count: length, into: buffer.baseAddress!)
                    initialized = length
                }
            }
        }
        guard let embeddingInfo = file.tensors["token_embd.weight"] else { throw .missingTensor("token_embd.weight") }
        embedding = try WeightMatrix(embeddingInfo)
        guard embedding.columns == d else { throw .missingTensor("token_embd.weight") }
        var configured = configuration
        // 語彙の大きさは埋め込みの行の数に合わせる(llama.vocab_size が無いモデルもある)
        configured.vocabularySize = embedding.rows
        self.configuration = configured
        let kv = configuration.keyValueDimension
        let ffn = configuration.feedForwardLength
        var layers: [Layer] = []
        for index in 0..<configuration.layerCount {
            let prefix = "blk.\(index)."
            layers.append(Layer(
                attentionNorm: try vector(prefix + "attn_norm.weight", length: d),
                query: try matrix(prefix + "attn_q.weight", columns: d, rows: d),
                key: try matrix(prefix + "attn_k.weight", columns: d, rows: kv),
                value: try matrix(prefix + "attn_v.weight", columns: d, rows: kv),
                attentionOutput: try matrix(prefix + "attn_output.weight", columns: d, rows: d),
                feedForwardNorm: try vector(prefix + "ffn_norm.weight", length: d),
                gate: try matrix(prefix + "ffn_gate.weight", columns: d, rows: ffn),
                up: try matrix(prefix + "ffn_up.weight", columns: d, rows: ffn),
                down: try matrix(prefix + "ffn_down.weight", columns: ffn, rows: d)))
        }
        self.layers = layers
        outputNorm = try vector("output_norm.weight", length: d)
        // 出力の重みが無いモデルは，埋め込みを出力にも使う(llama.cpp と同じ)
        output = file.tensors["output.weight"] != nil ? try matrix("output.weight", columns: d, rows: embedding.rows) : embedding
    }

    /// 重みの型のうち，活性を量子化する型の一覧(推論の文脈が場所を確保するため)
    var activationTypes: Set<ActivationType> {
        var types: Set<ActivationType> = [output.type.activationType]
        for layer in layers {
            for matrix in [layer.query, layer.key, layer.value, layer.attentionOutput, layer.gate, layer.up, layer.down] {
                types.insert(matrix.type.activationType)
            }
        }
        return types
    }
}
