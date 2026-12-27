import CInferenceKernels

/// 行列とベクトルの積の入力(活性)を，重みの型に合わせて量子化したもの．
///
/// 量子化は ggml の CPU の計算(x86 の AVX2 の版)と同じにする:
/// - q8_0: 32 個ごとに絶対値の最大 / 127 を尺度(半精度で持つ)にし，127 / 最大を掛けて偶数への丸めで整数にする
/// - q8_1: q8_0 に，尺度 × 整数の和(半精度)を足す
/// - q8_K: 256 個ごとに，絶対値の最も大きい値 max で -127 / max を掛けて丸め，尺度は単精度の 1 / (-127 / max)．16 個ごとの和も持つ
/// - f16: 半精度に丸めた値(重みが f16 のとき)．f32: そのまま
/// 行(トークン)ごとに一度だけ量子化し，重みのすべての行で使い回す．
/// C の道(MatrixKernel の portable・avx2)では C のブロックの形(hik_block_q8_0・hik_block_q8_K)に，
/// Swift の道では整数を単精度にした値(FloatKernels の並べ方)にする．どちらも整数と尺度は同じ
final class ActivationBuffer {
    let type: ActivationType
    let kernel: MatrixKernel
    let capacityRows: Int
    let capacityColumns: Int
    private(set) var rows = 0
    private(set) var columns = 0

    /// 尺度(q8_0・q8_1 は 32 個ごと，q8_K は 256 個ごと．Swift の道)
    let scales: UnsafeMutablePointer<Float>
    /// q8_1 の s(32 個ごと．Swift の道)
    let offsets: UnsafeMutablePointer<Float>
    /// q8_K の 32 個ごとの整数の和(ggml の 16 個ごとの和 bsums を 2 つずつ足したもの．Swift の道)
    let blockSums: UnsafeMutablePointer<Int32>
    /// f32・f16 の値(行 × 列)．Swift の道の q8 の型では，整数を単精度にしたもの(FloatKernels の並べ方)
    let values: UnsafeMutablePointer<Float>
    var floats: UnsafeMutablePointer<Float> { values }
    /// C の道のブロック(行ごとに列 / ブロックの長さ 個)
    let blocks: UnsafeMutableRawPointer
    private let blockBytes: Int
    private let blockLength: Int

    init(type: ActivationType, rows: Int, columns: Int, kernel: MatrixKernel = .preferred) {
        self.type = type
        self.kernel = kernel
        capacityRows = rows
        capacityColumns = columns
        let integers = type == .q8_0 || type == .q8_1 || type == .q8_K
        let usesBlocks = integers && kernel != .swiftFloat
        let swiftIntegers = integers && !usesBlocks
        scales = .allocate(capacity: swiftIntegers ? rows * (columns / 32 + 1) : 1)
        offsets = .allocate(capacity: swiftIntegers && type == .q8_1 ? rows * (columns / 32 + 1) : 1)
        blockSums = .allocate(capacity: swiftIntegers && type == .q8_K ? rows * (columns / 32 + 1) : 1)
        values = .allocate(capacity: usesBlocks ? 1 : rows * columns)
        blockLength = type == .q8_K ? 256 : 32
        blockBytes = type == .q8_K ? MemoryLayout<hik_block_q8_K>.stride : MemoryLayout<hik_block_q8_0>.stride
        blocks = .allocate(byteCount: usesBlocks ? rows * (columns / blockLength + 1) * blockBytes : 1, alignment: 32)
    }

    deinit {
        scales.deallocate()
        offsets.deallocate()
        blockSums.deallocate()
        values.deallocate()
        blocks.deallocate()
    }

    /// source(行 × columns の単精度．行の間隔は stride)を量子化する
    func quantize(_ source: UnsafePointer<Float>, rows: Int, columns: Int, stride: Int) {
        precondition(rows <= capacityRows && columns <= capacityColumns, "活性の大きさが確保した大きさを超える")
        self.rows = rows
        self.columns = columns
        for row in 0..<rows {
            let input = source + row * stride
            switch type {
            case .f32:
                (values + row * columns).update(from: input, count: columns)
            case .f16:
                let output = values + row * columns
                for index in 0..<columns { output[index] = HalfPrecision.rounded(input[index]) }
            case .q8_0, .q8_1, .q8_K:
                if kernel != .swiftFloat {
                    let activation: Int32 = switch type {
                    case .q8_0: Int32(HIK_ACTIVATION_Q8_0)
                    case .q8_1: Int32(HIK_ACTIVATION_Q8_1)
                    default: Int32(HIK_ACTIVATION_Q8_K)
                    }
                    hik_quantize(activation, input, blocks + row * (columns / blockLength) * blockBytes, Int32(columns))
                } else if type == .q8_K {
                    quantizeQ8_K(input, row: row, columns: columns)
                } else {
                    quantizeQ8_0(input, row: row, columns: columns, withOffsets: type == .q8_1)
                }
            }
        }
    }

    private func quantizeQ8_0(_ input: UnsafePointer<Float>, row: Int, columns: Int, withOffsets: Bool) {
        let blocks = columns / 32
        for block in 0..<blocks {
            let x = input + block * 32
            var magnitudes = SIMD8<UInt32>()
            for part in 0..<4 { magnitudes = Self.maximum(magnitudes, Self.magnitudeBits(x + part * 8)) }
            let maximum = Float(bitPattern: Self.maximum(of: magnitudes))
            let scale = maximum / 127
            let inverse: Float = maximum != 0 ? 127 / maximum : 0
            var total = SIMD8<Int32>()
            for part in 0..<4 {
                // x × (127 / 最大) を偶数への丸めで整数にする(ggml の AVX2 の _mm256_round_ps と同じ．絶対値は 127 以下)
                let quantized = Self.nearestIntegers(Self.load(x + part * 8) * SIMD8<Float>(repeating: inverse))
                total &+= quantized
                store(quantized, row: row, columns: columns, block: block, part: part)
            }
            scales[row * blocks + block] = HalfPrecision.rounded(scale)
            if withOffsets { offsets[row * blocks + block] = HalfPrecision.rounded(scale * Float(IntegerLanes.sum(total))) }
        }
    }

    private func quantizeQ8_K(_ input: UnsafePointer<Float>, row: Int, columns: Int) {
        let superBlocks = columns / 256
        for superBlock in 0..<superBlocks {
            let x = input + superBlock * 256
            var magnitudes = SIMD8<UInt32>()
            for part in 0..<32 { magnitudes = Self.maximum(magnitudes, Self.magnitudeBits(x + part * 8)) }
            let largest = Self.maximum(of: magnitudes)
            let sums = blockSums + row * (columns / 32) + superBlock * 8
            if largest == 0 {
                (values + row * columns + superBlock * 256).update(repeating: 0, count: 256)
                for index in 0..<8 { sums[index] = 0 }
                scales[row * superBlocks + superBlock] = 0
                continue
            }
            // 絶対値の最も大きい値のうち最初のもの(ggml の quantize_row_q8_K_ref と同じ．符号を持つ)
            var first = 0
            while x[first].bitPattern & 0x7FFF_FFFF != largest { first += 1 }
            let inverse = -127 / x[first]
            for block in 0..<8 {
                var total = SIMD8<Int32>()
                for part in 0..<4 {
                    var quantized = Self.nearestIntegers(Self.load(x + block * 32 + part * 8) * SIMD8<Float>(repeating: inverse))
                    // 127 を超えるもの(-127 / 最大で丸めた 128)は 127 にする
                    let over = quantized &- 127
                    quantized &-= over & ~(over &>> 31)
                    total &+= quantized
                    store(quantized, row: row, columns: columns, block: superBlock * 8 + block, part: part)
                }
                sums[block] = IntegerLanes.sum(total)
            }
            scales[row * superBlocks + superBlock] = 1 / inverse
        }
    }

    /// 32 個のブロックの part 番目の 8 個(要素 8 × part から)を，FloatKernels の並べ方で書く
    @inline(__always)
    private func store(_ quantized: SIMD8<Int32>, row: Int, columns: Int, block: Int, part: Int) {
        let floats = IntegerLanes.exactFloat(quantized)
        let target = values + row * columns + block * 32
        for lane in 0..<8 { target[FloatKernels.laneIndex(part * 8 + lane)] = floats[lane] }
    }

    @inline(__always)
    private static func load(_ pointer: UnsafePointer<Float>) -> SIMD8<Float> {
        UnsafeRawPointer(pointer).loadUnaligned(as: SIMD8<Float>.self)
    }

    /// 絶対値のビット(0 以上の単精度はビットの大小と値の大小が同じ)
    @inline(__always)
    private static func magnitudeBits(_ pointer: UnsafePointer<Float>) -> SIMD8<UInt32> {
        unsafeBitCast(load(pointer), to: SIMD8<UInt32>.self) & 0x7FFF_FFFF
    }

    /// 2^31 より小さい値どうしのレーンごとの大きい方(SIMDMask を使わず，引き算の符号で選ぶ)
    @inline(__always)
    private static func maximum(_ a: SIMD8<UInt32>, _ b: SIMD8<UInt32>) -> SIMD8<UInt32> {
        let less = unsafeBitCast(unsafeBitCast(a, to: SIMD8<Int32>.self) &- unsafeBitCast(b, to: SIMD8<Int32>.self), to: SIMD8<Int32>.self) &>> 31
        let mask = unsafeBitCast(less, to: SIMD8<UInt32>.self)
        return (b & mask) | (a & ~mask)
    }

    @inline(__always)
    private static func maximum(of value: SIMD8<UInt32>) -> UInt32 {
        var result: UInt32 = 0
        for lane in 0..<8 { result = max(result, value[lane]) }
        return result
    }

    /// 8 個の nearest_int(大きな数を足して丸める．中間は偶数へ．絶対値が 2^22 より小さいとき)
    @inline(__always)
    private static func nearestIntegers(_ value: SIMD8<Float>) -> SIMD8<Int32> {
        let biased = unsafeBitCast(value + SIMD8<Float>(repeating: 12_582_912), to: SIMD8<Int32>.self)
        return (biased & 0x007F_FFFF) &- 0x0040_0000
    }

    /// ggml の nearest_int(大きな数を足して丸める．中間は偶数へ)
    @inline(__always)
    static func nearestInteger(_ value: Float) -> Int32 {
        let biased = (value + 12_582_912).bitPattern
        return Int32(bitPattern: biased & 0x007F_FFFF) - 0x0040_0000
    }
}
