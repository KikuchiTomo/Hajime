import CInferenceKernels
import Foundation

/// ある層の KV のキャッシュ(半精度．位置ごとに rowStride 個)
struct AttentionCaches {
    let keys: UnsafePointer<UInt16>
    let values: UnsafePointer<UInt16>
    let rowStride: Int
}

/// 1 つのトークンが注意で見るキャッシュの場所: 先頭から prefix 個と，そのあとの extra(場所の小さい順)．
/// 並びなら prefix は位置 + 1，木の続きなら prefix は前置きの長さで，extra は祖先と自分
struct AttentionVisibility {
    var prefix: Int
    var extra: [Int32]
}

struct AttentionShape {
    let headCount: Int
    let keyValueHeadCount: Int
    let headDimension: Int

    var scale: Float { 1 / Float(headDimension).squareRoot() }
    var queryStride: Int { headCount * headDimension }

    func keyValueHead(of head: Int) -> Int { head / (headCount / keyValueHeadCount) }
}

/// 注意の計算(ggml の flash_attn_ext の CPU の 2 つの道と同じ手順)と，その計算の場所．
/// 位置 p のトークンは，位置 0 から p までのキャッシュを見る(因果のマスク)
final class AttentionScratch {
    /// llama.cpp の flash attention のタイルの大きさ(GGML_FA_TILE_Q・GGML_FA_TILE_KV)
    static let tileSize = 64

    private let headDimension: Int
    private let groups: Int
    private let queryEven: UnsafeMutablePointer<SIMD8<Float>>
    private let queryOdd: UnsafeMutablePointer<SIMD8<Float>>
    private let accumulatorEven: UnsafeMutablePointer<SIMD8<Float>>
    private let accumulatorOdd: UnsafeMutablePointer<SIMD8<Float>>
    private let scores: UnsafeMutablePointer<Float>
    private let tileKeys: UnsafeMutablePointer<Float>
    private let tileValues: UnsafeMutablePointer<Float>
    private let tileOutputs: UnsafeMutablePointer<Float>
    private let sums: UnsafeMutablePointer<Float>
    private let maxima: UnsafeMutablePointer<Float>

    private let kernel: MatrixKernel

    init(headDimension: Int, batch: Int, kernel: MatrixKernel) {
        precondition(headDimension % 16 == 0, "頭の幅は 16 の倍数")
        self.kernel = kernel
        self.headDimension = headDimension
        groups = headDimension / 16
        queryEven = .allocate(capacity: groups)
        queryOdd = .allocate(capacity: groups)
        accumulatorEven = .allocate(capacity: groups)
        accumulatorOdd = .allocate(capacity: groups)
        let tile = Self.tileSize
        scores = .allocate(capacity: max(batch, tile) * tile)
        tileKeys = .allocate(capacity: tile * headDimension)
        tileValues = .allocate(capacity: tile * headDimension)
        tileOutputs = .allocate(capacity: max(batch, tile) * headDimension)
        sums = .allocate(capacity: max(batch, tile))
        maxima = .allocate(capacity: max(batch, tile))
    }

    deinit {
        queryEven.deallocate()
        queryOdd.deallocate()
        accumulatorEven.deallocate()
        accumulatorOdd.deallocate()
        scores.deallocate()
        tileKeys.deallocate()
        tileValues.deallocate()
        tileOutputs.deallocate()
        sums.deallocate()
        maxima.deallocate()
    }

    /// 64 個より少ないトークンの注意(ggml の flash_attn_ext_f16_one_chunk)．
    /// Q を半精度に丸めて K との内積をとり，オンラインの softmax で V の重み付きの和を半精度の精度で足していく
    func attendRows(queries: UnsafePointer<Float>, caches: AttentionCaches, shape: AttentionShape, visible: [AttentionVisibility],
                    output: UnsafeMutablePointer<Float>) {
        let scale = shape.scale
        if kernel != .swiftFloat {
            // C の道(同じ式を C で．AVX2 の CPU では 8 レーンで)
            for (token, visibility) in visible.enumerated() {
                visibility.extra.withUnsafeBufferPointer { extra in
                    hik_attend(queries + token * shape.queryStride, caches.keys, caches.values, Int32(caches.rowStride),
                               Int32(shape.headCount), Int32(shape.keyValueHeadCount), Int32(headDimension), scale,
                               Int32(visibility.prefix), extra.baseAddress, Int32(extra.count), output + token * shape.queryStride, kernel.usesAVX2)
                }
            }
            return
        }
        for (token, visibility) in visible.enumerated() {
            for head in 0..<shape.headCount {
                let query = queries + token * shape.queryStride + head * headDimension
                for group in 0..<groups {
                    var even = SIMD8<Float>()
                    var odd = SIMD8<Float>()
                    for lane in 0..<8 {
                        even[lane] = HalfPrecision.rounded(query[group * 16 + lane * 2])
                        odd[lane] = HalfPrecision.rounded(query[group * 16 + lane * 2 + 1])
                    }
                    queryEven[group] = even
                    queryOdd[group] = odd
                    accumulatorEven[group] = SIMD8<Float>()
                    accumulatorOdd[group] = SIMD8<Float>()
                }
                let offset = shape.keyValueHead(of: head) * headDimension
                var maximum = -Float.infinity
                var sum: Float = 0
                let cellCount = visibility.prefix + visibility.extra.count
                for order in 0..<cellCount {
                    let cell = order < visibility.prefix ? order : Int(visibility.extra[order - visibility.prefix])
                    let keyRow = caches.keys + cell * caches.rowStride + offset
                    var products = SIMD8<Float>()
                    for group in 0..<groups {
                        let (even, odd) = HalfLanes.load(keyRow + group * 16)
                        products += even * queryEven[group] + odd * queryOdd[group]
                    }
                    let score = IntegerLanes.sum(products) * scale
                    var shrink: Float = 1
                    var weight: Float = 1
                    if score > maximum {
                        shrink = Foundation.exp(maximum - score)
                        maximum = score
                        let factor = SIMD8<Float>(repeating: shrink)
                        for group in 0..<groups {
                            accumulatorEven[group] = HalfLanes.rounded(accumulatorEven[group] * factor)
                            accumulatorOdd[group] = HalfLanes.rounded(accumulatorOdd[group] * factor)
                        }
                    } else {
                        weight = Foundation.exp(score - maximum)
                    }
                    let valueRow = caches.values + cell * caches.rowStride + offset
                    let factor = SIMD8<Float>(repeating: weight)
                    for group in 0..<groups {
                        let (even, odd) = HalfLanes.load(valueRow + group * 16)
                        accumulatorEven[group] = HalfLanes.rounded(accumulatorEven[group] + even * factor)
                        accumulatorOdd[group] = HalfLanes.rounded(accumulatorOdd[group] + odd * factor)
                    }
                    sum = sum * shrink + weight
                }
                let inverse: Float = sum == 0 ? 0 : 1 / sum
                let target = output + token * shape.queryStride + head * headDimension
                for group in 0..<groups {
                    let even = accumulatorEven[group]
                    let odd = accumulatorOdd[group]
                    for lane in 0..<8 {
                        target[group * 16 + lane * 2] = even[lane] * inverse
                        target[group * 16 + lane * 2 + 1] = odd[lane] * inverse
                    }
                }
            }
        }
    }

    /// 64 個ちょうどのトークンの注意(ggml の flash_attn_ext_tiled)．
    /// Q は単精度のまま，K と V を 64 個ずつのタイルにして単精度に直し，タイルごとに最大をそろえて足していく
    func attendTiled(queries: UnsafePointer<Float>, caches: AttentionCaches, shape: AttentionShape, positions: Range<Int>,
                     output: UnsafeMutablePointer<Float>) {
        let tile = Self.tileSize
        let rows = positions.count
        let scale = shape.scale
        let cells = positions.upperBound
        for head in 0..<shape.headCount {
            let offset = shape.keyValueHead(of: head) * headDimension
            for row in 0..<rows {
                sums[row] = 0
                maxima[row] = -.infinity
            }
            tileOutputs.update(repeating: 0, count: rows * headDimension)
            var start = 0
            while start < cells {
                let tileCount = min(tile, cells - start)
                for index in 0..<tileCount {
                    let keyRow = caches.keys + (start + index) * caches.rowStride + offset
                    let valueRow = caches.values + (start + index) * caches.rowStride + offset
                    for element in 0..<headDimension {
                        tileKeys[index * headDimension + element] = HalfPrecision.float(keyRow[element])
                        tileValues[index * headDimension + element] = HalfPrecision.float(valueRow[element])
                    }
                }
                for row in 0..<rows {
                    let position = positions.lowerBound + row
                    let query = queries + row * shape.queryStride + head * headDimension
                    let rowScores = scores + row * tile
                    var tileMaximum = -Float.infinity
                    for index in 0..<tile {
                        if index < tileCount && start + index <= position {
                            let value = Self.dot(query, tileKeys + index * headDimension, count: headDimension) * scale
                            rowScores[index] = value
                            tileMaximum = max(tileMaximum, value)
                        } else {
                            rowScores[index] = -.infinity
                        }
                    }
                    if tileMaximum == -.infinity {
                        rowScores.update(repeating: 0, count: tile)
                        continue
                    }
                    let previous = maxima[row]
                    let maximum = max(previous, tileMaximum)
                    let rowOutput = tileOutputs + row * headDimension
                    if maximum > previous {
                        let shrink = Foundation.exp(previous - maximum)
                        for element in 0..<headDimension { rowOutput[element] *= shrink }
                        sums[row] *= shrink
                    }
                    maxima[row] = maximum
                    // ggml_vec_soft_max_f32 と同じく，8 個ずつ ggml_v_expf で求め，8 個の和を倍精度で足す
                    var total = 0.0
                    for index in stride(from: 0, to: tile, by: 8) {
                        let scores = UnsafeRawPointer(rowScores + index).loadUnaligned(as: SIMD8<Float>.self) - SIMD8<Float>(repeating: maximum)
                        var weights: SIMD8<Float>
                        if kernel == .swiftFloat {
                            weights = VectorMath.exp(scores)
                        } else {
                            weights = SIMD8<Float>()
                            withUnsafePointer(to: scores) { input in
                                withUnsafeMutablePointer(to: &weights) { output in
                                    hik_exp(UnsafeRawPointer(input).assumingMemoryBound(to: Float.self),
                                            UnsafeMutableRawPointer(output).assumingMemoryBound(to: Float.self), 8, kernel.usesAVX2)
                                }
                            }
                        }
                        UnsafeMutableRawPointer(rowScores + index).storeBytes(of: weights, as: SIMD8<Float>.self)
                        total += Double(IntegerLanes.sum(weights))
                    }
                    sums[row] = Float(Double(sums[row]) + total)
                    for index in 0..<tileCount where rowScores[index] != 0 {
                        Self.addScaled(tileValues + index * headDimension, rowScores[index], into: rowOutput, count: headDimension)
                    }
                }
                start += tile
            }
            for row in 0..<rows {
                let inverse: Float = sums[row] == 0 ? 0 : 1 / sums[row]
                let target = output + row * shape.queryStride + head * headDimension
                let source = tileOutputs + row * headDimension
                for element in 0..<headDimension { target[element] = source[element] * inverse }
            }
        }
    }

    @inline(__always)
    private static func dot(_ a: UnsafePointer<Float>, _ b: UnsafePointer<Float>, count: Int) -> Float {
        WeightMatrix.floatDot(a, b, count: count)
    }

    @inline(__always)
    private static func addScaled(_ source: UnsafePointer<Float>, _ factor: Float, into target: UnsafeMutablePointer<Float>, count: Int) {
        let scaled = SIMD8<Float>(repeating: factor)
        var index = 0
        while index + 8 <= count {
            let x = UnsafeRawPointer(source + index).loadUnaligned(as: SIMD8<Float>.self)
            var y = UnsafeRawPointer(target + index).loadUnaligned(as: SIMD8<Float>.self)
            y += x * scaled
            UnsafeMutableRawPointer(target + index).storeBytes(of: y, as: SIMD8<Float>.self)
            index += 8
        }
        while index < count {
            target[index] += source[index] * factor
            index += 1
        }
    }
}
