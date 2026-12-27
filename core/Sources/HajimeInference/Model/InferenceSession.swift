import CInferenceKernels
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

    /// 計算の道(MatrixKernel．どれでも結果は同じ)
    public let kernel: MatrixKernel

    public init(model: LanguageModel, contextLength: Int? = nil, kernel: MatrixKernel = .preferred) {
        self.model = model
        self.kernel = kernel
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
        for type in model.activationTypes { activations[type] = ActivationBuffer(type: type, rows: batch, columns: widest, kernel: kernel) }
        self.activations = activations
        rowScratch = RowScratch(columns: widest)
        attention = AttentionScratch(headDimension: configuration.headDimension, batch: batch, kernel: kernel)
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
            withWeights { base in
                var position = kept
                while position < tokens.count {
                    let end = min(position + Self.batchSize, tokens.count)
                    let batch = (position..<end).map { index in
                        BatchToken(token: tokens[index], position: index, cell: index, visiblePrefix: index + 1, extraCells: [],
                                   outputRow: index >= start ? index - start : nil)
                    }
                    evaluateBatch(batch, linear: true, base: base, logits: buffer.baseAddress!)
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

    /// 共通の前置き(prefix)に続くいくつかの並び(continuations)の，各トークンの対数確率を 1 回の評価でまとめて求める．
    /// 返すのは continuations[i][j] ごとの log P(continuations[i][j] | prefix + continuations[i][..<j])．
    ///
    /// 並びは先頭の共通の部分を 1 つにまとめた木にし，木のトークンを前置きの後ろのキャッシュに並べて，まとめて評価する
    /// (行列とベクトルの積が行列と行列の積になり，重みを読む回数が減る)．注意は，前置きと木の祖先と自分だけを，
    /// 並びを 1 本ずつ評価したときと同じ順で見る．そのため結果は，並びごとに tokenLogProbabilities(for: prefix + 並び，
    /// from: prefix.count - 1)で求めたものとビット単位で同じ(並びは 64 個より短いこと)．
    /// 前置きの KV のキャッシュは残し(cachedTokens は prefix)，木の分は捨てる
    public func continuationLogProbabilities(prefix: [Int32], continuations: [[Int32]]) throws(InferenceError) -> [[Double]] {
        guard !prefix.isEmpty else { throw .contextOverflow(0) }
        // 前置きの最後の位置のロジット(並びの最初のトークンの確率)．前置きの KV もここで置く
        let head = try logits(for: prefix, from: prefix.count - 1)
        let tree = ContinuationTree(continuations)
        guard prefix.count + tree.nodes.count <= contextLength else { throw .contextOverflow(prefix.count + tree.nodes.count) }
        for node in tree.nodes where node.token < 0 || Int(node.token) >= configuration.vocabularySize { throw .invalidToken(node.token) }
        let vocabulary = configuration.vocabularySize
        let prefixCount = prefix.count
        // 子を持つ節だけロジットを求める(終わりの節の次は要らない)
        var outputRows = [Int?](repeating: nil, count: tree.nodes.count)
        var outputCount = 0
        for (index, node) in tree.nodes.enumerated() where node.hasChildren {
            outputRows[index] = outputCount
            outputCount += 1
        }
        var output = [Float](repeating: 0, count: max(1, outputCount) * vocabulary)
        if !tree.nodes.isEmpty {
            output.withUnsafeMutableBufferPointer { buffer in
                withWeights { base in
                    var start = 0
                    while start < tree.nodes.count {
                        let end = min(start + Self.batchSize, tree.nodes.count)
                        let batch = (start..<end).map { index in
                            BatchToken(token: tree.nodes[index].token, position: prefixCount + tree.nodes[index].depth,
                                       cell: prefixCount + index, visiblePrefix: prefixCount,
                                       extraCells: tree.path(to: index).map { prefixCount + $0 }, outputRow: outputRows[index])
                        }
                        evaluateBatch(batch, linear: false, base: base, logits: buffer.baseAddress!)
                        start = end
                    }
                }
            }
        }
        let nodeLogits = Logits(firstPosition: 0, rowCount: outputCount, vocabularySize: vocabulary, values: output)
        return continuations.enumerated().map { sequence, tokens in
            tokens.enumerated().map { offset, token in
                if offset == 0 { return head.logProbability(row: 0, token: token) }
                // 一つ前のトークンの節のロジット(子を持つので必ずある)
                let previous = tree.leafPath[sequence][offset - 1]
                return nodeLogits.logProbability(row: outputRows[previous] ?? 0, token: token)
            }
        }
    }

    // MARK: - 順伝播

    /// 1 回の評価に入れるトークン
    struct BatchToken {
        var token: Int32
        /// RoPE の位置
        var position: Int
        /// K と V を置くキャッシュの場所
        var cell: Int
        /// 注意で見るキャッシュ: 先頭から visiblePrefix 個と，そのあとの extraCells(場所の小さい順)
        var visiblePrefix: Int
        var extraCells: [Int]
        /// ロジットを書く行(nil なら求めない)．1 回の評価の中では続いた行になる
        var outputRow: Int?
    }

    /// トークンの並び(64 個まで)を評価する．linear は位置 = 場所で先頭から順に見る並び(64 個ちょうどなら単精度でまとめる注意を使う)
    private func evaluateBatch(_ batch: [BatchToken], linear: Bool, base: UnsafeRawPointer, logits: UnsafeMutablePointer<Float>) {
        let count = batch.count
        let d = configuration.embeddingLength
        let kv = configuration.keyValueDimension
        let ffn = configuration.feedForwardLength
        for (index, item) in batch.enumerated() {
            model.embedding.dequantizeRow(Int(item.token), base: base, into: residual + index * d)
        }
        prepareRope(positions: batch.map(\.position))
        let tiled = linear && count == Self.batchSize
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
            storeKeyValues(layer: layerIndex, cells: batch.map(\.cell))
            attend(layer: layerIndex, batch: batch, tiled: tiled)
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
        // ロジットを求めるトークンだけ，最後の正規化と出力をとる
        let outputs = batch.enumerated().compactMap { index, item in item.outputRow.map { (index, $0) } }
        guard let firstRow = outputs.first?.1 else { return }
        model.outputNorm.withUnsafeBufferPointer { weight in
            for (slot, output) in outputs.enumerated() {
                precondition(output.1 == firstRow + slot, "ロジットの行は続いていること")
                rmsNorm(residual + output.0 * d, weight.baseAddress!, into: normalized + slot * d)
            }
        }
        quantize(normalized, rows: outputs.count, columns: d, for: [model.output])
        multiply(model.output, into: logits + firstRow * configuration.vocabularySize, stride: configuration.vocabularySize, base: base)
    }

    private func quantize(_ source: UnsafeMutablePointer<Float>, rows: Int, columns: Int, for matrices: [WeightMatrix]) {
        var done: Set<ActivationType> = []
        for matrix in matrices where done.insert(matrix.type.activationType).inserted {
            activations[matrix.type.activationType]?.quantize(source, rows: rows, columns: columns, stride: columns)
        }
    }

    /// 評価のあいだだけ有効な，並べ替えた重みの先頭(withWeights の中で置く)
    private var packedBase: UnsafeRawPointer?

    /// ファイルの中身(重み)と並べ替えた重みの番地を，評価のあいだ使えるようにする
    private func withWeights(_ body: (UnsafeRawPointer) -> Void) {
        model.file.data.withUnsafeBytes { raw in
            model.packed.withUnsafeBytes { packed in
                packedBase = packed.baseAddress
                defer { packedBase = nil }
                // テンソルがあることは読み込みで確かめたので，ファイルは空でない
                body(raw.baseAddress!)
            }
        }
    }

    private func multiply(_ matrix: WeightMatrix, into output: UnsafeMutablePointer<Float>, stride: Int, base: UnsafeRawPointer) {
        // 型ごとの場所は読み込みのときにすべて作った
        let input = activations[matrix.type.activationType]!
        matrix.multiply(input, base: base, packed: packedBase, scratch: rowScratch, into: output, outputStride: stride)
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
        if kernel != .swiftFloat {
            hik_silu_mul(gates, ups, Int32(count), kernel.usesAVX2)
            return
        }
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
    private func prepareRope(positions: [Int]) {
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

    private func storeKeyValues(layer: Int, cells: [Int]) {
        let kv = configuration.keyValueDimension
        for (index, target) in cells.enumerated() {
            let cell = (layer * contextLength + target) * kv
            if kernel != .swiftFloat {
                hik_to_halves(keys + index * kv, keyCache + cell, Int32(kv), kernel.usesAVX2)
                hik_to_halves(values + index * kv, valueCache + cell, Int32(kv), kernel.usesAVX2)
                continue
            }
            for element in 0..<kv {
                keyCache[cell + element] = HalfPrecision.half(keys[index * kv + element])
                valueCache[cell + element] = HalfPrecision.half(values[index * kv + element])
            }
        }
    }

    private func attend(layer: Int, batch: [BatchToken], tiled: Bool) {
        let kv = configuration.keyValueDimension
        let caches = AttentionCaches(keys: keyCache + layer * contextLength * kv, values: valueCache + layer * contextLength * kv,
                                     rowStride: kv)
        let shape = AttentionShape(headCount: configuration.headCount, keyValueHeadCount: configuration.keyValueHeadCount,
                                   headDimension: configuration.headDimension)
        if tiled, let first = batch.first?.position {
            attention.attendTiled(queries: queries, caches: caches, shape: shape, positions: first..<(first + batch.count), output: attended)
        } else {
            attention.attendRows(queries: queries, caches: caches, shape: shape,
                                 visible: batch.map { AttentionVisibility(prefix: $0.visiblePrefix, extra: $0.extraCells.map { Int32($0) }) }, output: attended)
        }
    }
}
