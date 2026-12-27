import Foundation

/// トークンの並びの各位置の次のトークンの点数(ロジット)
public struct Logits: Sendable {
    /// 最初の行の位置(トークンの並びの番号)
    public let firstPosition: Int
    public let rowCount: Int
    public let vocabularySize: Int
    /// 行 × 語彙
    public let values: [Float]

    public func row(_ index: Int) -> ArraySlice<Float> {
        values[(index * vocabularySize)..<((index + 1) * vocabularySize)]
    }

    // 下の baseAddress! は，語彙が 1 つ以上あり(読み込みで確かめた)，行の番号が範囲の中なら空でない(範囲の外はプログラムの誤り)

    /// 行 index の log softmax(倍精度で求める)
    public func logSoftmax(row index: Int) -> [Float] {
        precondition(index >= 0 && index < rowCount, "行の番号が範囲の外")
        let base = index * vocabularySize
        return values.withUnsafeBufferPointer { buffer in
            let normalizer = Self.logSumExp(buffer.baseAddress! + base, count: vocabularySize)
            return (0..<vocabularySize).map { Float(Double(buffer[base + $0]) - normalizer) }
        }
    }

    /// 行 index で，トークン token の対数確率
    public func logProbability(row index: Int, token: Int32) -> Double {
        precondition(index >= 0 && index < rowCount && token >= 0 && Int(token) < vocabularySize, "行かトークンの番号が範囲の外")
        let base = index * vocabularySize
        return values.withUnsafeBufferPointer { buffer in
            Double(buffer[base + Int(token)]) - Self.logSumExp(buffer.baseAddress! + base, count: vocabularySize)
        }
    }

    /// log Σ exp(値)(倍精度)
    public static func logSumExp(_ values: UnsafePointer<Float>, count: Int) -> Double {
        var maximum = -Float.infinity
        for index in 0..<count { maximum = max(maximum, values[index]) }
        var total = 0.0
        for index in 0..<count { total += Foundation.exp(Double(values[index] - maximum)) }
        return Double(maximum) + Foundation.log(total)
    }
}

/// 推論の文脈．KV のキャッシュと計算の場所を持つ．1 つのスレッドからだけ使う(Sendable にしない)
///
/// 計算は llama.cpp の CPU の計算(llama の形，flash attention を使う設定，物理バッチ 64)と同じ手順にする:
/// - 渡したトークンを先頭から 64 個ずつに区切って評価する
/// - K と V は半精度でキャッシュに置き，注意はキャッシュの半精度の値で計算する
/// - 区切りが 64 個ちょうどのときは注意を単精度でまとめて計算し，64 個より少ないときは Q を半精度に丸め，V の重み付きの和を半精度で足していく
///   (ggml の flash_attn_ext の tiled と one_chunk の 2 つの道)
public final class InferenceSession {
    public let model: LanguageModel
    /// 物理バッチ(llama.cpp の n_ubatch)．Zenzai と同じ 64
    public static let batchSize = 64
    public let contextLength: Int

    /// KV のキャッシュに入っているトークン(位置 0 から)
    public private(set) var cachedTokens: [Int32] = []

    private let configuration: LlamaConfiguration
    private let keyCache: UnsafeMutablePointer<UInt16>
    private let valueCache: UnsafeMutablePointer<UInt16>
    private let residual: UnsafeMutablePointer<Float>
    private let normalized: UnsafeMutablePointer<Float>
    private let queries: UnsafeMutablePointer<Float>
    private let keys: UnsafeMutablePointer<Float>
    private let values: UnsafeMutablePointer<Float>
    private let attended: UnsafeMutablePointer<Float>
    private let projected: UnsafeMutablePointer<Float>
    private let gates: UnsafeMutablePointer<Float>
    private let ups: UnsafeMutablePointer<Float>
    private let ropeCosines: UnsafeMutablePointer<Float>
    private let ropeSines: UnsafeMutablePointer<Float>
    private let activations: [ActivationType: ActivationBuffer]
    private let rowScratch: RowScratch
    private let attention: AttentionScratch

    public init(model: LanguageModel, contextLength: Int? = nil) {
        self.model = model
        let configuration = model.configuration
        self.configuration = configuration
        let context = max(1, contextLength ?? configuration.contextLength)
        self.contextLength = context
        let d = configuration.embeddingLength
        let kv = configuration.keyValueDimension
        let ffn = configuration.feedForwardLength
        let batch = Self.batchSize
        let cacheCount = configuration.layerCount * context * kv
        keyCache = .allocate(capacity: cacheCount)
        valueCache = .allocate(capacity: cacheCount)
        residual = .allocate(capacity: batch * d)
        normalized = .allocate(capacity: batch * d)
        queries = .allocate(capacity: batch * d)
        keys = .allocate(capacity: batch * kv)
        values = .allocate(capacity: batch * kv)
        attended = .allocate(capacity: batch * d)
        projected = .allocate(capacity: batch * d)
        gates = .allocate(capacity: batch * ffn)
        ups = .allocate(capacity: batch * ffn)
        ropeCosines = .allocate(capacity: batch * configuration.ropeDimensions / 2)
        ropeSines = .allocate(capacity: batch * configuration.ropeDimensions / 2)
        let widest = max(d, ffn)
        var activations: [ActivationType: ActivationBuffer] = [:]
        for type in model.activationTypes { activations[type] = ActivationBuffer(type: type, rows: batch, columns: widest) }
        self.activations = activations
        rowScratch = RowScratch(columns: widest)
        attention = AttentionScratch(headDimension: configuration.headDimension, batch: batch)
    }

    deinit {
        keyCache.deallocate()
        valueCache.deallocate()
        residual.deallocate()
        normalized.deallocate()
        queries.deallocate()
        keys.deallocate()
        values.deallocate()
        attended.deallocate()
        projected.deallocate()
        gates.deallocate()
        ups.deallocate()
        ropeCosines.deallocate()
        ropeSines.deallocate()
    }

    /// KV のキャッシュを先頭の count 個だけ残す
    public func keepPrefix(_ count: Int) {
        cachedTokens = Array(cachedTokens.prefix(max(0, count)))
    }

    public func reset() {
        cachedTokens = []
    }

    /// トークンの並びの，位置 start から最後までの各位置のロジットを求める．
    /// KV のキャッシュは，前に評価した並びと共通の先頭(ただし start まで)を残し，続きだけを評価する(Zenzai の getLogits と同じ)
    public func logits(for tokens: [Int32], from start: Int) throws(InferenceError) -> Logits {
        let start = min(max(0, start), tokens.count)
        guard tokens.count <= contextLength else { throw .contextOverflow(tokens.count) }
        for token in tokens where token < 0 || Int(token) >= configuration.vocabularySize { throw .invalidToken(token) }
        var common = 0
        while common < min(cachedTokens.count, tokens.count), cachedTokens[common] == tokens[common] { common += 1 }
        let kept = min(common, start)
        cachedTokens = Array(tokens.prefix(kept))
        let vocabulary = configuration.vocabularySize
        let rowCount = tokens.count - start
        var output = [Float](repeating: 0, count: rowCount * vocabulary)
        output.withUnsafeMutableBufferPointer { buffer in
            model.file.data.withUnsafeBytes { raw in
                // テンソルがあることは読み込みで確かめたので，ファイルは空でない
                let base = raw.baseAddress!
                var position = kept
                while position < tokens.count {
                    let end = min(position + Self.batchSize, tokens.count)
                    evaluateBatch(tokens: tokens, range: position..<end, outputsFrom: start, base: base, logits: buffer.baseAddress!)
                    position = end
                }
            }
        }
        cachedTokens = tokens
        return Logits(firstPosition: start, rowCount: rowCount, vocabularySize: vocabulary, values: output)
    }

    /// 位置 start から，各位置の次のトークン(tokens[i + 1])の対数確率を求める．返す数は tokens.count - 1 - start
    public func tokenLogProbabilities(for tokens: [Int32], from start: Int) throws(InferenceError) -> [Double] {
        let logits = try logits(for: tokens, from: start)
        guard tokens.count > logits.firstPosition + 1 else { return [] }
        return (logits.firstPosition..<(tokens.count - 1)).map { position in
            logits.logProbability(row: position - logits.firstPosition, token: tokens[position + 1])
        }
    }

    // MARK: - 順伝播

    private func evaluateBatch(tokens: [Int32], range: Range<Int>, outputsFrom start: Int, base: UnsafeRawPointer,
                               logits: UnsafeMutablePointer<Float>) {
        let count = range.count
        let d = configuration.embeddingLength
        let kv = configuration.keyValueDimension
        let ffn = configuration.feedForwardLength
        for (index, position) in range.enumerated() {
            model.embedding.dequantizeRow(Int(tokens[position]), base: base, into: residual + index * d)
        }
        prepareRope(positions: range)
        for (layerIndex, layer) in model.layers.enumerated() {
            layer.attentionNorm.withUnsafeBufferPointer { weight in
                for index in 0..<count { rmsNorm(residual + index * d, weight.baseAddress!, into: normalized + index * d) }
            }
            quantize(normalized, rows: count, columns: d, for: [layer.query, layer.key, layer.value])
            multiply(layer.query, into: queries, stride: d, base: base)
            multiply(layer.key, into: keys, stride: kv, base: base)
            multiply(layer.value, into: values, stride: kv, base: base)
            for index in 0..<count {
                applyRope(queries + index * d, heads: configuration.headCount, token: index)
                applyRope(keys + index * kv, heads: configuration.keyValueHeadCount, token: index)
            }
            storeKeyValues(layer: layerIndex, positions: range)
            attend(layer: layerIndex, positions: range)
            quantize(attended, rows: count, columns: d, for: [layer.attentionOutput])
            multiply(layer.attentionOutput, into: projected, stride: d, base: base)
            add(projected, into: residual, count: count * d)
            layer.feedForwardNorm.withUnsafeBufferPointer { weight in
                for index in 0..<count { rmsNorm(residual + index * d, weight.baseAddress!, into: normalized + index * d) }
            }
            quantize(normalized, rows: count, columns: d, for: [layer.gate, layer.up])
            multiply(layer.gate, into: gates, stride: ffn, base: base)
            multiply(layer.up, into: ups, stride: ffn, base: base)
            swiGLU(count: count * ffn)
            quantize(gates, rows: count, columns: ffn, for: [layer.down])
            multiply(layer.down, into: projected, stride: d, base: base)
            add(projected, into: residual, count: count * d)
        }
        // ロジットを求める位置だけ，最後の正規化と出力をとる
        let firstOutput = max(range.lowerBound, start)
        guard firstOutput < range.upperBound else { return }
        let outputRows = range.upperBound - firstOutput
        let offset = firstOutput - range.lowerBound
        model.outputNorm.withUnsafeBufferPointer { weight in
            for index in 0..<outputRows {
                rmsNorm(residual + (offset + index) * d, weight.baseAddress!, into: normalized + index * d)
            }
        }
        quantize(normalized, rows: outputRows, columns: d, for: [model.output])
        multiply(model.output, into: logits + (firstOutput - start) * configuration.vocabularySize,
                 stride: configuration.vocabularySize, base: base)
    }

    private func quantize(_ source: UnsafeMutablePointer<Float>, rows: Int, columns: Int, for matrices: [WeightMatrix]) {
        var done: Set<ActivationType> = []
        for matrix in matrices where done.insert(matrix.type.activationType).inserted {
            activations[matrix.type.activationType]?.quantize(source, rows: rows, columns: columns, stride: columns)
        }
    }

    private func multiply(_ matrix: WeightMatrix, into output: UnsafeMutablePointer<Float>, stride: Int, base: UnsafeRawPointer) {
        // 型ごとの場所は読み込みのときにすべて作った
        let input = activations[matrix.type.activationType]!
        matrix.multiply(input, base: base, scratch: rowScratch, into: output, outputStride: stride)
    }

    /// RMSNorm(二乗の和は倍精度．ggml の rms_norm と同じ)と重みの掛け算
    private func rmsNorm(_ input: UnsafePointer<Float>, _ weight: UnsafePointer<Float>, into output: UnsafeMutablePointer<Float>) {
        let count = configuration.embeddingLength
        var sum = 0.0
        for index in 0..<count { sum += Double(input[index] * input[index]) }
        let mean = Float(sum / Double(count))
        let scale = 1 / (mean + configuration.normEpsilon).squareRoot()
        for index in 0..<count { output[index] = input[index] * scale * weight[index] }
    }

    private func add(_ source: UnsafePointer<Float>, into target: UnsafeMutablePointer<Float>, count: Int) {
        for index in 0..<count { target[index] += source[index] }
    }

    /// SwiGLU: gates = silu(gates) × ups(ggml の ggml_vec_swiglu_f32 と同じく，8 個ずつ ggml_v_silu の近似で求める)
    private func swiGLU(count: Int) {
        var index = 0
        while index + 8 <= count {
            let gate = UnsafeRawPointer(gates + index).loadUnaligned(as: SIMD8<Float>.self)
            let up = UnsafeRawPointer(ups + index).loadUnaligned(as: SIMD8<Float>.self)
            UnsafeMutableRawPointer(gates + index).storeBytes(of: VectorMath.silu(gate) * up, as: SIMD8<Float>.self)
            index += 8
        }
        // 端数は ggml と同じく libm の expf で求める
        while index < count {
            let gate = gates[index]
            gates[index] = gate / (1 + Foundation.exp(-gate)) * ups[index]
            index += 1
        }
    }

    /// RoPE の cos と sin(ggml の rope_cache_init と同じく，角度に比を掛けていく)
    private func prepareRope(positions: Range<Int>) {
        let pairs = configuration.ropeDimensions / 2
        let ratio = Foundation.pow(configuration.ropeFrequencyBase, -2 / Float(configuration.ropeDimensions))
        for (index, position) in positions.enumerated() {
            var theta = Float(position)
            for pair in 0..<pairs {
                ropeCosines[index * pairs + pair] = Foundation.cos(theta)
                ropeSines[index * pairs + pair] = Foundation.sin(theta)
                theta *= ratio
            }
        }
    }

    /// llama の並べ方の RoPE(隣り合う 2 つを回す．ggml の GGML_ROPE_TYPE_NORMAL)
    private func applyRope(_ vector: UnsafeMutablePointer<Float>, heads: Int, token: Int) {
        let pairs = configuration.ropeDimensions / 2
        let headDimension = configuration.headDimension
        for head in 0..<heads {
            let x = vector + head * headDimension
            for pair in 0..<pairs {
                let cosine = ropeCosines[token * pairs + pair]
                let sine = ropeSines[token * pairs + pair]
                let x0 = x[pair * 2]
                let x1 = x[pair * 2 + 1]
                x[pair * 2] = x0 * cosine - x1 * sine
                x[pair * 2 + 1] = x0 * sine + x1 * cosine
            }
        }
    }

    private func storeKeyValues(layer: Int, positions: Range<Int>) {
        let kv = configuration.keyValueDimension
        for (index, position) in positions.enumerated() {
            let cell = (layer * contextLength + position) * kv
            for element in 0..<kv {
                keyCache[cell + element] = HalfPrecision.half(keys[index * kv + element])
                valueCache[cell + element] = HalfPrecision.half(values[index * kv + element])
            }
        }
    }

    private func attend(layer: Int, positions: Range<Int>) {
        let kv = configuration.keyValueDimension
        let caches = AttentionCaches(keys: keyCache + layer * contextLength * kv, values: valueCache + layer * contextLength * kv,
                                     rowStride: kv)
        let shape = AttentionShape(headCount: configuration.headCount, keyValueHeadCount: configuration.keyValueHeadCount,
                                   headDimension: configuration.headDimension)
        if positions.count == Self.batchSize {
            attention.attendTiled(queries: queries, caches: caches, shape: shape, positions: positions, output: attended)
        } else {
            attention.attendRows(queries: queries, caches: caches, shape: shape, positions: positions, output: attended)
        }
    }
}
