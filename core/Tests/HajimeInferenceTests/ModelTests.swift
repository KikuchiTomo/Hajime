import Foundation
import Testing
@testable import HajimeInference

@Suite("llama の形の順伝播")
struct ModelTests {
    struct Shape {
        var embedding = 64
        var layers = 2
        var heads = 4
        var keyValueHeads = 2
        var feedForward = 96
        var vocabulary = 40
        var context = 160
        var tiedOutput = true
    }

    /// 小さな llama の GGUF を作る．重みは乱数
    static func makeModel(_ shape: Shape, type: TensorType, seed: UInt64) throws -> LanguageModel {
        var random = SeededRandom(state: seed)
        var gguf = SyntheticGGUF()
        gguf.metadata = [
            ("general.architecture", .string("llama")),
            ("general.alignment", .uint32(32)),
            ("llama.context_length", .uint32(UInt32(shape.context))),
            ("llama.embedding_length", .uint32(UInt32(shape.embedding))),
            ("llama.block_count", .uint32(UInt32(shape.layers))),
            ("llama.feed_forward_length", .uint32(UInt32(shape.feedForward))),
            ("llama.attention.head_count", .uint32(UInt32(shape.heads))),
            ("llama.attention.head_count_kv", .uint32(UInt32(shape.keyValueHeads))),
            ("llama.rope.dimension_count", .uint32(UInt32(shape.embedding / shape.heads))),
            ("llama.rope.freq_base", .float32(10_000)),
            ("llama.attention.layer_norm_rms_epsilon", .float32(1e-6)),
            ("tokenizer.ggml.model", .string("llama")),
            ("tokenizer.ggml.tokens", .strings(["<s>", "</s>", "<unk>"] + (3..<shape.vocabulary).map { "t\($0)" })),
            ("tokenizer.ggml.scores", .floats(Array(repeating: 0, count: shape.vocabulary))),
            ("tokenizer.ggml.token_type", .int32s([3, 3, 2] + Array(repeating: 1, count: shape.vocabulary - 3))),
            ("tokenizer.ggml.add_bos_token", .bool(false)),
            ("tokenizer.ggml.add_space_prefix", .bool(false)),
        ]
        func weight(_ name: String, columns: Int, rows: Int, type: TensorType) {
            if type == .q8_0 || type == .q4_0 {
                // 乱数の重みは尺度が大きく値が発散するので，小さな単精度の重みを量子化して作る
                let scale = 1.5 / Float(columns).squareRoot()
                let values = (0..<(columns * rows)).map { _ in random.float(in: -1...1) * scale }
                gguf.tensors.append(.init(name: name, shape: [columns, rows], type: type, bytes: SimpleQuantizer.quantize(values, type: type)))
                return
            }
            if type == .q4_K {
                // 尺度と最小値をすべて 32 にし，d × 32 × (0...15) - dmin × 32 が 0 の前後に散らばるようにする
                let d = 0.094 / Float(32 * 4.6) * 16 / Float(columns).squareRoot()
                var bytes: [UInt8] = []
                for _ in 0..<(columns * rows / 256) {
                    for value in [HalfPrecision.half(d), HalfPrecision.half(d * 7.5)] { bytes += [UInt8(value & 0xFF), UInt8(value >> 8)] }
                    bytes += [UInt8](repeating: 0xA0, count: 8) + [UInt8](repeating: 0, count: 4)
                    for _ in 0..<128 { bytes.append(random.byte()) }
                }
                gguf.tensors.append(.init(name: name, shape: [columns, rows], type: type, bytes: bytes))
                return
            }
            var bytes = RandomBlocks.bytes(type: type, elements: columns * rows, random: &random)
            if type == .f32 {
                // 乱数の重みを 1 / √列 ほどにそろえ，値が大きくなりすぎないようにする
                let scale = 1.5 / Float(columns).squareRoot()
                bytes = bytes.withUnsafeBytes { raw in
                    (0..<(columns * rows)).flatMap { index -> [UInt8] in
                        let value = raw.loadUnaligned(fromByteOffset: index * 4, as: Float.self) * scale
                        return withUnsafeBytes(of: value.bitPattern) { Array($0) }
                    }
                }
            }
            gguf.tensors.append(.init(name: name, shape: [columns, rows], type: type, bytes: bytes))
        }
        func norm(_ name: String, length: Int) {
            let values = (0..<length).map { _ in random.float(in: 0.5...1.5) }
            gguf.tensors.append(.init(name: name, shape: [length], type: .f32, bytes: values.flatMap { v in withUnsafeBytes(of: v.bitPattern) { Array($0) } }))
        }
        let d = shape.embedding
        let kv = d / shape.heads * shape.keyValueHeads
        weight("token_embd.weight", columns: d, rows: shape.vocabulary, type: .f32)
        for layer in 0..<shape.layers {
            let prefix = "blk.\(layer)."
            norm(prefix + "attn_norm.weight", length: d)
            weight(prefix + "attn_q.weight", columns: d, rows: d, type: type)
            weight(prefix + "attn_k.weight", columns: d, rows: kv, type: type)
            weight(prefix + "attn_v.weight", columns: d, rows: kv, type: type)
            weight(prefix + "attn_output.weight", columns: d, rows: d, type: type)
            norm(prefix + "ffn_norm.weight", length: d)
            weight(prefix + "ffn_gate.weight", columns: d, rows: shape.feedForward, type: type)
            weight(prefix + "ffn_up.weight", columns: d, rows: shape.feedForward, type: type)
            weight(prefix + "ffn_down.weight", columns: shape.feedForward, rows: d, type: type)
        }
        norm("output_norm.weight", length: d)
        if !shape.tiedOutput { weight("output.weight", columns: d, rows: shape.vocabulary, type: type) }
        return try LanguageModel(file: GGUFFile(data: gguf.data()))
    }

    /// 倍精度で素直に計算した順伝播(半精度の丸めも量子化もしない)．各位置の log softmax を返す
    static func referenceLogSoftmax(_ model: LanguageModel, tokens: [Int32]) -> [[Double]] {
        let c = model.configuration
        let d = c.embeddingLength, hd = c.headDimension, kvd = c.keyValueDimension
        func matrix(_ m: WeightMatrix) -> [[Double]] {
            model.file.data.withUnsafeBytes { raw in
                (0..<m.rows).map { row in
                    var values = [Float](repeating: 0, count: m.columns)
                    values.withUnsafeMutableBufferPointer { m.dequantizeRow(row, base: raw.baseAddress!, into: $0.baseAddress!) }
                    return values.map(Double.init)
                }
            }
        }
        func apply(_ m: [[Double]], _ x: [Double]) -> [Double] { m.map { row in zip(row, x).reduce(0) { $0 + $1.0 * $1.1 } } }
        func rms(_ x: [Double], _ w: [Float]) -> [Double] {
            let scale = 1 / (x.reduce(0) { $0 + $1 * $1 } / Double(x.count) + Double(c.normEpsilon)).squareRoot()
            return zip(x, w).map { $0 * scale * Double($1) }
        }
        func rope(_ x: inout [Double], position: Int, heads: Int) {
            for head in 0..<heads {
                for pair in 0..<(c.ropeDimensions / 2) {
                    let theta = Double(position) * Foundation.pow(Double(c.ropeFrequencyBase), -2 * Double(pair) / Double(c.ropeDimensions))
                    let i = head * hd + pair * 2
                    let (x0, x1) = (x[i], x[i + 1])
                    x[i] = x0 * Foundation.cos(theta) - x1 * Foundation.sin(theta)
                    x[i + 1] = x0 * Foundation.sin(theta) + x1 * Foundation.cos(theta)
                }
            }
        }
        let embedding = matrix(model.embedding)
        var states = tokens.map { embedding[Int($0)] }
        for layer in model.layers {
            let (wq, wk, wv, wo) = (matrix(layer.query), matrix(layer.key), matrix(layer.value), matrix(layer.attentionOutput))
            let (wg, wu, wd) = (matrix(layer.gate), matrix(layer.up), matrix(layer.down))
            var queries: [[Double]] = [], keys: [[Double]] = [], values: [[Double]] = []
            for (position, state) in states.enumerated() {
                let h = rms(state, layer.attentionNorm)
                var q = apply(wq, h), k = apply(wk, h)
                rope(&q, position: position, heads: c.headCount)
                rope(&k, position: position, heads: c.keyValueHeadCount)
                queries.append(q)
                keys.append(k)
                values.append(apply(wv, h))
            }
            for position in states.indices {
                var attended = [Double](repeating: 0, count: d)
                for head in 0..<c.headCount {
                    let kvHead = head / (c.headCount / c.keyValueHeadCount)
                    let scores = (0...position).map { cell in
                        (0..<hd).reduce(0.0) { $0 + queries[position][head * hd + $1] * keys[cell][kvHead * hd + $1] } / Double(hd).squareRoot()
                    }
                    let maximum = scores.max()!
                    let weights = scores.map { Foundation.exp($0 - maximum) }
                    let total = weights.reduce(0, +)
                    for element in 0..<hd {
                        attended[head * hd + element] = (0...position).reduce(0.0) { $0 + weights[$1] * values[$1][kvHead * hd + element] } / total
                    }
                }
                _ = kvd
                var state = zip(states[position], apply(wo, attended)).map { $0 + $1 }
                let h = rms(state, layer.feedForwardNorm)
                let gate = apply(wg, h), up = apply(wu, h)
                let activated = zip(gate, up).map { $0 / (1 + Foundation.exp(-$0)) * $1 }
                state = zip(state, apply(wd, activated)).map { $0 + $1 }
                states[position] = state
            }
        }
        let output = matrix(model.output)
        return states.map { state in
            let logits = apply(output, rms(state, model.outputNorm))
            let maximum = logits.max()!
            let normalizer = maximum + Foundation.log(logits.reduce(0) { $0 + Foundation.exp($1 - maximum) })
            return logits.map { $0 - normalizer }
        }
    }

    static func maximumDifference(_ logits: Logits, _ reference: [[Double]]) -> Double {
        var worst = 0.0
        for row in 0..<logits.rowCount {
            let actual = logits.logSoftmax(row: row)
            let expected = reference[logits.firstPosition + row]
            for index in actual.indices { worst = max(worst, abs(Double(actual[index]) - expected[index])) }
        }
        return worst
    }

    static func tokens(_ count: Int, vocabulary: Int, seed: UInt64) -> [Int32] {
        var random = SeededRandom(state: seed)
        return (0..<count).map { _ in Int32.random(in: 3..<Int32(vocabulary), using: &random) }
    }

    @Test("GGUF の鍵とテンソルを読める")
    func readsGGUF() throws {
        let model = try Self.makeModel(Shape(), type: .f32, seed: 1)
        #expect(model.configuration.layerCount == 2)
        #expect(model.configuration.keyValueHeadCount == 2)
        #expect(model.configuration.vocabularySize == 40)
        #expect(model.file.tensors["blk.1.ffn_down.weight"]?.shape == [96, 64])
        #expect(model.tokenizer.addsBOS == false)
        #expect(model.output.name == "token_embd.weight")
    }

    @Test("64 個より少ない並び(半精度で足していく道)は素直な計算と合う")
    func shortSequenceMatchesReference() throws {
        let model = try Self.makeModel(Shape(), type: .f32, seed: 2)
        let tokens = Self.tokens(30, vocabulary: 40, seed: 3)
        let session = InferenceSession(model: model)
        let logits = try session.logits(for: tokens, from: 0)
        #expect(Self.maximumDifference(logits, Self.referenceLogSoftmax(model, tokens: tokens)) < 0.01)
    }

    @Test("64 個ちょうどの区切り(単精度でまとめる道)を含む並びも素直な計算と合う")
    func fullBatchMatchesReference() throws {
        let model = try Self.makeModel(Shape(), type: .f32, seed: 4)
        let tokens = Self.tokens(75, vocabulary: 40, seed: 5)
        let session = InferenceSession(model: model)
        let logits = try session.logits(for: tokens, from: 0)
        #expect(Self.maximumDifference(logits, Self.referenceLogSoftmax(model, tokens: tokens)) < 0.01)
    }

    @Test("量子化した重み(q8_0・q4_0・q4_K)でも素直な計算から大きく離れない", arguments: [TensorType.q8_0, .q4_0, .q4_K])
    func quantizedMatchesReference(type: TensorType) throws {
        let shape = Shape(embedding: 256, layers: 2, heads: 4, keyValueHeads: 4, feedForward: 256, vocabulary: 40, context: 64, tiedOutput: false)
        let model = try Self.makeModel(shape, type: type, seed: 6)
        let tokens = Self.tokens(20, vocabulary: 40, seed: 7)
        let session = InferenceSession(model: model)
        let logits = try session.logits(for: tokens, from: 0)
        // 参照は活性を量子化しないので，活性の丸めの分だけ離れる(q4_K の活性 q8_K は 256 個で 1 つの尺度なので粗い)
        #expect(Self.maximumDifference(logits, Self.referenceLogSoftmax(model, tokens: tokens)) < (type == .q4_K ? 0.3 : 0.15))
    }

    @Test("KV のキャッシュの共通の先頭を残して続きを足しても，初めから求めたのと同じ")
    func reusesCachedPrefix() throws {
        let model = try Self.makeModel(Shape(), type: .f32, seed: 8)
        let first = Self.tokens(30, vocabulary: 40, seed: 9)
        let second = Array(first.prefix(20)) + Self.tokens(15, vocabulary: 40, seed: 10)
        let session = InferenceSession(model: model)
        _ = try session.logits(for: first, from: 25)
        #expect(session.cachedTokens == first)
        let reused = try session.logits(for: second, from: 22)
        let fresh = try InferenceSession(model: model).logits(for: second, from: 22)
        #expect(reused.values == fresh.values)
        #expect(reused.rowCount == 13)
        let probabilities = try session.tokenLogProbabilities(for: second, from: 22)
        #expect(probabilities.count == 12)
        #expect(abs(probabilities[0] - fresh.logProbability(row: 0, token: second[23])) < 1e-9)
    }

    @Test("どの道(Swift・C の汎用・C の AVX2)でも，モデルのロジットはビット単位で同じ", arguments: [TensorType.q8_0, .q4_K])
    func kernelsAgreeOnModel(type: TensorType) throws {
        let shape = Shape(embedding: 256, layers: 2, heads: 4, keyValueHeads: 2, feedForward: 512, vocabulary: 40, context: 160, tiedOutput: false)
        let model = try Self.makeModel(shape, type: type, seed: 12)
        // 64 個ちょうどの区切り(単精度でまとめる注意)とそれより短い区切りの両方を通す
        let tokens = Self.tokens(75, vocabulary: 40, seed: 13)
        var results: [MatrixKernel: [UInt32]] = [:]
        for kernel in MatrixKernel.available {
            results[kernel] = try InferenceSession(model: model, kernel: kernel).logits(for: tokens, from: 0).values.map(\.bitPattern)
        }
        for (kernel, values) in results { #expect(values == results[.swiftFloat], "\(kernel)") }
    }

    @Test("続きの並びをまとめて採点しても，1 本ずつ採点したのとビット単位で同じ", arguments: [TensorType.f32, .q4_K])
    func continuationsMatchSequential(type: TensorType) throws {
        let shape = type == .f32 ? Shape() : Shape(embedding: 256, layers: 2, heads: 4, keyValueHeads: 2, feedForward: 512, vocabulary: 40,
                                                   context: 160, tiedOutput: true)
        let model = try Self.makeModel(shape, type: type, seed: 14)
        let prefix = Self.tokens(30, vocabulary: 40, seed: 15)
        // 先頭の同じ並び，まったく同じ並び，1 つだけの並び，木の節が 64 個を超える数
        var continuations: [[Int32]] = []
        for index in 0..<8 { continuations.append(Array(Self.tokens(5, vocabulary: 40, seed: 16)) + Self.tokens(4 + index, vocabulary: 40, seed: 17 + UInt64(index))) }
        continuations.append(continuations[2])
        continuations.append([7])
        continuations.append(Self.tokens(20, vocabulary: 40, seed: 30))
        let session = InferenceSession(model: model)
        let batched = try session.continuationLogProbabilities(prefix: prefix, continuations: continuations)
        #expect(session.cachedTokens == prefix)
        for (index, continuation) in continuations.enumerated() {
            let sequential = try InferenceSession(model: model).tokenLogProbabilities(for: prefix + continuation, from: prefix.count - 1)
            #expect(batched[index].map(\.bitPattern) == sequential.map(\.bitPattern), "\(index)")
        }
        // 前置きの KV を残したまま，もう一度まとめて採点しても同じ
        let again = try session.continuationLogProbabilities(prefix: prefix, continuations: continuations)
        #expect(again.map { $0.map(\.bitPattern) } == batched.map { $0.map(\.bitPattern) })
    }

    @Test("語彙に無いトークンと長すぎる並びはエラー")
    func rejectsInvalidInput() throws {
        let model = try Self.makeModel(Shape(), type: .f32, seed: 11)
        let session = InferenceSession(model: model, contextLength: 16)
        #expect(throws: InferenceError.invalidToken(99)) { try session.logits(for: [3, 99], from: 0) }
        #expect(throws: InferenceError.contextOverflow(17)) { try session.logits(for: Self.tokens(17, vocabulary: 40, seed: 1), from: 0) }
    }
}
